"""Read-only launcher for installed, reachable web apps. systemd owns port 80."""
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from html import escape
from http.client import HTTPConnection, HTTPSConnection, HTTPException
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from ipaddress import ip_address, ip_network
from pathlib import Path
import json
import socket
import ssl
import subprocess
from string import Template
import threading
import time

ROOT = Path(__file__).resolve().parent
UNITS = Path.home() / ".config/containers/systemd"
COCKPIT = Path("/etc/systemd/system/cockpit.socket.d/listen.conf")
NETWORKS = tuple(map(ip_network, (
    "127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10"
)))


@dataclass(frozen=True)
class App:
    unit: str
    name: str
    description: str
    icon: str
    port: int
    probe: str


# Only user-facing apps, not their APIs, configuration endpoints or collectors.
APPS = (
    App("jellyfin", "Jellyfin", "Movies & music", "jellyfin", 8096, "/health"),
    App("jellyseerr", "Seerr", "Media requests", "seerr", 5055, "/api/v1/status"),
    App("qbittorrent", "qBittorrent", "Downloads", "qbittorrent", 8180, "/"),
    App("radarr", "Radarr", "Movies", "radarr", 7878, "/ping"),
    App("sonarr", "Sonarr", "TV series", "sonarr", 8989, "/ping"),
    App("prowlarr", "Prowlarr", "Indexers", "prowlarr", 9696, "/ping"),
    App("bazarr", "Bazarr", "Subtitles", "bazarr", 6767, "/api/swagger.json"),
    App("immich-server", "Immich", "Photos & videos", "immich", 2283, "/api/server/ping"),
    App("nextcloud", "Nextcloud", "Files & folders", "nextcloud", 80, "/status.php"),
    App("ai-client", "Open WebUI", "AI chat", "open-webui-light", 8080, "/ready"),
    App("grafana", "Grafana", "Dashboards", "grafana", 3000, "/api/health"),
    App("cockpit", "Cockpit", "Server console", "cockpit-light", 9091, "/ping"),
)
ASSETS = {f"/{app.icon}.png": "image/png" for app in APPS}
ASSETS.update({"/style.css": "text/css", "/refresh.js": "text/javascript"})


def active_units():
    """A stopped unit can still have files, and its old port may be reused."""
    try:
        result = subprocess.run(
            ["systemctl", "--user", "list-units", "--state=active", "--no-legend",
             "--plain", "--no-pager", *(a.unit + ".service" for a in APPS if a.unit != "cockpit")],
            capture_output=True, text=True, timeout=2, check=True)
        return {line.split()[0].removesuffix(".service")
                for line in result.stdout.splitlines() if line.strip()}
    except (OSError, subprocess.SubprocessError):
        return set()


def published_port(app, address):
    """Resolve the installed Quadlet and drop-ins, including PublishPort resets."""
    unit = UNITS / (app.unit + ".container")
    if not unit.is_file():
        return None
    ports = []
    for file in [unit, *sorted(unit.with_suffix(".container.d").glob("*.conf"))]:
        for line in file.read_text().splitlines():
            if not line.startswith("PublishPort="):
                continue
            value = line.partition("=")[2].strip()
            if not value:
                ports.clear()
                continue
            fields = value.removesuffix("/tcp").split(":")
            if len(fields) == 2:
                fields.insert(0, "0.0.0.0")
            if len(fields) != 3:
                continue
            bind, host, container = fields
            # qBittorrent tracks a custom host port inside the container too.
            expected = host if app.unit == "qbittorrent" else str(app.port)
            if bind in ("", "0.0.0.0", address) and container == expected:
                ports.append(int(host))
    return next((port for port in ports if 0 < port <= 65535 and port != 80), None)


