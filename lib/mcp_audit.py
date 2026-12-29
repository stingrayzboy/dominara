"""Private, bounded, tamper-evident JSONL audit records for local MCP use."""

from __future__ import annotations

import fcntl
import hashlib
import json
import os
import re
import secrets
import stat
import threading
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Mapping

GENESIS_HASH = "0" * 64
MAX_RECORD_BYTES = 8192
ALLOWED_FIELDS = frozenset({
    "event", "request_id", "correlation_id", "session_id", "principal_id",
    "tool", "permission", "operation", "target_resources", "parameters_fingerprint",
    "decision", "reason_code", "outcome", "plan_id", "approval_ref",
    "approval_expires_at", "verification",
})
ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:@/-]{0,127}$")
HASH_RE = re.compile(r"^[a-f0-9]{64}$")
CODE_RE = re.compile(r"^[A-Z][A-Z0-9_]{0,63}$")
EVENTS = frozenset({
    "tool_requested", "authorization_decision", "tool_completed", "tool_failed",
    "approval_requested", "approval_issued", "approval_denied", "approval_revoked",
    "execution_started", "execution_completed", "execution_failed", "execution_disabled",
})
IDENTIFIER_RE = ID_RE


def safe_identifier(value: str) -> bool:
    return isinstance(value, str) and ID_RE.fullmatch(value) is not None


def safe_hash(value: str) -> bool:
    return isinstance(value, str) and HASH_RE.fullmatch(value) is not None


def safe_reason_code(value: str) -> bool:
    return isinstance(value, str) and CODE_RE.fullmatch(value) is not None


def parameter_fingerprint(parameters: Mapping[str, Any]) -> str:
    if not isinstance(parameters, Mapping):
        raise AuditError("audit parameters are invalid")
    encoded = _canonical(parameters)
    if len(encoded) > 16 * 1024:
        raise AuditError("audit parameters exceed the supported size")
    return hashlib.sha256(encoded).hexdigest()


class AuditError(Exception):
    """A safe audit write or integrity failure."""


def default_audit_path() -> Path:
    state_home = os.environ.get("XDG_STATE_HOME")
    if state_home:
        base = Path(state_home)
        if not base.is_absolute():
            raise AuditError("audit state directory must be absolute")
    else:
        base = Path.home() / ".local" / "state"
    return base / "dominara" / "mcp-audit.jsonl"


def _canonical(value: object) -> bytes:
    try:
        return json.dumps(
            value, sort_keys=True, separators=(",", ":"), ensure_ascii=True, allow_nan=False,
        ).encode("ascii")
    except (TypeError, ValueError, UnicodeEncodeError, RecursionError) as exc:
        raise AuditError("audit record is not valid JSON") from exc


def _validate_event(event: Mapping[str, Any]) -> dict[str, Any]:
    if not isinstance(event, Mapping) or set(event) - ALLOWED_FIELDS:
        raise AuditError("audit record contains unsupported fields")
    result = dict(event)
    if result.get("event") not in EVENTS:
        raise AuditError("audit event type is invalid")
    for key in ("request_id", "correlation_id", "session_id", "principal_id", "tool", "operation", "plan_id"):
        value = result.get(key)
        if value is not None and (not isinstance(value, str) or not ID_RE.fullmatch(value)):
            raise AuditError("audit identifier is invalid")
    for key in ("permission", "decision", "outcome", "verification"):
        value = result.get(key)
        if value is not None and (not isinstance(value, str) or not ID_RE.fullmatch(value)):
            raise AuditError("audit status is invalid")
    for key in ("reason_code",):
        value = result.get(key)
        if value is not None and (not isinstance(value, str) or not CODE_RE.fullmatch(value)):
            raise AuditError("audit reason is invalid")
    for key in ("parameters_fingerprint", "approval_ref"):
        value = result.get(key)
        if value is not None and (not isinstance(value, str) or not HASH_RE.fullmatch(value)):
            raise AuditError("audit fingerprint is invalid")
    resources = result.get("target_resources")
    if resources is not None and (
        not isinstance(resources, list) or len(resources) > 64
        or any(not isinstance(item, str) or not ID_RE.fullmatch(item) for item in resources)
    ):
        raise AuditError("audit targets are invalid")
    expires = result.get("approval_expires_at")
    if expires is not None and (not isinstance(expires, int) or isinstance(expires, bool) or expires < 0):
        raise AuditError("audit expiry is invalid")
    if len(_canonical(result)) > MAX_RECORD_BYTES - 512:
        raise AuditError("audit record is too large")
    return result


