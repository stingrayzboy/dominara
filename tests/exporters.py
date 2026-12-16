"""Exercise the relay without opening any TCP ports."""
import os
from pathlib import Path
import socket
import sys
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "monitoring"))
import exporters


class RelayTest(unittest.TestCase):
    def request(self, path):
        client, server = socket.socketpair()
        with client, server:
            client.sendall(f"GET {path} HTTP/1.0\r\nHost: other\r\n\r\n".encode())
            exporters.Metrics(server, ("127.0.0.1", 1), SimpleNamespace(server_port=9100))
            return client.recv(4096)

    def test_reject_host_namespace_before_binding(self):
        with patch.object(sys, "argv", ["relay", "--bind", str(os.stat("/proc/self/ns/net").st_ino)]):
            with self.assertRaisesRegex(SystemExit, "host network"):
                exporters.bind_listeners()

    @patch("http.client.HTTPConnection")
    def test_only_fixed_metrics_path_and_destination(self, connect):
        with patch.object(exporters.Metrics, "log_error"):
            self.assertIn(b"404", self.request("/metrics?target=other"))
            connect.assert_not_called()
            response = connect.return_value.getresponse.return_value
            response.status = 302
            self.assertIn(b"502", self.request("/metrics"))
            connect.assert_called_once_with("127.0.0.1", 9100, timeout=8)
            connect.return_value.request.assert_called_once_with("GET", "/metrics")
            response.status = 200
            response.getheader.return_value = "text/plain; version=0.0.4"
            response.read.return_value = b"sample 42\n"
            self.assertTrue(self.request("/metrics").endswith(b"sample 42\n"))


if __name__ == "__main__":
    unittest.main()
