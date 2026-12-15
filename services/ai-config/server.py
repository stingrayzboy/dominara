#!/usr/bin/env python3
"""Serve the OpenCode config for this AI server. It holds no secret: the model API has no key."""

import json
import os
import re
import sys
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = 11435
RUNTIME_PORT = os.environ.get("AI_RUNTIME_PORT", "11434")
# The runtime's context window; quadlet/ai-config.container passes the same number as quadlet/ai-runtime.container.
CONTEXT_LENGTH = int(os.environ.get("AI_CONTEXT_LENGTH", "32768"))
DEFAULT_MODEL_ID = "qwen3-4b-q4km"
HERE = os.path.dirname(os.path.abspath(__file__))
ACTIVE_FILE = os.environ.get("AI_ACTIVE_MODEL_FILE", os.path.join(HERE, "active-model"))
# The reviewed catalog, copied next to this file by bootstrap.sh: the one place a model's display name is written.
CATALOG = os.environ.get("AI_MODEL_CATALOG", os.path.join(HERE, "models.conf"))
MODEL_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:-]*$")
LABEL = re.compile(r"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$")
# A Host header is a name, an IPv4 address or a bracketed IPv6 address, with an optional port.
HOST = re.compile(r"^(?:[A-Za-z0-9.-]+|\[[0-9A-Fa-f:.]+\])(?::([0-9]{1,5}))?$")


def active_model_id():
    try:
        with open(ACTIVE_FILE, encoding="utf-8") as handle:
            value = handle.read().strip()
    except OSError:
        return DEFAULT_MODEL_ID
    if value == "@none":
        return None
    return value if MODEL_ID.fullmatch(value) else DEFAULT_MODEL_ID


def model_names():
    """id -> display name, from the catalog; an ID the catalog does not know keeps its own name."""
    names = {}
    try:
        with open(CATALOG, encoding="utf-8") as handle:
            for line in handle:
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                fields = line.split("|")
                if len(fields) >= 2 and fields[0] and fields[1]:
                    names[fields[0]] = fields[1]
    except OSError:
        pass
    return names


def hostname_of(host):
    """The name part of a Host header, ready for a URL, or ValueError."""
    match = HOST.fullmatch(host or "")
    if not match:
        raise ValueError("invalid Host header")
    port = match.group(1)
    if port is not None and not 1 <= int(port) <= 65535:
        raise ValueError("invalid Host header")
    name = host[: match.start(1) - 1] if port is not None else host
    if name.startswith("["):
        return name
    name = name[:-1] if name.endswith(".") else name
    if len(name) > 253 or any(not LABEL.fullmatch(label) for label in name.split(".")):
        raise ValueError("invalid Host header")
    return name


def opencode_config(host):
    name = hostname_of(host)
    model_id = active_model_id()
    if model_id is None:
        return {"$schema": "https://opencode.ai/config.json", "providers": {}}
    return {
        "$schema": "https://opencode.ai/config.json",
        # Open on the active model, so `opencode` in this folder is ready to talk to this server.
        "model": f"ollama/{model_id}",
        "providers": {
            "ollama": {
                "settings": {"baseURL": f"http://{name}:{RUNTIME_PORT}/v1"},
                "models": {
                    model_id: {
                        "name": model_names().get(model_id, model_id),
                        # Ollama's OpenAI endpoint leaves Qwen thinking on unless asked otherwise;
                        # the thinking budget otherwise swallows short replies and slows every turn.
                        "body": {"reasoning_effort": "none"},
                        "capabilities": {
                            "tools": True,
                            "input": ["text"],
                            "output": ["text"],
                            "reasoning": {"supported": False},
                        },
                        "limit": {"context": CONTEXT_LENGTH, "output": 4096},
                    }
                },
            }
        },
    }


class ConfigServer(BaseHTTPRequestHandler):
    server_version = "AIConfig/1"

    def log_message(self, fmt, *args):
        # Keep addresses and request lines out of the container log.
        return

    def send_body(self, status, body, content_type="application/json", extra=None):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for key, value in (extra or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self.send_body(200, b'{"status":"ok"}')
        elif self.path == "/opencode.json":
            try:
                config = opencode_config(self.headers.get("Host", ""))
            except ValueError:
                self.send_body(400, b'{"error":"invalid Host header"}')
                return
            self.send_body(
                200,
                json.dumps(config, indent=2).encode() + b"\n",
                extra={"Content-Disposition": 'attachment; filename="opencode.json"'},
            )
        elif self.path == "/":
            self.send_body(200, b"GET /opencode.json for the OpenCode config of this AI server.\n", "text/plain; charset=utf-8")
        else:
            self.send_body(404, b'{"error":"not found"}')


def main():
    ThreadingHTTPServer(("0.0.0.0", PORT), ConfigServer).serve_forever()


if __name__ == "__main__":
    if "--health" in sys.argv[1:]:
        urllib.request.urlopen(f"http://127.0.0.1:{PORT}/health", timeout=3)
    else:
        main()
