"""Check private state before mounting it. Never replace an existing database."""
import base64
import getpass
import hashlib
import os
from pathlib import Path
import re
import secrets
import socket
import sys
import tempfile
import xml.etree.ElementTree as ET


def password():
    if not sys.stdin.isatty():
        sys.exit("Use an interactive terminal to choose the first admin password.")
    value = getpass.getpass("New admin password (at least 12 characters): ")
    if len(value) < 12 or value != getpass.getpass("Repeat admin password: "):
        sys.exit("Passwords must match and be at least 12 characters.")
    return value.encode()


def initial_config(app):
    # The hash format is Qt's ByteArray containing two base64 strings.
    salt = secrets.token_bytes(16)
    key = hashlib.pbkdf2_hmac("sha512", password(), salt, 100000, 64)
    encoded = ":".join(base64.b64encode(x).decode() for x in (salt, key))
    password_key = r"WebUI\Password_PBKDF2"
    return rf"""[LegalNotice]
Accepted=true
[Preferences]
Connection\UPnP=false
WebUI\LocalHostAuth=true
WebUI\UseUPnP=false
{password_key}="@ByteArray({encoded})"
[BitTorrent]
Session\Port=6881
Session\DefaultSavePath=/downloads/complete
Session\TempPathEnabled=true
Session\TempPath=/downloads/incomplete
[Network]
PortForwardingEnabled=false
"""


def prepare(app, address, port, installed):
    state = Path.home() / "homeserver/appdata" / app
    for directory in (state.parent.parent, state.parent, state):
        if directory.is_symlink():
            sys.exit(f"Refusing linked application storage: {directory}")
    if state.exists() and (not state.is_dir() or state.stat().st_uid != os.getuid()
                           or state.stat().st_mode & 0o077):
        sys.exit(f"Expected a private, user-owned directory: {state}")
    if not installed:
        with socket.socket() as probe:
            probe.bind((address, int(port)))
    if app in ("qbittorrent", "radarr", "sonarr") and Path("/sys/fs/selinux/enforce").exists() and Path("/sys/fs/selinux/enforce").read_text().strip() == "1":
        sys.exit("Shared media labels need review on SELinux enforcing hosts.")
    if app in ("radarr", "sonarr", "prowlarr"):
        config = state / "config.xml"
        if config.is_symlink():
            sys.exit("Refusing linked configuration.")
        if address != "127.0.0.1":
            message = "Finish setup on localhost first. Require login from every address."
            if not config.is_file():
                sys.exit(message)
            try:
                settings = ET.parse(config)
            except ET.ParseError:
                sys.exit(message)
            if (settings.findtext("AuthenticationMethod") not in ("Forms", "Basic")
                    or settings.findtext("AuthenticationRequired") != "Enabled"):
                sys.exit(message)
        state.mkdir(parents=True, exist_ok=True)
        return
    config = state / "qBittorrent/qBittorrent.conf"
    if config.parent.is_symlink() or config.is_symlink():
        sys.exit("Refusing linked configuration.")
    if config.exists():
        saved = config.read_text()
        if not re.search(r'^(?:WebUI\\)?Password_PBKDF2="?@ByteArray\([A-Za-z0-9+/=]+:[A-Za-z0-9+/=]+\)"?$', saved, re.M):
            sys.exit("No saved Web UI password. Restore the private configuration before starting.")
        if re.search(r'^(?:WebUI\\)?(LocalHostAuth=false|AuthSubnetWhitelistEnabled=true)$', saved, re.M):
            sys.exit("Disable authentication bypasses in the Web UI before continuing.")
        return
    if installed or (state.exists() and any(state.iterdir())):
        sys.exit(f"Missing credentials in existing state: {state}. Restore before starting.")
    text = initial_config(app)
    config.parent.mkdir(parents=True, exist_ok=True)
    # A concurrent run must never overwrite the owner's password.
    with tempfile.NamedTemporaryFile(dir=state, mode="w") as tmp:
        tmp.write(text)
        tmp.flush()
        os.link(tmp.name, config)


if __name__ == "__main__":
    os.umask(0o077)
    try:
        prepare(*sys.argv[1:4], sys.argv[4] == "installed")
    except OSError as error:
        sys.exit(f"Cannot prepare {sys.argv[1]}: {error}")
