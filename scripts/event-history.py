#!/usr/bin/env python3
"""Private, bounded JSONL history for Dominara operation metadata."""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import re
import stat
import sys
import uuid
from datetime import date, datetime, timezone
from pathlib import Path
from typing import Any

SCHEMA = 1
MAX_RECORD_BYTES = 2048
MAX_SEGMENT_BYTES = 1024 * 1024
KEEP_ROTATED = 5
OPERATIONS = frozenset({
    "install", "repair", "remove", "bootstrap", "deploy", "backup",
    "backup-verify", "restore", "restore-server", "upgrade", "db-reset",
    "service-start", "service-stop", "service-restart",
})
OUTCOMES = frozenset({"started", "succeeded", "failed", "interrupted"})
TARGET_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,47}(,[a-z0-9][a-z0-9-]{0,47}){0,15}$")
RUN_RE = re.compile(r"^[a-f0-9]{32}$")


class HistoryError(Exception):
    """A safe event-history validation or storage error."""


def default_path() -> Path:
    state_home = os.environ.get("XDG_STATE_HOME")
    if state_home:
        base = Path(state_home)
        if not base.is_absolute():
            raise HistoryError("history state directory must be absolute")
    else:
        base = Path.home() / ".local" / "state"
    return base / "dominara" / "event-history.jsonl"


def _validate_event(event: dict[str, Any]) -> dict[str, Any]:
    if set(event) != {"timestamp", "run_id", "operation", "target", "outcome"}:
        raise HistoryError("history record fields are invalid")
    if not isinstance(event["timestamp"], str):
        raise HistoryError("history timestamp is invalid")
    try:
        stamp = datetime.fromisoformat(event["timestamp"].replace("Z", "+00:00"))
    except ValueError as exc:
        raise HistoryError("history timestamp is invalid") from exc
    if stamp.tzinfo is None:
        raise HistoryError("history timestamp must include a timezone")
    if not isinstance(event["run_id"], str) or not RUN_RE.fullmatch(event["run_id"]):
        raise HistoryError("history run identifier is invalid")
    if not isinstance(event["operation"], str) or event["operation"] not in OPERATIONS:
        raise HistoryError("history operation is invalid")
    if not isinstance(event["target"], str) or not TARGET_RE.fullmatch(event["target"]):
        raise HistoryError("history target is invalid")
    if not isinstance(event["outcome"], str) or event["outcome"] not in OUTCOMES:
        raise HistoryError("history outcome is invalid")
    if len(json.dumps(event, separators=(",", ":"), ensure_ascii=True).encode("ascii")) > MAX_RECORD_BYTES:
        raise HistoryError("history record is too large")
    return event


