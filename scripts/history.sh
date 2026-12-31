#!/usr/bin/env bash
# Read-only view of recent Dominara operation events.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$here/event-history.py" list "$@"
