#!/usr/bin/env bash
# check  Check Seerr readiness without submitting or approving requests.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/media-commands.sh"
media_commands jellyseerr "$@"
