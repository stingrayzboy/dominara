"""Local AI runtime and verified GGUF operations. No registry requests."""
import argparse
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess as sp
import sys
import tempfile
import time


ROOT = Path(__file__).resolve().parents[1]
STORE = Path.home() / "homeserver/appdata/ai/models"
ACTIVE = Path(os.environ.get("HS_AI_ACTIVE_MODEL_FILE", Path.home() / "homeserver/appdata/ai-config/code/active-model"))
RECORDS = Path.home() / ".config/homeserver/model-sources"
OLLAMA = ["podman", "exec", "ai-runtime", "ollama"]


def model_id(value):
    if not re.fullmatch(r"[a-zA-Z0-9][\w.-]*(?::[\w.-]+)?", value, re.ASCII):
        raise argparse.ArgumentTypeError("expected a local model ID or name:tag")
    return value.removesuffix(":latest")


def safe(path):
    if path.resolve() != path.absolute() or (path.exists() and not path.is_file()):
        raise SystemExit(f"Refusing linked or non-file path: {path}")
    return path


def write(path, text, mode):
    safe(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, mode="w", delete=False) as out:
        out.write(text)
    os.chmod(out.name, mode)
    os.replace(out.name, path)


def validate_source(name, digest):
    if not (isinstance(name, str) and re.fullmatch(r"[\w.-]+\.gguf", name, re.ASCII | re.I)
            and isinstance(digest, str) and re.fullmatch("[a-f0-9]{64}", digest)):
        raise ValueError("Invalid GGUF filename or checksum.")
    return name, digest


def sources(requested):
    rows = {}
    for line in (ROOT / "modules/ai-server/models.conf").read_text().splitlines():
        if line and not line.startswith("#"):
            key, _, _, _, name, digest, *_ = line.split("|")
            rows[key] = validate_source(name, digest)
    for record in RECORDS.glob("hf-*.json"):
        try:
            if record.is_symlink() or not record.is_file() or record.resolve() != record.absolute():
                raise ValueError("Unsafe record path")
            row = json.loads(record.read_text())
            if not isinstance(row, list) or len(row) != 2:
                raise ValueError("Expected filename and checksum")
            rows[record.stem] = validate_source(*row)
        except (OSError, ValueError, RuntimeError):
            if record.stem == requested:
                raise SystemExit(f"Invalid source record for {requested}; refusing removal.")
            print(f"Ignoring invalid source record: {record.name}", file=sys.stderr)
    return rows


def active():
    value = safe(ACTIVE).read_text().strip() if ACTIVE.exists() else ""
    if value == "@none":
        return None
    return model_id(value or os.environ["HS_AI_DEFAULT_MODEL_ID"])


def runtime(command):
    rows = sp.check_output(OLLAMA + [command], text=True).splitlines()
    if not rows or not rows[0].startswith("NAME"):
        raise SystemExit("Could not read runtime inventory.")
    return {row.split()[0].removesuffix(":latest"): row for row in rows[1:] if row.strip()}


def source_for(key):
    rows = sources(key)
    if key not in rows:
        return None, None
    name, digest = rows[key]
    path = safe(STORE / name)
    if not path.exists():
        return None, None
    if sum(row[0] == name for row in rows.values()) != 1:
        raise SystemExit("Shared download: refusing file operations. Use --keep-download.")
    return path, digest


def verify(path, digest):
    if not path:
        raise SystemExit("No recorded GGUF download to verify.")
    with path.open("rb") as stream:
        checksum = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(block)
    if checksum.hexdigest() != digest:
        raise SystemExit("Checksum mismatch; keeping the download.")
    print(f"Verified {path.name}")


@dataclass(frozen=True)
class Removal:
    runtime_id: str
    path: Path | None
    digest: str | None
    identity: tuple | None
    clear: bool


def check_removal_path(path):
    # Use the same managed-root, symlink and mount rules as module removal.
    sp.run(["bash", "-c", '''
        . "$1/lib/lifecycle.sh" || exit 1
        command -v mountpoint >/dev/null || exit 1
        if hs_lc_blocked "$2" >&2; then exit 1; fi
    ''', "model-removal", str(ROOT), str(path)], check=True)


