#!/usr/bin/env bash
# The active AI model, read the same way everywhere: scripts/ai-model.sh records it, scripts/ai-check.sh tests it and
# lib/nextsteps.sh watches for it. One reader, so the default and the accepted shape of an ID cannot drift apart.
# Nothing here changes the machine. Source after HOME is set; a test may set HS_AI_ACTIVE_MODEL_FILE or HS_AI_DEFAULT_MODEL_ID.

HS_AI_DEFAULT_MODEL_ID="${HS_AI_DEFAULT_MODEL_ID:-qwen3-4b-q4km}"
HS_AI_ACTIVE_MODEL_FILE="${HS_AI_ACTIVE_MODEL_FILE:-$HOME/homeserver/appdata/ai-config/code/active-model}"

# hs_ai_model_id_ok ID: true when ID has the shape Ollama and this project accept
hs_ai_model_id_ok() {
  case "${1:-}" in ''|*[!A-Za-z0-9._:-]*) return 1 ;; esac
  return 0
}

# hs_ai_active_model_id [FILE] [DEFAULT]: the recorded active model, or DEFAULT when the file is missing, a link, or holds something odd
hs_ai_active_model_id() {
  local file="${1:-$HS_AI_ACTIVE_MODEL_FILE}" fallback="${2:-$HS_AI_DEFAULT_MODEL_ID}" id=""
  if [ -f "$file" ] && [ ! -L "$file" ]; then id="$(cat "$file" 2>/dev/null || true)"; fi
  if [ "$id" = '@none' ]; then return 0; fi
  if hs_ai_model_id_ok "$id"; then printf '%s' "$id"; else printf '%s' "$fallback"; fi
}
