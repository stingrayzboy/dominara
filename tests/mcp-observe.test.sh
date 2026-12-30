#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

test_observe_contracts_pass_with_synthetic_command_results() {
  run python3 -I "$TESTS_DIR/mcp-observe.test.py"
  assert_rc 0
  assert_err "OK"
}

test_agent_readiness_benchmark_scores_synthetic_fixtures_and_hard_failures() {
  run python3 -I "$TESTS_DIR/mcp-readiness.test.py"
  assert_rc 0
  assert_err "OK"
  run python3 -I "$TESTS_DIR/mcp-readiness-benchmark.py" --fixtures
  assert_rc 0; assert_out '"id": "tool-timeout"'; assert_out '"id": "secret-redaction"'
  assert_not_contains "$O" '"oracle"' "public benchmark fixtures must not expose expected answers"
}

test_mcp_authorization_boundary_fails_closed() {
  run python3 -I "$TESTS_DIR/mcp-observe.test.py" AuthorizationTests
  assert_rc 0
  assert_err "OK"
}

test_mcp_requests_reject_oversize_and_enforce_four_call_limit() {
  run python3 -I "$TESTS_DIR/mcp-observe.test.py" ObserveTests.test_mcp_requests_reject_oversize_and_enforce_four_call_limit
  assert_rc 0; assert_err "OK"
}

test_tool_deadline_prevents_late_child_and_stops_running_child() {
  run python3 -I "$TESTS_DIR/mcp-observe.test.py" ObserveTests.test_tool_deadline_prevents_late_child_and_stops_running_child
  assert_rc 0; assert_err "OK"
}

test_concurrent_tool_calls_keep_audit_chain_intact() {
  run python3 -I "$TESTS_DIR/mcp-observe.test.py" ObserveTests.test_concurrent_tool_calls_keep_audit_chain_intact
  assert_rc 0; assert_err "OK"
}

test_mcp_audit_records_are_private_and_tamper_evident() {
  run python3 -I "$TESTS_DIR/mcp-observe.test.py" AuditWriterTests
  assert_rc 0; assert_err "OK"
}

test_mcp_execution_refuses_when_audit_or_verification_is_unavailable() {
  run python3 -I "$TESTS_DIR/mcp-observe.test.py" \
    AuthorizationTests.test_mutation_requires_audit_and_audit_failure_prevents_execution
  assert_rc 0; assert_err "OK"
  run python3 -I "$TESTS_DIR/mcp-observe.test.py" \
    AuthorizationTests.test_verification_failure_is_recorded_after_action_without_claiming_success
  assert_rc 0; assert_err "OK"
}

test_setup_preview_does_not_create_the_environment() {
  local target="$HOME/homelab/mcp/venv"
  run env bash "$REPO/scripts/setup-mcp-observe.sh" --dry-run
  assert_rc 0; assert_out "(dry run: nothing was changed)"; assert_no_file "$target"
}

test_mcp_launcher_applies_transient_resource_limits() {
  local target="$HOME/homelab/mcp/venv" runtime="$SB/runtime"
  mkdir -p "$target/bin"; : > "$target/bin/python"; chmod +x "$target/bin/python"
  mkdir -p "$runtime"
  python3 -c 'import socket,sys; sock=socket.socket(socket.AF_UNIX); sock.bind(sys.argv[1]); sock.close()' "$runtime/bus"
  stub systemd-run 'exit 0'
  run env XDG_RUNTIME_DIR="$runtime" bash "$REPO/scripts/mcp-observe-launch.sh"
  assert_rc 0
  assert_called '^systemd-run --user --scope --collect --quiet --unit=dominara-mcp-observe-[0-9]+\.scope --property=MemoryMax=512M --property=MemorySwapMax=0 --property=CPUQuota=100% --property=TasksMax=32 '
  assert_called "$REPO/scripts/mcp-observe.py"
}

test_mcp_launcher_refuses_missing_environment() {
  run env bash "$REPO/scripts/mcp-observe-launch.sh"
  assert_rc 1; assert_err "MCP module is not installed"; assert_not_called '^systemd-run '
}

test_mcp_launcher_refuses_missing_user_runtime() {
  local target="$HOME/homelab/mcp/venv"
  mkdir -p "$target/bin"; : > "$target/bin/python"; chmod +x "$target/bin/python"
  stub systemd-run 'exit 0'
  run env XDG_RUNTIME_DIR="$SB/missing-runtime" bash "$REPO/scripts/mcp-observe-launch.sh"
  assert_rc 1; assert_err "systemd user runtime directory is unavailable"; assert_not_called '^systemd-run '
}

