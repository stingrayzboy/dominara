#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

setup_upgrade() {
  new_sandbox; mkrepo
  UP="$FAKE/scripts/upgrade.sh"
  UD="$HOME/.config/containers/systemd"; mkdir -p "$UD"
  local f
  f="$FAKE/quadlet/jellyfin.container"
  sed 's/ghcr.io\/jellyfin\/jellyfin:12.4/ghcr.io\/jellyfin\/jellyfin:12.3.4/' "$f" > "$f.new"; mv "$f.new" "$f"
  sed 's/ghcr.io\/jellyfin\/jellyfin:12.3.4/ghcr.io\/jellyfin\/jellyfin:12.3.3/' "$f" > "$UD/jellyfin.container"
  stub systemctl 'case "$*" in *"is-active"*) exit 0 ;; *) exit 0 ;; esac'
  stub podman 'if [ "$1" = inspect ]; then
      case "$3" in *Health*) [ "${PODMAN_HEALTH_FAIL:-0}" = 1 ] && echo unhealthy || echo healthy ;; *) echo ghcr.io/jellyfin/jellyfin:12.3.3 ;; esac
      exit 0
    fi
    if [ "$1" = pull ] && [ "${PODMAN_PULL_FAIL:-0}" = 1 ]; then exit 1; fi
    exit 0'
}

test_dry_run_lists_a_running_patch_update_without_mutating() {
  setup_upgrade
  local before; before="$(cat "$UD/jellyfin.container")"
  run bash "$UP" --apps-only --dry-run; assert_rc 0
  assert_out 'jellyfin'; assert_out '12.3.3 -> ghcr.io/jellyfin/jellyfin:12.3.4'; assert_out 'Dry run'
  assert_eq "$before" "$(cat "$UD/jellyfin.container")" "dry run changed a unit"
  assert_not_called 'podman pull'; assert_not_called 'systemctl.*restart'
}

test_decline_changes_nothing() {
  setup_upgrade
  local before; before="$(cat "$UD/jellyfin.container")"
  run_pty --expect 'Apply these app image patch updates\? \[y/N\] =>n' -- bash "$UP" --apps-only
  assert_rc 0; assert_out 'No app units, images or services were changed.'
  assert_eq "$before" "$(cat "$UD/jellyfin.container")" "declining changed a unit"
  assert_not_called 'podman pull'; assert_not_called 'systemctl.*restart'
}

test_patch_update_backs_up_and_restarts_only_the_candidate() {
  require_linux || return 0
  setup_upgrade
  run bash "$UP" --apps-only --yes; assert_rc 0
  assert_file_has "$UD/jellyfin.container" 'Image=ghcr.io/jellyfin/jellyfin:12.3.4'
  assert_called 'podman pull ghcr.io/jellyfin/jellyfin:12.3.4'
  assert_called 'systemctl --user restart jellyfin.service'
  local backup; backup="$(find "$HOME/.config/containers" -maxdepth 1 -type d -name 'systemd.bak-upgrade-*' | head -1)"
  assert_file "$backup/jellyfin.container"; assert_file_has "$backup/jellyfin.container" 'Image=ghcr.io/jellyfin/jellyfin:12.3.3'
  assert_out 'active on ghcr.io/jellyfin/jellyfin:12.3.4, health healthy'
}

test_a_failed_pull_leaves_units_and_services_unchanged() {
  require_linux || return 0
  setup_upgrade; export PODMAN_PULL_FAIL=1
  local before; before="$(cat "$UD/jellyfin.container")"
  run bash "$UP" --apps-only --yes; assert_rc 1; assert_err 'image pull failed'
  assert_eq "$before" "$(cat "$UD/jellyfin.container")" "failed pull changed a unit"
  assert_not_called 'systemctl.*restart'
}

test_failed_health_check_reports_failure_and_keeps_the_unit_backup() {
  require_linux || return 0
  setup_upgrade; export PODMAN_HEALTH_FAIL=1
  run bash "$UP" --apps-only --yes; assert_rc 1; assert_out 'health is unhealthy'
  assert_file_has "$UD/jellyfin.container" 'Image=ghcr.io/jellyfin/jellyfin:12.3.4'
  local backup; backup="$(find "$HOME/.config/containers" -maxdepth 1 -type d -name 'systemd.bak-upgrade-*' | head -1)"
  assert_file_has "$backup/jellyfin.container" 'Image=ghcr.io/jellyfin/jellyfin:12.3.3'
  assert_not_out 'App image updates complete'
}

test_major_or_minor_changes_are_reported_for_manual_review() {
  setup_upgrade
  sed 's/ghcr.io\/jellyfin\/jellyfin:12.3.4/ghcr.io\/jellyfin\/jellyfin:13.0.0/' "$FAKE/quadlet/jellyfin.container" > "$FAKE/quadlet/jellyfin.container.new"
  mv "$FAKE/quadlet/jellyfin.container.new" "$FAKE/quadlet/jellyfin.container"
  run bash "$UP" --apps-only --yes; assert_rc 0
  assert_out 'version or image change needs manual review'; assert_not_called 'podman pull'; assert_not_called 'systemctl.*restart'
}

test_normal_upgrade_runs_the_release_installer_then_checks_apps() {
  setup_upgrade
  printf 'v9.9\n' > "$FAKE/.release-version"
  cat > "$FAKE/install.sh" <<'EOF'
#!/usr/bin/env bash
echo "installer $*" >> "$CALLS"
EOF
  chmod +x "$FAKE/install.sh"
  run bash "$UP" --yes; assert_rc 0
  assert_called 'installer --no-wizard --dest .*/repo'
  assert_called 'podman pull ghcr.io/jellyfin/jellyfin:12.3.4'
}

test_checkout_is_not_replaced_by_the_release_installer() {
  setup_upgrade
  run bash "$UP"; assert_rc 1; assert_err 'this folder is not a Dominara release install'
  assert_not_called 'install.sh'
}

test_help_does_not_update_anything() {
  setup_upgrade
  run bash "$UP" --help; assert_rc 0; assert_out 'Update Dominara to the latest release'
  assert_not_called 'install.sh'; assert_not_called 'podman pull'
}

test_top_level_command_dispatches_upgrade_and_lists_it_in_help() {
  setup_upgrade
  run bash "$FAKE/scripts/dominara" upgrade --help; assert_rc 0; assert_out 'compatible app image patch updates'
  run bash "$FAKE/scripts/dominara" help; assert_rc 0; assert_out 'dominara upgrade [--dry-run] [--yes]'
}

run_tests "$@"
