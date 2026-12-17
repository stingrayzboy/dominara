#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

test_index_passes_secret_and_image_policy() {
  cd "$REPO" || return 1
  run python3 -I "$TESTS_DIR/repository-policy.py"; assert_rc 0
}

test_scanner_rejects_staged_secrets_without_echoing_them() {
  git init -q || return 1
  # Construct a synthetic value in the sandbox, never a real token. Change
  # the working tree afterwards so scanning it instead of the index fails.
  local canary
  canary="ghp_$(printf 'Z%.0s' {1..36})"
  printf '%s\n' "$canary" > suspect.txt
  printf 'Password_%s=example\n' PBKDF2 > migrated.ini
  git add suspect.txt migrated.ini || return 1
  : > suspect.txt; : > migrated.ini
  run python3 -I "$TESTS_DIR/repository-policy.py"
  case "$O$E" in *"$canary"*) _fail 'scanner disclosed input'; return 1 ;; esac
  assert_rc 1; assert_out suspect.txt; assert_out migrated.ini
  stub git 'exit 2'
  run python3 -I "$TESTS_DIR/repository-policy.py"; assert_rc 1; assert_err "scan failed"
}

test_image_policy_rejects_floating_duplicate_and_malformed_pins() {
  git init -q || return 1
  mkdir -p host/system app.container.d
  printf 'Image=example/app:v1.2.3\nImage=example/app:latest\n' > duplicate.container
  printf 'Image=example/app:vague\n' > host/system/service.container
  printf 'Image=example/app:1@sha256:abc\n' > app.container.d/override.conf
  printf 'FROM example/build:stable\n' > Containerfile
  git add duplicate.container host/system app.container.d Containerfile || return 1
  run python3 -I "$TESTS_DIR/repository-policy.py"
  assert_rc 1; assert_out duplicate.container; assert_out service.container
  assert_out override.conf; assert_out Containerfile
}

test_context_is_routed_and_skills_have_entry_points() {
  cd "$REPO" || return 1
  local guide name
  [ "$(wc -l < AGENTS.md)" -le 80 ] || _fail "Move task-specific guidance out of the root entry point"
  python3 -I "$TESTS_DIR/check-guides.py" || _fail "invalid module guidance"
  for guide in skills/*/SKILL.md; do
    assert_file_has AGENTS.md "]($guide)"
    name="$(basename "$(dirname "$guide")")"
    grep -qxF "name: $name" "$guide" || _fail "skill name mismatch: $guide"
    grep -q '^description: .' "$guide" || _fail "missing skill trigger: $guide"
  done
}

test_new_manifest_requires_a_routed_guide_with_real_tests() {
  mkdir -p modules/example
  touch AGENTS.md modules/example/module.conf
  run python3 -I "$TESTS_DIR/check-guides.py"
  assert_rc 1; assert_err 'modules/example/AGENTS.md: missing local guide'
  cat > modules/example/AGENTS.md <<'EOF'
# example: fixture
## Scope
Example service.
## Safety

## Verification
Run `bash tests/local-ci.sh missing-suite`.
EOF
  run python3 -I "$TESTS_DIR/check-guides.py"
  assert_rc 1; assert_err 'missing link'; assert_err 'nonempty ## Safety'
  assert_err 'unknown test area: missing-suite'
}

test_ci_rejects_inherited_target() {
  run env HOMESERVER=tester@192.0.2.10 bash "$TESTS_DIR/ci/run.sh"
  assert_rc 1; assert_err 'Unsafe test environment'
}

test_hook_checks_staged_docker_build_before_running_podman() {
  git init -q || return 1
  local workflow=.github/workflows/tests.yml hook="$REPO/.githooks/pre-commit"
  mkdir -p .github/workflows tests/ci
  cp "$REPO/$workflow" "$workflow"
  cp "$TESTS_DIR/ci/"{Containerfile,run.sh} tests/ci/
  printf 'echo "suite $*"\n' > tests/local-ci.sh
  git add .github tests || return 1
  # A broken unstaged edit must not block the good index.
  echo '  run: docker build -t local-ci:26.04 tests/ci' > "$workflow"
  run bash "$hook"; assert_rc 0; assert_out 'suite --staged'
  # Reproduce the original failure, with the fix only in the working tree.
  git add "$workflow" || return 1
  cp "$REPO/$workflow" "$workflow"
  run bash "$hook"; assert_rc 1; assert_err 'docker build -f'; assert_not_out 'suite --staged'
  git add "$workflow" || return 1
  git rm -q --cached tests/ci/Containerfile || return 1
  run bash "$hook"; assert_rc 1; assert_err 'missing CI input'; assert_not_out 'suite --staged'
}

test_missing_safety_evidence_blocks_a_green_run() {
  mkdir reports
  run python3 -I "$TESTS_DIR/check-evidence.py" "$REPO/docs/contracts/safety.md" reports
  assert_rc 1; assert_err 'Missing safety evidence:'; assert_err lifecycle:no_mutation_before_whole_batch_authorization
}

run_tests "$@"
