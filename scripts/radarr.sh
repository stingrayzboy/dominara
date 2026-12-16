#!/usr/bin/env bash
# check  Check Radarr readiness without starting an import.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/media-commands.sh"
media_commands radarr "$@"
