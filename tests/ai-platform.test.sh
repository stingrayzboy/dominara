#!/usr/bin/env bash
# Focused AI checks: approved model import and GPU drop-in safety.
. "$(dirname "$0")/lib.sh"

setup_model_tests() {
  stub curl 'out=""; while [ "$#" -gt 0 ]; do if [ "$1" = --output ]; then shift; out="$1"; fi; shift; done; printf "mock-model" > "$out"'
  stub sha256sum 'echo "sha256sum $*" >> "$CALLS"; exit "${CHECKSUM_RC:-0}"'
  stub df 'printf "Filesystem 1M-blocks Used Available Use%% Mounted on\n/dev/fake 999999 0 999999 0%% /\n"'
  stub podman 'case "$*" in "container exists ai-runtime") exit 0 ;; *inspect*) echo true ;; "exec"*) exit 0 ;; esac; exit 0'
}

setup_gpu() {
  stub nvidia-ctk 'echo nvidia.com/gpu=all'
  stub systemctl 'exit 0'
  XDG_CONFIG_HOME="$SB/config"; export XDG_CONFIG_HOME
  mkdir -p "$XDG_CONFIG_HOME/containers/systemd"
  : > "$XDG_CONFIG_HOME/containers/systemd/ai-runtime.container"
}

test_gpu_enable_refuses_a_dangling_dropin_symlink() {
  setup_gpu
  local dir="$XDG_CONFIG_HOME/containers/systemd/ai-runtime.container.d"
  mkdir -p "$dir"
  ln -s "$SB/escaped-file" "$dir/20-gpu-nvidia.conf"
  run env XDG_CONFIG_HOME="$XDG_CONFIG_HOME" bash "$REPO/scripts/ai-gpu.sh" enable
  assert_rc 1; assert_err "Refusing to follow a symbolic link in the GPU drop-in path"; assert_no_file "$SB/escaped-file"; assert_not_called '^systemctl'
}

test_gpu_enable_refuses_a_symlinked_dropin_directory() {
  setup_gpu
  mkdir -p "$SB/outside"
  ln -s "$SB/outside" "$XDG_CONFIG_HOME/containers/systemd/ai-runtime.container.d"
  run env XDG_CONFIG_HOME="$XDG_CONFIG_HOME" bash "$REPO/scripts/ai-gpu.sh" enable
  assert_rc 1; assert_err "symbolic link in the GPU drop-in path"; assert_eq "" "$(ls -A "$SB/outside")" "outside directory must stay empty"
}

test_gpu_enable_refuses_a_symlinked_containers_ancestor() {
  setup_gpu
  mkdir -p "$SB/outside"
  rm -rf "$XDG_CONFIG_HOME/containers"
  ln -s "$SB/outside" "$XDG_CONFIG_HOME/containers"
  run env XDG_CONFIG_HOME="$XDG_CONFIG_HOME" bash "$REPO/scripts/ai-gpu.sh" enable
  assert_rc 1; assert_err "symbolic link in the GPU drop-in path"; assert_eq "" "$(ls -A "$SB/outside")" "outside directory must stay empty"
}

test_gpu_enable_refuses_a_symlinked_xdg_config_home() {
  setup_gpu
  mv "$XDG_CONFIG_HOME" "$SB/real-config"
  ln -s "$SB/real-config" "$XDG_CONFIG_HOME"
  run env XDG_CONFIG_HOME="$XDG_CONFIG_HOME" bash "$REPO/scripts/ai-gpu.sh" enable
  assert_rc 1; assert_err "symbolic link in the GPU drop-in path"; assert_file "$SB/real-config/containers/systemd/ai-runtime.container"
}

test_model_install_declined_at_review_does_not_download_or_import() {
  setup_model_tests
  run_pty --expect 'Download and install this model.*=>n' -- bash "$REPO/scripts/ai-model.sh" install qwen3-4b-q4km
  assert_rc 0; assert_out "No download performed."; assert_not_called '^curl'; assert_not_called '^podman'
}