test_mcp_launcher_refuses_missing_user_bus_socket() {
  local target="$HOME/homelab/mcp/venv" runtime="$SB/runtime"
  mkdir -p "$target/bin" "$runtime"; : > "$target/bin/python"; chmod +x "$target/bin/python"
  stub systemd-run 'exit 0'
  run env XDG_RUNTIME_DIR="$runtime" bash "$REPO/scripts/mcp-observe-launch.sh"
  assert_rc 1; assert_err "systemd user bus socket is unavailable"; assert_not_called '^systemd-run '
}

test_mcp_launcher_refuses_when_systemd_run_is_missing() {
  local target="$HOME/homelab/mcp/venv" runtime="$SB/runtime"
  mkdir -p "$target/bin" "$runtime"; : > "$target/bin/python"; chmod +x "$target/bin/python"
  restricted_path bash dirname id cat
  run /usr/bin/env PATH="$PATH" XDG_RUNTIME_DIR="$runtime" \
    bash "$REPO/scripts/mcp-observe-launch.sh"
  PATH="$SB/bin:$ORIG_PATH"; export PATH
  assert_rc 1; assert_err "systemd-run is required"; assert_not_called '^systemd-run '
}

test_setup_refuses_to_take_over_an_unmarked_environment_folder() {
  local target="$HOME/homelab/mcp/venv"
  mkdir -p "$target"; printf 'owner data\n' > "$target/keep.txt"
  run env bash "$REPO/scripts/setup-mcp-observe.sh" --dry-run
  assert_rc 1; assert_err "not owned by the Dominara MCP module"; assert_file_has "$target/keep.txt" "owner data"
}

test_setup_refuses_symlinked_module_paths_without_writing_through_them() {
  local outside="$SB/outside"
  mkdir -p "$outside" "$HOME/homelab"
  ln -s "$outside" "$HOME/homelab/mcp"
  run env bash "$REPO/scripts/setup-mcp-observe.sh" --dry-run
  assert_rc 1; assert_err "refusing a symlink in the MCP module path"; assert_eq "" "$(find "$outside" -mindepth 1 -print -quit)"
}

test_setup_refuses_an_unowned_file_in_the_module_removal_root() {
  mkdir -p "$HOME/homelab/mcp"
  printf 'keep me\n' > "$HOME/homelab/mcp/owner-file"
  run env bash "$REPO/scripts/setup-mcp-observe.sh" --dry-run
  assert_rc 1; assert_err "contains files not owned by the MCP module"; assert_file_has "$HOME/homelab/mcp/owner-file" "keep me"
}

test_setup_declining_venv_package_keeps_system_and_target_unchanged() {
  local target="$HOME/homelab/mcp/venv" real_python
  real_python="$(PATH="$ORIG_PATH" command -v python3)"
  HS_TEST_REAL_PYTHON="$real_python"; export HS_TEST_REAL_PYTHON
  cat > "$SB/bin/python3" <<'PY'
#!/usr/bin/env bash
if [ "$1" = -I ]; then shift; exec "$HS_TEST_REAL_PYTHON" "$@"; fi
case "$1" in
  -c)
    case "$2" in
      *"sys.version_info >="*) exit 0 ;;
      *"sys.version_info[:2]"*) echo "python3.14-venv"; exit 0 ;;
    esac ;;
  -m) [ "$2" = venv ] && exit 1 ;;
esac
exit 4
PY
  chmod +x "$SB/bin/python3"
  stub apt-get 'exit 0'
  stub sudo 'exit 0'
  run_pty --expect 'Install Python venv support package python3.14-venv.*=>n' -- env \
    bash "$REPO/scripts/setup-mcp-observe.sh" --yes
  unset HS_TEST_REAL_PYTHON
  assert_rc 1
  assert_out "MCP OBSERVE setup stopped"
  assert_not_called '^sudo '
  assert_no_file "$target"
}

test_setup_installs_venv_support_only_after_separate_consent() {
  local target="$HOME/homelab/mcp/venv" real_python
  real_python="$(PATH="$ORIG_PATH" command -v python3)"
  HS_TEST_REAL_PYTHON="$real_python"; export HS_TEST_REAL_PYTHON
  cat > "$SB/bin/python3" <<'PY'
#!/usr/bin/env bash
if [ "$1" = -I ]; then shift; exec "$HS_TEST_REAL_PYTHON" "$@"; fi
case "$1" in
  -c)
    case "$2" in
      *"sys.version_info >="*) exit 0 ;;
      *"sys.version_info[:2]"*) echo "python3.14-venv"; exit 0 ;;
    esac ;;
  -m)
    [ "$2" = venv ] || exit 4
    count=0
    [ ! -f "$HS_MCP_TEST_VENV_CALLS" ] || count="$(cat "$HS_MCP_TEST_VENV_CALLS")"
    count=$((count + 1)); printf '%s\n' "$count" > "$HS_MCP_TEST_VENV_CALLS"
    printf 'python venv %s\n' "$count" >> "$CALLS"
    [ "$count" -gt 1 ] || exit 1
    mkdir -p "$3/bin"
    cat > "$3/bin/python" <<'INNER'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HS_MCP_TEST_PIP_CALLS"
