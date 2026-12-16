#!/usr/bin/env bash
# Focused AI checks: approved model import and GPU drop-in safety.
. "$(dirname "$0")/lib.sh"

setup_model_tests() {
  stub curl 'out=""; while [ "$#" -gt 0 ]; do if [ "$1" = --output ]; then shift; out="$1"; fi; shift; done; printf "mock-model" > "$out"'
  # Consume the checksum line like the real command; otherwise the writer
  # can receive SIGPIPE under pipefail before the stub returns success.
  stub sha256sum 'cat >/dev/null; exit "${CHECKSUM_RC:-0}"'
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
  assert_file_has "$HOME/homeserver/appdata/ai-config/code/active-model" "qwen3-4b-q4km"
}

test_model_catalog_lists_more_than_one_pinned_model() {
  setup_model_tests
  run bash "$REPO/scripts/ai-model.sh" list
  assert_rc 0; assert_out "qwen3-4b-q4km"; assert_out "qwen3.5-9b-q4km"; assert_out "Qwen3.5-9B-Q4_K_M.gguf"
}

test_model_install_can_select_a_different_catalog_model_and_makes_it_active() {
  setup_model_tests
  run_pty --expect 'Download and install this model.*=>y' -- bash "$REPO/scripts/ai-model.sh" install qwen3.5-9b-q4km
  assert_rc 0; assert_out "Imported qwen3.5-9b-q4km into the local runtime."
  assert_called 'https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/3885219b6810b007914f3a7950a8d1b469d598a5/Qwen3.5-9B-Q4_K_M.gguf'
  assert_file "$HOME/homeserver/appdata/ai/models/Qwen3.5-9B-Q4_K_M.gguf"
  assert_file_has "$HOME/homeserver/appdata/ai/models/Modelfile" "FROM /root/.ollama/Qwen3.5-9B-Q4_K_M.gguf"
  assert_called 'ollama create qwen3.5-9b-q4km'
  assert_file_has "$HOME/homeserver/appdata/ai-config/code/active-model" "qwen3.5-9b-q4km"
}

test_model_use_switches_the_active_model_to_an_installed_one() {
  setup_model_tests
  stub podman 'case "$*" in
    "container exists ai-runtime") exit 0 ;;
    *inspect*) echo true ;;
    "exec ai-runtime ollama list") printf "NAME ID SIZE MODIFIED\nqwen3.5-9b-q4km abc 6 GB now\n" ;;
    *) exit 0 ;;
  esac'
  run bash "$REPO/scripts/ai-model.sh" use qwen3.5-9b-q4km
  assert_rc 0; assert_out "Active model: qwen3.5-9b-q4km"
  assert_file_has "$HOME/homeserver/appdata/ai-config/code/active-model" "qwen3.5-9b-q4km"
  run bash "$REPO/scripts/ai-model.sh" use qwen3-8b-q4km
  assert_rc 1; assert_err "not installed in the runtime"
}

test_an_unknown_ollama_model_is_refused_before_any_download() {
  setup_model_tests
  stub curl 'exit 22'
  run bash "$REPO/scripts/ai-model.sh" install no-such-model
  assert_rc 1; assert_err "Could not find no-such-model in the Ollama library"
  assert_called 'registry\.ollama\.ai/v2/library/no-such-model/manifests/latest'
  assert_not_called '^podman'; assert_no_file "$HOME/homeserver/appdata/ai-config/code/active-model"
  run bash "$REPO/scripts/ai-model.sh" install 'Bad!Name'
  assert_rc 2; assert_err "Unknown model: Bad!Name"
}

test_the_model_catalog_is_well_formed_and_every_entry_is_complete() {
  local bad
  bad="$(awk -F'|' '
    /^[[:space:]]*$/ || /^#/ { next }
    {
      if (NF != 10) { print "line " NR ": expected 10 fields, got " NF; next }
      if ($1 !~ /^[A-Za-z0-9][A-Za-z0-9._:-]*$/) print "line " NR ": bad id " $1
      if (seen[$1]++) print "line " NR ": duplicate id " $1
      if ($2 == "" || $3 == "" || $5 == "" || $9 == "" || $10 == "") print "line " NR ": empty field"
      if ($4 !~ /^[0-9a-f]{40}$/) print "line " NR ": revision is not a 40-character commit"
      if ($6 !~ /^[0-9a-f]{64}$/) print "line " NR ": sha256 is not 64 lowercase hex"
      if ($7 !~ /^[0-9]+$/) print "line " NR ": minimum free MB is not a whole number"
    }
    END { if (NR == 0) print "catalog is empty" }
  ' "$REPO/modules/ai-server/models.conf")"
  assert_eq "" "$bad" "model catalog problems"
  grep -q '^qwen3.5-9b-q4km|' "$REPO/modules/ai-server/models.conf" || _fail "catalog lost qwen3.5-9b-q4km"
}

