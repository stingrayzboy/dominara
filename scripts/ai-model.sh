#!/usr/bin/env bash
# List, review and import pinned models. Run on the server, as its normal user.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$here/.." && pwd)"
catalog="$repo_root/modules/ai-server/models.conf"
models_dir="$HOME/homeserver/appdata/ai/models"
active_file="$HOME/homeserver/appdata/ai-config/code/active-model"
default_model_id="qwen3-4b-q4km"

usage() {
  cat <<'EOF'
List the reviewed model catalog and what is installed:
  scripts/ai-model.sh list

Review, download and import a catalog model:
  scripts/ai-model.sh install qwen3-4b-q4km

Switch the active model to one already installed:
  scripts/ai-model.sh use qwen3.5-9b-q4km

With no arguments, show the catalog and ask which model to install.
Downloads require a person at the terminal and an explicit confirmation.
EOF
}

runtime_running() {
  podman container exists ai-runtime 2>/dev/null && podman container inspect ai-runtime --format '{{.State.Running}}' 2>/dev/null | grep -qx true
}

active_model_id() {
  local m=""
  if [ -f "$active_file" ] && [ ! -L "$active_file" ]; then
    m="$(cat "$active_file" 2>/dev/null || true)"
  fi
  case "$m" in
    ''|*[!A-Za-z0-9._:-]*) printf '%s' "$default_model_id" ;;
    *) printf '%s' "$m" ;;
  esac
}

write_active_model() {
  local id="$1" dir tmp
  dir="$(dirname "$active_file")"
  [ ! -L "$active_file" ] || { echo "The active model file is a symbolic link; refusing to write it." >&2; return 1; }
  mkdir -p "$dir"
  tmp="$active_file.tmp"
  [ ! -L "$tmp" ] || { echo "The temporary active model path is a symbolic link; refusing to write it." >&2; return 1; }
  printf '%s\n' "$id" > "$tmp"
  chmod 644 "$tmp"
  mv "$tmp" "$active_file"
}

runtime_has_model() {
  local id="$1" list
  runtime_running || return 1
  list="$(podman exec ai-runtime ollama list 2>/dev/null | sed '1d' || true)"
  printf '%s\n' "$list" | awk -v id="$id" '$1 == id || $1 == id ":latest" { found = 1 } END { exit found ? 0 : 1 }'
}

catalog_lookup() {
  local want="$1" id name repo rev file sha free dl mem lic
  [ -r "$catalog" ] || { echo "The model catalog is missing: $catalog" >&2; return 1; }
  while IFS='|' read -r id name repo rev file sha free dl mem lic || [ -n "$id" ]; do
    case "$id" in ''|'#'*) continue ;; esac
    if [ "$id" = "$want" ]; then
      M_ID="$id"; M_NAME="$name"; M_REPO="$repo"; M_REV="$rev"; M_FILE="$file"; M_SHA="$sha"
      M_FREE="$free"; M_DOWNLOAD="$dl"; M_MEMORY="$mem"; M_LICENSE="$lic"
      return 0
    fi
  done < "$catalog"
  return 1
}

list_models() {
  local installed="" id name repo rev file sha free dl mem lic active state inst
  if runtime_running; then installed="$(podman exec ai-runtime ollama list 2>/dev/null | sed '1d' || true)"; fi
  active="$(active_model_id)"
  printf '%s\n' "Local model catalog (reviewed and checksum-pinned; install pulls only the chosen model):"
  while IFS='|' read -r id name repo rev file sha free dl mem lic || [ -n "$id" ]; do
    case "$id" in ''|'#'*) continue ;; esac
    if [ "$id" = "$active" ]; then state=" [active]"; else state=""; fi
    printf '  %s — %s%s\n' "$id" "$name" "$state"
    printf '    Source: %s @ %s (pinned)\n' "$repo" "$rev"
    printf '    License: %s; download: %s; requires about %s MB free\n' "$lic" "$dl" "$free"
    printf '    Planning estimate: %s\n' "$mem"
    printf '    SHA-256: %s\n' "$sha"
    if [ -e "$models_dir/$file" ]; then dl="downloaded"; else dl="not downloaded"; fi
    if printf '%s\n' "$installed" | awk -v id="$id" '$1 == id || $1 == id ":latest" { found = 1 } END { exit found ? 0 : 1 }' 2>/dev/null; then inst="installed"; else inst="not installed"; fi
    printf '    File: %s (%s); runtime: %s\n' "$file" "$dl" "$inst"
  done < "$catalog"
  if runtime_running; then
    echo "Installed in the runtime:"
    printf '%s\n' "$installed"
  else
    echo "Installed in the runtime: runtime is not running"
  fi
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  list) [ "$#" = 1 ] || { usage >&2; exit 2; }; list_models; exit 0 ;;
  use)
    [ "$#" = 2 ] || { usage >&2; exit 2; }
    selected="$2"
    case "$selected" in ''|-*|*[!A-Za-z0-9._:-]*) echo "Unknown model: $selected (run scripts/ai-model.sh list)." >&2; exit 2 ;; esac
    runtime_has_model "$selected" || { echo "Model $selected is not installed in the runtime; run scripts/ai-model.sh install $selected first." >&2; exit 1; }
    write_active_model "$selected"
    echo "Active model: $selected"
    exit 0
    ;;
  install) [ "$#" -le 2 ] || { usage >&2; exit 2; }; selected="${2:-$default_model_id}" ;;
  "") selected="" ;;
  *) usage >&2; exit 2 ;;
