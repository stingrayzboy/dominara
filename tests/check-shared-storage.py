#!/usr/bin/env python3
"""Exercise lib/check-shared.py refusals with synthetic paths and mount facts."""
from pathlib import Path
import runpy
from types import SimpleNamespace
import sys
from unittest.mock import patch


CHECK = runpy.run_path(sys.argv[1])
check = CHECK["check"]
case = sys.argv[2]
root = Path(sys.argv[3]) / "shared-check" / case
root.mkdir(parents=True, exist_ok=True)


def refused(message, function, *args, **kwargs):
    try:
        function(*args, **kwargs)
    except SystemExit as error:
        assert message in str(error), str(error)
        print(f"refused: {message}")
        return
    raise AssertionError(f"expected refusal containing {message!r}")


if case == "missing-mount":
    path = root / "media" / "movies"
    path.mkdir(parents=True)
    with patch.object(CHECK["subprocess"], "run", return_value=SimpleNamespace(returncode=1)):
        refused("Required shared drive is not mounted", check, path, {path.parent})
elif case == "wrong-owner":
    path = root / "movies"
    path.mkdir()
    uid = CHECK["os"].getuid()
    with patch.object(CHECK["os"], "getuid", return_value=uid + 1):
        refused("Shared directory belongs to another user", check, path, set())
elif case == "read-only":
    path = root / "movies"
    path.mkdir()
    with patch.object(CHECK["os"], "statvfs", return_value=SimpleNamespace(f_flag=CHECK["os"].ST_RDONLY)):
        refused("Shared storage is read-only", check, path, set())
elif case == "symlink":
    target = root / "target"
    target.mkdir()
    path = root / "linked-movies"
    path.symlink_to(target, target_is_directory=True)
    refused("Shared path crosses a symbolic link", check, path, set())
elif case == "missing-completed-category":
    path = Path.home() / "homeserver/downloads/complete/movies"
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() or path.is_symlink():
        raise AssertionError("fixture unexpectedly has a completed movie category")
    refused("Completed download input is missing", check, path, set())
else:
    raise SystemExit(f"unknown case: {case}")