def ready(app, address, port):
    # No proxies, credentials, redirects or browser-supplied hosts. Cockpit
    # normally uses a self-signed certificate on this very machine.
    if app.unit == "cockpit":
        conn = HTTPSConnection(address, port, timeout=1, context=ssl._create_unverified_context())
    else:
        conn = HTTPConnection(address, port, timeout=1)
    try:
        conn.request("GET", app.probe)
        response = conn.getresponse()
        if response.status != 200:
            return False
        if app.unit == "jellyfin":
            return True
        if app.unit == "qbittorrent":
            return b"qbittorrent" in response.read(16384).lower()
        data = json.loads(response.read(1048576 if app.unit == "bazarr" else 16384))
        if not isinstance(data, dict):
            return False
        if app.unit == "nextcloud":
            return "installed" in data and not data.get("maintenance")
        if app.unit == "ai-client":
            return data.get("status") is True
        if app.unit == "immich-server":
            return data.get("res") == "pong"
        if app.unit == "grafana":
            return data.get("database") == "ok"
        if app.unit in ("radarr", "sonarr", "prowlarr"):
            return data.get("status") == "OK"
        if app.unit == "jellyseerr":
            return bool(data.get("version")) and "restartRequired" in data
        if app.unit == "bazarr":
            info = data.get("info")
            return isinstance(info, dict) and info.get("title") == "Bazarr"
        return data.get("service") == "cockpit"
    finally:
        conn.close()


def discover(address):
    active = active_units()

    def link(app):
        try:
            if app.unit == "cockpit":
                if not COCKPIT.is_file():
                    return None
                subprocess.run(["systemctl", "is-active", "--quiet", "cockpit.socket"],
                               check=True, timeout=2)
                port = app.port
            elif app.unit in active:
                port = published_port(app, address)
            else:
                return None
            if port and ready(app, address, port):
                scheme = "https" if app.unit == "cockpit" else "http"
                return app, f"{scheme}://{address}:{port}/"
        except (OSError, ValueError, HTTPException, subprocess.SubprocessError):
            pass  # One unavailable app must not hide the others.
        return None

    with ThreadPoolExecutor(max_workers=len(APPS)) as pool:
        return [item for item in pool.map(link, APPS) if item]


def render(brand, slogan, links):
    cards = "".join(
        f'<a class="{app.unit}" href="{escape(url)}">'
        f'<img width="54" height="54" src="/{app.icon}.png" alt="">'
        f'<span><strong>{escape(app.name)}</strong>{escape(app.description)}</span>'
        '<svg aria-hidden="true" viewBox="0 0 24 24"><path d="M6 18 18 6M6 6h12v12"/></svg></a>'
        for app, url in links)
    count = len(links)
    return Template((ROOT / "index.html").read_text()).substitute(
        brand=escape(brand), slogan=escape(slogan), count=count,
        cards=cards or '<p class="empty">No web apps are available on this address yet.</p>'
    ).encode()


class Homepage(ThreadingHTTPServer):
    def __init__(self, listener, brand, slogan):
        super().__init__(listener.getsockname(), Handler, bind_and_activate=False)
        self.socket.close()
        self.socket = listener
        self.brand = brand, slogan
        self.pages = {}
        self.lock = threading.Lock()

    def verify_request(self, request, client_address):
        request.settimeout(5)
        return all(any(ip_address(ip) in net for net in NETWORKS)
                   for ip in (client_address[0], request.getsockname()[0]))

    def page(self, address):
        with self.lock:
            expires, page = self.pages.get(address, (0, None))
            if time.monotonic() >= expires:
                page = render(*self.brand, discover(address))
                self.pages[address] = time.monotonic() + 5, page
            return page


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path == "/":
            body = self.server.page(self.connection.getsockname()[0])
            mime = "text/html; charset=utf-8"
        elif self.path in ASSETS:
            body = (ROOT / self.path[1:]).read_bytes()
            mime = ASSETS[self.path]
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store" if self.path == "/" else "max-age=3600")
        self.send_header("Content-Security-Policy", "default-src 'self'; object-src 'none'; "
                         "base-uri 'none'; frame-ancestors 'none'; form-action 'none'")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    do_HEAD = do_GET


if __name__ == "__main__":
    name, tagline = (ROOT / "brand").read_text().splitlines()
    with Homepage(socket.socket(fileno=3), name, tagline) as server:
        server.serve_forever()
