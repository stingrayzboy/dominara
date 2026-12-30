"""Disposable Linux VM only: real pinned images, synthetic files, no host ports."""
import contextlib
import getpass
import json
import os
from pathlib import Path
import runpy
import secrets
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import uuid
from urllib.parse import quote
import xml.etree.ElementTree as ET
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
APPS = ("qbittorrent", "radarr", "sonarr", "prowlarr", "bazarr", "jellyseerr")


def podman(*args, data=None, check=True):
    result = subprocess.run(["podman", *args], input=data, capture_output=True,
                            text=True, timeout=90)
    if check and result.returncode:
        # Container commands and responses can include private state.
        raise RuntimeError(f"podman {args[0]} failed ({result.returncode})")
    return result


def unit(name):
    lines = (ROOT / "quadlet" / (name + ".container")).read_text().splitlines()
    return dict(line.split("=", 1) for line in lines if "=" in line)


def wait_ready(name, probe):
    deadline = time.monotonic() + 120
    while time.monotonic() < deadline:
        if not podman("exec", name, *shlex.split(probe), check=False).returncode:
            return
        time.sleep(1)
    raise RuntimeError(f"{name} did not pass its application probe")


def stop(name):
    podman("stop", "-t", "12", name, check=False)


def verify_manager(manager, client_password):
    """Use the manager's own Test button API; do not save the connection."""
    name, base, config = manager
    key = ET.parse(config / "config.xml").findtext("ApiKey")
    assert key

    def request(path, body=None):
        # Supply both key and optional JSON via stdin, never arguments.
        script = 'read -r token; curl -qfsS -m 20 -H @/dev/fd/3 "$1" 3<<EOF\nX-Api-Key: $token\nEOF'
        if body is not None:
            script = script.replace(' "$1"', ' -H "Content-Type: application/json" --data-binary @- "$1"')
        return json.loads(podman("exec", "-i", name, "sh", "-ec", script, "probe",
                                 base + path, data=key + "\n" + (json.dumps(body) if body else "")).stdout or "[]")

    schema = request("/api/v3/downloadclient/schema")
    client = next(item for item in schema if item["implementation"] == "QBittorrent")
    client.update(name="Synthetic client", enable=True)
    values = dict(host="qbittorrent", port=8180, username="admin", password=client_password)
    for field in client["fields"]:
        if field["name"] in values:
            field["value"] = values[field["name"]]
    assert not request("/api/v3/downloadclient/test", client)
    assert not request("/api/v3/downloadclient")


def radarr_request(name, config, method, path, body=None):
    key = ET.parse(config / "config.xml").findtext("ApiKey")
    assert key
    script = 'read -r token; curl -qsS -m 90 -w "\\n__HTTP_STATUS=%{http_code}" -X "$1" -H @/dev/fd/3'
    if body is not None:
        script += ' -H "Content-Type: application/json" --data-binary @-'
    script += ' "$2" 3<<EOF\nX-Api-Key: $token\nEOF'
    payload = key + "\n"
    if body is not None:
        payload += json.dumps(body)
    response = podman("exec", "-i", name, "sh", "-ec", script, "request",
                      method, "http://127.0.0.1:7878" + path, data=payload)
    body, status = response.stdout.rsplit("\n__HTTP_STATUS=", 1)
    if int(status) >= 400:
        raise RuntimeError(f"Radarr API returned HTTP {status}: {body[:500]}")
    return json.loads(body)


def verify_native_radarr_import(manager, root, stack):
    name, _, config = manager
    lookup_network = "lookup-" + uuid.uuid4().hex[:12]
    podman("network", "create", lookup_network)
    stack.callback(podman, "network", "rm", lookup_network)
    podman("network", "connect", lookup_network, name)
    try:
        lookup = radarr_request(name, config, "GET", "/api/v3/movie/lookup/tmdb?tmdbId=11")
        movie = lookup[0] if isinstance(lookup, list) else lookup
        assert movie and movie["tmdbId"] == 11
        roots = radarr_request(name, config, "GET", "/api/v3/rootfolder")
        if not any(item.get("path") == "/media/movies" for item in roots):
            radarr_request(name, config, "POST", "/api/v3/rootfolder", {"path": "/media/movies"})
        profiles = radarr_request(name, config, "GET", "/api/v3/qualityprofile")
        movie.update(qualityProfileId=profiles[0]["id"], rootFolderPath="/media/movies",
                     monitored=False, addOptions={"searchForMovie": False})
        added = radarr_request(name, config, "POST", "/api/v3/movie", movie)
    finally:
        podman("network", "disconnect", lookup_network, name, check=False)

    movie_id = added["id"]
    source_name = "Star.Wars.1977.1080p.WEB-DL.x264-DOMINARA.mkv"
    source = root / "downloads/complete/movies" / source_name
    ffmpeg(source.parent, True, "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=24",
           "-t", "2", "-c:v", "mpeg4", "-f", "matroska", "/fixture/" + source_name)
    candidates = radarr_request(
        name, config, "GET", "/api/v3/manualimport?folder=" + quote("/downloads/complete/movies")
        + "&filterExistingFiles=true")
    candidate = next((item for item in candidates if item.get("path") == "/downloads/complete/movies/" + source_name), None)
    if candidate is None:
        raise AssertionError("Radarr did not list the synthetic movie as a manual-import candidate")
    candidate["movieId"] = movie_id
    queued = radarr_request(name, config, "POST", "/api/v3/command",
                            {"name": "ManualImport", "importMode": "copy", "files": [candidate]})
    command_id = queued["id"]
    deadline = time.monotonic() + 120
    while time.monotonic() < deadline:
        command = radarr_request(name, config, "GET", f"/api/v3/command/{command_id}")
        status = command["status"].lower()
        if status == "completed":
            break
        if status in ("failed", "aborted"):
            raise AssertionError("Radarr's native manual import command failed")
        time.sleep(1)
    else:
        raise RuntimeError("Radarr's native manual import command did not finish")

    files = radarr_request(name, config, "GET", f"/api/v3/moviefile?movieId={movie_id}")
    if not files or not files[0].get("path"):
        raise AssertionError("Radarr reported command completion without a movie file")
    destination = root / "media" / Path(files[0]["path"]).relative_to("/media")
    assert source.is_file() and destination.is_file()
    assert source.read_bytes() == destination.read_bytes()
    assert source.stat().st_dev == destination.stat().st_dev
    assert source.stat().st_ino != destination.stat().st_ino
    assert destination.stat().st_uid == os.getuid()
    assert destination.stat().st_gid == os.getgid()
    return source, destination


