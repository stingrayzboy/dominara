"""Focused unit tests for the local AI gateway; no HTTP listener or network is used."""

import importlib.util
import base64
import hashlib
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest
import urllib.error
from unittest.mock import patch


ROOT = pathlib.Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("gateway", ROOT / "services/ai-gateway/gateway.py")
gateway = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(gateway)
TOKEN_SPEC = importlib.util.spec_from_file_location("client_token", ROOT / "scripts/ai-client-token.py")
client_token = importlib.util.module_from_spec(TOKEN_SPEC)
TOKEN_SPEC.loader.exec_module(client_token)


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


class StreamResponse(Response):
    def read(self, size=-1):
        chunk, self.body = self.body[:size], self.body[size:]
        return chunk


class StreamHandler:
    def __init__(self):
        import io
        self.wfile = io.BytesIO()
        self.headers = []

    def send_response(self, status):
        self.status = status

    def send_header(self, key, value):
        self.headers.append((key, value))

    def end_headers(self):
        pass


class DownloadHandler(gateway.Gateway):
    def __init__(self, path, headers):
        import io
        self.path = path
        self.headers = headers
        self.wfile = io.BytesIO()
        self.response_headers = []

    def send_response(self, status):
        self.status = status

    def send_header(self, key, value):
        self.response_headers.append((key, value))

    def end_headers(self):
        pass