def plan(args, preview=False):
    key = args.model
    path, digest = (None, None) if args.keep_download else source_for(key)
    if path:
        check_removal_path(path)
    installed = loaded = None
    unavailable = False
    if not args.download_only:
        try:
            installed = runtime("list").get(key)
            loaded = key in runtime("ps")
        except (OSError, sp.CalledProcessError):
            unavailable = True
    selected = active()
    clear = bool(installed and selected == key)
    if preview:
        print("Installed:", "unknown" if args.download_only or unavailable else installed or "absent")
        download = path
        if args.keep_download:
            try:
                download, _ = source_for(key)
            except SystemExit:
                download = "unknown (preserved)"
        print("Downloaded:", download or "no recorded file")
        print("Active:", selected == key, "(selection:", selected or "none", ")")
        print("Loaded:", "unknown" if loaded is None else loaded)
        if installed and not unavailable:
            print("Remove runtime tag:", key)
        if path:
            print("Remove verified download:", path.name)
        if clear and args.clear_active:
            print("Clear active selection.")
    if unavailable:
        raise SystemExit("Runtime unavailable; use --download-only for offline cleanup.")
    if loaded:
        raise SystemExit("Unload this model first.")
    if clear and not args.clear_active:
        raise SystemExit("Use another model first, or specify --clear-active.")
    if installed and STORE.exists():
        check_removal_path(STORE)
    if not installed and not path:
        raise SystemExit("Nothing to remove.")
    # Compare tag and runtime ID, not relative age in the list.
    runtime_id = " ".join(installed.split()[:2]) if installed else ""
    return Removal(runtime_id, path, digest, identity(path) if path else None, clear)


def identity(path):
    stat = safe(path).stat()
    return stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns


def remove(args):
    before = plan(args, preview=True)
    if before.path:
        verify(before.path, before.digest)
    if args.dry_run:
        return
    if not sys.stdin.isatty() or input(f"Type {args.model} to remove: ") != args.model:
        raise SystemExit("Cancelled.")
    if plan(args) != before:
        raise SystemExit("Model changed; run removal again.")
    if before.runtime_id:
        if before.clear:
            write(ACTIVE, "@none\n", 0o644)
        try:
            sp.run(OLLAMA + ["rm", args.model], check=True)
        except (OSError, sp.CalledProcessError):
            if before.clear and active() is None:
                write(ACTIVE, args.model + "\n", 0o644)
            raise
        print("Runtime model removed.")
    if before.path:
        check_removal_path(before.path)
        if identity(before.path) != before.identity:
            raise SystemExit("Download changed; kept it.")
        before.path.unlink()
        print(f"Removed {before.path.name} ({before.identity[2]} bytes).")


def main():
    parser = argparse.ArgumentParser(prog="exec ai-server")
    commands = parser.add_subparsers(dest="command", required=True)
    for action in ("storage", "ps"):
        commands.add_parser(action)
    for action in ("load", "unload", "run", "benchmark", "verify", "show", "record"):
        cmd = commands.add_parser(action)
        cmd.add_argument("model", type=model_id)
        if action == "record":
            cmd.add_argument("filename")
            cmd.add_argument("digest")
    cmd = commands.add_parser("remove", allow_abbrev=False,
                              description="Remove an installed tag and its verified download after confirmation.",
                              epilog="Example: exec ai-server remove qwen3-4b-q4km --dry-run")
    cmd.add_argument("model", type=model_id)
    group = cmd.add_mutually_exclusive_group()
    group.add_argument("--keep-download", action="store_true", help="remove only the runtime tag")
    group.add_argument("--download-only", action="store_true", help="remove only the GGUF, even offline")
    cmd.add_argument("--clear-active", action="store_true", help="allow leaving clients with no selected model")
    cmd.add_argument("--dry-run", action="store_true", help="verify and preview without deleting anything")
    args = parser.parse_args()
    if args.command == "storage":
        return sp.run(["podman", "unshare", "du", "-ah", "--max-depth=1", str(STORE)], check=True)
    if args.command == "ps":
        return sp.run(OLLAMA + ["ps"], check=True)
    key = args.model
    if args.command == "record":
        source = validate_source(args.filename, args.digest)
        return write(RECORDS / f"{key}.json", json.dumps(source), 0o600)
    if args.command == "remove":
        if args.download_only and args.clear_active:
            parser.error("--download-only cannot clear the active selection")
        return remove(args)
    if args.command == "verify":
        return verify(*source_for(key))
    if args.command == "show":
        path, digest = source_for(key)
        print("Source:", path or "no recorded file", digest or "")
        try:
            installed = runtime("list").get(key)
        except (FileNotFoundError, sp.CalledProcessError):
            raise SystemExit("Runtime unavailable; use verify or remove --download-only for local files.")
        print("Runtime:", installed or "absent")
        print("Active:", key == active(), "Loaded:", key in runtime("ps"))
        if not installed and not path:
            raise SystemExit("Unknown model.")
        if installed:
            sp.run(OLLAMA + ["show", key], check=True)
        return
    if key not in runtime("list"):
        raise SystemExit("Model is not installed.")
    if args.command == "unload":
        return sp.run(OLLAMA + ["stop", key], check=True)
    if args.command == "run":
        return sp.run(["podman", "exec", "-it", "ai-runtime", "ollama", "run", key], check=True)
    start = time.monotonic()
    prompt = "Count from one to twenty." if args.command == "benchmark" else ""
    sp.run(OLLAMA + ["run", key, prompt], stdout=sp.DEVNULL, check=True)
    print(f"{args.command}: {time.monotonic() - start:.2f} seconds")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, sp.CalledProcessError, EOFError, argparse.ArgumentTypeError) as error:
        sys.exit(str(error) or "Operation cancelled.")
