#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

shared_check() { run python3 -I "$TESTS_DIR/check-shared-storage.py" "$REPO/lib/check-shared.py" "$1" "$SB"; }

test_missing_shared_mount_is_refused() {
  require_linux || return 0; shared_check missing-mount
  assert_rc 0; assert_out 'refused: Required shared drive is not mounted'
}
test_wrong_owner_is_refused() {
  require_linux || return 0; shared_check wrong-owner
  assert_rc 0; assert_out 'refused: Shared directory belongs to another user'
}
test_read_only_library_storage_is_refused() {
  require_linux || return 0; shared_check read-only
  assert_rc 0; assert_out 'refused: Shared storage is read-only'
}
test_symlinked_shared_path_is_refused() {
  require_linux || return 0; shared_check symlink
  assert_rc 0; assert_out 'refused: Shared path crosses a symbolic link'
}
test_missing_completed_category_is_refused() {
  require_linux || return 0; shared_check missing-completed-category
  assert_rc 0; assert_out 'refused: Completed download input is missing'
}

run_tests "$@"
