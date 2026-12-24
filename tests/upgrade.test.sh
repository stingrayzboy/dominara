#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

setup_upgrade() {
  new_sandbox; mkrepo
  UP="$FAKE/scripts/upgrade.sh"
  UD="$HOME/.config/containers/systemd"; mkdir -p "$UD"
  # Most upgrade tests model the previous released Immich v3 pins.
  sed 's/:v4\.0\.1$/:v3.4.3/' "$FAKE/quadlet/immich-server.container" > "$FAKE/quadlet/immich-server.container.new"; mv "$FAKE/quadlet/immich-server.container.new" "$FAKE/quadlet/immich-server.container"
  sed 's/:v4\.0\.1$/:v3.4.3/' "$FAKE/quadlet/immich-machine-learning.container" > "$FAKE/quadlet/immich-machine-learning.container.new"; mv "$FAKE/quadlet/immich-machine-learning.container.new" "$FAKE/quadlet/immich-machine-learning.container"
  local f
  f="$FAKE/quadlet/jellyfin.container"
  sed 's/ghcr.io\/jellyfin\/jellyfin:12.4/ghcr.io\/jellyfin\/jellyfin:12.3.4/' "$f" > "$f.new"; mv "$f.new" "$f"
  sed 's/ghcr.io\/jellyfin\/jellyfin:12.3.4/ghcr.io\/jellyfin\/jellyfin:12.3.3/' "$f" > "$UD/jellyfin.container"
  stub systemctl 'case "$*" in *"is-active"*) exit 0 ;; *) exit 0 ;; esac'
  stub sudo 'if [ "$1" = apt-get ] && [ "$2" = -s ]; then if [ "${APT_UPDATES:-0}" = 1 ]; then echo "1 upgraded, 0 newly installed, 0 to remove and 0 not upgraded."; else echo "0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded."; fi; fi; exit 0'
  stub podman 'if [ "$1" = inspect ]; then
      case "$3" in *Health*) [ "${PODMAN_HEALTH_FAIL:-0}" = 1 ] && echo unhealthy || echo healthy ;; *) case "$4" in immich-server) [ "${TEST_IMMICH_V4_PATCH:-0}" = 1 ] && echo ghcr.io/immich-app/immich-server:v4.0.0 || { [ "${TEST_IMMICH_V4:-0}" = 1 ] && echo ghcr.io/immich-app/immich-server:v3.4.3 || echo ghcr.io/immich-app/immich-server:v3.4.2; } ;; immich-machine-learning) [ "${TEST_IMMICH_V4_PATCH:-0}" = 1 ] && echo ghcr.io/immich-app/immich-machine-learning:v4.0.0 || { [ "${TEST_IMMICH_V4:-0}" = 1 ] && echo ghcr.io/immich-app/immich-machine-learning:v3.4.3 || echo ghcr.io/immich-app/immich-machine-learning:v3.4.2; } ;; *) echo ghcr.io/jellyfin/jellyfin:12.3.3 ;; esac ;; esac
      exit 0
    fi
    if [ "$1" = pull ] && [ "${PODMAN_PULL_FAIL:-0}" = 1 ]; then exit 1; fi
    if [ "$1" = exec ]; then echo '-- Dump completed on test fixture'; exit 0; fi
    exit 0'
}

test_dry_run_lists_a_running_patch_update_without_mutating() {
  setup_upgrade
  local before; before="$(cat "$UD/jellyfin.container")"
  run bash "$UP" --dry-run; assert_rc 0
  assert_out 'jellyfin'; assert_out '12.3.3 -> ghcr.io/jellyfin/jellyfin:12.3.4'; assert_out 'Dry run'
  assert_eq "$before" "$(cat "$UD/jellyfin.container")" "dry run changed a unit"
  assert_not_called 'podman pull'; assert_not_called 'systemctl.*restart'
}

test_decline_changes_nothing() {
  setup_upgrade
  local before; before="$(cat "$UD/jellyfin.container")"
  run_pty --expect 'Apply these package and app image updates\? \[y/N\] =>n' -- bash "$UP"
  assert_rc 0; assert_out 'No app units, images or services were changed.'
  assert_eq "$before" "$(cat "$UD/jellyfin.container")" "declining changed a unit"
  assert_not_called 'podman pull'; assert_not_called 'systemctl.*restart'
}

