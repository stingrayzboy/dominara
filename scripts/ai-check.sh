#!/usr/bin/env bash
# Verify the AI network is internal and a real request completes through the local gateway.
set -euo pipefail
[ "$(id -u)" != 0 ] || { echo "Run as your normal user, not root." >&2; exit 1; }
cd "$(dirname "$0")/.."
network_internal=$(podman network inspect ai-runtime --format '{{.Internal}}' 2>/dev/null || true)
[ "$network_internal" = true ] || { echo "AI network is not present and marked internal; install ai-gateway first." >&2; exit 1; }
[ -s "$HOME/homeserver/appdata/ai-gateway/gateway.env" ] || { echo "AI gateway tokens are missing; run scripts/bootstrap.sh." >&2; exit 1; }

python3 - "$HOME/homeserver/appdata/ai-gateway/gateway.env" <<'PY'
import json
import sys
import time
import urllib.error
import urllib.request

env_path = sys.argv[1]
tokens = {}
with open(env_path, encoding="utf-8") as env_file:
    for line in env_file:
        key, sep, value = line.rstrip("\n").partition("=")
        if sep and key in {"AI_COPILOT_TOKEN", "AI_PERSONAL_TOKEN"}:
            tokens[key] = value
token = tokens.get("AI_COPILOT_TOKEN", "")
if not token or not tokens.get("AI_PERSONAL_TOKEN"):
    raise SystemExit("Both workspace tokens must be configured.")

payload = json.dumps({
    "model": "ignored-by-local-gateway",
    "messages": [{"role": "user", "content": "Reply with exactly: offline inference OK"}],
    "max_tokens": 32,
    "temperature": 0,
    "reasoning_effort": "none",
}).encode()
request = urllib.request.Request(
    "http://127.0.0.1:8188/v1/chat/completions",
    data=payload,
    headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"},
    method="POST",
)
start = time.monotonic()
try:
    with urllib.request.urlopen(request, timeout=600) as response:
        result = json.loads(response.read())
except urllib.error.HTTPError as exc:
    if exc.code == 503:
        raise SystemExit("Local model is unavailable or busy; check scripts/ai-model.sh and retry.")
    raise SystemExit(f"Gateway returned HTTP {exc.code}.")
except (urllib.error.URLError, TimeoutError) as exc:
    raise SystemExit(f"Local gateway request failed: {exc.reason if hasattr(exc, 'reason') else 'timeout'}")

try:
    text = result["choices"][0]["message"]["content"].strip()
except (KeyError, IndexError, TypeError):
    raise SystemExit("Gateway response did not contain a chat completion.")
if not text:
    raise SystemExit("The model returned an empty chat completion.")
print(f"Offline local inference succeeded in {time.monotonic() - start:.2f}s ({len(text)} response characters); prompt and token were not printed.")
PY
