#!/usr/bin/env bash
# brand.conf, the management command, the wizard screens and the way into the databases (scripts/dominara, wizard.sh, db.sh, install-command.sh, lib/wizard.sh).
# The machine is pretend (tests/lib_lifecycle.sh); the hardware is a saved machine (tests/fixtures/machines); screens are driven in the number-key mode a pipe gets.
. "$(dirname "$0")/lib.sh"; . "$(dirname "$0")/lib_lifecycle.sh"
FX="$TESTS_DIR/fixtures/machines"
# D args... : the management command, on a pretend machine whose units live in the home folder (where the scripts look)
D()  { run env HS_PROBE_ROOT="$FX/${MACHINE:-elitedesk-after}/root" HS_PROBE_FIXTURE="$FX/${MACHINE:-elitedesk-after}" HS_WIZARD_PASS="--no-start" LC_ALL=C.UTF-8 TERM=dumb bash "$FAKE/scripts/dominara" "$@"; }
DI() { local input="$1"; shift; run_in "$input" env HS_PROBE_ROOT="$FX/${MACHINE:-elitedesk-after}/root" HS_PROBE_FIXTURE="$FX/${MACHINE:-elitedesk-after}" HS_WIZARD_PASS="--no-start" LC_ALL=C.UTF-8 TERM=dumb bash "$FAKE/scripts/dominara" "$@"; }
world() { lc_sys_world; UD="$HOME/.config/containers/systemd"; mkdir -p "$UD"; }

test_homepage_is_a_separate_port_80_choice() {
  world
  D add homepage --dry-run
  assert_rc 0; assert_out "port 80, private IPv4"; assert_no_file "$SB/installer.log"
  D add media --dry-run
  assert_rc 0; assert_not_out "port 80, private IPv4"
}

test_media_preview_is_grouped_and_unchecked() {
  world
  local mode app
  for mode in add wizard; do
    DI 'q' "$mode" --plain
    assert_out 'Optional media apps (Preview)'
    for app in qBittorrent Radarr Sonarr Prowlarr Bazarr Seerr; do assert_out "[ ] $app"; done
    assert_not_out 'Continue with preview apps?'
  done
  DI 'q' add --plain --preview-media
  assert_out 'Optional media apps (Preview)'; assert_no_file "$SB/installer.log"
  D add qbittorrent radarr --dry-run
  assert_out 'Some installation and recovery scenarios'; assert_not_out 'Continue with preview apps?'
  assert_rc 0; assert_out 'Ordinary connection'; assert_out 'localhost access'
  assert_out 'media-apps'; assert_out '/media/movies:rw'; assert_not_out '/media/tv:rw'
}
test_media_preview_notice_is_once_per_selection_and_precedes_install_consent() {
  world
  DI $'1\nn\n' add radarr sonarr --plain
  assert_rc 0; assert_eq 1 "$(grep -c 'Continue with preview apps?' <<< "$O")"
  assert_out 'Go ahead and install?'; assert_out 'Nothing was changed.'
  assert_no_file "$HOME/.config/homeserver/wizard/services.conf"
  DI $'q\n' add radarr --plain
  assert_not_out 'Go ahead and install?'; assert_out 'Nothing was changed.'
  D add media --dry-run; assert_not_out 'Some installation and recovery scenarios'
}
test_media_preview_back_keeps_draft_and_allows_deselecting_everything() {
  world
  local before; before="$(lc_snapshot)" || return 1
  DI $'1 14 15\n\n2\n1 14 15\n\n' add --plain
  assert_rc 0; assert_out 'Continue with preview apps?'
  assert_eq 2 "$(grep -cF '[x] Radarr' <<< "$O")"
  assert_out 'Nothing chosen, nothing changed.'; assert_not_out 'Go ahead and install?'
  assert_eq "$before" "$(lc_snapshot)"
}
test_preview_labels_follow_installed_apps_through_status_remove_and_repair() {
  world; lc_install radarr
  D status --plain; assert_rc 0; assert_out 'Radarr — organize movies (Preview)'
  assert_eq 6 "$(grep -cF '(Preview)' <<< "$O")"
  DI 'q' add --plain; assert_not_out '[ ] Radarr'
  DI 'q' remove --plain; assert_out 'Optional media apps (Preview)'; assert_out '[ ] Radarr'; assert_not_out '[ ] Sonarr'
  D repair --dry-run; assert_not_out 'Repair: Radarr'
  D repair sonarr --dry-run; assert_rc 1; assert_err 'sonarr is not installed'
  : > "$SB/active"
  local before; before="$(lc_snapshot)" || return 1
  D repair --dry-run; assert_rc 0; assert_out 'Repair: Radarr — organize movies (Preview)'
  assert_not_out 'Repair: Sonarr'; assert_eq "$before" "$(lc_snapshot)"
}

