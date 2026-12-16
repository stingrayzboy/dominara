#!/usr/bin/env bash
# check  Verify that the homepage responds on port 80.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
op_begin homepage system "homeserver-homepage.socket homeserver-homepage.service" "$@"
[ "$#" = 1 ] && [ "$1" = check ] || op_usage "Expected check or a service command."
curl -q --noproxy '*' -fsS --max-time 10 http://127.0.0.1/ | grep -F 'data-homepage' >/dev/null ||
  op_error "Homepage is unavailable."
echo "Homepage ready."