class EventHistory:
    """Append small, validated events with private permissions and bounded rotation."""

    def __init__(
        self,
        path: str | os.PathLike[str] | None = None,
        *,
        max_bytes: int = MAX_SEGMENT_BYTES,
        keep_rotated: int = KEEP_ROTATED,
    ) -> None:
        self.path = Path(path) if path is not None else default_path()
        if not self.path.is_absolute():
            raise HistoryError("history path must be absolute")
        if not isinstance(max_bytes, int) or max_bytes < 256:
            raise HistoryError("history segment bound is invalid")
        if not isinstance(keep_rotated, int) or not 0 <= keep_rotated <= 20:
            raise HistoryError("history retention bound is invalid")
        self.max_bytes = max_bytes
        self.keep_rotated = keep_rotated

    def _prepare_directory(self) -> None:
        parent = self.path.parent
        try:
            parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            info = parent.lstat()
            if not stat.S_ISDIR(info.st_mode) or stat.S_ISLNK(info.st_mode) or info.st_uid != os.geteuid():
                raise HistoryError("history directory ownership or type is unsafe")
            if stat.S_IMODE(info.st_mode) != 0o700:
                os.chmod(parent, 0o700, follow_symlinks=False)
        except HistoryError:
            raise
        except OSError as exc:
            raise HistoryError("history directory is unavailable") from exc

    def _open_regular(self, path: Path, flags: int, *, fix_mode: bool = True) -> int:
        try:
            fd = os.open(path, flags | getattr(os, "O_NOFOLLOW", 0), 0o600)
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_nlink != 1:
                os.close(fd)
                raise HistoryError("history file ownership or type is unsafe")
            if stat.S_IMODE(info.st_mode) & 0o077:
                if fix_mode:
                    os.fchmod(fd, 0o600)
                else:
                    os.close(fd)
                    raise HistoryError("history file permissions are unsafe")
            return fd
        except HistoryError:
            raise
        except OSError as exc:
            raise HistoryError("history file is unavailable") from exc

    def _lock(self) -> int:
        fd = self._open_regular(self.path.with_name(self.path.name + ".lock"), os.O_RDWR | os.O_CREAT)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            return fd
        except OSError as exc:
            os.close(fd)
            raise HistoryError("history lock is unavailable") from exc

    def _retained_paths(self) -> list[Path]:
        return [
            *[self.path.with_name(f"{self.path.name}.{index}") for index in range(self.keep_rotated, 0, -1)],
            self.path,
        ]

    def _rotate(self) -> None:
        try:
            oldest = self.path.with_name(f"{self.path.name}.{self.keep_rotated}")
            if self.keep_rotated and oldest.exists():
                fd = self._open_regular(oldest, os.O_RDONLY)
                os.close(fd)
                oldest.unlink()
            for index in range(self.keep_rotated - 1, 0, -1):
                source = self.path.with_name(f"{self.path.name}.{index}")
                if source.exists():
                    fd = self._open_regular(source, os.O_RDONLY)
                    os.close(fd)
                    os.replace(source, self.path.with_name(f"{self.path.name}.{index + 1}"))
            if self.path.exists() and self.keep_rotated:
                fd = self._open_regular(self.path, os.O_RDONLY)
                os.close(fd)
                os.replace(self.path, self.path.with_name(self.path.name + ".1"))
            elif self.path.exists():
                fd = self._open_regular(self.path, os.O_RDONLY)
                os.close(fd)
                self.path.unlink()
            dir_fd = os.open(self.path.parent, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
            try:
                os.fsync(dir_fd)
            finally:
                os.close(dir_fd)
        except OSError as exc:
            raise HistoryError("history rotation failed") from exc

    def append(self, operation: str, target: str, outcome: str, run_id: str) -> None:
        stamp = datetime.now(timezone.utc).isoformat(timespec="microseconds").replace("+00:00", "Z")
        safe = _validate_event({
            "timestamp": stamp, "run_id": run_id, "operation": operation,
            "target": target, "outcome": outcome,
        })
        encoded = json.dumps(safe, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("ascii") + b"\n"
        with_lock = self._lock_context()
        with with_lock:
            try:
                size = self.path.stat().st_size
            except FileNotFoundError:
                size = 0
            except OSError as exc:
                raise HistoryError("history file is unavailable") from exc
            if size and size + len(encoded) > self.max_bytes:
                self._rotate()
            fd = self._open_regular(self.path, os.O_WRONLY | os.O_APPEND | os.O_CREAT)
            try:
                encoded = json.dumps({"schema": SCHEMA, **safe}, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("ascii") + b"\n"
                offset = 0
                while offset < len(encoded):
                    offset += os.write(fd, encoded[offset:])
                os.fsync(fd)
            except OSError as exc:
                raise HistoryError("history event could not be stored") from exc
            finally:
                os.close(fd)

    def _lock_context(self):
        from contextlib import contextmanager

        @contextmanager
        def held():
            self._prepare_directory()
            fd = self._lock()
            try:
                yield
            finally:
                os.close(fd)

        return held()

    def read(self) -> list[dict[str, Any]]:
        events: list[dict[str, Any]] = []
        try:
            directory = self.path.parent.lstat()
        except FileNotFoundError:
            return events
        except OSError as exc:
            raise HistoryError("history directory is unavailable") from exc
        if not stat.S_ISDIR(directory.st_mode) or stat.S_ISLNK(directory.st_mode) or directory.st_uid != os.geteuid() or stat.S_IMODE(directory.st_mode) != 0o700:
            raise HistoryError("history directory ownership, type, or permissions are unsafe")
        lock_fd: int | None = None
        try:
            lock_path = self.path.with_name(self.path.name + ".lock")
            try:
                lock_info = lock_path.lstat()
            except FileNotFoundError:
                lock_info = None
            if lock_info is not None:
                lock_fd = self._open_regular(lock_path, os.O_RDONLY, fix_mode=False)
                fcntl.flock(lock_fd, fcntl.LOCK_SH)
            for path in self._retained_paths():
                try:
                    path.lstat()
                except FileNotFoundError:
                    continue
                fd = self._open_regular(path, os.O_RDONLY, fix_mode=False)
                try:
                    with os.fdopen(fd, "rb", closefd=True) as stream:
                        data = stream.read(self.max_bytes + 1)
                except OSError as exc:
                    raise HistoryError("history file is unavailable") from exc
                if len(data) > self.max_bytes or (data and not data.endswith(b"\n")):
                    raise HistoryError("history segment is incomplete or oversized")
                for line in data.splitlines():
                    try:
                        record = json.loads(line)
                    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
                        raise HistoryError("history record is malformed") from exc
                    if not isinstance(record, dict) or record.get("schema") != SCHEMA:
                        raise HistoryError("history schema is invalid")
                    event = {key: value for key, value in record.items() if key != "schema"}
                    events.append(_validate_event(event))
        finally:
            if lock_fd is not None:
                os.close(lock_fd)
        return events


def _parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Read or append validated Dominara event metadata.")
    sub = parser.add_subparsers(dest="command", required=True)
    start = sub.add_parser("start")
    start.add_argument("operation")
    start.add_argument("target")
    finish = sub.add_parser("finish")
    finish.add_argument("run_id")
    finish.add_argument("operation")
    finish.add_argument("target")
    finish.add_argument("outcome")
    listing = sub.add_parser("list")
    listing.add_argument("--limit", default="50")
    listing.add_argument("--operation")
    listing.add_argument("--target")
    listing.add_argument("--outcome")
    listing.add_argument("--since")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    try:
        args = _parse_args(sys.argv[1:] if argv is None else argv)
        store = EventHistory()
        if args.command == "start":
            run_id = uuid.uuid4().hex
            store.append(args.operation, args.target, "started", run_id)
            print(run_id)
            return 0
        if args.command == "finish":
            store.append(args.operation, args.target, args.outcome, args.run_id)
            return 0
        if not args.limit.isdigit() or not 1 <= int(args.limit) <= 1000:
            raise HistoryError("limit must be from 1 to 1000")
        if args.operation is not None and args.operation not in OPERATIONS:
            raise HistoryError("operation filter is invalid")
        if args.outcome is not None and args.outcome not in OUTCOMES:
            raise HistoryError("outcome filter is invalid")
        if args.target is not None and not TARGET_RE.fullmatch(args.target):
            raise HistoryError("target filter is invalid")
        since: datetime | None = None
        if args.since is not None:
            try:
                since = datetime.combine(date.fromisoformat(args.since), datetime.min.time(), timezone.utc)
            except ValueError as exc:
                raise HistoryError("since date must use YYYY-MM-DD") from exc
        events = store.read()
        filtered = []
        for event in events:
            stamp = datetime.fromisoformat(event["timestamp"].replace("Z", "+00:00"))
            if args.operation and event["operation"] != args.operation:
                continue
            if args.outcome and event["outcome"] != args.outcome:
                continue
            if args.target and args.target not in event["target"].split(","):
                continue
            if since and stamp < since:
                continue
            filtered.append(event)
        selected = filtered[-int(args.limit):]
        print("UTC timestamp                 OPERATION       TARGET                          OUTCOME      RUN ID")
        for event in selected:
            print(f"{event['timestamp']}  {event['operation']:<15.15} {event['target']:<31.31} {event['outcome']:<12.12} {event['run_id']}")
        if not selected:
            print("No matching events.")
        return 0
    except HistoryError as exc:
        print(f"history: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
