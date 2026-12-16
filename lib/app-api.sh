#!/usr/bin/env bash
# Local, fixed application endpoints. Keep API keys out of argv, URLs and logs.
app_request() {
  local service="$1" url="$2" header="$3" method="${4:-GET}"
  local keyfile="$HOME/.config/homeserver/$service.key" key
  if [ "$header" = public ]; then
    curl -q -fsS --noproxy '*' --max-time 15 "$url"
    return
  fi
  if [ ! -f "$keyfile" ] || [ -L "$keyfile" ] || [ ! -O "$keyfile" ] || [ "$(stat -c %a "$keyfile")" != 600 ]; then
    op_error "Store your $service API key in $keyfile (owned by you, mode 600)."
  fi
  key="$(cat "$keyfile")"
  [[ "$key" =~ ^[a-zA-Z0-9._=-]+$ ]] || op_error "Invalid API key file."
  printf '%s: %s\n' "$header" "$key" |
    curl -q -fsS --noproxy '*' --max-time 30 --header @- --request "$method" "$url"
}

app_scan() {
  local module="$1" url="$2" header="$3"
  shift 3
  echo "Request a $module library scan."
  if op_dry_run "$@"; then return 0; fi
  op_confirm "$module"
  app_request "$module" "$url" "$header" POST >/dev/null
  echo "Scan requested."
}
