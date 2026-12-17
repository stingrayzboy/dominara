#!/usr/bin/env bash
# Require an independent, exact target on every remote write invocation.
# A saved setting, forwarded agent or inherited environment is not consent.
hs_confirm_host() {
  local target="$1"
  shift
  if ! _hs_cfg_type_ok target "" "$target" || [ "$#" -ne 2 ] ||
     [ "${1:-}" != --confirm-host ] || [ "${2:-}" != "$target" ]; then
    echo "Remote change refused. Supply --confirm-host user@address matching HOMESERVER." >&2
    return 2
  fi
}