test_model_install_checks_download_and_imports_with_the_neutral_model_id() {
  setup_model_tests
  run_pty --expect 'Download and install this model.*=>y' -- bash "$REPO/scripts/ai-model.sh" install qwen3-4b-q4km
  assert_rc 0; assert_out "Imported qwen3-4b-q4km into the local runtime."
  assert_file "$HOME/homeserver/appdata/ai/models/Qwen3-4B-Q4_K_M.gguf"; assert_mode "$HOME/homeserver/appdata/ai/models/Qwen3-4B-Q4_K_M.gguf" 600
  assert_file_has "$HOME/homeserver/appdata/ai/models/Modelfile" "FROM /root/.ollama/Qwen3-4B-Q4_K_M.gguf"
  assert_file_lacks "$HOME/homeserver/appdata/ai/models/Modelfile" "num_ctx"
  assert_called 'ollama create qwen3-4b-q4km'; assert_called 'sha256sum --check --status'
}

test_model_checksum_failure_removes_partial_download_and_never_imports() {
  setup_model_tests
  CHECKSUM_RC=1; export CHECKSUM_RC
  run_pty --expect 'Download and install this model.*=>y' -- env CHECKSUM_RC=1 bash "$REPO/scripts/ai-model.sh" install qwen3-4b-q4km
  assert_rc 1; assert_out "Model checksum did not match"; assert_no_file "$HOME/homeserver/appdata/ai/models/Qwen3-4B-Q4_K_M.gguf.part"
  assert_not_called '^podman'
}

test_config_endpoint_serves_the_opencode_config_with_thinking_off() {
  require_cmd python3 || return 0
  cat > "$SB/check-config.py" <<'PY'
import http.client, importlib.util, json, sys, threading
from http.server import ThreadingHTTPServer

spec = importlib.util.spec_from_file_location("ai_config_server", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

assert mod.MODEL_ID == "qwen3-4b-q4km"
assert mod.hostname_of("192.0.2.10:11435") == "192.0.2.10"
assert mod.hostname_of("[fd00::1]:11435") == "[fd00::1]"
for bad in ["", "evil.example/path", "user@host", "host name", "2001:db8::1"]:
    try:
        mod.hostname_of(bad)
    except ValueError:
        pass
    else:
        raise AssertionError(f"accepted invalid Host header: {bad!r}")

server = ThreadingHTTPServer(("127.0.0.1", 0), mod.ConfigServer)
port = server.server_address[1]
threading.Thread(target=server.serve_forever, daemon=True).start()

def get(target, host=None):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    conn.request("GET", target, headers={} if host is None else {"Host": host})
    response = conn.getresponse()
    body = response.read()
    headers = {k.lower(): v for k, v in response.getheaders()}
    conn.close()
    return response.status, headers, body

try:
    status, _, body = get("/health")
    assert status == 200
    assert json.loads(body) == {"status": "ok"}

    status, _, body = get("/")
    assert status == 200 and b"/opencode.json" in body

    status, _, _ = get("/nope")
    assert status == 404

    status, headers, body = get("/opencode.json", "gamingrig.lan:11435")
    assert status == 200
    assert headers["content-type"].startswith("application/json")
    assert headers["cache-control"] == "no-store"
    assert headers["content-disposition"] == 'attachment; filename="opencode.json"'
    config = json.loads(body)
    assert config["$schema"] == "https://opencode.ai/config.json"
    provider = config["providers"]["ollama"]
    assert provider["settings"]["baseURL"] == "http://gamingrig.lan:11434/v1"
    model = provider["models"]["qwen3-4b-q4km"]
    assert model["body"] == {"reasoning_effort": "none"}
    assert model["capabilities"] == {
        "tools": True,
        "input": ["text"],
        "output": ["text"],
        "reasoning": {"supported": False},
    }
    assert model["limit"] == {"context": 32768, "output": 4096}

    status, _, body = get("/opencode.json", "[fd00::1]:11435")
    assert status == 200
    assert json.loads(body)["providers"]["ollama"]["settings"]["baseURL"] == "http://[fd00::1]:11434/v1"

    status, _, body = get("/opencode.json", "evil.example/path")
    assert status == 400
    assert json.loads(body) == {"error": "invalid Host header"}
    assert b"evil.example" not in body
finally:
    server.shutdown()
    server.server_close()

print("OK")
PY
  run python3 -I "$SB/check-config.py" "$REPO/services/ai-config/server.py"
  assert_rc 0 "ai-config server check"; assert_out "OK"
}

run_tests "$@"