class AuditWriter:
    """Append private hash-chained records with bounded rotation.

    The chain detects changed, reordered, or interior-deleted entries while
    their preceding retained link is present. Rotation drops old prefixes, and
    no local log can prove that its tail was not truncated. It is tamper-evident
    against unprivileged edits, not a defence against the account owner or root
    rewriting both the log and its chain.
    """

    def __init__(
        self, path: str | os.PathLike[str] | None = None, *,
        max_bytes: int = 1024 * 1024, keep_rotated: int = 3,
    ) -> None:
        if not isinstance(max_bytes, int) or isinstance(max_bytes, bool) or max_bytes < 1024:
            raise ValueError("audit size limit must be at least 1024 bytes")
        if not isinstance(keep_rotated, int) or isinstance(keep_rotated, bool) or not 1 <= keep_rotated <= 10:
            raise ValueError("audit rotation count must be between 1 and 10")
        self.path = Path(path) if path is not None else default_audit_path()
        if not self.path.is_absolute():
            raise ValueError("audit path must be absolute")
        self.max_bytes = max_bytes
        self.keep_rotated = keep_rotated
        self._thread_lock = threading.RLock()

    def _prepare_directory(self) -> None:
        parent = self.path.parent
        try:
            parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            info = parent.lstat()
            if not stat.S_ISDIR(info.st_mode) or stat.S_ISLNK(info.st_mode) or info.st_uid != os.geteuid():
                raise AuditError("audit directory ownership or type is unsafe")
            if stat.S_IMODE(info.st_mode) != 0o700:
                os.chmod(parent, 0o700, follow_symlinks=False)
        except AuditError:
            raise
        except OSError as exc:
            raise AuditError("audit directory is unavailable") from exc

    def _open_regular(self, path: Path, flags: int) -> int:
        nofollow = getattr(os, "O_NOFOLLOW", 0)
        try:
            fd = os.open(path, flags | nofollow, 0o600)
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid():
                os.close(fd)
                raise AuditError("audit file ownership or type is unsafe")
            if stat.S_IMODE(info.st_mode) & 0o077:
                os.fchmod(fd, 0o600)
            return fd
        except AuditError:
            raise
        except OSError as exc:
            raise AuditError("audit file is unavailable") from exc

    def _lock(self) -> int:
        fd = self._open_regular(self.path.with_name(self.path.name + ".lock"), os.O_RDWR | os.O_CREAT)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            return fd
        except OSError as exc:
            os.close(fd)
            raise AuditError("audit lock is unavailable") from exc

    def _retained_paths(self) -> list[Path]:
        return [
            *[self.path.with_name(f"{self.path.name}.{index}") for index in range(self.keep_rotated, 0, -1)],
            self.path,
        ]

    def _read_records(self) -> tuple[int, str, int]:
        sequence = 0
        previous_hash = GENESIS_HASH
        total = 0
        first = True
        for path in self._retained_paths():
            if not path.exists():
                continue
            fd = self._open_regular(path, os.O_RDONLY)
            try:
                with os.fdopen(fd, "rb", closefd=True) as stream:
                    data = stream.read(self.max_bytes + 1)
                if len(data) > self.max_bytes:
                    raise AuditError("audit segment exceeds its size limit")
                total += len(data)
                if data and not data.endswith(b"\n"):
                    raise AuditError("audit log ends with an incomplete record")
                for line in data.splitlines():
                    try:
                        record = json.loads(line)
                    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
                        raise AuditError("audit record is malformed") from exc
                    if not isinstance(record, dict) or set(record) != {
                        "schema", "sequence", "timestamp", "previous_hash", "event", "hash",
                    } or record.get("schema") != 1:
                        raise AuditError("audit record schema is invalid")
                    if not isinstance(record["sequence"], int) or isinstance(record["sequence"], bool):
                        raise AuditError("audit sequence is invalid")
                    if not isinstance(record["previous_hash"], str) or not HASH_RE.fullmatch(record["previous_hash"]):
                        raise AuditError("audit link is invalid")
                    if not isinstance(record["hash"], str) or not HASH_RE.fullmatch(record["hash"]):
                        raise AuditError("audit hash is invalid")
                    if not first and (
                        record["sequence"] != sequence + 1 or record["previous_hash"] != previous_hash
                    ):
                        raise AuditError("audit chain is broken")
                    unsigned = {key: record[key] for key in record if key != "hash"}
                    expected = hashlib.sha256(_canonical(unsigned)).hexdigest()
                    if not secrets.compare_digest(expected, record["hash"]):
                        raise AuditError("audit record was changed")
                    _validate_event(record["event"])
                    sequence = record["sequence"]
                    previous_hash = record["hash"]
                    first = False
            except OSError as exc:
                raise AuditError("audit file is unavailable") from exc
        return sequence, previous_hash, total

    def _rotate(self) -> None:
        try:
            oldest = self.path.with_name(f"{self.path.name}.{self.keep_rotated}")
            oldest.unlink(missing_ok=True)
            for index in range(self.keep_rotated - 1, 0, -1):
                source = self.path.with_name(f"{self.path.name}.{index}")
                if source.exists():
                    os.replace(source, self.path.with_name(f"{self.path.name}.{index + 1}"))
            if self.path.exists():
                os.replace(self.path, self.path.with_name(self.path.name + ".1"))
            directory_fd = os.open(self.path.parent, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
            try:
                os.fsync(directory_fd)
            finally:
                os.close(directory_fd)
        except OSError as exc:
            raise AuditError("audit rotation failed") from exc

    def append(self, event: Mapping[str, Any]) -> None:
        safe_event = _validate_event(event)
        with self._thread_lock:
            self._prepare_directory()
            lock_fd = self._lock()
            try:
                sequence, previous_hash, _ = self._read_records()
                timestamp = datetime.now(timezone.utc).isoformat(timespec="microseconds").replace("+00:00", "Z")
                record = {
                    "schema": 1, "sequence": sequence + 1, "timestamp": timestamp,
                    "previous_hash": previous_hash, "event": safe_event,
                }
                record["hash"] = hashlib.sha256(_canonical(record)).hexdigest()
                encoded = _canonical(record) + b"\n"
                if len(encoded) > self.max_bytes:
                    raise AuditError("audit record exceeds its segment limit")
                try:
                    current_size = self.path.stat().st_size
                except FileNotFoundError:
                    current_size = 0
                except OSError as exc:
                    raise AuditError("audit file is unavailable") from exc
                if current_size and current_size + len(encoded) > self.max_bytes:
                    self._rotate()
                fd = self._open_regular(self.path, os.O_WRONLY | os.O_APPEND | os.O_CREAT)
                try:
                    offset = 0
                    while offset < len(encoded):
                        offset += os.write(fd, encoded[offset:])
                    os.fsync(fd)
                finally:
                    os.close(fd)
            except AuditError:
                raise
            except OSError as exc:
                raise AuditError("audit record could not be stored") from exc
            finally:
                os.close(lock_fd)
