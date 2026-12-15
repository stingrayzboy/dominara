#!/usr/bin/env bash
# List, review and import models. Run on the server, as its normal user.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$here/.." && pwd)"
catalog="$repo_root/modules/ai-server/models.conf"
live_helper="$here/ai-live.py"
models_dir="$HOME/homeserver/appdata/ai/models"
active_file="$HOME/homeserver/appdata/ai-config/code/active-model"
tmpdir=""
part_file=""
cleanup_paths() {
  [ -z "${tmpdir:-}" ] || rm -rf "$tmpdir"
  if [ -n "${part_file:-}" ]; then rm -f "$part_file"; fi
}
trap cleanup_paths EXIT HUP INT TERM
default_model_id="qwen3-4b-q4km"
LIST_OFFLINE=0
LIST_QUERY=""
if [ -r "$repo_root/lib/brand.sh" ]; then . "$repo_root/lib/brand.sh"; hs_brand_load || true; fi
brand_cmd() { if declare -F hs_brand_cmd >/dev/null 2>&1; then hs_brand_cmd; else printf '%s' "${HS_BRAND_COMMAND:-homeserver}"; fi; }

usage() {
  cat <<'EOF'
List the reviewed catalog, live models available now, and what is installed:
  scripts/ai-model.sh list [QUERY]
  scripts/ai-model.sh list --offline

Review, download and import a selected model:
  scripts/ai-model.sh install qwen3-4b-q4km
  scripts/ai-model.sh install qwen3.5:9b          (live Ollama library)
  scripts/ai-model.sh install owner/repo          (live Hugging Face GGUF; Q4_K_M chosen)
  scripts/ai-model.sh install owner/repo/FILE.gguf

Switch the active model to one already installed:
  scripts/ai-model.sh use qwen3.5-9b-q4km

With no arguments, show the list and ask which model to install.
Live list queries are read-only. Downloads need a person at the terminal and an
explicit confirmation; Hugging Face downloads are checksum-checked.
EOF
}

runtime_running() {
  podman container exists ai-runtime 2>/dev/null && podman container inspect ai-runtime --format '{{.State.Running}}' 2>/dev/null | grep -qx true
}

installed_models() {
  if runtime_running; then podman exec ai-runtime ollama list 2>/dev/null | sed '1d' || true; fi
}

runtime_list_has() {
  local list="$1" id="$2"
  printf '%s\n' "$list" | awk -v id="$id" '$1 == id || $1 == id ":latest" || index($1, id ":") == 1 { found = 1 } END { exit found ? 0 : 1 }'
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
  list="$(installed_models)"
  runtime_list_has "$list" "$id"
}

catalog_lookup() {
  local want="$1" id name repo rev file sha free dl mem lic
  [ -r "$catalog" ] || { echo "The model catalog is missing: $catalog" >&2; return 1; }
  while IFS='|' read -r id name repo rev file sha free dl mem lic || [ -n "$id" ]; do
    case "$id" in ''|'#'*) continue ;; esac
    if [ "$id" = "$want" ]; then
      M_ID="$id"; M_NAME="$name"; M_REPO="$repo"; M_REV="$rev"; M_FILE="$file"; M_SHA="$sha"
      M_FREE="$free"; M_DOWNLOAD="$dl"; M_MEMORY="$mem"; M_LICENSE="$lic"
      M_SOURCE_URL="https://huggingface.co/$repo/tree/$rev"
      M_REVISION="$rev (pinned)"
      M_DOWNLOAD_URL="https://huggingface.co/$repo/resolve/$rev/$file?download=true"
      M_NOTE="The runtime has no outbound network. This command downloads only this reviewed model."
      return 0
    fi
  done < "$catalog"
  return 1
}

urlencode() {
  python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"
}

fetch_url() {
  local url="$1" out="$2"
  command -v curl >/dev/null 2>&1 || return 1
  curl --fail --location --silent --show-error --connect-timeout 4 --max-time 15 --output "$out" "$url"
}

human_gb() {
  awk -v bytes="$1" 'BEGIN { printf "%.1f GB", bytes / 1073741824 }'
}

