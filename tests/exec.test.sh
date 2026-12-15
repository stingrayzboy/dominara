#!/usr/bin/env bash
# `dominara exec`: a module's own commands through the one command (scripts/exec.sh and scripts/ai-server.sh).
. "$(dirname "$0")/lib.sh"
D() { run bash "$FAKE/scripts/dominara" "$@"; }

test_a_module_runs_its_own_command() {
  mkrepo
  D exec ai-server list
  assert_rc 0; assert_out "Local model catalog"; assert_out "qwen3-4b-q4km"; assert_out "qwen3.5-9b-q4km"
}

test_an_unknown_module_or_command_is_refused() {
  mkrepo
  D exec nope list; assert_rc 2; assert_err "no module called"
  D exec ../media list; assert_rc 2; assert_err "not a module name"
  D exec ai-server frobnicate; assert_rc 2; assert_err "unknown command"
}

test_a_module_without_commands_says_so() {
  mkrepo
  D exec media list; assert_rc 2; assert_err "has no commands of its own"
}

test_help_names_the_commands() {
  mkrepo
  D exec --help; assert_rc 0; assert_out "exec.sh MODULE COMMAND"
  D exec ai-server --help; assert_rc 0; assert_out "ai-server.sh list [QUERY] [--offline]"; assert_out "ai-server.sh install"; assert_out "ai-server.sh use"; assert_out "ai-server.sh gpu"
}

test_apply_runs_bootstrap_with_the_options_given() {
  mkrepo
  printf '#!/usr/bin/env bash\necho "bootstrap called: $*"\n' > "$FAKE/scripts/bootstrap.sh"; chmod +x "$FAKE/scripts/bootstrap.sh"
  D apply --no-start --address 10.0.0.5
  assert_rc 0; assert_out "bootstrap called: --no-start --address 10.0.0.5"
}

run_tests "$@"
