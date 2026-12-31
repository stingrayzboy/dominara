#!/usr/bin/env bash
# scripts/deploy.sh: ssh, scp and rsync are stand-ins that log what they were asked and answer from files the test writes.
. "$(dirname "$0")/lib.sh"
JELLY_IMG="$(sed -n 's/^Image=//p' "$REPO/quadlet/jellyfin.container" | head -1)"

setup() {
  mkrepo; D="$FAKE/scripts/deploy.sh"; export HOMESERVER=tester@192.0.2.10
  : > "$SB/unitplan"; : > "$SB/deploy-files"; : > "$SB/completed"
  stub ssh 'case "$*" in
    *"for f in"*) cat "$SB/missing" 2>/dev/null ;;
    *"mktemp -d"*) echo /tmp/rdir ;;
    *"bash -s -- units "*) cat "$SB/unitplan" ;;
    *"bash -s -- files "*) cat "$SB/deploy-files" ;;
    *"bash -s -- mark "*) echo prepared > "$SB/completed" ;;
    *"completed.log"*) cat "$SB/completed" ;;
    *setup-secrets.sh*) [ -n "$KEEP_MISSING" ] || rm -f "$SB/missing" ;;
    *"podman ps"*) printf "jellyfin\tUp 2 minutes\n" ;;
  esac; exit 0'
  stub scp 'exit 0'
  stub rsync 'case "$*" in
    *containers/systemd*) case "$1" in -ain) cat "$SB/changes_dry" 2>/dev/null ;; -ai) cat "$SB/changes_apply" 2>/dev/null ;; esac
      src="${@: -2:1}"; [ -d "$src" ] && echo "rsync-source: $(ls "$src" | tr "\n" " ")" >> "$CALLS" ;;
  esac; exit 0'
}
dry()   { run bash "$D" "$@"; }
apply() { run bash "$D" --apply --confirm-host tester@192.0.2.10 "$@"; }
changed() {
  local f unit image
  printf '%s\n' "$@" | sed 's/^/>f.st...... /' > "$SB/changes_apply"; cp "$SB/changes_apply" "$SB/changes_dry"
  : > "$SB/unitplan"; : > "$SB/deploy-files"
  for f in "$@"; do
    printf 'quadlet/%s\n' "$f" >> "$SB/deploy-files"
    case "$f" in *.container)
      unit="${f%.container}"; image="$(sed -n 's/^Image=//p' "$REPO/quadlet/$f" | head -1)"
      printf '%s\t1:1\t1\t%s\t%s\n' "$unit" "$image" "$image" >> "$SB/unitplan"
      ;;
    esac
  done
}

