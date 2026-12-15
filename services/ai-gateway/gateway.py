#!/usr/bin/env python3
"""Token-aware OpenAI-compatible gateway for trusted local networks."""

import hashlib
import hmac
import json
import os
import re
import stat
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
CLIENT_TOKENS_FILE = os.environ.get("AI_CLIENT_TOKENS_FILE", "/data/client-tokens.json")
MAX_BODY = 65_536
MAX_TOKENS = 512
BUSY = threading.BoundedSemaphore(1)
TOOL_NAME = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
CLIENT_ID = re.compile(r"^[a-z0-9][a-z0-9_-]{1,31}$")


def error_body(message):
    return json.dumps({"error": {"message": message}}, separators=(",", ":")).encode()


def authorize(authorization, tokens=None):
    use_client_registry = tokens is None
    tokens = TOKENS if tokens is None else tokens
    if not authorization.startswith("Bearer "):
        return None
    presented = authorization[7:]
    if not presented:
        return None
    found = None
    for name, expected in tokens.items():
        if expected and hmac.compare_digest(presented, expected):
            found = name
    if use_client_registry:
        client = find_registered_client(presented)
        if client:
            found = client[0]
    return found


def find_registered_client(presented, client_name=""):
    try:
        fd = os.open(CLIENT_TOKENS_FILE, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
        with os.fdopen(fd, "r", encoding="utf-8") as registry:
            info = os.fstat(registry.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_mode & 0o077:
                return None
            clients = json.load(registry)
        digest = hashlib.sha256(presented.encode()).hexdigest()
        if isinstance(clients, dict):
            for name, record in clients.items():
                stored = record.get("token_sha256", "") if isinstance(record, dict) else ""
                if stored and hmac.compare_digest(digest, stored) and (not client_name or client_name == name):
                    return name, record.get("kind", "")
    except (OSError, ValueError, TypeError):
        return None
    return None


def registered_client(authorization):
    """Return a registered client record for Bearer or browser Basic auth."""
    import base64

    presented = ""
    client_name = ""
    if authorization.startswith("Bearer "):
        presented = authorization[7:]
    elif authorization.startswith("Basic "):
        try:
            client_name, presented = base64.b64decode(authorization[6:], validate=True).decode().split(":", 1)
        except (ValueError, UnicodeDecodeError):
            return None
    if not presented:
        return None
    return find_registered_client(presented, client_name)


def opencode_config(client_id, host):
    if not CLIENT_ID.fullmatch(client_id):
        raise ValueError("invalid client ID")
    if not re.fullmatch(r"(?:[A-Za-z0-9.-]+|\[[0-9A-Fa-f:]+\])(?::8188)?", host):
        raise ValueError("invalid Host header")
    return {
        "model": f"local-ai/{MODEL_ID}",
        "providers": {"local-ai": {
            "name": "Local AI Server",
            "package": "@opencode/ai/providers/openai-compatible",
            "settings": {
                "baseURL": f"http://{host}/v1",
                "apiKey": f"{{file:~/.config/ai-server/{client_id}.token}}",
            },
            "models": {MODEL_ID: {
                "modelID": MODEL_ID,
                "compatibility": {"maxTokensField": "max_tokens"},
                "capabilities": {"tools": True, "input": ["text"], "output": ["text"]},
                "limit": {"context": 2048, "output": MAX_TOKENS},
            }},
        }},
    }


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
    if not isinstance(request.get("stream", False), bool):
        return 400, "stream must be a boolean", None
    tools = request.get("tools", [])
    if not isinstance(tools, list) or len(tools) > 32:
        return 400, "tools must be an array of at most 32 function definitions", None
    for tool in tools:
        function = tool.get("function") if isinstance(tool, dict) else None
        if (not isinstance(tool, dict) or tool.get("type") != "function" or not isinstance(function, dict)
                or not isinstance(function.get("name"), str) or not TOOL_NAME.fullmatch(function["name"])
                or not isinstance(function.get("parameters", {}), dict)):
            return 400, "tools must contain named function definitions", None
    tool_choice = request.get("tool_choice")
    if tool_choice is not None:
        if isinstance(tool_choice, str):
            if tool_choice not in {"none", "auto", "required"}:
                return 400, "tool_choice must be none, auto, required or a function selector", None
        elif isinstance(tool_choice, dict):
            function = tool_choice.get("function")
            if (tool_choice.get("type") != "function" or not isinstance(function, dict)
                    or not isinstance(function.get("name"), str) or not TOOL_NAME.fullmatch(function["name"])):
                return 400, "tool_choice function selector must name one function", None
        else:
            return 400, "tool_choice must be none, auto, required or a function selector", None
    for message in request["messages"]:
        if not isinstance(message, dict) or message.get("role") not in {"system", "developer", "user", "assistant", "tool"}:
            return 400, "messages must use system, developer, user, assistant or tool roles", None
        content = message.get("content")
        if not (isinstance(content, str) or (content is None and message.get("role") == "assistant" and message.get("tool_calls"))):
            return 400, "messages must contain text; only tool-call assistant messages may omit content", None
        if message.get("role") == "tool" and (not isinstance(message.get("tool_call_id"), str) or not message["tool_call_id"]):
            return 400, "tool messages must include tool_call_id", None
        calls = message.get("tool_calls", [])
        if not isinstance(calls, list) or len(calls) > 32:
            return 400, "tool_calls must be an array of at most 32 calls", None
        for call in calls:
            function = call.get("function") if isinstance(call, dict) else None
            if (not isinstance(call, dict) or not isinstance(call.get("id"), str) or not call["id"]
                    or call.get("type") != "function" or not isinstance(function, dict)
                    or not isinstance(function.get("name"), str) or not TOOL_NAME.fullmatch(function["name"])
                    or not isinstance(function.get("arguments"), str)):
                return 400, "tool_calls must contain named function calls with string arguments", None
    max_tokens = request.get("max_completion_tokens", request.get("max_tokens", 256))
    if "max_completion_tokens" in request and "max_tokens" in request and request["max_completion_tokens"] != request["max_tokens"]:
        return 400, "max_tokens and max_completion_tokens must match when both are supplied", None
    if isinstance(max_tokens, bool) or not isinstance(max_tokens, int):
        return 400, "max_tokens must be an integer", None
    tokens = max_tokens
    if tokens < 1 or tokens > MAX_TOKENS:
        return 400, f"max_tokens must be between 1 and {MAX_TOKENS}", None
    return 200, "", request


def build_completion_request(request):
    messages = [dict(message, role="system") if message.get("role") == "developer" else message for message in request["messages"]]
    forwarded = {"model": MODEL_ID, "messages": messages, "max_tokens": int(request.get("max_tokens", 256))}
    for key in (
        "temperature", "top_p", "frequency_penalty", "presence_penalty", "seed", "stop",
        "reasoning_effort", "reasoning", "stream", "stream_options", "tools", "tool_choice",
    ):
        if key in request:
            forwarded[key] = request[key]
    if "max_completion_tokens" in request and "max_tokens" not in request:
        forwarded["max_tokens"] = int(request["max_completion_tokens"])
    return urllib.request.Request(
        RUNTIME_URL + "/v1/chat/completions", data=json.dumps(forwarded).encode(),
        headers={"Content-Type": "application/json"}, method="POST",
    )


def proxy_completion(request, opener=None):
    opener = urllib.request.urlopen if opener is None else opener
    if not BUSY.acquire(blocking=False):
        return 503, error_body("local model is busy; retry later")
    try:
        upstream = build_completion_request(request)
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


def proxy_stream(request, handler, opener=None):
    opener = urllib.request.urlopen if opener is None else opener
    if not BUSY.acquire(blocking=False):
        handler.respond(503, {"error": {"message": "local model is busy; retry later"}})
        return
    started = False
    try:
        upstream = build_completion_request({**request, "stream": True})
        with opener(upstream, timeout=600) as response:
            handler.send_response(response.status)
            handler.send_header("Content-Type", "text/event-stream")
            handler.send_header("Cache-Control", "no-cache, no-store")
            handler.send_header("Connection", "close")
            handler.end_headers()
            started = True
            read_chunk = getattr(response, "read1", response.read)
            while True:
                chunk = read_chunk(4096)
                if not chunk:
                    break
                handler.wfile.write(chunk)
                handler.wfile.flush()
    except urllib.error.HTTPError as error:
        if not started:
            handler.respond(503 if error.code == 404 else 502, {"error": {"message": "local model request failed"}})
    except (urllib.error.URLError, TimeoutError, OSError):
        if not started:
            handler.respond(503, {"error": {"message": "local runtime is unavailable; no remote fallback is configured"}})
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
        elif self.path == "/opencode.json":
            client = registered_client(self.headers.get("Authorization", ""))
            if not client:
                self.send_response(401)
                self.send_header("WWW-Authenticate", 'Basic realm="Dominara AI Server"')
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                return
            client_id, kind = client
            if kind != "opencode":
                self.respond(403, {"error": {"message": "OpenCode credentials are required"}})
                return
            try:
                config = opencode_config(client_id, self.headers.get("Host", ""))
            except ValueError:
                self.respond(400, {"error": {"message": "invalid Host header"}})
                return
            body = json.dumps(config, separators=(",", ":")).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Disposition", 'attachment; filename="opencode.json"')
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)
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
        if request.get("stream"):
            proxy_stream(request, self)
        else:
            status, body = proxy_completion(request)
            self.respond_raw(status, body)


def main():
    server = ThreadingHTTPServer(("0.0.0.0", 8188), Gateway)
    server.serve_forever()


if __name__ == "__main__":
    main()