test_live_list_shows_current_ollama_and_hugging_face_models() {
  setup_model_tests
  mkdir -p "$SB/fixtures"
  cat > "$SB/fixtures/ollama.html" <<'HTML'
<ul>
<li class="row">
  <a href="/library/llama3.2" class="group">
    <h2>llama3.2</h2>
    <p class="mb-3 break-words text-sm">Meta's Llama 3.2 goes small with 1B and 3B models.</p>
    <span class="bg-indigo-50 text-blue-600">tools</span>
    <span class="bg-[#ddf4ff] text-blue-600">1b</span>
    <span class="bg-[#ddf4ff] text-blue-600">3b</span>
  </a>
</li>
</ul>
HTML
  cat > "$SB/fixtures/hf.json" <<'JSON'
[
  {"modelId": "owner/Model-GGUF", "downloads": 1234567, "pipeline_tag": "text-generation", "gated": false, "tags": ["gguf", "license:apache-2.0"]},
  {"id": "owner/Gated-GGUF", "downloads": 2500, "pipeline_tag": "text-generation", "gated": "manual", "tags": ["gguf", "license:mit"]}
]
JSON
  stub podman 'case "$*" in
    "container exists ai-runtime") exit 0 ;;
    *inspect*) echo true ;;
    "exec ai-runtime ollama list") printf "NAME ID SIZE MODIFIED\nllama3.2:1b abc 2 GB now\n" ;;
    *) exit 0 ;;
  esac'
  stub curl 'out=""; url=""; while [ "$#" -gt 0 ]; do case "$1" in --output) shift; out="$1" ;; http*) url="$1" ;; esac; shift; done
    case "$url" in
      *"ollama.com/search?q=llama3.2"*) cp "$SB/fixtures/ollama.html" "$out" ;;
      *"huggingface.co/api/models?search=llama3.2"*) cp "$SB/fixtures/hf.json" "$out" ;;
      *) exit 22 ;;
    esac'
  run bash "$REPO/scripts/ai-model.sh" list llama3.2
  assert_rc 0; assert_out "Available now from Ollama library (live, ollama.com):"
  assert_out "llama3.2 — Meta's Llama 3.2 goes small with 1B and 3B models. [installed]"
  assert_out "capabilities: tools; tags: 1b, 3b"
  assert_out "exec ai-server install llama3.2:<tag>"
  assert_out "Available now from Hugging Face (live, GGUF models by downloads):"
  assert_out "owner/Model-GGUF — 1.2M downloads; licence: apache-2.0; task: text-generation"
  assert_out "exec ai-server install owner/Model-GGUF"
  assert_out "owner/Gated-GGUF — 2.5K downloads; licence: mit; task: text-generation [gated]"
  assert_called 'ollama\.com/search\?q=llama3\.2'
  assert_called 'huggingface\.co/api/models\?search=llama3\.2&filter=gguf'
}

test_live_list_failures_are_reported_and_do_not_hide_the_catalog() {
  setup_model_tests
  stub curl 'exit 22'
  run bash "$REPO/scripts/ai-model.sh" list
  assert_rc 0; assert_out "Local model catalog"; assert_out "qwen3.5-9b-q4km"
  assert_out "Ollama library (live): unavailable right now"
  assert_out "Hugging Face (live): unavailable right now"
  assert_out "Installed in the runtime:"
}

test_offline_list_contacts_nothing() {
  setup_model_tests
  run bash "$REPO/scripts/ai-model.sh" list --offline
  assert_rc 0; assert_out "Local model catalog"; assert_out "qwen3.5-9b-q4km"
  assert_out "Live model sources skipped (--offline)."
  assert_not_out "Available now from"
  assert_not_called '^curl'
}