# ---- brand ----
test_the_brand_is_read_from_one_file_and_the_product_is_called_dominara() {
  run bash -c ". '$REPO/lib/brand.sh'; hs_brand_load; echo \"\$HS_BRAND_NAME|\$HS_BRAND_COMMAND\""; assert_out "Dominara|dominara"
}
test_a_broken_brand_file_is_reported_and_safe_words_are_used() {
  printf 'BRAND_NAME="X"\nBRAND_COMMAND="Bad Name"\nWHAT=1\n' > "$SB/b.conf"
  run env HS_BRAND_FILE="$SB/b.conf" bash -c ". '$REPO/lib/brand.sh'; hs_brand_load; echo \"rc=\$? \$HS_BRAND_COMMAND\""; assert_out "rc=1 homeserver"; assert_err "not a setting"; assert_err "BRAND_COMMAND must be"
  run env HS_BRAND_FILE="$SB/none.conf" bash -c ". '$REPO/lib/brand.sh'; hs_brand_load; echo \"rc=\$? \$HS_BRAND_NAME\""; assert_out "rc=0 Home Server"
}

# ---- the command ----
test_the_logo_shows_in_help_and_the_installer_and_stays_plain_off_a_terminal() {
  world; D help; assert_rc 0; assert_out "Your domain. Your rules."; assert_out "SELF-HOSTED / SELF-GOVERNED / SELF-RELIANT"; assert_out "Faraz Noor and the Dominara contributors"; assert_out "Apache License 2.0"
  assert_not_out "█"; assert_not_out $'\033'
  D version; assert_rc 0; assert_not_out "Apache License"; D logo; assert_rc 0; assert_out "SELF-RELIANT"
  run bash -c "export LANG=en_US.UTF-8 COLUMNS=80; . '$REPO/lib/brand.sh'; hs_brand_load; . '$REPO/lib/tui.sh'; tui_init; _logo_fits() { return 0; }; tui_logo"; assert_out "██████╗"; assert_out "SELF-GOVERNED"; assert_out "© 2026 Faraz Noor"
  run bash -c ". '$REPO/lib/logo.sh'; for r in \"\${HS_LOGO_ROWS[@]}\"; do echo \"\${#r}\"; done | sort -u"; assert_eq "65" "$O" "every row of the logo is the same width"
}
test_help_names_the_command_from_the_brand_and_every_screen() {
  world; D help; assert_rc 0; assert_out "Dominara: Your own server, in your own home"; assert_out "dominara add [MODULE]"; assert_out "dominara db immich|nextcloud"; assert_not_out "<command>"
}
test_version_and_unknown_commands() {
  world; D version; assert_rc 0; assert_out "Dominara (dominara)"; D frobnicate; assert_rc 2; assert_err 'I do not know "frobnicate"'
}
test_the_command_reaches_the_engine_and_the_probe() {
  world; D module list; assert_rc 0; assert_out "media"; D probe --decide; assert_rc 0; assert_out "ok|gpu|"
  D probe; assert_out "What I found:"
}
test_the_link_makes_the_command_work_from_anywhere_and_a_rename_moves_it() {
  world; local bin="$SB/bin"; run env HS_BIN_DIR="$bin" bash "$FAKE/scripts/install-command.sh"; assert_rc 0; assert_out "The command is now:  dominara"; [ -L "$bin/dominara" ] || _fail "no link"
  run env HOME="$HOME" bash -c "'$bin/dominara' version"; assert_out "Dominara (dominara)"
  printf 'BRAND_NAME="Other"\nBRAND_COMMAND=other\n' > "$FAKE/brand.conf"; run env HS_BIN_DIR="$bin" bash "$FAKE/scripts/install-command.sh"; assert_out "Removed the old command: dominara"; [ -L "$bin/other" ] && [ ! -e "$bin/dominara" ] || _fail "the rename did not move the link"
  run env HS_BIN_DIR="$bin" bash "$FAKE/scripts/install-command.sh" --remove; [ ! -e "$bin/other" ] || _fail "not removed"
}
test_every_new_terminal_finds_the_command_because_one_marked_block_is_added_to_bashrc() {
  world; printf 'export FOO=1\nalias ll="ls -l"\n' > "$SB/bashrc"
  run env HS_BASHRC="$SB/bashrc" bash "$FAKE/scripts/install-command.sh"; assert_rc 0; assert_out "Added ~/.local/bin to the PATH of every new terminal"
  assert_file_has "$SB/bashrc" "# >>> dominara >>>"; assert_file_has "$SB/bashrc" 'export PATH="$HOME/.local/bin:$PATH"'; assert_file_has "$SB/bashrc" "export FOO=1"
  run env HS_BASHRC="$SB/bashrc" bash "$FAKE/scripts/install-command.sh"; assert_not_out "Added ~/.local/bin"; assert_eq 1 "$(grep -c '>>> dominara >>>' "$SB/bashrc")" "added once, not on every run"
  # and a shell that reads it really finds the command
  run env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c ". '$SB/bashrc'; command -v dominara"; assert_out "$HOME/.local/bin/dominara"
  run env HS_BASHRC="$SB/bashrc" bash "$FAKE/scripts/install-command.sh" --remove; assert_out "Removed the PATH lines"; assert_not_contains "$(cat "$SB/bashrc")" "dominara"; assert_eq "export FOO=1
alias ll=\"ls -l\"" "$(cat "$SB/bashrc")" "the rest of the file is untouched"
}
test_a_missing_bashrc_is_created_and_a_custom_bin_folder_is_left_alone() {
  world; rm -f "$SB/none-rc"; run env HS_BASHRC="$SB/none-rc" bash "$FAKE/scripts/install-command.sh"; assert_file_has "$SB/none-rc" "# >>> dominara >>>"
  run env HS_BASHRC="$SB/other-rc" HS_BIN_DIR="$SB/elsewhere" bash "$FAKE/scripts/install-command.sh"; [ ! -e "$SB/other-rc" ] || _fail "a PATH block was added for a folder that is not ~/.local/bin"
}
test_after_the_wizard_it_offers_a_fresh_terminal_with_the_command_ready() {
  world; printf '#!/bin/sh\necho "FRESH SHELL started: $*"\n' > "$SB/fakeshell"; chmod +x "$SB/fakeshell"; local W='What would you like to add'
  run_pty --timeout 30 --size 100x40 --keys "$W=>\x1b[B" --keys "$W=>\x1b[B" --keys "$W=>\x1b[B" --keys "$W=>\x1b[B" --keys "$W=>\x1b[B" --keys "$W=>\x20" --keys "$W=>\n" --expect 'Go ahead and install.*=>y' --expect 'fresh terminal session.*=>y' -- env SHELL="$SB/fakeshell" HS_PROBE_ROOT="$FX/nvidia-box/root" HS_PROBE_FIXTURE="$FX/nvidia-box" LC_ALL=C.UTF-8 TERM=xterm-256color bash "$FAKE/scripts/dominara" add
  assert_rc 0; assert_out "Open a fresh terminal session now"; assert_out "FRESH SHELL started: -l"; assert_not_out "Set up the optional MCP OBSERVE adapter"
  # answering no (or having the command on the PATH already, or --yes) opens nothing
  run_pty --timeout 30 --size 100x40 --keys "$W=>\x1b[B" --keys "$W=>\x1b[B" --keys "$W=>\x1b[B" --keys "$W=>\x1b[B" --keys "$W=>\x1b[B" --keys "$W=>\x20" --keys "$W=>\n" --expect 'Go ahead and install.*=>y' --expect 'fresh terminal session.*=>n' -- env SHELL="$SB/fakeshell" HS_PROBE_ROOT="$FX/nvidia-box/root" HS_PROBE_FIXTURE="$FX/nvidia-box" LC_ALL=C.UTF-8 TERM=xterm-256color bash "$FAKE/scripts/dominara" add
  assert_rc 0; assert_not_out "FRESH SHELL"
  D add nas --plain --yes; assert_not_out "fresh terminal session"
}
test_the_link_never_overwrites_a_file_that_is_not_its_own() {
  world; local bin="$SB/bin2"; mkdir -p "$bin"; echo mine > "$bin/dominara"; run env HS_BIN_DIR="$bin" bash "$FAKE/scripts/install-command.sh"; assert_rc 1; assert_err "left alone"; assert_eq "mine" "$(cat "$bin/dominara")"
}

