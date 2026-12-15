#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

client() { run bash "$REPO/scripts/dominara" exec ai-client "$@"; }
setup() {
  # Run the actual in-container Python with fake HTTP responses, including DNS
  # failure after a successful frontend probe.
  cat > "$SB/sitecustomize.py" <<'PY'
import io, os, urllib.request
def fake(url, timeout):
    if url.endswith("/ready") and not os.getenv("FAIL_READY"):
        return io.BytesIO(b'{"status":true}')
    if url == "http://other:11434/api/tags" and not os.getenv("FAIL_BACKEND"):
        return io.BytesIO(b'{"models":[{"name":"demo:latest"}]}')
    raise OSError()
urllib.request.urlopen = fake
PY
  export OLLAMA_BASE_URL=http://other:11434/
  stub podman 'shift 3; PYTHONPATH="$SB" exec "$@"'
}
test_remote_backend_checked_from_client() {
  setup
  client backend; assert_rc 0; assert_out http://other:11434
  client models; assert_rc 0; assert_out demo:latest
  assert_called 'podman exec -i ai-client python3 - models'
  export FAIL_BACKEND=1
  client check; assert_rc 1; assert_out "Open WebUI: healthy"; assert_err "Ollama backend"
  unset FAIL_BACKEND
  export FAIL_READY=1
  client check; assert_rc 1; assert_err "Open WebUI"; assert_not_out "backend:"
  unset FAIL_READY
  client check; assert_rc 0; assert_out "1 models"
}
test_storage_and_validation() {
  stub podman
  client storage; assert_rc 0; assert_called 'unshare du -sh .*ai-client/data'
  client check extra; assert_rc 2; assert_not_called 'exec -i'
}
run_tests "$@"
