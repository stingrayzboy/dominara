#!/usr/bin/env bash
# Run the sandbox suite in a fresh container on the dedicated Podman machine.
set -euo pipefail
cd "$(dirname "$0")/.."
engine=(podman --connection local-ci)
image=localhost/local-ci:26.04

# Include commit history for the static checks, but no host Git config or ignored files.
tmp=$(mktemp -d "${TMPDIR:-/tmp}/local-ci.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
context=tests/ci
diff=(git diff --binary --no-ext-diff --no-textconv)
if [ "${1:-}" = --staged ]; then
  shift
  # Git can supply a temporary index for partial commits. Use that index for
  # both the build inputs and the patch, without touching the working tree.
  git checkout-index --prefix="$tmp/" -- tests/ci/Containerfile tests/ci/run.sh
  context="$tmp/tests/ci"
  diff+=(--cached)
fi
git bundle create "$tmp/source.bundle" HEAD
"${diff[@]}" HEAD -- > "$tmp/changes.patch"
"${engine[@]}" build --quiet -t "$image" "$context"
if [ "$#" -eq 0 ]; then set -- -j 4; fi
COPYFILE_DISABLE=1 tar --format=ustar -C "$tmp" -cf - source.bundle changes.patch |
  "${engine[@]}" run --rm -i --network=none --cap-drop=all --user ubuntu \
    --security-opt=no-new-privileges "$image" "$@"