# ---- status ----
test_status_shows_each_module_its_state_where_it_came_from_and_its_address() {
  world; lc_install jellyfin; D status --plain; assert_rc 0; assert_out "Stream my movies and music"; assert_out "running"; assert_out "http://"; assert_out ":8096"; assert_out "not installed"; assert_not_out "╭"
  D status; assert_out "dominara add"
}
test_status_changes_nothing() {
  world; lc_install jellyfin; local before; before="$(find "$SB" "$HOME" -type f -not -name calls.log -not -name out.txt -not -name err.txt -not -name cmds.log | sort | xargs cat | wc -c)"
  D status --plain >/dev/null; assert_eq "$before" "$(find "$SB" "$HOME" -type f -not -name calls.log -not -name out.txt -not -name err.txt -not -name cmds.log | sort | xargs cat | wc -c)"
}

# ---- the wizard ----
test_the_wizard_looks_at_the_computer_first_and_stops_when_it_must() {
  world; MACHINE=elitedesk-port-clash D wizard --plain; assert_rc 1; assert_out "Something else on this computer already uses port"; assert_out "I cannot go on until that is fixed. Nothing was changed."; assert_not_out "What should your server do"
}
test_a_dry_run_shows_the_plan_and_the_hard…5733 tokens truncated…the_database_which_already_has_the_new_password() {
  # found on the real server: occ needs the database, so changing the database first made occ unable to write the new password
  dbworld; DB nextcloud reset-password --yes; assert_not_contains "$(cat "$SB/cmds.log")" " occ "; assert_not_contains "$(cat "$SB/cmds.log")" "config:system:set"
}
test_if_nextcloud_config_update_fails_the_same_credential_is_reused_on_retry() {
  dbworld; touch "$SB/php-fails"; DB nextcloud reset-password --yes; assert_rc 1; assert_err "config.php could not be updated"; assert_file_has "$HS_APPDATA/nextcloud/.dominara-password-rotation" "STATE=pending"
  local pending; pending="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/nextcloud/postgres.env.rotation.pending")"; assert_eq "$pending" "$(cat "$SB/role-nextcloud")"; assert_eq "oldpassword2222" "$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/nextcloud/postgres.env")"; assert_eq "600" "$(file_mode "$HS_APPDATA/nextcloud/postgres.env.rotation.pending")"; assert_eq "600" "$(file_mode "$HS_APPDATA/nextcloud/server.env.rotation.pending")"; assert_eq "600" "$(file_mode "$HS_APPDATA/nextcloud/.dominara-password-rotation")"; assert_not_contains "$O$E" "$pending"; assert_not_contains "$(cat "$SB/cmds.log")" "$pending"
  rm "$SB/php-fails"; DB nextcloud reset-password --yes; assert_rc 0; assert_out "Resuming the pending password rotation"; assert_eq "$pending" "$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/nextcloud/postgres.env")"; assert_no_file "$HS_APPDATA/nextcloud/.dominara-password-rotation"
}
test_if_the_database_refuses_nothing_else_is_changed() {
  dbworld; touch "$SB/psql-fails"; DB immich reset-password --yes; assert_rc 1; assert_err "database refused the change; pending recovery state was kept"
  assert_eq "oldpassword1111" "$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/immich/postgres.env")"; assert_eq "oldpassword1111" "$(sed -n 's/^DB_PASSWORD=//p' "$HS_APPDATA/immich/server.env")"; assert_file_has "$HS_APPDATA/immich/.dominara-password-rotation" "STATE=pending"
  local pending; pending="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/immich/postgres.env.rotation.pending")"; assert_not_contains "$O$E" "$pending"; assert_not_contains "$(cat "$SB/cmds.log")" "$pending"; rm "$SB/psql-fails"; DB immich reset-password --yes; assert_rc 0; assert_eq "$pending" "$(cat "$SB/role-immich")"; assert_eq "$pending" "$(sed -n 's/^DB_PASSWORD=//p' "$HS_APPDATA/immich/server.env")"
}
test_an_empty_recovery_marker_before_staging_can_start_a_fresh_rotation() {
  dbworld; printf 'STATE=pending\n' > "$HS_APPDATA/immich/.dominara-password-rotation"; chmod 600 "$HS_APPDATA/immich/.dominara-password-rotation"
  DB immich reset-password --yes; assert_rc 0; assert_out "Database credential verified"; assert_no_file "$HS_APPDATA/immich/.dominara-password-rotation"
  local current; current="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/immich/postgres.env")"; assert_eq "$current" "$(cat "$SB/role-immich")"; [ "$current" != oldpassword1111 ] || _fail "fresh rotation did not generate a new credential"
}
test_a_database_commit_followed_by_an_error_is_detected_and_resumed_without_a_second_password() {
  dbworld; touch "$SB/psql-after-fails"; DB immich reset-password --yes; assert_rc 1; assert_file_has "$HS_APPDATA/immich/.dominara-password-rotation" "STATE=pending"
  local pending; pending="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/immich/postgres.env.rotation.pending")"; assert_eq "$pending" "$(cat "$SB/role-immich")"; assert_not_contains "$O$E" "$pending"; assert_not_contains "$(cat "$SB/cmds.log")" "$pending"
  rm "$SB/psql-after-fails"; DB immich reset-password --yes; assert_rc 0; assert_eq "$pending" "$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/immich/postgres.env")"; assert_eq "1" "$(wc -l < "$SB/db-updates" | tr -d ' ')" "retry detects the committed DB change"
}
test_a_failed_restart_keeps_recovery_state_and_retry_finishes_the_same_rotation() {
  dbworld; touch "$SB/restart-fails"; DB immich reset-password --yes; assert_rc 1; assert_err "Could not restart immich"; assert_file_has "$HS_APPDATA/immich/.dominara-password-rotation" "STATE=pending"
  assert_file_has "$HOME/.local/state/dominara/event-history.jsonl" '"operation":"db-reset"'
  assert_file_has "$HOME/.local/state/dominara/event-history.jsonl" '"outcome":"failed"'
  local pending; pending="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/immich/postgres.env")"; rm "$SB/restart-fails"; DB immich reset-password --yes; assert_rc 0; assert_eq "$pending" "$(sed -n 's/^DB_PASSWORD=//p' "$HS_APPDATA/immich/server.env")"; assert_no_file "$HS_APPDATA/immich/.dominara-password-rotation"
}
test_health_failure_keeps_the_rotation_recoverable_until_the_app_is_healthy() {
  dbworld; touch "$SB/health-fails"
  DB immich reset-password --yes; assert_rc 1; assert_err "application health is unhealthy"
  assert_file_has "$HS_APPDATA/immich/.dominara-password-rotation" "PHASE=database-updated"
  assert_file "$HS_APPDATA/immich/postgres.env.rotation.pending"
  rm -f "$SB/health-fails"
  DB immich reset-password --yes; assert_rc 0; assert_no_file "$HS_APPDATA/immich/.dominara-password-rotation"
  assert_no_file "$HS_APPDATA/immich/postgres.env.rotation.pending"
}
test_copy_before_stage_update_cannot_be_mistaken_for_a_completed_rotation() {
  dbworld
  local old=0123456789ABCDEF0123456789ABCDEF real_python3
  printf 'POSTGRES_PASSWORD=%s\nPOSTGRES_USER=immich\nPOSTGRES_DB=immich\n' "$old" > "$HS_APPDATA/immich/postgres.env"
  printf 'DB_PASSWORD=%s\nDB_USERNAME=immich\n' "$old" > "$HS_APPDATA/immich/server.env"
  printf '%s\n' "$old" > "$SB/role-immich"
  real_python3="$(PATH="$ORIG_PATH" command -v python3)"; export TEST_REAL_PYTHON3="$real_python3"
  stub python3 'if [ -f "$SB/python-fails" ]; then rm -f "$SB/python-fails"; exit 79; fi; exec "$TEST_REAL_PYTHON3" "$@"'
  touch "$SB/python-fails"
  DB immich reset-password --yes; assert_rc 1; assert_err "Could not stage the database credential"
  assert_no_file "$HS_APPDATA/immich/postgres.env.rotation.pending"
  DB immich reset-password --yes; assert_rc 0
  local current; current="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/immich/postgres.env")"
  assert_ne "$old" "$current" "retry must create a new credential after an interrupted copy"
  assert_eq "$current" "$(cat "$SB/role-immich")"
}
test_concurrent_password_rotations_are_serialized_by_the_lifecycle_lock() {
  require_linux || return 0; dbworld; touch "$SB/pause-psql"
  env HS_APPDATA="$HS_APPDATA" bash "$FAKE/scripts/db.sh" immich reset-password --yes > "$SB/first.out" 2> "$SB/first.err" & local pid=$!
  for _ in $(seq 1 200); do [ -f "$SB/psql-entered" ] && break; sleep 0.05; done
  assert_file "$SB/psql-entered"
  DB immich reset-password --yes; assert_rc 1; assert_err "Another module operation is running"
  touch "$SB/psql-release"; wait "$pid"; assert_eq 0 "$?" "the first rotation completes"
  assert_eq 1 "$(wc -l < "$SB/db-updates" | tr -d ' ')" "only one rotation reached the database"
}
test_partial_nextcloud_env_promotion_keeps_and_reuses_the_same_credential() {
  dbworld; TEST_REAL_MV="$(PATH="$ORIG_PATH" command -v mv)"; export TEST_REAL_MV; stub mv 'case "$2" in */nextcloud/server.env) if [ -f "$SB/mv-fails" ]; then rm "$SB/mv-fails"; exit 1; fi ;; esac; "$TEST_REAL_MV" "$@"'; touch "$SB/mv-fails"
  DB nextcloud reset-password --yes; assert_rc 1; assert_err "one env file remains staged"; assert_file_has "$HS_APPDATA/nextcloud/.dominara-password-rotation" "STATE=pending"
  local pending; pending="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/nextcloud/server.env.rotation.pending")"; assert_eq "$pending" "$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/nextcloud/postgres.env")"; assert_eq "$pending" "$(cat "$SB/config-password")"
  DB nextcloud reset-password --yes; assert_rc 0; assert_eq "$pending" "$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/nextcloud/server.env")"; assert_eq "$pending" "$(cat "$SB/role-oc_admin")"; assert_no_file "$HS_APPDATA/nextcloud/.dominara-password-rotation"
}
# ---- hardware offers (the NVIDIA card, disk health) ----
nvstub() { printf '#!/usr/bin/env bash\necho "setup-nvidia $*" >> "$SB/nv.log"\n' > "$FAKE/scripts/setup-nvidia.sh"; printf '#!/usr/bin/env bash\necho "setup-smart $*" >> "$SB/nv.log"\n' > "$FAKE/scripts/setup-smart.sh"; chmod +x "$FAKE/scripts/setup-nvidia.sh" "$FAKE/scripts/setup-smart.sh"; : > "$SB/nv.log"; mkdir -p "$SB/nvempty"; export HS_NV_ROOT="$SB/nvempty"; }
HWENV() { mkdir -p "$SB/nvempty"; printf 'env HS_NV_ROOT=%s/nvempty HS_NO_SHELL_RESTART=1 HS_NO_QR_OFFER=1 HS_WIZARD_PASS=--no-start HS_PROBE_ROOT=%s/nvidia-box/root HS_PROBE_FIXTURE=%s/nvidia-box LC_ALL=C.UTF-8 TERM=xterm-256color' "$SB" "$FX" "$FX"; }
test_without_a_keyboard_the_nvidia_offer_is_named_but_nothing_is_done() {
  world; nvstub; MACHINE=nvidia-box D add media --plain --yes; assert_rc 0; assert_out "This computer can also: nvidia"; assert_out "dominara hardware"
  [ ! -s "$SB/nv.log" ] || _fail "the NVIDIA setup ran without being asked"
}
test_at_a_keyboard_yes_runs_the_nvidia_setup_lists_it_on_the_review_and_remembers_the_restart() {
  world; nvstub; local E1; E1="$(HWENV)"
  run_pty --timeout 40 --size 100x40 --expect 'Should Jellyfin update itself.*=>n' --expect 'Set that up too.*=>y' --expect 'Go ahead and install.*=>y' -- $E1 bash "$FAKE/scripts/dominara" add media
  assert_rc 0; assert_out "Also, because of this computer: use the NVIDIA graphics card"; assert_file_has "$SB/nv.log" "setup-nvidia --yes"
  assert_file_has "$HOME/.config/homeserver/pending-hardware" "nvidia"; assert_out "A RESTART IS NEEDED to finish the NVIDIA setup"
}
test_at_a_keyboard_no_leaves_the_card_alone_and_names_the_later_command() {
  world; nvstub; local E1; E1="$(HWENV)"
  run_pty --timeout 40 --size 100x40 --expect 'Should Jellyfin update itself.*=>n' --expect 'Set that up too.*=>n' --expect 'Go ahead and install.*=>y' -- $E1 bash "$FAKE/scripts/dominara" add media
  assert_rc 0; assert_out "dominara hardware"; [ ! -s "$SB/nv.log" ] || _fail "the NVIDIA setup ran after a no"; assert_no_file "$HOME/.config/homeserver/pending-hardware"
}
test_the_hardware_command_sets_up_what_an_installed_server_could_use_and_a_failure_stops_nothing() {
  world; nvstub; lc_install jellyfin; MACHINE=nvidia-box D hardware --plain --yes; assert_rc 0; assert_file_has "$SB/nv.log" "setup-nvidia --yes"; assert_file_has "$HOME/.config/homeserver/pending-hardware" "nvidia"
  rm -f "$HOME/.config/homeserver/pending-hardware"; printf '#!/usr/bin/env bash\nexit 1\n' > "$FAKE/scripts/setup-nvidia.sh"
  MACHINE=nvidia-box D hardware --plain --yes; assert_rc 0; assert_out "The NVIDIA setup did not finish"
}
test_after_the_restart_the_pending_nvidia_step_finishes_by_itself_and_is_forgotten() {
  world; nvstub; lc_install jellyfin; mkdir -p "$HOME/.config/homeserver" "$SB/nvroot/proc/driver/nvidia" "$SB/nvroot/etc/cdi"; echo nvidia > "$HOME/.config/homeserver/pending-hardware"
  : > "$SB/nvroot/proc/driver/nvidia/version"
  MACHINE=nvidia-box D hardware --plain; assert_out "waiting for a restart"; assert_file_has "$HOME/.config/homeserver/pending-hardware" "nvidia"
  : > "$SB/nvroot/etc/cdi/nvidia.yaml"; export HS_NV_ROOT="$SB/nvroot"; MACHINE=nvidia-box D hardware --plain; unset HS_NV_ROOT
  assert_out "The NVIDIA driver is running. Finishing the setup"; assert_no_file "$HOME/.config/homeserver/pending-hardware"
}
run_tests "$@"
