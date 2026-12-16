"""Verify qBittorrent inside its container. Never send a login to an arbitrary host port."""
import getpass
import json
import subprocess
import sys
import urllib.parse

if not sys.stdin.isatty():
    sys.exit("Use an interactive terminal for a private login check.")
body = urllib.parse.urlencode({"username": "admin", "password": getpass.getpass("Admin password: ")})
result = subprocess.run(["podman", "exec", "-i", "qbittorrent", "sh", "-ec", """
    umask 077
    cookie=$(mktemp)
    trap 'rm -f "$cookie"' EXIT
    url="http://127.0.0.1:$QBT_WEBUI_PORT"
    curl -qfsS --max-time 8 -e "$url/" -c "$cookie" --data-binary @- "$url/api/v2/auth/login" >/dev/null
    curl -qfsS --max-time 8 -e "$url/" -b "$cookie" "$url/api/v2/app/preferences"
"""], input=body, capture_output=True, text=True)
if result.returncode:
    sys.exit("Could not verify the login. Check your credentials and service status.")
try:
    prefs = json.loads(result.stdout)
except ValueError:
    sys.exit("Unexpected response from the client.")
if not isinstance(prefs, dict) or any(prefs.get(k) is not False for k in
                                      ("upnp", "web_ui_upnp", "bypass_local_auth")):
    sys.exit("Check automatic port forwarding and local authentication settings.")
print("Authenticated API verified. Port forwarding off; local authentication required.")
