#!/usr/bin/env python3
"""Small local-only, token-aware OpenAI-compatible gateway for Phase 1."""

import json
import os
import threading
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MODEL_ID = os.environ.get("AI_MODEL_ID", "qwen3-4b-q4km")
RUNTIME_URL = os.environ.get("AI_RUNTIME_URL", "http://ai-runtime:11434").rstrip("/")
TOKENS = {
    "copilot": os.environ.get("AI_COPILOT_TOKEN", ""),
    "personal": os.environ.get("AI_PERSONAL_TOKEN", ""),
}
MAX_BODY = 65_536
MAX_TOKENS = 512
BUSY = threading.BoundedSemaphore(1)


def error_body(message):
    return json.dumps({"error": {"message": message}}, separators=(",", ":")).encode()


def authorize(authorization, tokens=None):
    tokens = TOKENS if tokens is None else tokens
    if not authorization.startswith("Bearer "):
        return None
    presented = authorization[7:]
    if not presented:
        return None
    # Compare both workspace tokens without revealing which one matched.
    import hmac

    found = None
    for name, expected in tokens.items():
        if expected and hmac.compare_digest(presented, expected):
            found = name
    return found


def parse_chat_request(raw, content_length):
    try:
        length = int(content_length)
    except (TypeError, ValueError):
        length = -1
    if length < 1 or length > MAX_BODY:
        return 413, "request body must be between 1 byte and 64 KiB", None
    if len(raw) != length:
        return 400, "request body length does not match Content-Length", None
    try:
        request = json.loads(raw)
    except (json.JSONDecodeError, UnicodeDecodeError):
        return 400, "invalid JSON", None
    if not isinstance(request, dict) or not isinstance(request.get("messages"), list) or not request["messages"]:
        return 400, "messages must be a non-empty array", None
    if request.get("stream", False):
        return 400, "streaming is not supported in Phase 1", None
    if "tools" in request or "tool_choice" in request:
        return 400, "tool calling is not supported in Phase 1", None
    for message in request["messages"]:
        if not isinstance(message, dict) or message.get("role") not in {"system", "user", "assistant"} or not isinstance(message.get("content"), str):
            return 400, "messages must contain text system, user or assistant messages", None
    try:
        tokens = int(request.get("max_tokens", 256))
    except (TypeError, ValueError):
        return 400, "max_tokens must be an integer", None
    if tokens < 1 or tokens > MAX_TOKENS:
        return 400, f"max_tokens must be between 1 and {MAX_TOKENS}", None
    return 200, "", request


def proxy_completion(request, opener=None):
    opener = urllib.request.urlopen if opener is None else opener
    if not BUSY.acquire(blocking=False):
        return 503, error_body("local model is busy; retry later")
    try:
        forwarded = {"model": MODEL_ID, "messages": request["messages"], "max_tokens": int(request.get("max_tokens", 256))}
        for key in ("temperature", "top_p", "frequency_penalty", "presence_penalty", "seed", "stop", "reasoning_effort", "reasoning"):
            if key in request:
                forwarded[key] = request[key]
        upstream = urllib.request.Request(
            RUNTIME_URL + "/v1/chat/completions",
            data=json.dumps(forwarded).encode(),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with opener(upstream, timeout=600) as response:
            body = response.read(MAX_BODY + 1)
            if len(body) > MAX_BODY:
                return 502, error_body("local runtime response exceeded 64 KiB")
            return response.status, body
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return 503, error_body("no local model is installed; run scripts/ai-model.sh")
        return 502, error_body("local model request failed")
    except (urllib.error.URLError, TimeoutError, OSError):
        return 503, error_body("local runtime is unavailable; no remote fallback is configured")
    finally:
        BUSY.release()


class Gateway(BaseHTTPRequestHandler):
    server_version = "LocalAIGateway/1"

    def log_message(self, fmt, *args):
        # Keep prompts, credentials and client addresses out of container logs.
        return

    def respond(self, status, payload):
        body = json.dumps(payload, separators=(",", ":")).encode()
        self.respond_raw(status, body)

    def respond_raw(self, status, body):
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
            if not authorize(self.headers.get("Authorization", "")):
                self.respond(401, {"error": {"message": "unauthorized"}})
                return
            self.respond(200, {"object": "list", "data": [{"id": MODEL_ID, "object": "model", "owned_by": "local"}]})
        else:
            self.respond(404, {"error": {"message": "not found"}})

    def do_POST(self):
        if self.path != "/v1/chat/completions":
            self.respond(404, {"error": {"message": "not found"}})
            return
        if not authorize(self.headers.get("Authorization", "")):
            self.respond(401, {"error": {"message": "unauthorized"}})
            return
        length = self.headers.get("Content-Length", "0")
        try:
            numeric_length = int(length)
        except ValueError:
            numeric_length = -1
        if numeric_length < 1 or numeric_length > MAX_BODY:
            raw = b""
        else:
            raw = self.rfile.read(numeric_length)
        status, message, request = parse_chat_request(raw, length)
        if status != 200:
            self.respond(status, {"error": {"message": message}})
            return
        status, body = proxy_completion(request)
        self.respond_raw(status, body)


def main():
    if not all(TOKENS.values()):
        raise SystemExit("both AI workspace tokens must be configured")
    ThreadingHTTPServer(("0.0.0.0", 8188), Gateway).serve_forever()


if __name__ == "__main__":
    main()
