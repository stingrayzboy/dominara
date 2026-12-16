"""Relay only the two host /metrics responses to Prometheus's own loopback."""
import http.client
import http.server
import os
import socket
import subprocess
import sys
import threading

PORTS = (9100, 9633)


def bind_listeners():
    # Only this short-lived child enters the container network namespace.
    # Send back listening sockets, never an open-ended path to the host.
    if os.stat("/proc/self/ns/net").st_ino == int(sys.argv[2]):
        sys.exit("Refusing to listen in the host network namespace")
    listeners = [socket.create_server(("127.0.0.1", port)) for port in PORTS]
    socket.send_fds(socket.socket(fileno=1), [b"x"], [s.fileno() for s in listeners])


def listeners():
    netns = subprocess.check_output(
        ["podman", "inspect", "--type", "container", "--format",
         "{{.NetworkSettings.SandboxKey}}", "prometheus"], text=True).strip()
    if not netns.startswith("/"):
        sys.exit("Prometheus has no private network namespace")
    parent, child = socket.socketpair()
    with parent, child:
        subprocess.run(["podman", "unshare", "nsenter", "--net=" + netns,
                        sys.executable, "-I", __file__, "--bind",
                        str(os.stat("/proc/self/ns/net").st_ino)], stdout=child, check=True)
        child.close()
        _, fds, _, _ = socket.recv_fds(parent, 1, len(PORTS))
    if len(fds) != len(PORTS):
        sys.exit("Missing exporter sockets")
    return [socket.socket(fileno=fd) for fd in fds]


class Metrics(http.server.BaseHTTPRequestHandler):
    timeout = 10

    def log_request(self, *args):
        pass

    def do_GET(self):
        if self.path != "/metrics":
            self.send_error(404)
            return
        # Do not forward headers, redirects or client-selected destinations.
        source = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=8)
        try:
            source.request("GET", "/metrics")
            response = source.getresponse()
            if response.status != 200:
                self.send_error(502)
                return
            body = response.read()
        except (OSError, http.client.HTTPException):
            self.send_error(503)
            return
        finally:
            source.close()
        self.send_response(200)
        self.send_header("Content-Type", response.getheader("Content-Type", "text/plain"))
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def serve(listener):
    with http.server.HTTPServer(listener.getsockname(), Metrics, bind_and_activate=False) as server:
        server.socket.close()
        server.socket = listener
        server.server_port = listener.getsockname()[1]
        server.serve_forever()


if __name__ == "__main__":
    if sys.argv[1:] and sys.argv[1] == "--bind":
        bind_listeners()
    else:
        node, smart = listeners()
        threading.Thread(target=serve, args=(smart,), daemon=True).start()
        serve(node)