test_update_dry_run_does_not_refresh_release_or_package_indexes() {
  setup_upgrade
  run bash "$FAKE/scripts/update.sh" --dry-run; assert_rc 0
  assert_out 'Dry run: release files and package indexes were not refreshed.'
  assert_not_called 'install.sh'; assert_not_called 'apt-get update'; assert_not_called 'podman pull'
}

test_update_refreshes_release_and_indexes_then_recommends_upgrade() {
  setup_upgrade
  printf 'v5.3\n' > "$FAKE/.release-version"
  cat > "$FAKE/install.sh" <<'EOF'
#!/usr/bin/env bash
echo "installer $*" >> "$CALLS"
printf 'v5.3.1\n' > "$(dirname "$0")/.release-version"
EOF
  chmod +x "$FAKE/install.sh"
  run bash "$FAKE/scripts/update.sh"; assert_rc 0
  assert_out 'Dominara updated: v5.3 -> v5.3.1'
  assert_out 'Refreshing APT package indexes'
  assert_out 'jellyfin'
  assert_out 'To apply available updates, run: dominara upgrade'
  assert_called 'installer --no-wizard --dest .*/repo'
  assert_called 'sudo apt-get update'
  assert_not_called 'sudo apt-get -y upgrade'
  assert_before 'installer --no-wizard' 'sudo apt-get update'
}

test_upgrade_applies_simulated_apt_package_updates() {
  require_linux || return 0
  setup_upgrade; export APT_UPDATES=1
  run bash "$UP" --yes; assert_rc 0
  assert_called 'sudo apt-get -y upgrade'
}

test_upgrade_defers_host_packages_over_ssh_but_keeps_app_updates_available() {
  setup_upgrade; export APT_UPDATES=1 SSH_CONNECTION='192.0.2.2 1234 192.0.2.1 22'
  run bash "$UP" --yes; assert_rc 0; assert_out 'Host package upgrades are deferred over SSH'
  assert_called 'podman pull ghcr.io/jellyfin/jellyfin:12.3.4'
  assert_not_called 'sudo apt-get -y upgrade'
}

test_upgrade_dry_run_over_ssh_reports_both_scopes_without_blocking() {
  setup_upgrade; export APT_UPDATES=1 SSH_CONNECTION='192.0.2.2 1234 192.0.2.1 22'
  run bash "$UP" --dry-run --brief; assert_rc 0
  assert_out 'APT package updates available: 1'
  assert_out 'Host package upgrades are deferred over SSH'
  assert_out 'jellyfin'
  assert_out 'Dry run: no packages, app units, images or services were changed.'
  assert_not_called 'sudo apt-get -y upgrade'; assert_not_called 'podman pull'; assert_not_called 'systemctl.*restart'
}

test_patch_update_backs_up_and_restarts_only_the_candidate() {
  require_linux || return 0
  setup_upgrade
  run bash "$UP" --yes; assert_rc 0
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
  run bash "$UP" --yes; assert_rc 1; assert_err 'image pull failed'
  assert_eq "$before" "$(cat "$UD/jellyfin.container")" "failed pull changed a unit"
  assert_not_called 'systemctl.*restart'
}

test_failed_health_check_reports_failure_and_keeps_the_unit_backup() {
  require_linux || return 0
  setup_upgrade; export PODMAN_HEALTH_FAIL=1
  run bash "$UP" --yes; assert_rc 1; assert_out 'health is unhealthy'
  assert_file_has "$UD/jellyfin.container" 'Image=ghcr.io/jellyfin/jellyfin:12.3.4'
  local backup; backup="$(find "$HOME/.config/containers" -maxdepth 1 -type d -name 'systemd.bak-upgrade-*' | head -1)"
  assert_file_has "$backup/jellyfin.container" 'Image=ghcr.io/jellyfin/jellyfin:12.3.3'
  assert_not_out 'App image updates complete'
}

test_major_or_minor_changes_are_reported_for_manual_review() {
  setup_upgrade
  sed 's/ghcr.io\/jellyfin\/jellyfin:12.3.4/ghcr.io\/jellyfin\/jellyfin:13.0.0/' "$FAKE/quadlet/jellyfin.container" > "$FAKE/quadlet/jellyfin.container.new"
  mv "$FAKE/quadlet/jellyfin.container.new" "$FAKE/quadlet/jellyfin.container"
  run bash "$UP" --yes; assert_rc 0
  assert_out 'version or image change needs manual review'; assert_not_called 'podman pull'; assert_not_called 'systemctl.*restart'
}

