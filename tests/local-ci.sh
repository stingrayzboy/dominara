#!/usr/bin/env bash
# Run the sandbox suite in a fresh container on the dedicated Podman machine.
set -euo pipefail
cd "$(dirname "$0")/.."
engine=(podman --connection local-ci)
image=localhost/local-ci:26.04
"${engine[@]}" build -t "$image" tests/ci

# Include commit history for the static checks, but no host Git config or ignored files.
tmp=$(mktemp -d "${TMPDIR:-/tmp}/local-ci.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
git bundle create "$tmp/source.bundle" HEAD
git diff --binary --no-ext-diff --no-textconv HEAD -- > "$tmp/changes.patch"
if [ "$#" -eq 0 ]; then set -- -j 4; fi
COPYFILE_DISABLE=1 tar -C "$tmp" -cf - source.bundle changes.patch |
  "${engine[@]}" run --rm -i --network=none --cap-drop=all \
    --security-opt=no-new-privileges "$image" "$@"