list_models() {
  local installed="" active id name repo rev file sha free dl mem lic state inst file_state
  local ollama_url hf_url oname desc caps sizes mid downloads license pipeline gated count
  installed="$(installed_models)"
  active="$(active_model_id)"
  printf '%s\n' "Local model catalog (reviewed and checksum-pinned):"
  while IFS='|' read -r id name repo rev file sha free dl mem lic || [ -n "$id" ]; do
    case "$id" in ''|'#'*) continue ;; esac
    if [ "$id" = "$active" ]; then state=" [active]"; else state=""; fi
    printf '  %s — %s%s\n' "$id" "$name" "$state"
    printf '    Source: %s @ %s (pinned)\n' "$repo" "$rev"
    printf '    License: %s; download: %s; requires about %s MB free\n' "$lic" "$dl" "$free"
    printf '    Planning estimate: %s\n' "$mem"
    printf '    SHA-256: %s\n' "$sha"
    if [ -e "$models_dir/$file" ]; then file_state="downloaded"; else file_state="not downloaded"; fi
    if runtime_list_has "$installed" "$id"; then inst="installed"; else inst="not installed"; fi
    printf '    File: %s (%s); runtime: %s\n' "$file" "$file_state" "$inst"
  done < "$catalog"

  if [ "$LIST_OFFLINE" = 1 ]; then
    echo "Live model sources skipped (--offline)."
  elif ! command -v python3 >/dev/null 2>&1; then
    echo "Live model sources need python3; skipped."
  elif ! command -v curl >/dev/null 2>&1; then
    echo "Live model sources need curl; skipped."
  else
    tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/hs-ai-list.XXXXXX")"

    if [ -n "$LIST_QUERY" ]; then
      ollama_url="https://ollama.com/search?q=$(urlencode "$LIST_QUERY")"
    else
      ollama_url="https://ollama.com/library"
    fi
    echo
    if fetch_url "$ollama_url" "$tmpdir/ollama.html" && python3 "$live_helper" ollama-list "$tmpdir/ollama.html" 20 > "$tmpdir/ollama.tsv" 2>/dev/null; then
      count=$(wc -l < "$tmpdir/ollama.tsv" | tr -d ' ')
      if [ "$count" -gt 0 ]; then
        echo "Available now from Ollama library (live, ollama.com):"
        while IFS=$'\t' read -r oname desc caps sizes; do
          state=""
          if runtime_list_has "$installed" "$oname"; then state=" [installed]"; fi
          printf '  %s — %s%s\n' "$oname" "${desc:-no description}" "$state"
          [ -z "$caps" ] && caps="none listed"
          [ -z "$sizes" ] || printf '    capabilities: %s; tags: %s\n' "$caps" "$sizes"
          [ -n "$sizes" ] || printf '    capabilities: %s\n' "$caps"
          printf '    install: %s exec ai-server install %s:<tag>   (choose one of the tags above; default: latest)\n' "$(brand_cmd)" "$oname"
        done < "$tmpdir/ollama.tsv"
        echo "  Search or narrow the list with: $(brand_cmd) exec ai-server list <query>"
      else
        echo "Ollama library (live): no models matched."
      fi
    else
      echo "Ollama library (live): unavailable right now (network or response error); skipped."
    fi

    hf_url="https://huggingface.co/api/models?filter=gguf&sort=downloads&direction=-1&limit=15"
    if [ -n "$LIST_QUERY" ]; then
      hf_url="https://huggingface.co/api/models?search=$(urlencode "$LIST_QUERY")&filter=gguf&sort=downloads&direction=-1&limit=15"
    fi
    echo
    if fetch_url "$hf_url" "$tmpdir/hf.json" && python3 "$live_helper" hf-list "$tmpdir/hf.json" 15 > "$tmpdir/hf.tsv" 2>/dev/null; then
      count=$(wc -l < "$tmpdir/hf.tsv" | tr -d ' ')
      if [ "$count" -gt 0 ]; then
        echo "Available now from Hugging Face (live, GGUF models by downloads):"
        while IFS=$'\t' read -r mid downloads license pipeline gated; do
          state=""
          [ "$gated" = yes ] && state=" [gated]"
          printf '  %s — %s downloads; licence: %s; task: %s%s\n' "$mid" "$downloads" "$license" "$pipeline" "$state"
          printf '    install: %s exec ai-server install %s   (Q4_K_M chosen automatically; or add /FILE.gguf)\n' "$(brand_cmd)" "$mid"
        done < "$tmpdir/hf.tsv"
      else
        echo "Hugging Face (live): no GGUF models matched."
      fi
    else
      echo "Hugging Face (live): unavailable right now (network or response error); skipped."
    fi
    rm -rf "$tmpdir"
    tmpdir=""
  fi

  if runtime_running; then
    echo
    echo "Installed in the runtime:"
    if [ -n "$installed" ]; then printf '%s\n' "$installed"; else echo "  (none)"; fi
  else
    echo
    echo "Installed in the runtime: runtime is not running"
  fi
}

