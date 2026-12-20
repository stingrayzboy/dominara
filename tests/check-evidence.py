"""Fail the full suite if a safety obligation has no passing evidence."""
from pathlib import Path
import re
import sys

contract, directory = map(Path, sys.argv[1:])
required = {"Credentials", "Ownership", "Authorization", "Preview",
            "Images", "Postconditions", "Isolation", "Upgrade"}
passed = set()
for report in directory.iterdir():
    passed.update(report.read_text().splitlines())

missing = set()
for line in contract.read_text().splitlines():
    if not line.startswith("| "):
        continue
    _, name, _, refs, _ = (cell.strip() for cell in line.split("|"))
    if name in ("Invariant", "---"):
        continue
    tests = re.findall(r"`([a-z0-9-]+:[a-z0-9_]+)`", refs)
    if not tests or len(tests) != len(refs.split()):
        sys.exit(f"Invalid evidence references: {name}")
    required.discard(name)
    missing.update(set(tests) - passed)
if required or missing:
    sys.exit("Missing safety evidence: " + ", ".join(sorted(required | missing)))
