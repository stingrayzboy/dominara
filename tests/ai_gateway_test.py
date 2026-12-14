"""Focused unit tests for the local AI gateway; no HTTP listener or network is used."""

import importlib.util
import json
import pathlib
import unittest
import urllib.error
from unittest.mock import patch


ROOT = pathlib.Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("gateway", ROOT / "services/ai-gateway/gateway.py")
gateway = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(gateway)


class Response:
    status = 200

    def __init__(self, body):
        self.body = body

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def read(self, size=-1):
        return self.body[:size]


class GatewayContractTests(unittest.TestCase):
    def test_authorization_keeps_workspace_tokens_separate(self):
        tokens = {"copilot": "copilot-secret", "personal": "personal-secret"}
        self.assertEqual("copilot", gateway.authorize("Bearer copilot-secret", tokens))
        self.assertEqual("personal", gateway.authorize("Bearer personal-secret", tokens))
        self.assertIsNone(gateway.authorize("Basic copilot-secret", tokens))
        self.assertIsNone(gateway.authorize("Bearer unknown", tokens))

    def test_chat_request_rejects_oversize_malformed_and_unsupported_requests(self):
        status, message, request = gateway.parse_chat_request(b"", str(gateway.MAX_BODY + 1))
        self.assertEqual((413, "request body must be between 1 byte and 64 KiB", None), (status, message, request))
        status, message, request = gateway.parse_chat_request(b"{", "1")
        self.assertEqual((400, "invalid JSON", None), (status, message, request))
        body = json.dumps({"messages": [{"role": "user", "content": "hi"}], "stream": True}).encode()
        status, message, request = gateway.parse_chat_request(body, str(len(body)))
        self.assertEqual((400, "streaming is not supported in Phase 1", None), (status, message, request))

    def test_chat_request_rejects_invalid_message_and_token_limit(self):
        invalid = json.dumps({"messages": [{"role": "developer", "content": "hi"}]}).encode()
        status, message, request = gateway.parse_chat_request(invalid, str(len(invalid)))
        self.assertEqual((400, "messages must contain text system, user or assistant messages", None), (status, message, request))
        oversized = json.dumps({"messages": [{"role": "user", "content": "hi"}], "max_tokens": gateway.MAX_TOKENS + 1}).encode()
        status, message, request = gateway.parse_chat_request(oversized, str(len(oversized)))
        self.assertEqual(400, status)
        self.assertIn("max_tokens must be between", message)
        self.assertIsNone(request)

    def test_proxy_sends_only_to_local_runtime_and_bounds_response(self):
        request = {"messages": [{"role": "user", "content": "hello"}], "max_tokens": 5}
        seen = {}

        def open_local(req, timeout):
            seen["url"] = req.full_url
            seen["timeout"] = timeout
            seen["body"] = json.loads(req.data)
            return Response(b'{"choices":[]}')

        with patch.object(gateway, "RUNTIME_URL", "http://ai-runtime:11434"), patch.object(gateway, "MODEL_ID", "qwen3-4b-q4km"):
            status, body = gateway.proxy_completion(request, opener=open_local)
        self.assertEqual(200, status)
        self.assertEqual("http://ai-runtime:11434/v1/chat/completions", seen["url"])
        self.assertEqual("qwen3-4b-q4km", seen["body"]["model"])
        self.assertNotIn("secret", body.decode())

        status, body = gateway.proxy_completion(request, opener=lambda *_args, **_kwargs: Response(b"x" * (gateway.MAX_BODY + 1)))
        self.assertEqual(502, status)
        self.assertIn("64 KiB", body.decode())

    def test_runtime_failure_returns_local_error_without_remote_fallback(self):
        request = {"messages": [{"role": "user", "content": "private prompt"}]}

        def unavailable(*_args, **_kwargs):
            raise urllib.error.URLError("offline")

        status, body = gateway.proxy_completion(request, opener=unavailable)
        self.assertEqual(503, status)
        self.assertIn("no remote fallback", body.decode())
        self.assertNotIn("private prompt", body.decode())

    def test_busy_runtime_returns_bounded_retryable_error(self):
        request = {"messages": [{"role": "user", "content": "hello"}]}
        gateway.BUSY.acquire()
        try:
            status, body = gateway.proxy_completion(request, opener=lambda *_args, **_kwargs: self.fail("runtime must not be called while busy"))
        finally:
            gateway.BUSY.release()
        self.assertEqual(503, status)
        self.assertIn("busy", body.decode())


if __name__ == "__main__":
    unittest.main()