finish_gguf_install() {
  local target tmp free_mb answer
  if [ "$(id -u)" = 0 ]; then echo "Run as your normal user, not root." >&2; exit 1; fi
  if [ ! -t 0 ]; then echo "Model downloads need a person at the terminal to review and approve them." >&2; exit 1; fi
  target="$models_dir/$M_FILE"
  printf '%s\n' \
    "Model: $M_NAME ($M_ID)" \
    "Source: $M_SOURCE_URL" \
    "Revision: $M_REVISION" \
    "License: $M_LICENSE" \
    "Download: $M_DOWNLOAD; requires about $M_FREE MB free for staging and import" \
    "Planning estimate: $M_MEMORY" \
    "SHA-256: $M_SHA" \
    "$M_NOTE"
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
  part_file="$tmp"
  if [ -e "$target" ]; then
    echo "Model file already exists; checking its SHA-256."
  else
    echo "Downloading the pinned model file..."
    curl --fail --location --retry 2 --output "$tmp" "$M_DOWNLOAD_URL"
    printf '%s  %s\n' "$M_SHA" "$tmp" | sha256sum --check --status || { echo "Model checksum did not match; the partial file was removed." >&2; exit 1; }
    chmod 600 "$tmp"
    mv "$tmp" "$target"
    part_file=""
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
}