def ffmpeg(directory, writable, *args):
    mode = "rw" if writable else "ro"
    podman("run", "--rm", "--pull=never", "--network=none", "--userns=keep-id",
           "--cap-drop=all", "--security-opt=no-new-privileges",
           "-v", f"{directory}:/fixture:{mode},z",
           "--entrypoint=/usr/lib/jellyfin-ffmpeg/ffmpeg", unit("jellyfin")["Image"],
           "-nostdin", "-v", "error", "-xerror", *args)


def exercise(root, stack):
    bridge = "test-" + uuid.uuid4().hex[:12]
    podman("network", "create", "--internal", bridge)
    stack.callback(podman, "network", "rm", bridge)
    password = secrets.token_urlsafe(24)
    setup = runpy.run_path(str(ROOT / "lib/media-setup.py"))
    managers = []
    for app in APPS:
        spec = unit(app)
        image = spec["Image"]
        assert "@sha256:" in image and spec["Network"] == "media-apps.network"
        name = bridge + "-" + app
        config = root / app
        config.mkdir(mode=0o700)
        if app in ("qbittorrent", "bazarr"):
            path = config / ("qBittorrent/qBittorrent.conf" if app == "qbittorrent" else "config/config.yaml")
            path.parent.mkdir()
            with patch.object(getpass, "getpass", return_value=password), patch.object(sys.stdin, "isatty", return_value=True):
                if app == "bazarr":
                    path.write_text(runpy.run_path(str(ROOT / "lib/subtitle-setup.py"))["config"](password.encode()))
                else:
                    path.write_text(setup["initial_config"](app))
        mount = "/app/config" if app == "jellyseerr" else "/config"
        options = ["--userns=" + spec["UserNS"], "--user=" + spec["User"],
                   "--cap-drop=all", "--security-opt=no-new-privileges", "--log-driver=none",
                   "-v", f"{config}:{mount}:Z"]
        for key, flag in (("Entrypoint", "--entrypoint"), ("Environment", "--env"), ("WorkingDir", "--workdir")):
            if key in spec:
                options.extend((flag, spec[key]))
        for category in ("movies", "tv"):
            library = root / "media" / category
            source = root / "downloads/complete" / category
            library.mkdir(parents=True, exist_ok=True)
            source.mkdir(parents=True, exist_ok=True)
            if app == "bazarr" or app == {"movies": "radarr", "tv": "sonarr"}[category]:
                options += ["-v", f"{library}:/media/{category}:rw,z"]
                if app != "bazarr":
                    options += ["-v", f"{source}:/downloads/complete/{category}:ro,z"]
        if app == "qbittorrent":
            (root / "downloads/incomplete").mkdir()
            for stage in ("incomplete", "complete"):
                options += ["-v", f"{root}/downloads/{stage}:/downloads/{stage}:rw,z"]
        podman("run", "-d", "--rm", "--pull=never", "--name", name, "--network", bridge,
               "--health-cmd", spec["HealthCmd"], "--health-interval=30s",
               "--network-alias", app, *options, image, *shlex.split(spec.get("Exec", "")))
        stack.callback(stop, name)
        wait_ready(name, spec["HealthCmd"])
        podman("healthcheck", "run", name)
        assert podman("inspect", "--format", "{{.State.Health.Status}}", name).stdout.strip() == "healthy"
        assert not podman("port", name).stdout.strip()
        port = spec["PublishPort"].split(":")[-1]
        base = "http://127.0.0.1:" + port
        if app in ("radarr", "sonarr"):
            managers.append((name, base, config))
        if app in ("bazarr", "qbittorrent"):
            route = "/" if app == "bazarr" else "/api/v2/app/version"
            code = podman("exec", name, "curl", "-so", "/dev/null", "-w", "%{http_code}", base + route)
            assert code.stdout in ("401", "403")
        print(app, "ready, no host port", flush=True)
    for manager in managers:
        verify_manager(manager, password)
        print(manager[0], "authenticated client test passed; connection not saved", flush=True)
    imported_source, imported_destination = verify_native_radarr_import(managers[0], root, stack)
    ffmpeg(imported_destination.parent, False, "-i", "/fixture/" + imported_destination.name,
           "-f", "null", "-")
    print("Verified Radarr native copy import, retained source and mapped destination ownership", flush=True)
    source = root / "downloads/complete/movies/fixture"
    destination = root / "media/movies/fixture"
    assert os.stat(source.parent).st_dev == os.stat(destination.parent).st_dev
    subtitle = destination.with_suffix(".srt")
    subtitle.write_text("synthetic subtitle")
    ffmpeg(source.parent, True, "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=24",
           "-t", "2", "-c:v", "mpeg4", "-f", "matroska", "/fixture/fixture")
    worker = managers[0][0]
    podman("exec", worker, "sh", "-ec", """
        s=/downloads/complete/movies/fixture
        d=/media/movies/fixture
        # BusyBox test -w can report success on a read-only bind. Try a write.
        if touch /downloads/complete/movies/write-probe 2>/dev/null; then exit 1; fi
        test ! -e /media/tv
        # The source and destination are separate bind mounts. Even if their
        # host directories share a filesystem, the app cannot rely on links.
        if ln "$s" "$d.hardlink-probe" 2>/dev/null; then rm -f "$d.hardlink-probe"; exit 1; fi
        test ! -e "$d.hardlink-probe"
        head -c 512 "$s" > "$d.part"
        if cmp -s "$s" "$d.part"; then exit 1; fi
        test ! -e "$d"
        cp "$s" "$d.part"
        cmp "$s" "$d.part"
        mv "$d.part" "$d"
    """)
    assert source.read_bytes() == destination.read_bytes()
    assert destination.stat().st_uid == os.getuid()
    assert destination.stat().st_gid == os.getgid()
    assert subtitle.read_text() == "synthetic subtitle"
    ffmpeg(destination.parent, False, "-i", "/fixture/fixture", "-f", "null", "-")
    verify_cross_filesystem_copy(root, source, stack, unit("radarr")["Image"])
    assert imported_source.is_file()
    print("Verified mapped UID/GID, read-only input, no hardlink across separate mounts, filesystem copy fallback, retained source and subtitle, Jellyfin FFmpeg decode")