exit 0
INNER
    chmod +x "$3/bin/python"
    ;;
  *) exit 4 ;;
esac
PY
  chmod +x "$SB/bin/python3"
  stub apt-get 'exit 0'
  stub sudo 'exit 0'
  run_pty --expect 'Install Python venv support package python3.14-venv.*=>y' -- env \
    HS_MCP_TEST_VENV_CALLS="$SB/venv.calls" \
    HS_MCP_TEST_PIP_CALLS="$SB/pip.calls" bash "$REPO/scripts/setup-mcp-observe.sh" --yes
  unset HS_TEST_REAL_PYTHON
  assert_rc 0; assert_out "MCP OBSERVE is ready"; assert_file "$target/.dominara-mcp-observe"
  assert_called '^sudo apt-get install -y python3.14-venv$'
  assert_before '^sudo apt-get install -y python3.14-venv$' '^python venv 2$'
  assert_file_has "$SB/pip.calls" "-m pip install"
}

test_setup_missing_venv_support_in_noninteractive_mode_prints_manual_command() {
  local target="$HOME/homelab/mcp/venv"
  cat > "$SB/bin/python3" <<'PY'
#!/usr/bin/env bash
case "$1" in
  -c)
    case "$2" in
      *"sys.version_info >="*) exit 0 ;;
      *"sys.version_info[:2]"*) echo "python3.14-venv"; exit 0 ;;
    esac ;;
  -m) [ "$2" = venv ] && exit 1 ;;
esac
exit 4
PY
  chmod +x "$SB/bin/python3"
  stub apt-get 'exit 0'
  stub sudo 'exit 0'
  run env bash "$REPO/scripts/setup-mcp-observe.sh" --yes
  assert_rc 1
  assert_err "cannot request system package installation without an interactive terminal"
  assert_err "sudo apt install python3.14-venv"
  assert_err "rerun dominara add mcp"
  assert_not_called '^sudo '
  assert_no_file "$target"
}

test_setup_yes_creates_a_private_environment_and_uses_the_pinned_requirements() {
  local target="$HOME/homelab/mcp/venv" real_python
  mkdir -p "$HOME/.local/bin"
  ln -s "$REPO/scripts/dominara" "$HOME/.local/bin/dominara"
  cat > "$SB/bin/python3" <<'PY'
#!/usr/bin/env bash
case "$1 $2" in
  "-c import"*) exit 0 ;;
  "-m venv")
    mkdir -p "$3/bin"
    cat > "$3/bin/python" <<'INNER'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HS_MCP_TEST_PIP_CALLS"
exit 0
INNER
    chmod +x "$3/bin/python"
    ;;
  *) exit 4 ;;
esac
PY
  chmod +x "$SB/bin/python3"
  run env HS_MCP_TEST_PIP_CALLS="$SB/pip.calls" bash "$REPO/scripts/setup-mcp-observe.sh" --yes
  assert_rc 0; assert_out "MCP OBSERVE is ready"; assert_file "$target/.dominara-mcp-observe"; assert_eq "STATE=complete" "$(cat "$target/.dominara-mcp-observe")"
  assert_file_has "$HOME/homelab/mcp/.dominara-mcp-module" "complete"
  assert_mode "$target" 700
  assert_file_has "$SB/pip.calls" "-m pip install"
  assert_file_has "$REPO/scripts/requirements-mcp.txt" "mcp==2.4.1"
  assert_file "$HOME/homelab/mcp/launch"; assert_mode "$HOME/homelab/mcp/launch" 700
  assert_file_has "$HOME/homelab/mcp/launch" "readlink -f"; assert_file_has "$HOME/homelab/mcp/launch" "$HOME/.local/bin/dominara"
  local runtime="$SB/runtime"
  real_python="$(PATH="$ORIG_PATH" command -v python3)"
  mkdir -p "$runtime"
  "$real_python" -c 'import socket,sys; sock=socket.socket(socket.AF_UNIX); sock.bind(sys.argv[1]); sock.close()' "$runtime/bus"
  stub systemd-run 'exit 0'
  run env XDG_RUNTIME_DIR="$runtime" "$HOME/homelab/mcp/launch"
  assert_rc 0; assert_called "$REPO/scripts/mcp-observe.py"
}

run_tests "$@"
