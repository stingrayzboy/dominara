#!/usr/bin/env bash
# Verify the AI server's network is internal and a real completion works, without printing the prompt or the answer.
set -euo pipefail
[ "$(id -u)" != 0 ] || { echo "Run as your normal user, not root." >&2; exit 1; }
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
. lib/config.sh && hs_config_load services network || exit 1
. lib/render.sh
host="$(hs_bind_host EXPOSE_AI_SERVER)"
network_internal=$(podman network inspect ai-runtime --format '{{.Internal}}' 2>/dev/null || true)
[ "$network_internal" = true ] || { echo "The AI network is not present and marked internal; install ai-server first." >&2; exit 1; }

model="${1:-}"
if [ -z "$model" ]; then
  active_file="$HOME/homeserver/appdata/ai-config/code/active-model"
  if [ -f "$active_file" ] && [ ! -L "$active_file" ]; then
    model="$(cat "$active_file" 2>/dev/null || true)"
  fi
  case "$model" in
    ''|*[!A-Za-z0-9._:-]*) model="qwen3-4b-q4km" ;;
  esac
fi
case "$model" in
  *[!A-Za-z0-9._:-]*) echo "That is not a model ID: $model" >&2; exit 2 ;;
esac

python3 - "$host" "$model" <<'PY'
import json
import sys
import time
import urllib.error
import urllib.request

host = sys.argv[1]
model = sys.argv[2]
payload = json.dumps({
    "model": model,
    "messages": [{"role": "user", "content": "Reply with exactly: offline inference OK"}],
    "max_tokens": 32,
    "temperature": 0,
    "reasoning_effort": "none",
}).encode()
request = urllib.request.Request(
    f"http://{host}:11434/v1/chat/completions",
    data=payload,
    headers={"Content-Type": "application/json", "Authorization": "Bearer local"},
    method="POST",
)
start = time.monotonic()
try:
    with urllib.request.urlopen(request, timeout=600) as response:
        result = json.loads(response.read())
except urllib.error.HTTPError as exc:
    if exc.code == 404:
        raise SystemExit(f"No local model is installed as {model}; run scripts/ai-model.sh install {model}.")
    raise SystemExit(f"The AI server returned HTTP {exc.code}.")
except (urllib.error.URLError, TimeoutError) as exc:
    raise SystemExit(f"The AI server is not answering on {host}:11434 ({getattr(exc, 'reason', 'timeout')}); is ai-server installed and running?")

try:
    text = result["choices"][0]["message"]["content"].strip()
except (KeyError, IndexError, TypeError):
    raise SystemExit("The AI server's response did not contain a chat completion.")
if not text:
    raise SystemExit("The model returned an empty chat completion.")
print(f"Local inference succeeded with {model} in {time.monotonic() - start:.2f}s ({len(text)} response characters); prompt and answer were not printed.")
PY