class GatewayContractTests(unittest.TestCase):
    def test_client_token_cli_never_prints_secret_and_revoke_removes_export(self):
        with tempfile.TemporaryDirectory() as directory:
            registry = pathlib.Path(directory) / "clients/client-tokens.json"
            command = [sys.executable, str(ROOT / "scripts/ai-client-token.py"), "--registry", str(registry)]
            added = subprocess.run(command + ["add", "laptop", "--kind", "opencode"], capture_output=True, text=True, check=False)
            self.assertEqual(0, added.returncode, added.stderr)
            self.assertNotIn("dai_", added.stdout + added.stderr)
            exported = pathlib.Path(directory) / "credential-exports/laptop.token"
            self.assertEqual(0o600, exported.stat().st_mode & 0o777)
            token = exported.read_text(encoding="utf-8").strip()
            stored = client_token.read_registry(registry)["laptop"]["token_sha256"]
            self.assertEqual(hashlib.sha256(token.encode()).hexdigest(), stored)
            revoked = subprocess.run(command + ["revoke", "laptop"], capture_output=True, text=True, check=False)
            self.assertEqual(0, revoked.returncode, revoked.stderr)
            self.assertFalse(exported.exists())
            self.assertEqual({}, client_token.read_registry(registry))

    def test_client_registry_is_private_and_rejects_unsafe_files(self):
        with tempfile.TemporaryDirectory() as directory:
            registry = pathlib.Path(directory) / "clients.json"
            client_token.write_registry(registry, {"laptop": {"kind": "opencode", "token_sha256": "abc"}})
            self.assertEqual(0o600, registry.stat().st_mode & 0o777)
            self.assertEqual("opencode", client_token.read_registry(registry)["laptop"]["kind"])
            registry.chmod(0o644)
            with self.assertRaisesRegex(ValueError, "permissions"):
                client_token.read_registry(registry)

    def test_client_registry_refuses_symbolic_link(self):
        with tempfile.TemporaryDirectory() as directory:
            actual = pathlib.Path(directory) / "actual.json"
            actual.write_text("{}", encoding="utf-8")
            link = pathlib.Path(directory) / "linked.json"
            link.symlink_to(actual)
            with self.assertRaisesRegex(ValueError, "symbolic link"):
                client_token.read_registry(link)

    def test_authorization_keeps_workspace_tokens_separate(self):
        tokens = {"copilot": "copilot-secret", "personal": "personal-secret"}
        self.assertEqual("copilot", gateway.authorize("Bearer copilot-secret", tokens))
        self.assertEqual("personal", gateway.authorize("Bearer personal-secret", tokens))
        self.assertIsNone(gateway.authorize("Basic copilot-secret", tokens))
        self.assertIsNone(gateway.authorize("Bearer unknown", tokens))

    def test_authorization_reads_hashed_client_tokens_from_registry(self):
        token = "dai_client-token"
        with tempfile.TemporaryDirectory() as directory:
            registry = pathlib.Path(directory) / "client-tokens.json"
            registry.write_text(json.dumps({"workstation": {
                "kind": "opencode", "token_sha256": hashlib.sha256(token.encode()).hexdigest()
            }}), encoding="utf-8")
            registry.chmod(0o600)
            with patch.object(gateway, "CLIENT_TOKENS_FILE", str(registry)):
                self.assertEqual("workstation", gateway.authorize("Bearer " + token))
                self.assertIsNone(gateway.authorize("Bearer wrong-token"))
                self.assertEqual(("workstation", "opencode"), gateway.registered_client("Bearer " + token))
                basic = base64.b64encode(("workstation:" + token).encode()).decode()
                self.assertEqual(("workstation", "opencode"), gateway.registered_client("Basic " + basic))
                other_client = base64.b64encode(("another-client:" + token).encode()).decode()
                self.assertIsNone(gateway.registered_client("Basic " + other_client))

    def test_opencode_config_uses_server_model_and_private_client_token_file(self):
        config = gateway.opencode_config("workstation", "192.168.1.27:8188")
        provider = config["providers"]["local-ai"]
        model = provider["models"][gateway.MODEL_ID]
        self.assertEqual("local-ai/" + gateway.MODEL_ID, config["model"])
        self.assertEqual("http://192.168.1.27:8188/v1", provider["settings"]["baseURL"])
        self.assertEqual("{file:~/.config/ai-server/workstation.token}", provider["settings"]["apiKey"])
        self.assertEqual("@opencode/ai/providers/openai-compatible", provider["package"])
        self.assertTrue(model["capabilities"]["tools"])
        self.assertEqual(512, model["limit"]["output"])
        self.assertNotIn("dai_", json.dumps(config))
        with self.assertRaisesRegex(ValueError, "Host"):
            gateway.opencode_config("workstation", "attacker.example:443/path")

    def test_opencode_download_requires_opencode_client_and_returns_attachment(self):
        token = "dai_download-test"
        clients = {
            "workstation": {"kind": "opencode", "token_sha256": hashlib.sha256(token.encode()).hexdigest()},
            "personal": {"kind": "ai-client", "token_sha256": hashlib.sha256(b"dai_personal-test").hexdigest()},
        }
        with tempfile.TemporaryDirectory() as directory:
            registry = pathlib.Path(directory) / "client-tokens.json"
            registry.write_text(json.dumps(clients), encoding="utf-8")
            registry.chmod(0o600)
            credentials = base64.b64encode(("workstation:" + token).encode()).decode()
            with patch.object(gateway, "CLIENT_TOKENS_FILE", str(registry)):
                handler = DownloadHandler("/opencode.json", {"Authorization": "Basic " + credentials, "Host": "192.168.1.27:8188"})
                handler.do_GET()
                self.assertEqual(200, handler.status)
                self.assertEqual('attachment; filename="opencode.json"', dict(handler.response_headers)["Content-Disposition"])
                config = json.loads(handler.wfile.getvalue())
                self.assertEqual("http://192.168.1.27:8188/v1", config["providers"]["local-ai"]["settings"]["baseURL"])

                unauthorized = DownloadHandler("/opencode.json", {"Authorization": "", "Host": "192.168.1.27:8188"})
                unauthorized.do_GET()
                self.assertEqual(401, unauthorized.status)
                self.assertIn("Basic realm", dict(unauthorized.response_headers)["WWW-Authenticate"])

                personal = base64.b64encode(b"personal:dai_personal-test").decode()
                forbidden = DownloadHandler("/opencode.json", {"Authorization": "Basic " + personal, "Host": "192.168.1.27:8188"})
                forbidden.do_GET()
                self.assertEqual(403, forbidden.status)

    def test_chat_request_rejects_oversize_malformed_and_unsupported_requests(self):
        status, message, request = gateway.parse_chat_request(b"", str(gateway.MAX_BODY + 1))
        self.assertEqual((413, "request body must be between 1 byte and 64 KiB", None), (status, message, request))
        status, message, request = gateway.parse_chat_request(b"{", "1")
        self.assertEqual((400, "invalid JSON", None), (status, message, request))
        body = json.dumps({"messages": [{"role": "user", "content": "hi"}], "stream": True}).encode()
        status, message, request = gateway.parse_chat_request(body, str(len(body)))
        self.assertEqual(200, status)
        self.assertTrue(request["stream"])

    def test_chat_request_rejects_invalid_message_and_token_limit(self):
        invalid = json.dumps({"messages": [{"role": "function", "content": "hi"}]}).encode()
        status, message, request = gateway.parse_chat_request(invalid, str(len(invalid)))
        self.assertEqual((400, "messages must use system, developer, user, assistant or tool roles", None), (status, message, request))
        oversized = json.dumps({"messages": [{"role": "user", "content": "hi"}], "max_tokens": gateway.MAX_TOKENS + 1}).encode()
        status, message, request = gateway.parse_chat_request(oversized, str(len(oversized)))
        self.assertEqual(400, status)
        self.assertIn("max_tokens must be between", message)
        self.assertIsNone(request)
        compatible = json.dumps({"messages": [{"role": "user", "content": "hi"}], "max_completion_tokens": gateway.MAX_TOKENS}).encode()
        self.assertEqual(200, gateway.parse_chat_request(compatible, str(len(compatible)))[0])
        invalid_compatible = json.dumps({"messages": [{"role": "user", "content": "hi"}], "max_completion_tokens": gateway.MAX_TOKENS + 1}).encode()
        self.assertEqual(400, gateway.parse_chat_request(invalid_compatible, str(len(invalid_compatible)))[0])
        boolean_limit = json.dumps({"messages": [{"role": "user", "content": "hi"}], "max_tokens": True}).encode()
        self.assertEqual(400, gateway.parse_chat_request(boolean_limit, str(len(boolean_limit)))[0])
        conflicting_limits = json.dumps({"messages": [{"role": "user", "content": "hi"}], "max_tokens": 1, "max_completion_tokens": 2}).encode()
        self.assertEqual(400, gateway.parse_chat_request(conflicting_limits, str(len(conflicting_limits)))[0])

    def test_chat_request_accepts_bounded_function_tools(self):
        tool = {"type": "function", "function": {"name": "read_file", "parameters": {"type": "object"}}}
        body = json.dumps({"messages": [{"role": "user", "content": "inspect"}], "tools": [tool]}).encode()
        status, _, request = gateway.parse_chat_request(body, str(len(body)))
        self.assertEqual(200, status)
        self.assertEqual([tool], request["tools"])
        invalid = json.dumps({"messages": [{"role": "user", "content": "inspect"}], "tools": [{"type": "function", "function": {"name": "bad name"}}]}).encode()
        self.assertEqual(400, gateway.parse_chat_request(invalid, str(len(invalid)))[0])

    def test_chat_request_accepts_openai_tool_call_history(self):
        messages = [
            {"role": "assistant", "content": None, "tool_calls": [{
                "id": "call_1", "type": "function", "function": {"name": "read_file", "arguments": "{\"path\":\"README.md\"}"}
            }]},
            {"role": "tool", "tool_call_id": "call_1", "content": "contents"},
        ]
        body = json.dumps({"messages": messages}).encode()
        status, _, request = gateway.parse_chat_request(body, str(len(body)))
        self.assertEqual(200, status)
        self.assertEqual(messages, request["messages"])
        developer = json.dumps({"messages": [{"role": "developer", "content": "be concise"}, {"role": "user", "content": "hi"}]}).encode()
        self.assertEqual(200, gateway.parse_chat_request(developer, str(len(developer)))[0])
        forwarded = json.loads(gateway.build_completion_request(json.loads(developer)).data)
        self.assertEqual("system", forwarded["messages"][0]["role"])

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

    def test_streaming_forwards_chunks_and_function_tools(self):
        tool = {"type": "function", "function": {"name": "read_file", "parameters": {"type": "object"}}}
        request = {"messages": [{"role": "user", "content": "inspect"}], "stream": True, "tools": [tool]}
        seen = {}

        def open_local(req, timeout):
            seen["body"] = json.loads(req.data)
            return StreamResponse(b"data: {\"choices\":[]}\n\ndata: [DONE]\n\n")

        handler = StreamHandler()
        with patch.object(gateway, "RUNTIME_URL", "http://ai-runtime:11434"):
            gateway.proxy_stream(request, handler, opener=open_local)
        self.assertEqual("text/event-stream", dict(handler.headers)["Content-Type"])
        self.assertTrue(seen["body"]["stream"])
        self.assertEqual([tool], seen["body"]["tools"])
        self.assertIn(b"data: [DONE]", handler.wfile.getvalue())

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
