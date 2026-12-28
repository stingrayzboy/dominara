#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

test_observe_contracts_pass_with_synthetic_command_results() {
  run python3 -I "$TESTS_DIR/mcp-observe.test.py"
  assert_rc 0
  assert_err "OK"
}

test_setup_preview_does_not_create_the_environment() {
  local target="$SB/mcp-observe-env"
  run env HS_MCP_OBSERVE_ENV="$target" bash "$REPO/scripts/setup-mcp-observe.sh" --dry-run
  assert_rc 0; assert_out "(dry run: nothing was changed)"; assert_no_file "$target"
}

test_setup_refuses_to_take_over_an_unmarked_environment_folder() {
  local target="$SB/mcp-observe-env"
  mkdir -p "$target"; printf 'owner data\n' > "$target/keep.txt"
  run env HS_MCP_OBSERVE_ENV="$target" bash "$REPO/scripts/setup-mcp-observe.sh" --dry-run
  assert_rc 1; assert_err "not a Dominara MCP environment"; assert_file_has "$target/keep.txt" "owner data"
}

test_setup_explains_missing_venv_support_before_changing_the_target() {
  local target="$SB/mcp-observe-env"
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
  run env HS_MCP_OBSERVE_ENV="$target" bash "$REPO/scripts/setup-mcp-observe.sh" --yes
  assert_rc 1
  assert_err "Python venv support (ensurepip) is missing"
  assert_err "sudo apt install python3.14-venv"
  assert_no_file "$target"
}

test_setup_yes_creates_a_private_environment_and_uses_the_pinned_requirements() {
  local target="$SB/mcp-observe-env"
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
  run env HS_MCP_OBSERVE_ENV="$target" HS_MCP_TEST_PIP_CALLS="$SB/pip.calls" bash "$REPO/scripts/setup-mcp-observe.sh" --yes
  assert_rc 0; assert_out "MCP OBSERVE is ready"; assert_file "$target/.dominara-mcp-observe"
  assert_mode "$target" 700
  assert_file_has "$SB/pip.calls" "-m pip install"
  assert_file_has "$REPO/scripts/requirements-mcp.txt" "mcp==2.4.1"
}

run_tests "$@"