test_immich_v4_0_0_patch_is_available_as_a_normal_managed_update() {
  setup_upgrade; export TEST_IMMICH_V4_PATCH=1
  sed 's/:v3\.4\.3$/:v4.0.1/' "$FAKE/quadlet/immich-server.container" > "$FAKE/quadlet/immich-server.container.new"; mv "$FAKE/quadlet/immich-server.container.new" "$FAKE/quadlet/immich-server.container"
  sed 's/:v3\.4\.3$/:v4.0.1/' "$FAKE/quadlet/immich-machine-learning.container" > "$FAKE/quadlet/immich-machine-learning.container.new"; mv "$FAKE/quadlet/immich-machine-learning.container.new" "$FAKE/quadlet/immich-machine-learning.container"
  sed 's/:v3\.4\.3$/:v4.0.0/' "$FAKE/quadlet/immich-server.container" > "$UD/immich-server.container"
  sed 's/:v3\.4\.3$/:v4.0.0/' "$FAKE/quadlet/immich-machine-learning.container" > "$UD/immich-machine-learning.container"
  run bash "$UP" --dry-run; assert_rc 0
  assert_out 'ghcr.io/immich-app/immich-server:v4.0.0 -> ghcr.io/immich-app/immich-server:v4.0.1'
  assert_out 'ghcr.io/immich-app/immich-machine-learning:v4.0.0 -> ghcr.io/immich-app/immich-machine-learning:v4.0.1'
  assert_not_out 'Immich v3 to v4 migration'
  assert_not_called 'podman pull'; assert_not_called 'systemctl.*restart'
}

test_immich_v4_major_change_prints_automatic_migration_plan() {
  setup_upgrade
  sed 's/:v3\.4\.3$/:v4.0.1/' "$FAKE/quadlet/immich-server.container" > "$FAKE/quadlet/immich-server.container.new"; mv "$FAKE/quadlet/immich-server.container.new" "$FAKE/quadlet/immich-server.container"
  sed 's/:v3\.4\.3$/:v4.0.1/' "$FAKE/quadlet/immich-machine-learning.container" > "$FAKE/quadlet/immich-machine-learning.container.new"; mv "$FAKE/quadlet/immich-machine-learning.container.new" "$FAKE/quadlet/immich-machine-learning.container"
  # Existing installs do not yet have the new v4 server cache mount.
  sed '/appdata\/immich\/cache/d' "$FAKE/quadlet/immich-server.container" | sed 's/:v4\.0\.1$/:v3.4.3/' > "$UD/immich-server.container"
  run bash "$UP" --dry-run; assert_rc 0
  assert_out 'Update every Immich phone app to v3 or v4'
  assert_out 'make and verify a private PostgreSQL dump'
  assert_out 'docs/IMMICH_V4_MIGRATION.md'
  assert_out 'PostgreSQL 19 is a separate migration'
  assert_out 'Immich v3 to v4 migration'
  assert_not_called 'podman pull'; assert_not_called 'systemctl.*restart'
}

test_immich_v4_upgrade_verifies_db_dump_before_applying_release_units() {
  require_linux || return 0
  setup_upgrade; export TEST_IMMICH_V4=1
  mkdir -p "$HOME/homeserver/appdata/immich"
  sed 's/:v3\.4\.3$/:v4.0.1/' "$FAKE/quadlet/immich-server.container" > "$FAKE/quadlet/immich-server.container.new"; mv "$FAKE/quadlet/immich-server.container.new" "$FAKE/quadlet/immich-server.container"
  sed 's/:v3\.4\.3$/:v4.0.1/' "$FAKE/quadlet/immich-machine-learning.container" > "$FAKE/quadlet/immich-machine-learning.container.new"; mv "$FAKE/quadlet/immich-machine-learning.container.new" "$FAKE/quadlet/immich-machine-learning.container"
  sed '/appdata\/immich\/cache/d' "$FAKE/quadlet/immich-server.container" | sed 's/:v4\.0\.1$/:v3.4.3/' > "$UD/immich-server.container"
  sed 's/:v4\.0\.1$/:v3.4.3/' "$FAKE/quadlet/immich-machine-learning.container" > "$UD/immich-machine-learning.container"
  run bash "$UP" --yes; assert_rc 0
  assert_file_has "$UD/immich-server.container" 'Image=ghcr.io/immich-app/immich-server:v4.0.1'
  assert_file_has "$UD/immich-server.container" 'appdata/immich/cache:/cache:Z'
  assert_file_has "$UD/immich-machine-learning.container" 'Image=ghcr.io/immich-app/immich-machine-learning:v4.0.1'
  assert_called 'podman exec immich-database'
  assert_called 'systemctl --user restart immich-server.service immich-machine-learning.service'
  local dump; dump="$(find "$HOME/homeserver/db-dumps" -type f -name 'immich-pre-v4-*.sql.gz' | head -1)"
  assert_file "$dump"; assert_eq 600 "$(stat -c %a "$dump")" 'database dump permissions'
}

