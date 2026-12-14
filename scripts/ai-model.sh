#!/usr/bin/env bash
# List, review and import pinned Phase 1 models. Run on the server, as its normal user.
set -euo pipefail
usage() {
  cat <<'EOF'
List models available in the local catalog:
  scripts/ai-model.sh list

Review, download and import a catalog model:
  scripts/ai-model.sh install qwen3-4b-q4km

With no arguments, show the catalog and ask which model to install.
Downloads require a person at the terminal and an explicit confirmation.
EOF
}

model_id="qwen3-4b-q4km"
model_name="Qwen3-4B Q4_K_M GGUF"
repo="Qwen/Qwen3-4B-GGUF"
revision="bc640142c66e1fdd12af0bd68f40445458f3869b"
filename="Qwen3-4B-Q4_K_M.gguf"
sha256="7485fe6f11af29433bc51cab58009521f205840f5b4ae3a32fa7f92e8534fdf5"
runtime_model_id="dominara-qwen3-4b-q4km"
target="$HOME/homeserver/appdata/ai/models/$filename"
base_url="https://huggingface.co/$repo/resolve/$revision/$filename?download=true"

list_models() {
  printf '%s\n' "Local model catalog (no remote service is contacted):" \
    "  $model_id — $model_name" \
    "    License: Apache-2.0; download: about 2.5 GB" \
    "    Planning estimate: about 4 GB VRAM or 6 GB system memory for one request" \
    "    Source revision: $revision; SHA-256: $sha256"
  if [ -e "$target" ]; then echo "    Downloaded: yes (checksum is checked before import)"; else echo "    Downloaded: no"; fi
  if podman container exists ai-runtime 2>/dev/null && podman container inspect ai-runtime --format '{{.State.Running}}' 2>/dev/null | grep -qx true; then
    echo "Installed in the runtime:"
    podman exec ai-runtime ollama list | sed '1d'
  else
    echo "Installed in the runtime: runtime is not running"
  fi
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  list) [ "$#" = 1 ] || { usage >&2; exit 2; }; list_models; exit 0 ;;
  install) [ "$#" -le 2 ] || { usage >&2; exit 2; }; selected="${2:-$model_id}" ;;
  "") selected="" ;;
  *) usage >&2; exit 2 ;;
esac
if [ -z "$selected" ]; then
  list_models
  [ -t 0 ] || { echo "Choose a model explicitly with: scripts/ai-model.sh install $model_id" >&2; exit 1; }
  printf 'Model ID to install [%s]: ' "$model_id"
  IFS= read -r selected
  selected="${selected:-$model_id}"
fi
[ "$selected" = "$model_id" ] || { echo "Unknown model: $selected (run scripts/ai-model.sh list)." >&2; exit 2; }
model_id="$runtime_model_id"
if [ "$(id -u)" = 0 ]; then echo "Run as your normal user, not root." >&2; exit 1; fi
if [ ! -t 0 ]; then echo "Model downloads need a person at the terminal to review and approve them." >&2; exit 1; fi

printf '%s\n' \
  "Model: $model_name ($selected)" \
  "Source: https://huggingface.co/$repo/tree/$revision" \
  "Revision: $revision (pinned)" \
  "License: Apache-2.0" \
  "Download: about 2.5 GB; requires about 6 GB free for staging and import" \
  "Planning estimate: about 4 GB VRAM or 6 GB system memory for one request" \
  "SHA-256: $sha256" \
  "The runtime and gateway have no outbound network. This command downloads only this reviewed model."
printf 'Download and install this model? [y/N] '
IFS= read -r answer
case "$answer" in y|Y|yes|YES) ;; *) echo "No download performed."; exit 0 ;; esac

command -v curl >/dev/null || { echo "curl is required for the approved download." >&2; exit 1; }
mkdir -p "$(dirname "$target")"
[ ! -L "$target" ] || { echo "The model path is a symbolic link; refusing to follow it." >&2; exit 1; }
free_mb=$(df -Pm "$(dirname "$target")" | awk 'NR==2 {print $4}')
case "$free_mb" in ''|*[!0-9]*) echo "Could not determine free disk space." >&2; exit 1 ;; esac
[ "$free_mb" -ge 6144 ] || { echo "Need at least 6144 MB free to stage and import the model; found ${free_mb} MB." >&2; exit 1; }
tmp="$target.part"
[ ! -L "$tmp" ] || { echo "The partial-download path is a symbolic link; refusing to follow it." >&2; exit 1; }
trap 'rm -f "$tmp"' EXIT HUP INT TERM
if [ -e "$target" ]; then
  echo "Model file already exists; checking its SHA-256."
else
  echo "Downloading the pinned model file..."
  curl --fail --location --retry 2 --output "$tmp" "$base_url"
  printf '%s  %s\n' "$sha256" "$tmp" | sha256sum --check --status || { echo "Model checksum did not match; the partial file was removed." >&2; exit 1; }
  chmod 600 "$tmp"
  mv "$tmp" "$target"
fi
printf '%s  %s\n' "$sha256" "$target" | sha256sum --check --status || { echo "Model checksum did not match; refusing to import it." >&2; exit 1; }

if podman container exists ai-runtime && podman container inspect ai-runtime --format '{{.State.Running}}' 2>/dev/null | grep -qx true; then
  cat > "$(dirname "$target")/Modelfile" <<EOF
FROM /root/.ollama/$filename
PARAMETER num_ctx 2048
PARAMETER num_predict 512
EOF
  chmod 600 "$(dirname "$target")/Modelfile"
  podman exec --env OLLAMA_HOST=127.0.0.1:11434 ai-runtime ollama create "$model_id" -f /root/.ollama/Modelfile
  echo "Imported $model_id into the local runtime."
else
  echo "The verified model is saved. Install and start ai-runtime, then run this command again to import it."
fi