esac
if [ -z "$selected" ]; then
  list_models
  [ -t 0 ] || { echo "Choose a model explicitly with: scripts/ai-model.sh install $default_model_id" >&2; exit 1; }
  printf 'Model ID to install [%s]: ' "$default_model_id"
  IFS= read -r selected
  selected="${selected:-$default_model_id}"
fi
catalog_lookup "$selected" || { echo "Unknown model: $selected (run scripts/ai-model.sh list)." >&2; exit 2; }
if [ "$(id -u)" = 0 ]; then echo "Run as your normal user, not root." >&2; exit 1; fi
if [ ! -t 0 ]; then echo "Model downloads need a person at the terminal to review and approve them." >&2; exit 1; fi

target="$models_dir/$M_FILE"
base_url="https://huggingface.co/$M_REPO/resolve/$M_REV/$M_FILE?download=true"
printf '%s\n' \
  "Model: $M_NAME ($M_ID)" \
  "Source: https://huggingface.co/$M_REPO/tree/$M_REV" \
  "Revision: $M_REV (pinned)" \
  "License: $M_LICENSE" \
  "Download: $M_DOWNLOAD; requires about $M_FREE MB free for staging and import" \
  "Planning estimate: $M_MEMORY" \
  "SHA-256: $M_SHA" \
  "The runtime has no outbound network. This command downloads only this reviewed model."
printf 'Download and install this model? [y/N] '
IFS= read -r answer
case "$answer" in y|Y|yes|YES) ;; *) echo "No download performed."; exit 0 ;; esac

command -v curl >/dev/null || { echo "curl is required for the approved download." >&2; exit 1; }
mkdir -p "$models_dir"
[ ! -L "$target" ] || { echo "The model path is a symbolic link; refusing to follow it." >&2; exit 1; }
free_mb=$(df -Pm "$models_dir" | awk 'NR==2 {print $4}')
case "$free_mb" in ''|*[!0-9]*) echo "Could not determine free disk space." >&2; exit 1 ;; esac
[ "$free_mb" -ge "$M_FREE" ] || { echo "Need at least $M_FREE MB free to stage and import the model; found ${free_mb} MB." >&2; exit 1; }
tmp="$target.part"
[ ! -L "$tmp" ] || { echo "The partial-download path is a symbolic link; refusing to follow it." >&2; exit 1; }
trap 'rm -f "$tmp"' EXIT HUP INT TERM
if [ -e "$target" ]; then
  echo "Model file already exists; checking its SHA-256."
else
  echo "Downloading the pinned model file..."
  curl --fail --location --retry 2 --output "$tmp" "$base_url"
  printf '%s  %s\n' "$M_SHA" "$tmp" | sha256sum --check --status || { echo "Model checksum did not match; the partial file was removed." >&2; exit 1; }
  chmod 600 "$tmp"
  mv "$tmp" "$target"
fi
printf '%s  %s\n' "$M_SHA" "$target" | sha256sum --check --status || { echo "Model checksum did not match; refusing to import it." >&2; exit 1; }

if runtime_running; then
  printf 'FROM /root/.ollama/%s\n' "$M_FILE" > "$models_dir/Modelfile"
  chmod 600 "$models_dir/Modelfile"
  podman exec --env OLLAMA_HOST=127.0.0.1:11434 ai-runtime ollama create "$M_ID" -f /root/.ollama/Modelfile
  echo "Imported $M_ID into the local runtime."
  write_active_model "$M_ID"
  echo "Active model: $M_ID"
else
  echo "The verified model is saved. Install and start ai-runtime, then run this command again to import it."
fi