test_live_ollama_install_pulls_and_activates_the_selected_tag() {
  setup_model_tests
  stub curl 'out=""; while [ "$#" -gt 0 ]; do case "$1" in --output) shift; out="$1" ;; esac; shift; done
    printf "{\"config\":{\"size\":177,\"digest\":\"sha256:config\"},\"layers\":[{\"size\":900}]}" > "$out"'
  stub podman 'case "$*" in
    "container exists ai-runtime") exit 0 ;;
    *inspect*) echo true ;;
    "exec ai-runtime ollama list") printf "NAME ID SIZE MODIFIED\nqwen3.5:9b abc 6 GB now\n" ;;
    *) exit 0 ;;
  esac'
  run_pty --expect 'Download and install this model.*=>y' -- bash "$REPO/scripts/ai-model.sh" install qwen3.5:9b
  assert_rc 0
  assert_out "Model: qwen3.5:9b (Ollama library)"
  assert_out "Manifest layers: 1; digest: sha256:config"
  assert_out "Pulled qwen3.5:9b into the local runtime."
  assert_out "Active model: qwen3.5:9b"
  assert_file_has "$HOME/homeserver/appdata/ai-config/code/active-model" "qwen3.5:9b"
  assert_called 'https://registry\.ollama\.ai/v2/library/qwen3\.5/manifests/9b'
  assert_called 'podman run --rm --pull=never'
  assert_called 'OLLAMA_NO_CLOUD=1'
  assert_called 'docker\.io/ollama/ollama:0\.40\.22'
  assert_called 'sh qwen3\.5:9b'
  assert_not_called 'ollama create'
}

test_live_hugging_face_install_pins_resolves_verifies_and_activates() {
  setup_model_tests
  mkdir -p "$SB/fixtures"
  local rev="1111111111111111111111111111111111111111"
  local sha="cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
  cat > "$SB/fixtures/model.json" <<JSON
{"id":"owner/repo","sha":"$rev","gated":false,"cardData":{"license":"apache-2.0"},"tags":["gguf","license:apache-2.0"]}
JSON
  cat > "$SB/fixtures/tree.json" <<JSON
[
  {"path":"mmproj-vision.gguf","size":100,"lfs":{"oid":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}},
  {"path":"model-00001-of-00002.gguf","size":100,"lfs":{"oid":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}},
  {"path":"Model-Q4_K_M.gguf","size":4096,"lfs":{"oid":"$sha"}}
]
JSON
  stub curl 'out=""; url=""; while [ "$#" -gt 0 ]; do case "$1" in --output) shift; out="$1" ;; http*) url="$1" ;; esac; shift; done
    case "$url" in
      "https://huggingface.co/api/models/owner/repo") cp "$SB/fixtures/model.json" "$out" ;;
      "https://huggingface.co/api/models/owner/repo/tree/'"$rev"'?recursive=true") cp "$SB/fixtures/tree.json" "$out" ;;
      "https://huggingface.co/owner/repo/resolve/'"$rev"'/Model-Q4_K_M.gguf?download=true") printf "mock-model" > "$out" ;;
      *) exit 22 ;;
    esac'
  run_pty --expect 'Download and install this model.*=>y' -- bash "$REPO/scripts/ai-model.sh" install owner/repo
  assert_rc 0
  assert_out "Revision: $rev (pinned from current main at install)"
  assert_out "Imported hf-owner-model-q4_k_m into the local runtime."
  assert_out "Active model: hf-owner-model-q4_k_m"
  assert_file "$HOME/homeserver/appdata/ai/models/owner-Model-Q4_K_M.gguf"
  assert_mode "$HOME/homeserver/appdata/ai/models/owner-Model-Q4_K_M.gguf" 600
  assert_file_has "$HOME/homeserver/appdata/ai/models/Modelfile" "FROM /root/.ollama/owner-Model-Q4_K_M.gguf"
  assert_file_has "$HOME/homeserver/appdata/ai-config/code/active-model" "hf-owner-model-q4_k_m"
  assert_called "resolve/$rev/Model-Q4_K_M\.gguf"
  assert_called 'sha256sum --check --status'
  assert_called 'ollama create hf-owner-model-q4_k_m'
}