install_live_hf() {
  local spec="$1" owner repo rest file="" model_json tree_json revision row
  local path sha size_bytes rev license gated owner_slug stem runtime_id size_mb
  if [ "$(id -u)" = 0 ]; then echo "Run as your normal user, not root." >&2; exit 1; fi
  case "$spec" in
    *[!A-Za-z0-9._/-]*|/*|*//*|*/|*..*) echo "That is not a safe Hugging Face model reference: $spec" >&2; exit 2 ;;
  esac
  owner="${spec%%/*}"
  rest="${spec#*/}"
  repo="${owner}/${rest%%/*}"
  if [ "$rest" = "${rest%%/*}" ]; then file=""; else file="${rest#*/}"; fi
  case "$owner" in ''|-*|*[!A-Za-z0-9._-]*) echo "That is not a safe Hugging Face model reference: $spec" >&2; exit 2 ;; esac
  case "${repo#*/}" in ''|-*|*[!A-Za-z0-9._-]*) echo "That is not a safe Hugging Face model reference: $spec" >&2; exit 2 ;; esac
  command -v python3 >/dev/null 2>&1 || { echo "python3 is required to resolve a live Hugging Face model." >&2; exit 1; }
  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/hs-ai-hf.XXXXXX")"
  fetch_url "https://huggingface.co/api/models/$repo" "$tmpdir/model.json" || {
    echo "Could not find $repo on Hugging Face (or the service is unreachable)." >&2; exit 1; }
  revision="$(python3 "$live_helper" hf-revision "$tmpdir/model.json" "$repo")"
  fetch_url "https://huggingface.co/api/models/$repo/tree/$revision?recursive=true" "$tmpdir/tree.json" || {
    echo "Could not read the file list for $repo at revision $revision." >&2; exit 1; }
  if [ -n "$file" ]; then
    row="$(python3 "$live_helper" hf-resolve "$tmpdir/model.json" "$tmpdir/tree.json" "$repo" "$file")"
  else
    row="$(python3 "$live_helper" hf-resolve "$tmpdir/model.json" "$tmpdir/tree.json" "$repo")"
  fi
  IFS=$'\t' read -r path sha size_bytes rev license gated <<< "$row"
  rm -rf "$tmpdir"
  tmpdir=""
  size_mb="$(awk -v b="$size_bytes" 'BEGIN { print int((b + 1048575) / 1048576) }')"
  owner_slug="$(printf '%s' "$owner" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9._-]/-/g')"
  stem="$(printf '%s' "${path##*/}" | tr '[:upper:]' '[:lower:]' | sed 's/\.gguf$//; s/[^a-z0-9._-]/-/g')"
  runtime_id="hf-${owner_slug}-${stem}"
  case "$runtime_id" in *[!A-Za-z0-9._:-]*) echo "Could not derive a safe runtime model ID from $path" >&2; exit 1 ;; esac
  M_ID="$runtime_id"
  M_NAME="$repo/$path (live Hugging Face GGUF)"
  M_SOURCE_URL="https://huggingface.co/$repo/tree/$rev"
  M_REVISION="$rev (pinned from current main at install)"
  M_LICENSE="$license"
  M_DOWNLOAD="$(human_gb "$size_bytes")"
  M_FREE="$((size_mb * 2 + 2048))"
  M_MEMORY="the GGUF file is $(human_gb "$size_bytes"); fit depends on the model and context"
  M_SHA="$sha"
  M_FILE="${owner_slug}-${path##*/}"
  case "$M_FILE" in *[!A-Za-z0-9._-]*) echo "Could not derive a safe local filename from $path" >&2; exit 1 ;; esac
  M_DOWNLOAD_URL="https://huggingface.co/$repo/resolve/$rev/$path?download=true"
  M_NOTE="The runtime has no outbound network. This command downloads only this model and verifies its SHA-256."
  if [ "$gated" = yes ]; then
    M_NOTE="$M_NOTE This repository is gated on Hugging Face; an anonymous download may fail."
  fi
  finish_gguf_install
}

