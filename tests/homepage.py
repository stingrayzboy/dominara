"""Run via homepage.test.sh inside the suite's isolated home and network."""
import http.client
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import socket
import sys
import threading
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "services/homepage"))
import server


@contextmanager
def serving(web):
    with web:
        threading.Thread(target=web.serve_forever, daemon=True).start()
        try:
            yield web
        finally:
            web.shutdown()


class AppHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200 if self.path == "/api/server/ping" else 503)
        self.end_headers()
        self.wfile.write(b'{"res":"pong"}')


class HomepageTest(unittest.TestCase):
    def setUp(self):
        cockpit = patch.object(server, "COCKPIT", Path.home() / "cockpit.conf")
        cockpit.start()
        self.addCleanup(cockpit.stop)
        server.COCKPIT.unlink(missing_ok=True)
        server.UNITS.mkdir(parents=True, exist_ok=True)
        self.running = Path.home() / "running"
        self.running.write_text("immich-server.service loaded active running\n")
        self.unit = server.UNITS / "immich-server.container"
        self.unit.write_text("PublishPort=2283:2283\n")
        self.dropin = server.UNITS / "immich-server.container.d/50-config.conf"
        self.dropin.parent.mkdir(exist_ok=True)
        self.dropin.unlink(missing_ok=True)

    def test_only_installed_app_is_offered_then_socket_appears(self):
        with patch.object(server, "ready", return_value=True):
            links = server.discover("192.168.1.8")
            self.assertEqual([(a.name, url) for a, url in links],
                             [("Immich", "http://192.168.1.8:2283/")])
            server.COCKPIT.touch()
            with patch.dict("os.environ", {"COCKPIT_ACTIVE": "yes"}):
                links = server.discover("192.168.1.8")
                self.assertEqual(links[-1][1], "https://192.168.1.8:9091/")

    def test_binding_follows_installed_dropin_and_network(self):
        with patch.object(server, "ready", return_value=True):
            for address in ("127.0.0.1", "100.75.4.8"):
                self.dropin.write_text(f"PublishPort=\nPublishPort={address}:4567:2283\n")
                self.assertEqual(server.discover("192.168.1.10"), [])
                self.assertEqual(server.discover(address)[0][1], f"http://{address}:4567/")
            self.running.write_text("")
            self.assertEqual(server.discover(address), [])
            self.running.write_text("immich-server.service loaded active running\n")
            self.unit.unlink()
            self.assertEqual(server.discover(address), [])

    def test_only_user_interfaces_appear_when_backends_are_running(self):
        ports = {"grafana": 3000, "prometheus": 9090, "ai-client": 8080,
                 "ai-runtime": 11434, "ai-config": 11435}
        for unit, port in ports.items():
            (server.UNITS / f"{unit}.container").write_text(f"PublishPort={port}:{port}\n")
        self.running.write_text("".join(f"{unit}.service loaded active running\n" for unit in ports))
        with patch.object(server, "ready", return_value=True) as probe:
            links = server.discover("192.168.1.8")
            self.assertEqual({app.name for app, url in links}, {"Grafana", "Open WebUI"})
            self.assertEqual({call.args[0].unit for call in probe.call_args_list},
                             {"grafana", "ai-client"})
            self.running.write_text("prometheus.service\nai-runtime.service\nai-config.service\n")
            self.assertEqual(server.discover("192.168.1.8"), [])

    def test_private_companions_are_absent_until_reachable_on_this_address(self):
        apps = [app for app in server.APPS if app.unit in
                ("qbittorrent", "radarr", "sonarr", "prowlarr", "bazarr", "jellyseerr")]
        self.assertEqual(len(apps), 6)
        self.running.write_text("".join(f"{app.unit}.service loaded active running\n" for app in apps))
        for app in apps:
            (server.UNITS / f"{app.unit}.container").write_text(f"PublishPort=127.0.0.1:{app.port}:{app.port}\n")
        with patch.object(server, "ready", return_value=True) as probe:
            self.assertEqual(server.discover("192.168.1.8"), [])
            probe.assert_not_called()
            override = server.UNITS / "qbittorrent.container.d"
            override.mkdir()
            (override / "50-config.conf").write_text("PublishPort=\nPublishPort=100.64.1.2:18180:18180\n")
            self.assertEqual(server.discover("192.168.1.8"), [])
            self.assertEqual([url for _, url in server.discover("100.64.1.2")],
                             ["http://100.64.1.2:18180/"])

    def test_unavailable_peer_never_becomes_a_button(self):
        with serving(ThreadingHTTPServer(("127.0.0.1", 0), AppHandler)) as app:
            port = app.server_port
            self.dropin.write_text(f"PublishPort=\nPublishPort={port}:2283\n")
            (server.UNITS / "ai-client.container").write_text(f"PublishPort={port}:8080\n")
            self.running.write_text("immich-server.service loaded active running\n"
                                    "ai-client.service loaded active running\n")
            listener = socket.socket()
            listener.bind(("127.0.0.1", 0))
            listener.listen()
            with serving(server.Homepage(listener, "My <Home>", "Welcome")) as web:

                def get(path):
                    conn = http.client.HTTPConnection(*listener.getsockname(), timeout=5)
                    conn.request("GET", path, headers={"Host": "untrusted.example"})
                    result = conn.getresponse()
                    body = result.read()
                    conn.close()
                    return result.status, body

                status, body = get("/")
                self.assertEqual(status, 200)
                self.assertIn(b"My &lt;Home&gt;", body)
                self.assertIn(b"Immich", body)
                self.assertIn(f"http://127.0.0.1:{port}/".encode(), body)
                self.assertNotIn(b"Open WebUI", body)
                self.assertNotIn(b"untrusted", body)
                self.assertEqual(get("/immich.png")[1][:4], b"\x89PNG")
                self.assertEqual(get("/../brand")[0], 404)
                self.running.write_text("")
                web.pages.clear()
                self.assertIn(b"No web apps", get("/")[1])


unittest.main()
