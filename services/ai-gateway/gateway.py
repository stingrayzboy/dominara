#!/usr/bin/env python3
"""Small local-only, token-aware OpenAI-compatible gateway for Phase 1."""

import json
import os
import threading
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MODEL_ID = os.environ.get("AI_MODEL_ID", "dominara-qwen3-4b-q4km")
RUNTIME_URL = os.environ.get("AI_RUNTIME_URL", "http://ai-runtime:11434").rstrip("/")
TOKENS = {
    "copilot": os.environ.get("AI_COPILOT_TOKEN", ""),
    "personal": os.environ.get("AI_PERSONAL_TOKEN", ""),
}
MAX_BODY = 65_536
MAX_TOKENS = 512
BUSY = threading.BoundedSemaphore(1)


class Gateway(BaseHTTPRequestHandler):
    server_version = "LocalAIGateway/1"

    def log_message(self, fmt, *args):
        # Keep prompts, credentials and client addresses out of container logs.
        return

    def respond(self, status, payload):
        body = json.dumps(payload, separators=(",", ":")).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self.respond(200, {"status": "ok"})
        elif self.path == "/v1/models":
            if not self.workspace():
                self.respond(401, {"error": {"message": "unauthorized"}})
                return
            self.respond(200, {"object": "list", "data": [{"id": MODEL_ID, "object": "model", "owned_by": "local"}]})
        else:
            self.respond(404, {"error": {"message": "not found"}})

    def workspace(self):
        header = self.headers.get("Authorization", "")
        if not header.startswith("Bearer "):
            return None
        presented = header[7:]
        if not presented:
            return None
        # Compare both workspace tokens without revealing which one matched.
        import hmac

        found = None
        for name, expected in TOKENS.items():
            if expected and hmac.compare_digest(presented, expected):
                found = name
        return found

    def do_POST(self):
        if self.path != "/v1/chat/completions":
            self.respond(404, {"error": {"message": "not found"}})
            return
        if not self.workspace():
            self.respond(401, {"error": {"message": "unauthorized"}})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = -1
        if length < 1 or length > MAX_BODY:
            self.respond(413, {"error": {"message": "request body must be between 1 byte and 64 KiB"}})
            return
        try:
            request = json.loads(self.rfile.read(length))
        except (json.JSONDecodeError, UnicodeDecodeError):
            self.respond(400, {"error": {"message": "invalid JSON"}})
            return
        if not isinstance(request, dict) or not isinstance(request.get("messages"), list) or not request["messages"]:
            self.respond(400, {"error": {"message": "messages must be a non-empty array"}})
            return
        if request.get("stream", False):
            self.respond(400, {"error": {"message": "streaming is not supported in Phase 1"}})
            return
        if "tools" in request or "tool_choice" in request:
            self.respond(400, {"error": {"message": "tool calling is not supported in Phase 1"}})
            return
        for message in request["messages"]:
            if not isinstance(message, dict) or message.get("role") not in {"system", "user", "assistant"} or not isinstance(message.get("content"), str):
                self.respond(400, {"error": {"message": "messages must contain text system, user or assistant messages"}})
                return
        try:
            tokens = int(request.get("max_tokens", 256))
        except (TypeError, ValueError):
            self.respond(400, {"error": {"message": "max_tokens must be an integer"}})
            return
        if tokens < 1 or tokens > MAX_TOKENS:
            self.respond(400, {"error": {"message": f"max_tokens must be between 1 and {MAX_TOKENS}"}})
            return
        if not BUSY.acquire(blocking=False):
            self.respond(503, {"error": {"message": "local model is busy; retry later"}})
            return
        try:
            forwarded = {"model": MODEL_ID, "messages": request["messages"], "max_tokens": tokens}
            for key in ("temperature", "top_p", "frequency_penalty", "presence_penalty", "seed", "stop", "reasoning_effort", "reasoning"):
                if key in request:
                    forwarded[key] = request[key]
            upstream = urllib.request.Request(
                RUNTIME_URL + "/v1/chat/completions",
                data=json.dumps(forwarded).encode(),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(upstream, timeout=600) as response:
                body = response.read(MAX_BODY + 1)
                if len(body) > MAX_BODY:
                    self.respond(502, {"error": {"message": "local runtime response exceeded 1 MiB"}})
                else:
                    self.send_response(response.status)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(body)))
                    self.send_header("Cache-Control", "no-store")
                    self.end_headers()
                    self.wfile.write(body)
        except urllib.error.HTTPError as error:
            if error.code == 404:
                self.respond(503, {"error": {"message": "no local model is installed; run scripts/ai-model.sh"}})
            else:
                self.respond(502, {"error": {"message": "local model request failed"}})
        except (urllib.error.URLError, TimeoutError, OSError):
            self.respond(503, {"error": {"message": "local runtime is unavailable; no remote fallback is configured"}})
        finally:
            BUSY.release()


if not all(TOKENS.values()):
    raise SystemExit("both AI workspace tokens must be configured")

ThreadingHTTPServer(("0.0.0.0", 8188), Gateway).serve_forever()
