#!/usr/bin/env bash
# check  Check the subtitle service without searching or changing media.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/media-commands.sh"
media_commands bazarr "$@"
