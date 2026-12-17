"""Validate borrowed media directories without creating or relabelling them."""
import os
from pathlib import Path
import re
import subprocess
import sys


def mounts(fstab):
    for line in fstab.read_text().splitlines():
        fields = line.split()
        if len(fields) < 3 or fields[0].startswith("#") or not fields[1].startswith("/"):
            continue
        yield Path(re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), fields[1]))


def check(path, expected):
    for part in reversed([path, *path.parents]):
        if part.is_symlink():
            sys.exit(f"Shared path crosses a symbolic link: {part}")
        if part in expected and subprocess.run(
                ["findmnt", "-n", "--mountpoint", str(part)], stdout=subprocess.DEVNULL).returncode:
            sys.exit(f"Required shared drive is not mounted: {part}")
    parent = path
    while not parent.exists():
        parent = parent.parent
    # Completed category folders are inputs to copy imports. The download
    # writer separately declares the writable complete directory itself.
    readonly = path.parent == Path.home() / "homeserver/downloads/complete"
    if readonly and parent != path:
        sys.exit(f"Completed download input is missing: {path}")
    mode = os.R_OK | os.X_OK
    if not readonly:
        mode |= os.W_OK
    if not parent.is_dir() or not os.access(parent, mode):
        sys.exit(f"Shared storage has incompatible permissions: {parent}")
    if parent == path and path.stat().st_uid != os.getuid():
        sys.exit(f"Shared directory belongs to another user: {path}")
    if not readonly and os.statvfs(parent).f_flag & os.ST_RDONLY:
        sys.exit(f"Shared storage is read-only: {parent}")


if __name__ == "__main__":
    try:
        expected = set(mounts(Path(sys.argv[1])))
        for relative in sys.argv[2:]:
            check(Path.home() / relative, expected)
    except OSError as error:
        sys.exit(f"Cannot verify shared storage: {error}")