test_immich_v4_is_left_unchanged_when_the_managed_release_still_pins_v3() {
  setup_upgrade
  sed 's/:v3\.4\.3$/:v4.0.1/' "$FAKE/quadlet/immich-server.container" > "$UD/immich-server.container"
  run bash "$UP" --dry-run; assert_rc 0
  assert_out 'Immich v4 is installed, but this Dominara release still pins Immich v3.'
  assert_out '`dominara upgrade` will leave Immich unchanged'
  assert_not_called 'podman pull'; assert_not_called 'systemctl.*restart'
}

test_immich_upgrade_uses_only_the_dominara_release_pin() {
  setup_upgrade
  sed 's/:v3\.4\.3$/:v3.4.2/' "$FAKE/quadlet/immich-server.container" > "$UD/immich-server.container"
  sed 's/:v3\.4\.3$/:v3.4.2/' "$FAKE/quadlet/immich-machine-learning.container" > "$UD/immich-machine-learning.container"
  run bash "$UP" --dry-run; assert_rc 0
  assert_out 'ghcr.io/immich-app/immich-server:v3.4.2 -> ghcr.io/immich-app/immich-server:v3.4.3'
  assert_out 'ghcr.io/immich-app/immich-machine-learning:v3.4.2 -> ghcr.io/immich-app/immich-machine-learning:v3.4.3'
  assert_not_out 'v4'; assert_not_called 'podman pull'; assert_not_called 'podman.*search'
}

test_immich_upgrade_pulls_and_restarts_only_the_dominara_pins() {
  require_linux || return 0
  setup_upgrade
  rm "$UD/jellyfin.container"
  sed 's/:v3\.4\.3$/:v3.4.2/' "$FAKE/quadlet/immich-server.container" > "$UD/immich-server.container"
  sed 's/:v3\.4\.3$/:v3.4.2/' "$FAKE/quadlet/immich-machine-learning.container" > "$UD/immich-machine-learning.container"
  run bash "$UP" --yes; assert_rc 0
  assert_called 'podman pull ghcr.io/immich-app/immich-server:v3.4.3'
  assert_called 'podman pull ghcr.io/immich-app/immich-machine-learning:v3.4.3'
  assert_called 'systemctl --user restart immich-server.service immich-machine-learning.service'
  assert_not_called 'podman pull .*v4'
}

test_upgrade_does_not_refresh_the_release_then_checks_apps() {
  setup_upgrade
  printf 'v9.9\n' > "$FAKE/.release-version"
  cat > "$FAKE/install.sh" <<'EOF'
#!/usr/bin/env bash
echo "installer $*" >> "$CALLS"
EOF
  chmod +x "$FAKE/install.sh"
  run bash "$UP" --yes; assert_rc 0
  assert_not_called 'installer --no-wizard --dest'
  assert_called 'podman pull ghcr.io/jellyfin/jellyfin:12.3.4'
}

test_upgrade_requires_confirmation_when_no_terminal_is_available() {
  setup_upgrade
  run bash "$UP"; assert_rc 1; assert_err 'Run at a terminal or pass --yes'
  assert_not_called 'install.sh'
  assert_not_called 'podman pull'; assert_not_called 'systemctl.*restart'
}

test_help_does_not_update_anything() {
  setup_upgrade
  run bash "$UP" --help; assert_rc 0; assert_out 'Apply available package and compatible app image updates'
  assert_not_called 'install.sh'; assert_not_called 'podman pull'
}

test_top_level_command_dispatches_upgrade_and_lists_it_in_help() {
  setup_upgrade
  run bash "$FAKE/scripts/dominara" upgrade --help; assert_rc 0; assert_out 'Apply available package and compatible app image updates'
  run bash "$FAKE/scripts/dominara" update --help; assert_rc 0; assert_out 'Refresh Dominara and package indexes'
  run bash "$FAKE/scripts/dominara" help; assert_rc 0; assert_out 'dominara upgrade [--dry-run] [--yes]'
}

run_tests "$@"
