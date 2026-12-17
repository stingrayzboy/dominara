#!/usr/bin/env bash
# check  Check Prowlarr readiness without syncing indexers.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/media-commands.sh"
media_commands prowlarr "$@"
