#!/usr/bin/env bash
# check [--login]  Check the Web UI or verify login and port forwarding privately.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/media-commands.sh"
media_commands qbittorrent "$@"
