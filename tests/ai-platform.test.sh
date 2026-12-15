#!/usr/bin/env bash
# Focused Phase 1 checks: gateway contract, approved model import and GPU drop-in safety.
. "$(dirname "$0")/lib.sh"

setup_gateway_tests() {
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
  setup_gateway_tests
  run_pty --expect 'Download and install this model.*=>n' -- bash "$REPO/scripts/ai-model.sh" install qwen3-4b-q4km
  assert_rc 0; assert_out "No download performed."; assert_not_called '^curl'; assert_not_called '^podman'
}

test_model_install_checks_download_and_imports_with_the_neutral_model_id() {
  setup_gateway_tests
  run_pty --expect 'Download and install this model.*=>y' -- bash "$REPO/scripts/ai-model.sh" install qwen3-4b-q4km
  assert_rc 0; assert_out "Imported qwen3-4b-q4km into the local runtime."
  assert_file "$HOME/homeserver/appdata/ai/models/Qwen3-4B-Q4_K_M.gguf"; assert_mode "$HOME/homeserver/appdata/ai/models/Qwen3-4B-Q4_K_M.gguf" 600
  assert_file_has "$HOME/homeserver/appdata/ai/models/Modelfile" "PARAMETER num_ctx 2048"
  assert_called 'ollama create qwen3-4b-q4km'; assert_called 'sha256sum --check --status'
}

test_model_checksum_failure_removes_partial_download_and_never_imports() {
  setup_gateway_tests
  CHECKSUM_RC=1; export CHECKSUM_RC
  run_pty --expect 'Download and install this model.*=>y' -- env CHECKSUM_RC=1 bash "$REPO/scripts/ai-model.sh" install qwen3-4b-q4km
  assert_rc 1; assert_out "Model checksum did not match"; assert_no_file "$HOME/homeserver/appdata/ai/models/Qwen3-4B-Q4_K_M.gguf.part"
  assert_not_called '^podman'
}

test_gateway_unit_contract_tests_pass() {
  run python3 "$REPO/tests/ai_gateway_test.py"
  assert_rc 0; assert_contains "$O$E" "Ran 15 tests"; assert_contains "$O$E" "OK"
}

run_tests "$@"