test_needs_the_server_address() { require_linux || return 0; setup; unset HOMESERVER; dry; assert_rc 1; assert_err "set HOMESERVER"; }
test_remote_writes_require_exact_target_before_connecting() {
  require_linux || return 0; setup
  local grafana="$FAKE/scripts/install-grafana-provisioning.sh"
  run bash "$D" --apply; assert_rc 2
  run bash "$D" --apply --confirm-host other@192.0.2.10; assert_rc 2
  run bash "$D" --apply --confirm-host "$HOMESERVER" --extra; assert_rc 2
  run bash "$grafana"; assert_rc 2
  run bash "$grafana" --confirm-host tester@192.0.2.11; assert_rc 2
  run env HOMESERVER=-option@example bash "$grafana" --confirm-host -option@example; assert_rc 2
  assert_not_called '^(ssh|scp|rsync) '
  run bash "$grafana" --confirm-host tester@192.0.2.10
  assert_rc 0; assert_called '^scp .*tester@192.0.2.10:'
}
test_failed_preview_never_proceeds_to_apply() {
  require_linux || return 0; setup; stub rsync 'exit 23'
  apply; assert_rc 23; assert_not_out 'no changes'; assert_not_called '^(ssh|scp|rsync -ai) '
}
test_every_restarted_service_must_be_active() {
  require_linux || return 0; setup; changed grafana.container jellyfin.container
  stub ssh 'case "$*" in
    *"mktemp -d"*) echo /tmp/rdir ;;
    *"bash -s -- units "*) cat "$SB/unitplan" ;;
    *"bash -s -- files "*) cat "$SB/deploy-files" ;;
    *"is-active --quiet jellyfin.service") exit 3 ;;
  esac; exit 0'
  apply; assert_rc 1; assert_err "Could not verify jellyfin.service"; assert_not_out "Verified active services"
  assert_called 'is-active --quiet grafana.service'
  assert_file_has "$HOME/.local/state/dominara/event-history.jsonl" '"operation":"deploy"'
  assert_file_has "$HOME/.local/state/dominara/event-history.jsonl" '"outcome":"failed"'
}
test_dry_run_changes_nothing_and_says_so() {
  require_linux || return 0; setup; dry; assert_rc 0
  assert_out "(quadlet: no changes)"; assert_out "Dry run only"
  assert_not_called 'cp -a'; assert_not_called 'systemctl'; assert_not_called '^rsync -ai '
}
test_dry_run_lists_what_would_change() {
  require_linux || return 0; setup; changed jellyfin.container grafana.container; dry; assert_rc 0
  assert_out "jellyfin.container"; assert_out "grafana.container"; assert_not_called 'systemctl'
}
test_ships_every_unit_in_quadlet() {
  require_linux || return 0; setup; dry; assert_rc 0
  local f; for f in "$REPO"/quadlet/*.container; do
    if grep -qxF 'Network=media-apps.network' "$f"; then
      assert_not_called "rsync-source: .*$(basename "$f")"
      assert_called "exclude=$(basename "$f")"
    else assert_called "rsync-source: .*$(basename "$f")"; fi
  done
  assert_not_called 'rsync-source: .*media-apps.network'
  assert_not_called 'rsync-source: .*(README|AGENTS)\.md'
}
test_optional_units_are_deployed_only_when_listed() {
  require_linux || return 0; setup
  echo 'Image=example/x:1' > "$FAKE/optional/extra.container"
  dry; assert_rc 0; assert_not_called 'rsync-source: .*extra.container'; assert_not_out "optional service switched on"
  printf '# a comment\n\nextra   # why\n' > "$FAKE/optional/enabled"; dry; assert_rc 0
  assert_out "(optional service switched on: extra)"; assert_called 'rsync-source: .*extra.container'
}
test_an_enabled_optional_unit_that_does_not_exist_is_an_error() {
  require_linux || return 0; setup; echo ghost > "$FAKE/optional/enabled"; dry; assert_rc 1; assert_err "has no optional/ghost.container"
  assert_not_called '^rsync'
}
test_apply_backs_up_then_copies_then_restarts_only_what_changed() {
  require_linux || return 0; setup; changed jellyfin.container; apply; assert_rc 0
  assert_called "bash -s -- prepare '[0-9]{8}T[0-9]{6}Z-[0-9]+' 'dominara' 'tester@192.0.2.10' '/tmp/rdir/stage' '/tmp/rdir/timer'"
  assert_called 'daemon-reload'; assert_called 'systemctl --user restart jellyfin.service$'
  assert_not_called 'restart.*grafana'
  assert_before 'bash -s -- prepare' '^rsync -ai '; assert_before '^rsync -ai ' 'daemon-reload'; assert_before 'daemon-reload' 'restart jellyfin'
  assert_out "container health"
}
test_successful_deploy_keeps_a_completed_recovery_record() {
  require_linux || return 0; setup; changed jellyfin.container; apply; assert_rc 0
  assert_called "bash -s -- complete '[0-9]{8}T[0-9]{6}Z-[0-9]+' 'dominara'"
  assert_out 'Recovery record:'
}
test_copy_failure_reports_the_failed_step_and_completed_steps() {
  require_linux || return 0; setup; changed jellyfin.container
  stub rsync 'case "$1" in -ai) echo "simulated unit copy failure" >&2; exit 23 ;; esac; exit 0'
  apply; assert_rc 23
  assert_err 'failed during: copying intended unit files'
  assert_err 'Completed steps: prepared.'
  assert_err 'Inspect with: scripts/deploy.sh --rollback'
}

transaction_setup() {
  setup; . "$FAKE/lib/brand.sh"; hs_brand_load; passthrough rsync; T="$FAKE/scripts/deploy-transaction.sh"
  Q="$HOME/.config/containers/systemd"; TIMER="$HOME/.config/systemd/user/podman-auto-update.timer.d"
  mkdir -p "$Q/jellyfin.container.d" "$TIMER" "$SB/active" "$SB/stage" "$SB/timer-stage" "$HOME/homeserver/data"
  printf 'Image=example/old:1\nContainerName=jellyfin\n' > "$Q/jellyfin.container"
  printf 'UserValue=keep\n' > "$Q/jellyfin.container.d/override.conf"
  printf 'OnCalendar=weekly\n' > "$TIMER/schedule.conf"
  printf 'keep\n' > "$HOME/homeserver/data/important.txt"
  touch "$SB/active/jellyfin.service"
  printf 'Image=example/new:2\nContainerName=jellyfin\n' > "$SB/stage/jellyfin.container"
  printf 'Image=example/grafana:3\nContainerName=grafana\n' > "$SB/stage/grafana.container"
  printf 'OnCalendar=daily\n' > "$SB/timer-stage/schedule.conf"
  stub systemctl 'case "$*" in
    *"is-active --quiet"*) unit="${@: -1}"; [ -f "$SB/active/$unit" ] && exit 0 || exit 3 ;;
    *" stop "*) rm -f "$SB/active/${@: -1}" ;;
    *" start "*) if [ -f "$SB/fail-start" ]; then rm -f "$SB/fail-start"; exit 17; fi; touch "$SB/active/${@: -1}" ;;
  esac; exit 0'
  TX=20261231T120000Z-501
}
tx_prepare() { run bash "$T" prepare "$TX" "$HS_BRAND_COMMAND" "$HOMESERVER" "$SB/stage" "$SB/timer-stage"; }

test_recovery_record_captures_previous_intended_files_units_and_images() {
  require_linux || return 0; transaction_setup; tx_prepare; assert_rc 0
  local record="$HOME/.local/state/$HS_BRAND_COMMAND/deployments/$TX"
  assert_file_has "$record/manifest" 'STATE=prepared'
  assert_file_has "$record/plan.tsv" 'quadlet/jellyfin.container'
  assert_file_has "$record/units.tsv" 'jellyfin'
  assert_file_has "$record/images.tsv" 'example/old:1'
  assert_file_has "$record/images.tsv" 'example/new:2'
  run bash "$T" mark "$TX" "$HS_BRAND_COMMAND" files-copied; assert_rc 0
  run bash "$T" fail "$TX" "$HS_BRAND_COMMAND" restarting-services 17; assert_rc 0
  assert_file_has "$record/manifest" 'STATE=failed'
  assert_file_has "$record/manifest" 'FAILED_STEP=restarting-services'
  assert_file_has "$record/completed.log" 'files-copied'
}

test_rollback_after_a_partial_apply_restores_units_but_keeps_overrides_and_data() {
  require_linux || return 0; transaction_setup; tx_prepare; assert_rc 0
  local record="$HOME/.local/state/$HS_BRAND_COMMAND/deployments/$TX"
  cp "$record/intended/quadlet/jellyfin.container" "$Q/jellyfin.container"
  touch "$SB/active/grafana.service"
  run bash "$T" preview "$TX" "$HS_BRAND_COMMAND"; assert_rc 0; assert_out 'previous or intended state'
  run bash "$T" rollback "$TX" "$HS_BRAND_COMMAND"; assert_rc 0
  assert_file_has "$Q/jellyfin.container" 'example/old:1'
  assert_no_file "$Q/grafana.container"
  assert_file_has "$Q/jellyfin.container.d/override.conf" 'UserValue=keep'
  assert_file_has "$TIMER/schedule.conf" 'OnCalendar=weekly'
  assert_file_has "$HOME/homeserver/data/important.txt" 'keep'
  assert_file_has "$record/manifest" 'STATE=rolled_back'
}

test_rollback_refuses_unrecorded_unit_edits_without_changing_them() {
  require_linux || return 0; transaction_setup; tx_prepare; assert_rc 0
  printf 'Image=example/user-edit:9\n' > "$Q/jellyfin.container"
  run bash "$T" preview "$TX" "$HS_BRAND_COMMAND"; assert_rc 1; assert_err 'changed after the deployment'
  assert_file_has "$Q/jellyfin.container" 'example/user-edit:9'
  assert_not_called 'systemctl --user stop|systemctl --user start'
}

test_interrupted_rollback_can_be_retried_after_service_start_fails() {
  require_linux || return 0; transaction_setup; tx_prepare; assert_rc 0
  local record="$HOME/.local/state/$HS_BRAND_COMMAND/deployments/$TX"
  cp "$record/intended/quadlet/jellyfin.container" "$Q/jellyfin.container"
  touch "$SB/active/jellyfin.service" "$SB/fail-start"
  run bash "$T" rollback "$TX" "$HS_BRAND_COMMAND"; assert_rc 17
  assert_file_has "$record/manifest" 'STATE=rolling_back'
  assert_file_has "$Q/jellyfin.container" 'example/old:1'
  run bash "$T" rollback "$TX" "$HS_BRAND_COMMAND"; assert_rc 0
  assert_file_has "$record/manifest" 'STATE=rolled_back'
  assert_file "$SB/active/jellyfin.service"
}
test_images_are_pulled_before_the_restart() {
  require_linux || return 0; setup; changed jellyfin.container; apply; assert_rc 0
  assert_called "podman image exists '$JELLY_IMG' \|\| podman pull -q '$JELLY_IMG'"; assert_before "podman image exists" "restart jellyfin"
}
test_host_folders_a_changed_unit_mounts_are_created_first() {
  require_linux || return 0; setup; changed jellyfin.container; apply; assert_rc 0
  assert_called 'mkdir -p "\$HOME/homeserver/jellyfin'; assert_before 'mkdir -p "\$HOME/homeserver' "restart jellyfin"
}
test_several_changed_units_restart_in_one_command() {
  require_linux || return 0; setup; changed jellyfin.container grafana.container; apply; assert_rc 0
  assert_eq 1 "$(grep -c 'systemctl --user restart' "$CALLS")" "restart commands issued"
  assert_called 'restart (jellyfin|grafana)\.service (jellyfin|grafana)\.service'
}
test_quadlet_only_deploy_stops_before_breaking_legacy_monitoring() {
  require_linux || return 0; setup; changed prometheus.container
  stub ssh 'case "$*" in *exporters.py*) exit 1 ;; esac'
  apply; assert_rc 1; assert_err "Upgrade monitoring"
  assert_not_called '^rsync -ai '; assert_not_called 'systemctl --user restart'
}
test_changes_that_are_not_container_units_restart_nothing() {
  require_linux || return 0; setup; changed monitoring.network; apply; assert_rc 0
  assert_out "No container units changed"; assert_not_called 'systemctl --user restart'; assert_called 'daemon-reload'
}
test_nothing_changed_means_no_restart() {
  require_linux || return 0; setup; apply; assert_rc 0; assert_out "No container units changed"; assert_not_called 'systemctl --user restart'
}
test_missing_secret_files_are_created_on_the_server_not_here() {
  require_linux || return 0; setup; echo "homeserver/appdata/grafana/grafana.env" > "$SB/missing"; changed jellyfin.container; apply; assert_rc 0
  assert_out "do not exist on the server yet"; assert_called 'scp .*setup-secrets.sh'; assert_called 'setup-secrets.sh --generate --templates /tmp/rdir'
  assert_called "rm -rf -- '/tmp/rdir'"; assert_before 'setup-secrets.sh --generate' '^rsync -ai '
  assert_not_out "PASSWORD" "no secret may pass through this machine"
}
test_secrets_that_are_still_missing_after_setup_stop_the_deploy() {
  require_linux || return 0; setup; export KEEP_MISSING=1; echo "homeserver/appdata/grafana/grafana.env" > "$SB/missing"; changed jellyfin.container; apply
  assert_rc 1; assert_out "Still missing after setup"; assert_not_called 'restart'; assert_not_called '^rsync -ai '
}
test_the_timer_dropin_is_synced_too() {
  require_linux || return 0; setup; changed jellyfin.container; apply; assert_called 'rsync -a --checksum systemd-user/podman-auto-update.timer.d/'
}
test_drop_in_folders_on_the_server_are_protected_from_delete() {
  require_linux || return 0; setup; dry; assert_called "rsync -ain --checksum --delete --exclude=\*.d/ --exclude=\*.d "
}
# a settings file for this (pretend) machine: usercfg GROUP LINE...
usercfg() { local g="$1"; shift; mkdir -p "$HOME/.config/homeserver"; printf '%s\n' "$@" > "$HOME/.config/homeserver/$g.conf"; }

# ---- settings ----
test_the_server_address_can_come_from_the_settings() {
  require_linux || return 0; setup; unset HOMESERVER; usercfg host 'HOMESERVER=me@192.0.2.99'; dry; assert_rc 0; assert_called 'me@192.0.2.99'
}
test_a_missing_address_says_where_to_put_it() {
  require_linux || return 0; setup; unset HOMESERVER; dry; assert_rc 1; assert_err "set HOMESERVER=<user>@<server-ip>"; assert_err "host.conf"
}

test_an_optional_unit_can_be_switched_on_by_the_setting_and_the_older_file_still_works_and_they_merge() {
  require_linux || return 0; setup; echo 'Image=example/x:1' > "$FAKE/optional/extra.container"; echo 'Image=example/y:1' > "$FAKE/optional/other.container"
  usercfg services 'SERVICES_OPTIONAL="extra"'; dry; assert_rc 0; assert_out "(optional service switched on: extra)"; assert_not_out "switched on: other"
  printf 'extra\nother\n' > "$FAKE/optional/enabled"; dry; assert_rc 0; assert_eq 1 "$(printf '%s\n' "$O" | grep -c 'switched on: extra')" "each unit once"; assert_out "(optional service switched on: other)"
}
test_a_setting_that_names_an_optional_unit_that_does_not_exist_is_an_error() {
  require_linux || return 0; setup; usercfg services 'SERVICES_OPTIONAL="ghost"'; dry; assert_rc 1; assert_err 'optional service "ghost" (SERVICES_OPTIONAL or optional/enabled) has no optional/ghost.container'
}
run_tests "$@"
