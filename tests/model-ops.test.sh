#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

setup() {
  cli="$REPO/scripts/dominara"
  active="$HOME/homeserver/appdata/ai-config/code/active-model"
  file="$HOME/homeserver/appdata/ai/models/source.gguf"
  mkdir -p "$(dirname "$file")" "$(dirname "$active")"
  printf sample > "$file"
  printf 'other\n' > "$active"
  python3 "$REPO/scripts/model-ops.py" record hf-demo source.gguf "$(sha256sum "$file" | cut -d' ' -f1)"
  stub podman 'case "$*" in
    *"ollama list") printf "NAME ID SIZE\nhf-demo:latest aa 10\nother:8b bb 20\n" ;;
    *"ollama ps") echo NAME; if [ -n "$LOADED" ]; then echo "hf-demo:latest aa"; fi ;;
    *"ollama rm "*) exit "${REMOVE_RC:-0}" ;;
  esac'
}
ai() { run bash "$cli" exec ai-server "$@"; }
remove_demo() {
  run_pty --expect 'Type hf-demo to remove:=>hf-demo' -- bash "$cli" exec ai-server remove hf-demo "$@"
}

test_source_verification_and_offline_cleanup() {
  setup
  ai verify hf-demo; assert_rc 0
  ai remove hf-demo --download-only --dry-run; assert_rc 0
  assert_out 'Installed: unknown'; assert_out 'Loaded: unknown'; assert_out 'Downloaded:'; assert_out 'Active: False'
  remove_demo --download-only; assert_rc 0; assert_no_file "$file"; assert_not_called '^podman'
}
test_removal_refuses_a_mount_above_the_download() {
  setup
  stub mountpoint '[[ "$2" = "$HOME/homeserver/appdata" ]]'
  ai remove hf-demo --download-only; assert_rc 1; assert_err "mounted drive"
  ai remove hf-demo --keep-download; assert_rc 1; assert_err "mounted drive"
  assert_not_called 'ollama rm'; assert_file "$file"
}
test_source_record_validation_is_local_and_case_insensitive() {
  setup
  local records="$HOME/.config/homeserver/model-sources"
  mv "$file" "${file%.gguf}.GGUF"
  sed -i 's/source.gguf/source.GGUF/' "$records/hf-demo.json"
  echo broken > "$records/hf-bad.json"
  ai verify hf-demo; assert_rc 0; assert_out "Verified source.GGUF"
  ai remove hf-bad --download-only; assert_rc 1; assert_err "Invalid source record"
  run python3 "$REPO/scripts/model-ops.py" record hf-invalid ../test.gguf bad
  assert_rc 1; assert_no_file "$records/hf-invalid.json"
  ai storage; assert_rc 0; assert_called 'podman unshare du '
}
test_removal_checks_residency_selection_and_confirmation() {
  setup
  export LOADED=1
  ai remove hf-demo; assert_rc 1; assert_err Unload; assert_out 'Loaded: True'
  unset LOADED
  echo hf-demo:latest > "$active"
  ai remove hf-demo; assert_rc 1; assert_err clear-active
  ai remove hf-demo --clear-active --dry-run; assert_rc 0
  ai remove hf-demo --clear-active; assert_rc 1
  assert_file "$file"; assert_not_called 'ollama rm'
  remove_demo --clear-active; assert_rc 0; assert_no_file "$file"
  assert_called 'ollama rm hf-demo$'; assert_file_has "$active" '@none'
  run env AI_ACTIVE_MODEL_FILE="$active" python3 -c 'import runpy,sys; print(runpy.run_path(sys.argv[1])["opencode_config"]("localhost"))' "$REPO/services/ai-config/server.py"
  assert_rc 0; assert_not_out "ollama/"
}
test_runtime_failure_keeps_selection_and_download() {
  setup
  echo hf-demo > "$active"; export REMOVE_RC=1
  remove_demo --clear-active; assert_rc 1; assert_file "$file"; assert_file_has "$active" hf-demo
}
test_keep_download_and_exact_tag_matching() {
  setup
  ai remove other --dry-run; assert_rc 1; assert_err "Nothing to remove"
  ai show hf-demo; assert_rc 0; assert_out source.gguf
  ai unload hf-demo; assert_rc 0; assert_called 'ollama stop hf-demo'
  remove_demo --keep-download; assert_rc 0; assert_file "$file"
}
test_active_selection_and_removal_never_guess_an_installed_tag() {
  setup
  stub podman 'case "$*" in
    *inspect*) echo true ;;
    *"ollama list") printf "NAME ID SIZE\nother:8b bb 20\n" ;;
    *"ollama ps") echo NAME ;;
  esac'
  ai use other; assert_rc 1
  ai use other:8b; assert_rc 0; assert_file_has "$active" other:8b
  ai remove other:8b --dry-run; assert_rc 1; assert_err clear-active
  ai remove other:8b --clear --dry-run; assert_rc 2
  ai remove other:8b --keep-download --download-only; assert_rc 2
  assert_not_called 'ollama rm'
}
test_offline_inventory_and_shared_download_protection() {
  setup
  stub podman 'exit 1'
  ai show hf-demo; assert_rc 1; assert_out source.gguf; assert_err "Runtime unavailable"
  local records="$HOME/.config/homeserver/model-sources"
  cp "$records/hf-demo.json" "$records/hf-other.json"
  ai remove hf-demo --download-only; assert_rc 1; assert_err Shared
  assert_file "$file"
}
test_help_is_local_and_does_not_mutate() {
  setup
  ai remove --help; assert_rc 0; assert_out 'remove only the GGUF'
  ai install --help; assert_rc 0; assert_out 'install [MODEL]'
  assert_not_called 'podman|curl'
}
test_invalid_or_changed_sources_are_never_deleted() {
  setup
  ai remove ../bad; assert_rc 2
  echo changed > "$file"
  ai remove hf-demo; assert_rc 1; assert_err "Checksum mismatch"
  mv "$file" "$SB/original"; ln -s "$SB/original" "$file"
  ai remove hf-demo; assert_rc 1; assert_err "Refusing linked"
  assert_not_called 'ollama rm'; assert_file "$SB/original"
}
run_tests "$@"