test_live_install_refuses_unsafe_references_and_unverifiable_files() {
  setup_model_tests
  run bash "$REPO/scripts/ai-model.sh" install owner/repo/../evil.gguf
  assert_rc 2; assert_err "not a safe Hugging Face model reference"; assert_not_called '^curl'
  require_cmd python3 || return 0
  mkdir -p "$SB/fixtures"
  printf '{"sha":"1111111111111111111111111111111111111111","gated":false,"tags":[]}\n' > "$SB/fixtures/model.json"
  printf '[{"path":"model-Q4_K_M.gguf","size":4096}]\n' > "$SB/fixtures/tree.json"
  run python3 "$REPO/scripts/ai-live.py" hf-resolve "$SB/fixtures/model.json" "$SB/fixtures/tree.json" owner/repo
  assert_rc 1; assert_err "no LFS SHA-256 digest"
  printf '[{"path":"model-00001-of-00002.gguf","size":4096,"lfs":{"oid":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"}}]\n' > "$SB/fixtures/tree.json"
  run python3 "$REPO/scripts/ai-live.py" hf-resolve "$SB/fixtures/model.json" "$SB/fixtures/tree.json" owner/repo
  assert_rc 1; assert_err "No single-file GGUF file"
}

test_a_live_hugging_face_file_with_an_unsafe_name_is_refused_before_any_download() {
  require_cmd python3 || return 0
  mkdir -p "$SB/fixtures"
  printf '{"sha":"1111111111111111111111111111111111111111","gated":false,"tags":[]}\n' > "$SB/fixtures/model.json"
  printf '[{"path":"bad path.gguf","size":4096,"lfs":{"oid":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"}}]\n' > "$SB/fixtures/tree.json"
  run python3 "$REPO/scripts/ai-live.py" hf-resolve "$SB/fixtures/model.json" "$SB/fixtures/tree.json" owner/repo
  assert_rc 1; assert_err "not a safe GGUF path"; assert_err "bad path.gguf"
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
import http.client, importlib.util, json, os, sys, threading
from http.server import ThreadingHTTPServer

spec = importlib.util.spec_from_file_location("ai_config_server", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

active_file = sys.argv[2]
catalog = sys.argv[3]
mod.ACTIVE_FILE = active_file
mod.CATALOG = catalog
assert mod.ConfigServer.server_version == "AIConfig/1"
assert mod.active_model_id() == "qwen3-4b-q4km"
with open(active_file, "w", encoding="utf-8") as handle:
    handle.write("../bad model\n")
assert mod.active_model_id() == "qwen3-4b-q4km"
assert mod.hostname_of("192.0.2.10:11435") == "192.0.2.10"
assert mod.hostname_of("[fd00::1]:11435") == "[fd00::1]"
assert mod.hostname_of("gamingrig.lan.") == "gamingrig.lan"
for bad in ["", "evil.example/path", "user@host", "host name", "2001:db8::1",
            "-evil..com", "a..b", "host:0", "host:99999", "x" * 64 + ".lan"]:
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
    assert config["model"] == "ollama/qwen3-4b-q4km"
    provider = config["providers"]["ollama"]
    assert provider["settings"]["baseURL"] == "http://gamingrig.lan:11434/v1"
    model = provider["models"]["qwen3-4b-q4km"]
    assert model["name"] == "Qwen3-4B Q4_K_M GGUF"
    assert model["body"] == {"reasoning_effort": "none"}
    assert model["capabilities"] == {
        "tools": True,
        "input": ["text"],
        "output": ["text"],
        "reasoning": {"supported": False},
    }
    assert model["limit"] == {"context": 32768, "output": 4096}

    with open(active_file, "w", encoding="utf-8") as handle:
        handle.write("qwen3.5-9b-q4km\n")
    status, _, body = get("/opencode.json", "gamingrig.lan:11435")
    assert status == 200
    switched = json.loads(body)
    assert switched["model"] == "ollama/qwen3.5-9b-q4km"
    model = switched["providers"]["ollama"]["models"]["qwen3.5-9b-q4km"]
    assert model["name"] == "Qwen3.5-9B Q4_K_M GGUF"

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

# a catalog the container does not have yet must not stop the endpoint: the model keeps its own name
mod.CATALOG = os.path.join(os.path.dirname(active_file), "missing-models.conf")
assert mod.model_names() == {}

print("OK")
PY
  run python3 -I "$SB/check-config.py" "$REPO/services/ai-config/server.py" "$SB/active-model" "$REPO/modules/ai-server/models.conf"
  assert_rc 0 "ai-config server check"; assert_out "OK"
}

run_tests "$@"
