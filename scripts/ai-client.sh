#!/usr/bin/env bash
# check      test both the web interface and its connection to Ollama
# backend    show the running container's configured Ollama address
# models     list models available from inside the chat container
# storage    measure the persistent chat data
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
op_begin ai-client user default "$@"
[ "$#" = 1 ] || op_usage "Expected one command; try --help."
case "$1" in
  storage) op_exec podman unshare du -sh "$HOME/homeserver/appdata/ai-client/data" ;;
  backend|models|check)
    # Resolve host.containers.internal and test reachability in the client's namespace.
    op_exec podman exec -i ai-client python3 - "$1" <<'PY'
import json
import os
import sys
from urllib.parse import urlsplit
from urllib.request import urlopen

action = sys.argv[1]
base = os.environ.get("OLLAMA_BASE_URL", "").rstrip("/")
url = urlsplit(base)
if url.scheme not in ("http", "https") or not url.hostname or url.username is not None or url.query or url.fragment:
    sys.exit("Missing or invalid Ollama backend address.")
if action == "backend":
    print(base)
    sys.exit()
step = "Open WebUI"
try:
    if action == "check":
        with urlopen("http://127.0.0.1:8080/ready", timeout=8) as response:
            if json.load(response).get("status") is not True:
                raise ValueError()
        print("Open WebUI: healthy")
    step = "Ollama backend"
    with urlopen(base + "/api/tags", timeout=8) as response:
        models = json.load(response)["models"]
    if not isinstance(models, list):
        raise ValueError()
    names = [m["name"] for m in models]
    print(f"Ollama backend: {len(names)} models")
    if action == "models":
        for name in names:
            print(name)
except (OSError, ValueError, KeyError, AttributeError, TypeError):
    sys.exit(f"{step} did not return a valid response.")
PY
    ;;
  *) op_usage "Unknown ai-client command: $1" ;;
esac