def verify_cross_filesystem_copy(root, source, stack, image):
    tmpfs = Path("/dev/shm")
    if not tmpfs.is_dir() or not os.access(tmpfs, os.W_OK):
        raise RuntimeError("/dev/shm is not a writable disposable filesystem for the cross-filesystem copy test")
    destination_root = Path(tempfile.mkdtemp(prefix="dominara-media-copy-", dir=tmpfs))
    stack.callback(shutil.rmtree, destination_root, ignore_errors=True)
    source_file = root / "downloads/complete/movies/cross-filesystem.mkv"
    source_file.write_bytes(source.read_bytes())
    if os.stat(source_file).st_dev == os.stat(destination_root).st_dev:
        raise RuntimeError("test source and /dev/shm are on the same filesystem; cannot verify cross-filesystem fallback")
    destination = destination_root / "cross-filesystem.mkv"
    script = """set -eu
if ln /source/cross-filesystem.mkv /output/link-probe 2>/dev/null; then rm -f /output/link-probe; exit 1; fi
cp /source/cross-filesystem.mkv /output/cross-filesystem.mkv.part
cmp /source/cross-filesystem.mkv /output/cross-filesystem.mkv.part
mv /output/cross-filesystem.mkv.part /output/cross-filesystem.mkv
cmp /source/cross-filesystem.mkv /output/cross-filesystem.mkv
test -f /source/cross-filesystem.mkv
"""
    podman("run", "--rm", "--pull=never", "--network=none",
           "--userns=keep-id:uid=1000,gid=1000", "--user=1000:1000",
           "--cap-drop=all", "--security-opt=no-new-privileges",
           "-v", f"{source_file.parent}:/source:ro,z",
           "-v", f"{destination_root}:/output:rw,z",
           "--entrypoint=/bin/sh", image, "-ec", script)
    assert source_file.read_bytes() == destination.read_bytes()
    assert destination.stat().st_uid == os.getuid()
    assert destination.stat().st_gid == os.getgid()


if __name__ == "__main__":
    if sys.argv[1:] != ["--disposable-vm"] or not __debug__ or os.getuid() == 0:
        sys.exit("Run only as a regular user on a disposable VM: python3 tests/media-integration.py --disposable-vm")
    os.umask(0o077)
    with tempfile.TemporaryDirectory(dir=Path.home()) as tmp, contextlib.ExitStack() as stack:
        exercise(Path(tmp), stack)
