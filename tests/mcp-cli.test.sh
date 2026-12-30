#!/usr/bin/env bash
# The managed CLI exposes the optional MCP setup without changing service modules.
. "$(dirname "$0")/lib.sh"

make_cli_fixture() {
  mkrepo
  cat > "$FAKE/scripts/setup-mcp-observe.sh" <<'SH'
#!/usr/bin/env bash
printf 'mcp-setup:%s\n' "$*"
SH
  chmod +x "$FAKE/scripts/setup-mcp-observe.sh"
}

test_top_level_help_lists_the_mcp_setup_command() {
  run bash "$REPO/scripts/dominara" help
  assert_rc 0
  assert_out 'dominara mcp setup [--dry-run] [--yes]'
}

test_mcp_setup_delegates_supported_options_to_the_optional_setup_script() {
  make_cli_fixture
  run bash "$FAKE/scripts/dominara" mcp setup --dry-run
  assert_rc 0
  assert_out 'mcp-setup:--dry-run'
  run bash "$FAKE/scripts/dominara" mcp setup --yes
  assert_rc 0
  assert_out 'mcp-setup:--yes'
}

test_mcp_help_is_read_only_and_unknown_subcommands_are_refused() {
  run bash "$REPO/scripts/dominara" mcp --help
  assert_rc 0
  assert_out 'Usage: dominara mcp setup'
  make_cli_fixture
  run bash "$FAKE/scripts/dominara" mcp execute
  assert_rc 2
  assert_err 'Usage: dominara mcp setup'
}

run_tests "$@"
