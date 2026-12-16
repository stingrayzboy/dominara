#!/usr/bin/env bash
# check  Check Sonarr readiness without triggering a library scan.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/media-commands.sh"
media_commands sonarr "$@"