install_live_ollama() {
  local ref="$1" name tag row size_bytes layers digest image answer free_mb size_mb
  if [ "$(id -u)" = 0 ]; then echo "Run as your normal user, not root." >&2; exit 1; fi
  case "$ref" in
    ''|-*|*[!a-z0-9._:-]*) echo "Unknown model: $ref (run scripts/ai-model.sh list)." >&2; exit 2 ;;
  esac
  name="${ref%%:*}"
  if [ "$ref" = "$name" ]; then tag="latest"; else tag="${ref#*:}"; fi
  case "$name" in ''|-*|*[!a-z0-9._-]*) echo "That is not a valid Ollama model name: $name" >&2; exit 2 ;; esac
  case "$tag" in ''|-*|*[!A-Za-z0-9._-]*) echo "That is not a valid Ollama tag: $tag" >&2; exit 2 ;; esac
  command -v python3 >/dev/null 2>&1 || { echo "python3 is required to resolve a live Ollama model." >&2; exit 1; }
  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/hs-ai-ollama.XXXXXX")"
  fetch_url "https://registry.ollama.ai/v2/library/$name/manifests/$tag" "$tmpdir/manifest.json" || {
    echo "Could not find $ref in the Ollama library (or the registry is unreachable)." >&2; exit 1; }
  row="$(python3 "$live_helper" ollama-manifest "$tmpdir/manifest.json" "$ref")"
  IFS=$'\t' read -r size_bytes layers digest <<< "$row"
  rm -rf "$tmpdir"
  tmpdir=""
  size_mb="$(awk -v b="$size_bytes" 'BEGIN { print int((b + 1048575) / 1048576) }')"
  if [ ! -t 0 ]; then echo "Model downloads need a person at the terminal to review and approve them." >&2; exit 1; fi
  printf '%s\n' \
    "Model: $ref (Ollama library)" \
    "Source: https://ollama.com/library/$name:$tag" \
    "Registry: registry.ollama.ai/library/$name:$tag" \
    "Manifest layers: $layers; digest: $digest" \
    "License: linked on the model page (https://ollama.com/library/$name:$tag)" \
    "Download: about $(human_gb "$size_bytes"); requires about $((size_mb + 2048)) MB free" \
    "The runtime has no outbound network. A temporary pinned Ollama container pulls this model into the local store."
  printf 'Download and install this model? [y/N] '
  IFS= read -r answer
  case "$answer" in y|Y|yes|YES) ;; *) echo "No download performed."; exit 0 ;; esac
  image="$(sed -n 's/^Image=//p' "$repo_root/quadlet/ai-runtime.container" 2>/dev/null | head -1)"
  [ -n "$image" ] || { echo "Could not find the pinned Ollama image in quadlet/ai-runtime.container." >&2; exit 1; }
  mkdir -p "$models_dir"
  free_mb=$(df -Pm "$models_dir" | awk 'NR==2 {print $4}')
  case "$free_mb" in ''|*[!0-9]*) echo "Could not determine free disk space." >&2; exit 1 ;; esac
  [ "$free_mb" -ge "$((size_mb + 2048))" ] || { echo "Need at least $((size_mb + 2048)) MB free to pull the model; found ${free_mb} MB." >&2; exit 1; }
  podman run --rm --pull=never -v "$models_dir:/root/.ollama:Z" --env OLLAMA_NO_CLOUD=1 --entrypoint /bin/sh "$image" -c '
    set -e
    ollama serve >/tmp/ollama-serve.log 2>&1 &
    pid=$!
    stop() { kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; }
    trap stop EXIT HUP INT TERM
    tries=0
    until ollama list >/dev/null 2>&1; do
      tries=$((tries + 1))
      if [ "$tries" -ge 60 ]; then cat /tmp/ollama-serve.log >&2; exit 1; fi
      sleep 0.25
    done
    ollama pull "$1"
  ' sh "$ref" || { echo "The Ollama pull failed; the previously active model was left unchanged." >&2; exit 1; }
  if runtime_running; then
    write_active_model "$ref"
    echo "Pulled $ref into the local runtime."
    echo "Active model: $ref"
    if ! runtime_has_model "$ref"; then
      echo "Note: ai-runtime has not listed $ref yet; restart it if the model does not appear." >&2
    fi
  else
    echo "The model was pulled into the local store. Install and start ai-runtime, then run: scripts/ai-model.sh use $ref"
  fi
}

install_selected() {
  local selected="$1"
  if catalog_lookup "$selected"; then
    finish_gguf_install
    return 0
  fi
  case "$selected" in
    */*) install_live_hf "$selected" ;;
    *[!a-z0-9._:-]*|''|-*) echo "Unknown model: $selected (run scripts/ai-model.sh list)." >&2; exit 2 ;;
    *) install_live_ollama "$selected" ;;
  esac
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  list)
    shift
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --offline) LIST_OFFLINE=1 ;;
        -h|--help) usage; exit 0 ;;
        -*) usage >&2; exit 2 ;;
        *) [ -z "$LIST_QUERY" ] || { usage >&2; exit 2; }; LIST_QUERY="$1" ;;
      esac
      shift
    done
    list_models
    exit 0
    ;;
  use)
    [ "$#" = 2 ] || { usage >&2; exit 2; }
    selected="$2"
    case "$selected" in ''|-*|*[!A-Za-z0-9._:-]*) echo "Unknown model: $selected (run scripts/ai-model.sh list)." >&2; exit 2 ;; esac
    runtime_has_model "$selected" || { echo "Model $selected is not installed in the runtime; run scripts/ai-model.sh install $selected first." >&2; exit 1; }
    write_active_model "$selected"
    echo "Active model: $selected"
    exit 0
    ;;
  install) [ "$#" -le 2 ] || { usage >&2; exit 2; }; selected="${2:-}" ;;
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
install_selected "$selected"
