#!/usr/bin/env bash
set -euo pipefail

# Fail closed if a runner accidentally grants the suite real host access.
if [ "$(id -u)" = 0 ] || [ -n "${SSH_AUTH_SOCK:-}${HOMESERVER:-}${GH_TOKEN:-}${GITHUB_TOKEN:-}" ] ||
   [ -S /var/run/docker.sock ] || [ -S /run/podman/podman.sock ] ||
   [ "$(ls /sys/class/net)" != lo ] ||
   ! grep -Eq '^CapEff:[[:space:]]+0+$' /proc/self/status ||
   ! grep -Eq '^NoNewPrivs:[[:space:]]+1$' /proc/self/status; then
  echo "Unsafe test environment: require an unprivileged, isolated CI container." >&2
  exit 1
fi

tar -xf -
git clone -q --no-checkout source.bundle checkout
cd checkout
git checkout -q --detach HEAD
if [ -s ../changes.patch ]; then
  git apply --index --whitespace=nowarn ../changes.patch
fi
exec bash tests/run.sh "$@"
