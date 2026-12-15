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
MODEL_ID = "qwen3-4b-q4km"
# A Host header is a name, an IPv4 address or a bracketed IPv6 address, with an optional port.
HOST = re.compile(r"^(?:[A-Za-z0-9.-]+|\[[0-9A-Fa-f:]+\])(?::[0-9]{1,5})?$")


def hostname_of(host):
    if not HOST.fullmatch(host):
        raise ValueError("invalid Host header")
    if host.startswith("["):
        return host[: host.index("]") + 1]
    return host.rsplit(":", 1)[0] if ":" in host else host


def opencode_config(host):
    name = hostname_of(host)
    return {
        "$schema": "https://opencode.ai/config.json",
        "providers": {
            "ollama": {
                "settings": {"baseURL": f"http://{name}:{RUNTIME_PORT}/v1"},
                "models": {
                    MODEL_ID: {
                        "name": "Qwen3 4B Q4_K_M",
                        # Ollama's OpenAI endpoint leaves Qwen3 thinking on unless asked otherwise;
                        # the thinking budget otherwise swallows short replies and slows every turn.
                        "body": {"reasoning_effort": "none"},
                        "capabilities": {
                            "tools": True,
                            "input": ["text"],
                            "output": ["text"],
                            "reasoning": {"supported": False},
                        },
                        "limit": {"context": 32768, "output": 4096},
                    }
                },
            }
        },
    }


class ConfigServer(BaseHTTPRequestHandler):
    server_version = "DominaraAIConfig/1"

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
