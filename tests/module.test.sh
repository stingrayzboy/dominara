#!/usr/bin/env bash
# scripts/module.sh: list, status, adopt, receipt and select. The real manifests, units and loader; systemctl and dpkg-query are stand-ins that answer from files.
. "$(dirname "$0")/lib.sh"

setup() { mkrepo; M="$FAKE/scripts/module.sh"; UD="$SB/units"; mkdir -p "$UD"; : > "$SB/active"; : > "$SB/pkgs"
  stub systemctl 'u="${@: -1}"; case "$*" in *is-active*) grep -qxF "$u" "$SB/active"; exit $? ;; esac; exit 0'
  stub podman 'if [ "$1" = unshare ] && [ "$2" = rm ]; then shift 2; rm -rf -- "$@"; fi; exit 0'
  stub dpkg-query 'p="${@: -1}"; if grep -qxF "$p" "$SB/pkgs"; then printf "install ok installed"; exit 0; fi; exit 1'; }
mod() { run bash "$M" "$@" --units "$FAKE/quadlet" --installed "$UD"; }
have() { local u; for u in "$@"; do cp "$FAKE/quadlet/$u.container" "$UD/"; echo "$u.service" >> "$SB/active"; done; }
all_units() { have jellyfin immich-server immich-machine-learning immich-database immich-redis nextcloud nextcloud-database nextcloud-redis prometheus node-exporter grafana loki alloy; }
DEFAULT="jellyfin immich-server immich-machine-learning nextcloud prometheus grafana loki alloy"
RC_DIR() { echo "$HOME/.config/homeserver/receipts"; }

test_list_describes_every_module_in_plain_words() {
  setup; mod list; assert_rc 0; assert_out "Stream my movies and music"; assert_out "Jellyfin: your own Netflix"; assert_out "Back up my family's photos"; assert_out "Replace Google Drive"
  assert_out "Be the box under my TV"; assert_out "needs: media"; assert_out "Reach my server when I am away"; assert_out "AI assistant tools (MCP)"; assert_out "about 1024 MB of memory"
}
test_mcp_uses_the_regular_add_and_remove_module_flow() {
  setup
  run env LC_ALL=C.UTF-8 TERM=dumb bash "$FAKE/scripts/dominara" add mcp --plain --dry-run
  assert_rc 0; assert_out "AI assistant tools (MCP)"; assert_out "dry run: nothing will be changed"; assert_not_out "HOST_GPU="
  assert_no_file "$HOME/homelab/mcp"
  run env LC_ALL=C.UTF-8 TERM=dumb bash "$FAKE/scripts/dominara" add mcp --plain --yes
  assert_rc 0; assert_file "$HOME/homelab/mcp/venv/.dominara-mcp-observe"; assert_file_has "$SB/installer.log" "installer setup-mcp-observe.sh"
  run env HOME="$HOME" bash "$FAKE/scripts/module.sh" remove mcp --dry-run --units "$FAKE/quadlet" --installed "$SB/units"
  assert_rc 0; assert_out "would: remove the configuration copy $HOME/homelab/mcp"; assert_file "$HOME/homelab/mcp/venv/.dominara-mcp-observe"
  run env HOME="$HOME" bash "$FAKE/scripts/dominara" remove mcp --plain --yes
  assert_rc 0; assert_out "Done."; assert_not_called '^sudo '; assert_no_file "$HOME/homelab/mcp"
}
test_status_on_a_clean_machine_says_nothing_is_installed_and_what_would_be() {
  setup; mod status; assert_rc 0; assert_out "Modules on this server"; assert_not_out "running"; assert_not_out "stopped"; assert_out "Installing next (SERVICES_ENABLED): $DEFAULT"
  assert_eq "$(find "$FAKE/modules" -name module.conf | wc -l | tr -d ' ')" "$(printf '%s\n' "$O" | grep -c '^  [a-z-]* .*absent')" "every module absent"
}
test_status_on_a_server_built_the_readme_way_shows_four_running_modules() {
  setup; all_units; mod status; assert_rc 0
  for m in media photos files monitoring; do assert_eq 1 "$(printf '%s\n' "$O" | grep -c "^  $m .* running")" "$m running"; done
  assert_eq 7 "$(printf '%s\n' "$O" | grep -Ec '^  (settop|nas|console|remote|backup|homepage|mcp)[[:space:]]+absent')" "the system modules are not installed"; assert_not_out "not in SERVICES_ENABLED"
}
test_status_json_is_a_structured_machine_contract() {
  setup; have jellyfin; mod status --json; assert_rc 0
  python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); assert d["schema"]==1 and d["ok"] is True; media=next(x for x in d["modules"] if x["id"]=="media"); assert media["state"]=="running" and media["receipt"]=="-"' <<< "$O"
}
test_a_partly_installed_module_says_which_unit_is_missing_or_stopped() {
  setup; have prometheus; mod status; assert_out "partial"; assert_out "grafana: not installed"
  cp "$FAKE/quadlet/grafana.container" "$UD/"; mod status; assert_out "grafana: installed but not running"
}
test_a_stopped_module_is_reported_as_stopped() { setup; cp "$FAKE/quadlet/jellyfin.container" "$UD/"; mod status; assert_eq 1 "$(printf '%s\n' "$O" | grep -c '^  media .* stopped')"; }
test_a_module_that_is_installed_but_not_chosen_is_called_out() {
  setup; all_units; mkdir -p "$HOME/.config/homeserver/wizard"; printf 'SERVICES_ENABLED="jellyfin"\n' > "$HOME/.config/homeserver/wizard/services.conf"
  mod status; assert_out "installed, but not in SERVICES_ENABLED"; assert_eq 3 "$(printf '%s\n' "$O" | grep -c 'not in SERVICES_ENABLED: bootstrap')" "photos, files, monitoring"
}
test_a_package_with_nothing_of_ours_is_found_not_installed() {
  setup; echo samba >> "$SB/pkgs"; mod status; assert_eq 1 "$(printf '%s\n' "$O" | grep -c '^  nas .* found')"; assert_out "the package is installed, but nothing was set up by this project"
}
test_status_can_measure_the_data() {
  setup; have jellyfin; mkdir -p "$HOME/homeserver/media/movies"; head -c 100000 /dev/zero > "$HOME/homeserver/media/movies/a.bin"; mod status --sizes; assert_out "data: $HOME/homeserver/media/movies"
  mod status; assert_not_out "data:"
}

# ---- receipts and adoption ----
test_adopt_dry_run_shows_the_receipts_and_writes_nothing() {
  setup; all_units; mod adopt --dry-run; assert_rc 0; assert_out "would record a receipt (inferred)"; assert_out 'UNITS="jellyfin"'; assert_out "(dry run: nothing was written)"; assert_no_file "$(RC_DIR)"
}
test_adopt_records_an_inferred_receipt_for_each_installed_module_and_only_those() {
  setup; have jellyfin nextcloud nextcloud-database nextcloud-redis; mod adopt; assert_rc 0
  assert_file "$(RC_DIR)/media.receipt"; assert_file "$(RC_DIR)/files.receipt"; assert_no_file "$(RC_DIR)/photos.receipt"; assert_no_file "$(RC_DIR)/nas.receipt"
  assert_file_has "$(RC_DIR)/files.receipt" "SOURCE=inferred"; assert_file_has "$(RC_DIR)/files.receipt" 'UNITS="nextcloud nextcloud-database nextcloud-redis"'; assert_file_has "$(RC_DIR)/media.receipt" "RECORDED_AT="
}
test_adopt_leaves_an_existing_receipt_alone_unless_asked_to_refresh() {
  setup; have jellyfin; mod adopt; local t; t=$(stat -c %Y "$(RC_DIR)/media.receipt"); mod adopt; assert_out "already has a receipt (inferred)"; assert_eq "$t" "$(stat -c %Y "$(RC_DIR)/media.receipt")"
  have nextcloud; mod adopt --refresh --source installer media; assert_rc 0; assert_file_has "$(RC_DIR)/media.receipt" "SOURCE=installer"; assert_no_file "$(RC_DIR)/files.receipt"
}
test_adopt_with_ids_only_touches_those() {
  setup; all_units; mod adopt photos; assert_file "$(RC_DIR)/photos.receipt"; assert_no_file "$(RC_DIR)/media.receipt"
}
test_adopt_records_a_package_for_a_system_module_as_unproven() {
  setup; echo restic >> "$SB/pkgs"; mkdir -p "$HOME/.config/systemd/user"; touch "$HOME/.config/systemd/user/homeserver-backup.timer"; mod adopt; assert_file_has "$(RC_DIR)/backup.receipt" 'PACKAGES_PRESENT="restic"'; assert_file_has "$(RC_DIR)/backup.receipt" 'PACKAGES_UNPROVEN="restic"'
  assert_file_has "$(RC_DIR)/backup.receipt" 'USER_TIMERS="homeserver-backup.timer"'
}
test_adopt_says_when_there_is_nothing_to_record() { setup; mod adopt; assert_rc 0; assert_out "nothing to record"; }
test_receipt_prints_one_and_says_when_there_is_none() {
  setup; have jellyfin; mod adopt; mod receipt media; assert_rc 0; assert_out "MODULE=media"; mod receipt photos; assert_rc 1; assert_err "no receipt for photos"; mod receipt; assert_rc 2
}
test_a_receipt_never_holds_a_password() {
  setup; all_units; mkdir -p "$HOME/homeserver/appdata/immich"; echo "DB_PASSWORD=sekrit-value-1234" > "$HOME/homeserver/appdata/immich/server.env"; mod adopt; assert_rc 0
  assert_eq 0 "$(cat "$(RC_DIR)"/*.receipt | grep -c 'sekrit-value')" "a secret value in a receipt"; assert_file_has "$(RC_DIR)/photos.receipt" "server.env"
}

# ---- select ----
test_select_stores_the_choice_in_the_wizards_own_layer_and_the_loader_sees_it() {
  setup; mod select media; assert_rc 0; assert_out "bootstrap.sh will install: media"; assert_out "services: jellyfin"; local f="$HOME/.config/homeserver/wizard/services.conf"
  assert_file_has "$f" 'SERVICES_ENABLED="jellyfin"'; assert_file_has "$f" "This layer belongs to the wizard"
  run bash "$FAKE/scripts/config.sh" show; assert_out "(wizard $f)"; run bash "$FAKE/scripts/config.sh" get SERVICES_ENABLED; assert_eq jellyfin "$O"
}
test_a_person_s_own_settings_still_win_over_the_wizards_choice() {
  setup; mod select media; mkdir -p "$HOME/.config/homeserver"; printf 'SERVICES_ENABLED="jellyfin nextcloud"\n' > "$HOME/.config/homeserver/services.conf"; run bash "$FAKE/scripts/config.sh" get SERVICES_ENABLED; assert_eq "jellyfin nextcloud" "$O"
}
test_select_adds_what_a_module_requires() {
  setup; mod select settop; assert_out "settop needs media: added"; assert_out "bootstrap.sh will install: media"; assert_out "not installed by bootstrap.sh (their own scripts do that): settop"; assert_file_has "$HOME/.config/homeserver/wizard/services.conf" '"jellyfin"'
}
test_select_orders_the_services_as_the_default_does() {
  setup; mod select monitoring files media; assert_out "services: jellyfin nextcloud prometheus grafana loki alloy"
}
test_choosing_all_modules_stores_the_opt_in_ai_modules() {
  setup; mod select all; assert_rc 0; assert_out "ai-runtime"; assert_out "ai-config"; assert_out "ai-client"; assert_file_has "$HOME/.config/homeserver/wizard/services.conf" "ai-runtime"; assert_file_has "$HOME/.config/homeserver/wizard/services.conf" "ai-config"; assert_file_has "$HOME/.config/homeserver/wizard/services.conf" "ai-client"
}
test_select_dry_run_changes_nothing_and_clear_goes_back_to_every_module() {
  setup; mod select media --dry-run; assert_out "(dry run: nothing was written)"; assert_no_file "$HOME/.config/homeserver/wizard"
  mod select media; mod select --clear; assert_out "Back to every module"; assert_no_file "$HOME/.config/homeserver/wizard/services.conf"; mod select --clear --dry-run; assert_out "would remove"
}
test_select_refuses_an_unknown_module_and_a_choice_with_nothing_to_install() {
  setup; mod select plex; assert_rc 1; assert_err 'no module called "plex"'; mod select nas; assert_rc 1; assert_err "nothing for bootstrap.sh to install"; mod select; assert_rc 2; assert_err "usage"
}
test_the_scripts_help_and_unknown_things() {
  setup; run bash "$M" --help; assert_rc 0; assert_out "scripts/module.sh status"; assert_not_out "set -euo" "help printed code"; run bash "$M" bogus; assert_rc 2; run bash "$M"; assert_rc 2; mod status --bogus; assert_rc 2
}
test_concurrent_lifecycle_request_is_refused_without_mutating_while_lock_is_held() {
  setup
  cat > "$FAKE/scripts/bootstrap.sh" <<'SH'
#!/usr/bin/env bash
cd "$(dirname "$0")/.."
. lib/operation-lock.sh
hs_op_bootstrap media || exit 1
echo "$$" > "$SB/bootstrap-pid"
touch "$SB/bootstrap-entered"
while [ ! -e "$SB/bootstrap-release" ]; do sleep 0.05; done
SH
  chmod +x "$FAKE/scripts/bootstrap.sh"
  bash "$M" install media --units "$FAKE/quadlet" --installed "$UD" > "$SB/first.out" 2> "$SB/first.err" & local pid=$!
  for _ in $(seq 1 100); do [ -e "$SB/bootstrap-entered" ] && break; sleep 0.05; done
  assert_file "$SB/bootstrap-entered"
  run bash "$M" install photos --units "$FAKE/quadlet" --installed "$UD"; assert_rc 1; assert_err "Another module operation is running"
  run bash "$M" repair media --units "$FAKE/quadlet" --installed "$UD"; assert_rc 1; assert_err "Another module operation is running"
  run bash "$M" remove media --yes --u…8881 tokens truncated…tus --plain; assert_rc 0; assert_out "Stream my movies and music"; assert_out "running"; assert_out "http://"; assert_out ":8096"; assert_out "not installed"; assert_not_out "╭"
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
test_a_dry_run_shows_the_plan_and_the_hardware_reasons_and_installs_nothing() {
  world; MACHINE=elitedesk-before DI $'\n' wizard --plain --dry-run; assert_rc 0
  assert_out "I looked at this computer:"; assert_out "Intel graphics found"; assert_out "This is what I will do"; assert_out "Stream my movies"; assert_out "will be at http://"; assert_out "dry run: nothing will be changed"
  assert_out "set:" ; assert_not_out "Installing"; [ ! -d "$HOME/.config/homeserver/receipts" ] || _fail "a dry run recorded something"
}
test_saying_no_on_the_review_screen_changes_nothing() {
  world; DI $'\nn\n' wizard --plain; assert_rc 0; assert_out "Go ahead and install?"; assert_out "Nothing was changed."; [ ! -f "$HOME/.config/homeserver/wizard/services.conf" ] || _fail "a choice was stored"
}
test_choosing_nothing_is_explained_and_changes_nothing() {
  world; DI $'1 2 6\n\n' wizard --plain; assert_rc 0; assert_out "nothing to do. Nothing was changed."
}
test_a_machine_without_the_basics_is_told_what_will_be_installed_and_gets_them_first() {
  world; MACHINE=nvidia-box D add media --plain --yes; assert_rc 0; assert_out "First, with your administrator password:"; assert_out "Install the basics the containers need: podman curl"; assert_out "start by themselves at boot"
  assert_contains "$(cat "$SB/cmds.log")" "apt-get install -y -qq podman curl"; assert_contains "$(cat "$SB/cmds.log")" "loginctl enable-linger"
}
test_a_machine_that_is_ready_is_not_asked_for_anything_extra() {
  world; printf '%s\n' podman curl >> "$SB/pkgs"; touch "$SB/linger"; MACHINE=nvidia-box D add media --plain --yes; assert_rc 0; assert_not_out "First, with your administrator password:"; assert_not_contains "$(cat "$SB/cmds.log")" "enable-linger"
}
test_intel_graphics_bring_their_video_driver_and_the_groups() {
  world; printf '%s\n' podman curl >> "$SB/pkgs"; touch "$SB/linger"; MACHINE=elitedesk-after D add media --plain --yes; assert_out "intel-media-va-driver vainfo"; assert_contains "$(cat "$SB/cmds.log")" "usermod -aG render,video"
}
test_jellyfin_render_access_is_added_when_auto_detect_finds_the_render_device() {
  world; mkdir -p "$SB/root"; cp -R "$FX/nvidia-box/root/." "$SB/root/"; mkdir -p "$SB/root/dev/dri"; touch "$SB/root/dev/dri/renderD128"
  printf '%s\n' podman curl >> "$SB/pkgs"; touch "$SB/linger"
  stub id 'case "${1:-}" in -nG) echo faraz ;; -un) echo faraz ;; -*) /usr/bin/id "$@" ;; *) grep -qxF "$1" "$SB/users" ;; esac'
  printf '#!/usr/bin/env bash\nexit 0\n' > "$FAKE/scripts/module.sh"; chmod +x "$FAKE/scripts/module.sh"
  run env HS_PROBE_ROOT="$SB/root" HS_PROBE_FIXTURE="$FX/nvidia-box" HS_WIZARD_PASS=--no-start LC_ALL=C.UTF-8 TERM=dumb bash "$FAKE/scripts/dominara" add media --plain --yes
  assert_rc 0; assert_out "Let you use the graphics chip for video:"; assert_contains "$(cat "$SB/cmds.log")" "usermod -aG render,video faraz"
}
test_nothing_is_installed_for_modules_that_install_their_own_packages() {
  world; MACHINE=nvidia-box D add nas --plain --yes; assert_rc 0; assert_not_out "Install the basics"; assert_not_contains "$(cat "$SB/cmds.log")" "install -y -qq podman"
}
# a storage check that finds the half-empty disk the Ubuntu installer leaves (the real wording of scripts/preflight.sh), until the volume is grown
badstorage() {
  stub lvextend 'echo "lvextend $*" >> "$SB/cmds.log"; : > "$SB/lv-extended"'
  printf '#!/usr/bin/env bash\n[ ! -f "%s/lv-extended" ] || { echo "Storage is fully available."; exit 0; }\necho "  ✘ 30.5 GB of the LVM volume group on /dev/sda3 is not assigned to any volume (the disk is bigger than the volume on it)"\necho "      Use all of it:  %s"\necho "1 problem(s) above."; exit 1\n' "$SB" "${1:-sudo lvextend -r -l +100%FREE /dev/mapper/ubuntu--vg-ubuntu--lv}" > "$SB/preflight-bad.sh"; chmod +x "$SB/preflight-bad.sh"; export HS_PREFLIGHT="$SB/preflight-bad.sh"
}
test_a_half_empty_disk_is_found_and_fixed_before_anything_is_installed() {
  world; badstorage; MACHINE=nvidia-box DI $'y\ny\n' add media --plain; assert_rc 0
  assert_out "Before I install anything, your storage needs attention"; assert_out "not assigned to any volume"; assert_out "sudo lvextend -r -l +100%FREE /dev/mapper/ubuntu--vg-ubuntu--lv"; assert_out "The volume now uses the whole disk."; assert_out "Your turn"
  assert_contains "$(cat "$SB/cmds.log")" "lvextend -r -l +100%FREE /dev/mapper/ubuntu--vg-ubuntu--lv"
  local a b; a="$(grep -n 'lvextend' "$SB/cmds.log" | head -1 | cut -d: -f1)"; b="$(grep -n 'apt-get' "$SB/cmds.log" | head -1 | cut -d: -f1)"; [ -n "$a" ] && { [ -z "$b" ] || [ "$a" -lt "$b" ]; } || _fail "the disk was not fixed before the packages (lvextend line $a, apt line $b)"
}
test_declining_the_disk_fix_installs_nothing_at_all() {
  world; badstorage; MACHINE=nvidia-box DI $'y\nn\n' add media --plain; assert_rc 1; assert_out "Nothing was installed."; assert_not_contains "$(cat "$SB/cmds.log")" "lvextend"; assert_not_contains "$(cat "$SB/cmds.log")" "apt-get"
  [ ! -f "$HOME/.config/homeserver/wizard/services.conf" ] || _fail "a choice was stored although nothing was installed"
}
test_only_the_documented_disk_command_is_ever_run() {
  world; badstorage "sudo lvextend -r -l +100%FREE /dev/x; touch $SB/pwned"; MACHINE=nvidia-box DI $'y\ny\n' add media --plain; assert_rc 1; assert_not_out "Use the whole disk now?"; assert_not_contains "$(cat "$SB/cmds.log")" "lvextend"; [ ! -e "$SB/pwned" ] || _fail "an unexpected command was run"
}
test_modules_that_need_no_containers_do_not_wait_for_the_storage_check() {
  world; badstorage; MACHINE=nvidia-box D add nas --plain --yes; assert_rc 0; assert_not_out "Before I install anything"; assert_file_has "$SB/installer.log" "installer setup-nas.sh"
}
test_the_wizard_names_the_command_so_it_works_in_a_terminal_opened_before_the_install() {
  world; D status --plain; assert_out "$HOME/.local/bin/dominara add"
  mkdir -p "$SB/onpath"; printf '#!/bin/sh\n' > "$SB/onpath/dominara"; chmod +x "$SB/onpath/dominara"
  run env PATH="$SB/onpath:$PATH" HS_PROBE_ROOT="$FX/nvidia-box/root" HS_PROBE_FIXTURE="$FX/nvidia-box" LC_ALL=C.UTF-8 TERM=dumb bash "$FAKE/scripts/dominara" status --plain; assert_out "dominara add"; assert_not_out "$HOME/.local/bin/dominara add"
}
test_the_package_managers_noise_stays_out_of_the_way_unless_it_fails() {
  world; stub apt-get 'echo "apt-get $*" >> "$SB/cmds.log"; echo "Scanning processes..."; echo "Pending kernel upgrade!"; exit 0'; MACHINE=nvidia-box D add media --plain --yes; assert_not_out "Scanning processes"; assert_not_out "Pending kernel upgrade"
  assert_contains "$(cat "$SB/cmds.log")" "NEEDRESTART_SUSPEND"
  world; stub apt-get 'echo "apt-get $*" >> "$SB/cmds.log"; echo "E: Unable to locate package podman"; exit 100'; MACHINE=nvidia-box D add media --plain --yes; assert_rc 1; assert_out "Unable to locate package podman"; assert_out "I could not install"
}
test_a_failed_install_tells_you_what_to_run_and_it_is_not_repair() {
  # "repair" only restarts what is stopped: it cannot fix a failed install, so the advice must be to run the same add again
  local m; m="$(grep 'The install stopped' "$REPO/lib/wizard.sh")"
  assert_contains "$m" "add"; assert_not_contains "$m" "repair"
}
test_the_wizard_does_not_show_the_engines_own_words() {
  world; MACHINE=nvidia-box D add media --plain --yes; assert_rc 0; assert_not_out "bootstrap.sh will install"; assert_not_out "no choice is stored"; assert_not_out "Saved in"
  run bash "$FAKE/scripts/module.sh" install media --units "$FAKE/quadlet" --installed "$UD" -- --no-start; assert_out "bootstrap.sh will install"
}
test_the_review_screen_lists_the_packages_a_system_module_will_add_and_the_basics_have_no_extras() {
  world; MACHINE=nvidia-box D add nas --plain --dry-run; assert_rc 0; assert_out "adds the package: samba (and what it needs)"; assert_not_out "smbclient"; assert_not_out "smartmontools"; assert_not_out "qrencode"
  world; MACHINE=nvidia-box D add media --plain --yes; assert_out "Install the basics the containers need: podman curl"; assert_not_out "qrencode"
}
# Jellyfin updating itself is something nobody asked for: it is a question, and the answer without a keyboard is no
test_jellyfin_does_not_update_itself_unless_you_say_so() {
  world; MACHINE=nvidia-box D add media --plain --yes; assert_rc 0; assert_out "Jellyfin will only update when you tell it to."; assert_file_has "$HOME/.config/homeserver/wizard/services.conf" 'UPDATE_UNITS=""'
  run env HOME="$HOME" bash "$FAKE/scripts/config.sh" get UPDATE_UNITS; assert_eq "" "$O" "nothing is set to update itself"
}
test_at_a_keyboard_you_are_asked_and_yes_turns_the_weekly_update_on_and_no_leaves_it_off() {
  world; local E1="env HS_NO_SHELL_RESTART=1 HS_NO_QR_OFFER=1 HS_WIZARD_PASS=--no-start HS_PROBE_ROOT=$FX/nvidia-box/root HS_PROBE_FIXTURE=$FX/nvidia-box LC_ALL=C.UTF-8 TERM=xterm-256color"
  run_pty --timeout 40 --size 100x40 --expect 'Should Jellyfin update itself.*=>n' --expect 'Set that up too.*=>n' --expect 'Go ahead and install.*=>y' -- $E1 bash "$FAKE/scripts/dominara" add media
  assert_rc 0; assert_out "Should Jellyfin update itself, every Sunday at 04:00?"; assert_out "Jellyfin will only update when you tell it to."; assert_file_has "$HOME/.config/homeserver/wizard/services.conf" 'UPDATE_UNITS=""'
  rm -rf "$HOME/.config/homeserver" "$HOME/.config/containers"; world
  run_pty --timeout 40 --size 100x40 --expect 'Should Jellyfin update itself.*=>y' --expect 'Set that up too.*=>n' --expect 'Go ahead and install.*=>y' -- $E1 bash "$FAKE/scripts/dominara" add media
  assert_rc 0; assert_out "Jellyfin will update itself every Sunday at 04:00 (you chose this)."; if grep -q 'UPDATE_UNITS' "$HOME/.config/homeserver/wizard/services.conf" 2>/dev/null; then _fail "yes should leave the default alone"; fi
}
test_modules_without_jellyfin_are_not_asked_about_updates() {
  world; MACHINE=nvidia-box D add nas --plain --yes; assert_not_out "update itself"; assert_not_out "only update when you tell it to"
}
test_a_system_only_module_skips_unrelated_hardware_checks_and_settings() {
  world; MACHINE=raspberry-pi D add mcp --plain --dry-run
  assert_rc 0; assert_out "AI assistant tools (MCP)"; assert_not_out "cannot take that right now"; assert_not_out "HOST_GPU="
  assert_no_file "$HOME/.config/homeserver/wizard/host.conf"
}
test_a_container_module_is_installed_through_bootstrap_with_the_options_the_caller_gave() {
  world; MACHINE=nvidia-box D add media --plain --yes; assert_rc 0; assert_file_has "$HOME/.config/homeserver/wizard/services.conf" 'SERVICES_ENABLED="jellyfin"'; assert_out "Your turn"
}
test_the_wizard_installs_what_was_chosen_through_the_engine_and_ends_with_where_to_go() {
  world; MACHINE=nvidia-box DI $'1 2\n\ny\n' wizard --plain; assert_rc 0   # 1 and 2 untick media and photos (media, photos and nas start ticked), leaving only the shared folders; Enter ends the list; y confirms
  assert_out "This is what I will do"; assert_file_has "$SB/installer.log" "installer setup-nas.sh"; assert_out "Your turn"
}
test_hardware_decisions_become_settings_in_the_wizards_own_layer() {
  world; MACHINE=elitedesk-before DI $'1 2\n\ny\n' wizard --plain; assert_rc 0; assert_file_has "$HOME/.config/homeserver/wizard/host.conf" '"intel"'
  [ ! -f "$HOME/.config/homeserver/host.conf" ] || _fail "the person's own file was written"
}
test_a_small_machine_leaves_out_the_memory_hungry_photo_recognition_and_the_module_is_not_partial() {
  world; MACHINE=vm-small DI $'6\n\ny\n' wizard --plain; assert_rc 0; assert_out "leave out: immich-machine-learning"
  assert_file_has "$HOME/.config/homeserver/wizard/services.conf" "immich-server"; assert_not_contains "$(cat "$HOME/.config/homeserver/wizard/services.conf")" "immich-machine-learning"
  run bash "$FAKE/scripts/module.sh" status; assert_not_out "photos      partial"
}
test_on_a_server_that_is_already_set_up_the_wizard_shows_it_instead_of_starting_over() {
  world; lc_install jellyfin; D wizard --plain; assert_rc 0; assert_out "already has things installed"; assert_out "Stream my movies and music"; assert_not_out "What should your server do"
}

# ---- add, remove, repair ----
test_add_with_a_name_goes_straight_to_the_plan_and_installs_it() {
  world; D add nas --plain --yes; assert_rc 0; assert_file_has "$SB/installer.log" "installer setup-nas.sh"; assert_out "Your turn"
}
test_add_offers_only_what_is_not_installed_yet() {
  world; lc_install jellyfin; DI $'q\n' add --plain; assert_rc 0; assert_not_out "1. [ ] Stream my movies"; assert_out "Back up my family's photos"; assert_out "Nothing was changed."
}
test_remove_asks_keep_or_delete_and_hands_the_plan_to_the_engine() {
  world; lc_install jellyfin; DI $'1\n' remove media --plain --dry-run; assert_rc 0; assert_out "What about your data"; assert_out "THE PLAN (keep data)"; assert_out "would: stop jellyfin"
  DI $'2\n' remove media --plain --dry-run; assert_out "THE PLAN (delete data)"
}
test_remove_from_the_list_takes_only_what_was_ticked_and_keeps_the_data() {
  world; lc_all; lc_data; DI $'1\n\n1\n' remove --plain --yes; assert_rc 0; assert_out "Removing media (keep data)"; assert_not_contains "$(containers)" "jellyfin"; [ -f "$HOME/homeserver/media/movies/keep.txt" ] || _fail "data was deleted"
}
test_remove_with_yes_does_not_stop_to_ask_and_takes_the_safe_answer_which_is_to_keep_the_data() {
  world; lc_all; lc_data; D remove media --plain --yes; assert_rc 0; assert_out "Removing media (keep data)"; assert_not_out "What about your data"; [ -f "$HOME/homeserver/media/movies/keep.txt" ] || _fail "data was deleted"
}
test_removing_mcp_skips_the_data_question_because_the_module_owns_no_user_data() {
  world
  mkdir -p "$HOME/homelab/mcp/venv"
  printf 'STATE=complete\n' > "$HOME/homelab/mcp/.dominara-mcp-module"
  printf 'STATE=complete\n' > "$HOME/homelab/mcp/venv/.dominara-mcp-observe"
  run_pty --expect 'Go ahead and remove: mcp.*=>y' -- env LC_ALL=C.UTF-8 TERM=xterm-256color bash "$FAKE/scripts/dominara" remove mcp --plain
  assert_rc 0; assert_not_out "What about your data"; assert_out "Done."; assert_no_file "$HOME/homelab/mcp"
}
test_the_data_flags_pass_straight_through_to_the_engine() {
  world; lc_all; lc_data; D remove files --plain --yes --delete-data; assert_rc 1; assert_err "needs --confirm-delete files"
  D remove files --plain --yes --delete-data --confirm-delete files; assert_rc 0; assert_out "Removing files (delete data)"; [ ! -e "$HOME/homeserver/data/nextcloud" ] || _fail "the data stayed"
}
test_nothing_to_remove_is_said_plainly() { world; D remove --plain; assert_rc 0; assert_out "There is nothing installed to remove."; }
test_repair_hands_over_to_the_engine() { world; D repair --plain; assert_rc 0; assert_out "Nothing needs repairing"; }

# ---- the way into the databases ----
dbworld() {
  world; export HS_APPDATA="$HOME/homeserver/appdata"; mkdir -p "$HS_APPDATA/immich" "$HS_APPDATA/nextcloud"
  printf 'POSTGRES_PASSWORD=oldpassword1111\nPOSTGRES_USER=immich\nPOSTGRES_DB=immich\n' > "$HS_APPDATA/immich/postgres.env"; printf 'DB_PASSWORD=oldpassword1111\nDB_USERNAME=immich\n' > "$HS_APPDATA/immich/server.env"
  printf 'POSTGRES_PASSWORD=oldpassword2222\nPOSTGRES_USER=nextcloud\n' > "$HS_APPDATA/nextcloud/postgres.env"; printf 'POSTGRES_PASSWORD=oldpassword2222\nNEXTCLOUD_ADMIN_PASSWORD=adminsecret3333\n' > "$HS_APPDATA/nextcloud/server.env"; chmod 600 "$HS_APPDATA"/*/*.env
  printf '%s\n' immich-database nextcloud-database nextcloud > "$SB/ps"
  printf 'oldpassword1111\n' > "$SB/role-immich"; printf 'oldpassword2222\n' > "$SB/role-nextcloud"; printf 'oldpassword2222\n' > "$SB/role-oc_admin"; printf 'oldpassword2222\n' > "$SB/config-password"
  : > "$SB/cmds.log"; : > "$SB/db-updates"; : > "$SB/server-statements.log"; rm -f "$SB/psql-fails" "$SB/psql-after-fails" "$SB/php-fails" "$SB/restart-fails"
  stub podman 'echo "podman $*" >> "$SB/cmds.log"; case "$1" in
      ps) cat "$SB/ps" ;;
      inspect) if [ -f "$SB/health-fails" ]; then echo unhealthy; else echo healthy; fi ;;
      exec) case "$*" in
        *" php -r "*) pw="$(cat)"; [ ! -f "$SB/php-fails" ] || exit 1; printf "%s\n" "$pw" > "$SB/config-password"; printf ok ;;
        *"select 1"*) role=immich; case "$*" in *oc_admin*) role=oc_admin ;; *nextcloud*) role=nextcloud ;; esac; [ "${PGPASSWORD:-}" = "$(cat "$SB/role-$role")" ] || exit 1; echo 1 ;;
        *psql*) if [ -f "$SB/pause-psql" ]; then touch "$SB/psql-entered"; while [ ! -f "$SB/psql-release" ]; do sleep 0.05; done; fi; [ ! -f "$SB/psql-fails" ] || exit 1; applied=0; while IFS= read -r line; do case "$line" in "BEGIN;"|"COMMIT;") echo "$line" >> "$SB/server-statements.log" ;; *password*) role="${line##* }"; echo "password-command $role" >> "$SB/server-statements.log"; IFS= read -r pw; IFS= read -r confirm; [ "$pw" = "$confirm" ] || exit 1; printf "%s\n" "$pw" > "$SB/role-$role"; applied=1 ;; esac; done; [ "$applied" = 0 ] || echo update >> "$SB/db-updates"; if [ -f "$SB/psql-after-fails" ]; then exit 1; else exit 0; fi ;;
        *pg_dump*) [ -f "$SB/dump-empty" ] || echo "-- dump of the database" ;;
      esac ;;
    esac; exit 0'
  stub systemctl 'echo "systemctl $*" >> "$SB/cmds.log"; case "$*" in *"restart immich-server.service"|*"restart nextcloud.service") [ ! -f "$SB/restart-fails" ] || exit 1 ;; esac; exit 0'
}
DB() { run env HS_APPDATA="$HS_APPDATA" bash "$FAKE/scripts/db.sh" "$@"; }
test_db_help_and_wrong_words_are_explained() { dbworld; DB --help; assert_rc 0; assert_out "reset-password"; DB oracle shell; assert_rc 2; assert_err "which database"; DB immich fly; assert_rc 2; assert_err "what do you want to do"; DB immich dump --nope; assert_rc 2; }
test_db_shell_opens_a_database_prompt_inside_the_container_as_its_own_user() {
  dbworld; DB immich shell; assert_contains "$(cat "$SB/cmds.log")" "podman exec -it immich-database psql -U immich -d immich"
}
test_db_refuses_politely_when_the_database_is_not_running() { dbworld; : > "$SB/ps"; DB immich shell; assert_rc 1; assert_err "is not running"; assert_err "systemctl --user start immich-database"; }
test_a_dump_is_readable_only_by_its_owner_and_an_empty_one_is_not_kept() {
  dbworld; DB nextcloud dump; assert_rc 0; assert_out "readable only by you"; local f; f="$(ls "$HOME"/homeserver/db-dumps/nextcloud-*.sql)"; assert_eq "600" "$(stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f")"; assert_eq "700" "$(stat -c %a "$HOME/homeserver/db-dumps" 2>/dev/null || stat -f %Lp "$HOME/homeserver/db-dumps")"
  touch "$SB/dump-empty"; DB immich dump "$SB/out.sql"; assert_rc 1; assert_err "was empty"; [ ! -e "$SB/out.sql" ] || _fail "an empty dump was kept"
}
test_reset_password_shows_the_plan_and_a_dry_run_changes_nothing() {
  dbworld; DB immich reset-password --dry-run; assert_rc 0; assert_out "THE PLAN"; assert_out "restart immich-server"; assert_out "dry run: nothing was changed"; assert_not_contains "$(cat "$SB/cmds.log")" "ALTER"
  assert_eq "oldpassword1111" "$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/immich/postgres.env")"
  DB nextcloud reset-password --dry-run; assert_out "config.php"
}
test_reset_password_needs_a_yes() { dbworld; DB immich reset-password; assert_rc 1; assert_err "--yes"; assert_eq "oldpassword1111" "$(sed -n 's/^DB_PASSWORD=//p' "$HS_APPDATA/immich/server.env")"; }
test_reset_password_changes_the_database_and_both_files_together_and_never_shows_the_password() {
  dbworld; DB immich reset-password --yes; assert_rc 0; assert_out "Database credential verified"; assert_out "never shown"
  local new1 new2; new1="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/immich/postgres.env")"; new2="$(sed -n 's/^DB_PASSWORD=//p' "$HS_APPDATA/immich/server.env")"
  assert_eq "$new1" "$new2" "both files hold the same password"; assert_eq "32" "${#new1}" "a strong password"; [ "$new1" != oldpassword1111 ] || _fail "the password did not change"
  assert_eq "$new1" "$(cat "$SB/role-immich")" "the database accepted the new credential"; assert_not_contains "$O$E" "$new1" "the password was printed"; assert_not_contains "$(cat "$SB/cmds.log")" "$new1" "the password is on a command line"
  assert_contains "$(cat "$SB/server-statements.log")" "password-command immich"; assert_not_contains "$(cat "$SB/server-statements.log")" "$new1" "cleartext was sent as a SQL statement"
  assert_eq "600" "$(stat -c %a "$HS_APPDATA/immich/postgres.env" 2>/dev/null || stat -f %Lp "$HS_APPDATA/immich/postgres.env")" "the file stays private"; assert_file_has "$HS_APPDATA/immich/postgres.env" "POSTGRES_USER=immich"
  assert_contains "$(cat "$SB/cmds.log")" "systemctl"; assert_no_file "$HS_APPDATA/immich/.dominara-password-rotation"; assert_no_file "$HS_APPDATA/immich/postgres.env.rotation.pending"; assert_no_file "$HS_APPDATA/immich/server.env.rotation.pending"
}
test_for_nextcloud_its_own_login_and_its_config_copy_change_too() {
  dbworld; DB nextcloud reset-password --yes; assert_rc 0
  local new; new="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/nextcloud/postgres.env")"; assert_eq "$new" "$(sed -n 's/^POSTGRES_PASSWORD=//p' "$HS_APPDATA/nextcloud/server.env")"
  assert_eq "$new" "$(cat "$SB/role-nextcloud")"; assert_eq "$new" "$(cat "$SB/role-oc_admin")"; assert_eq "$new" "$(cat "$SB/config-password")" "the config.php adapter received the credential through stdin"
  assert_contains "$(cat "$SB/server-statements.log")" "password-command nextcloud"; assert_contains "$(cat "$SB/server-statements.log")" "password-command oc_admin"; assert_not_contains "$(cat "$SB/server-statements.log")" "$new"
  assert_out "Updated the copy in Nextcloud's config.php."; assert_out "Database credential verified"
  assert_not_contains "$(cat "$SB/cmds.log")" "$new" "the password is on a command line"; assert_not_contains "$O$E" "$new"; assert_contains "$(cat "$SB/cmds.log")" "-u www-data nextcloud php -r"
  assert_file_has "$HS_APPDATA/nextcloud/server.env" "NEXTCLOUD_ADMIN_PASSWORD=adminsecret3333"
}
test_nextclouds_config_copy_is_edited_without_needing_the_database_which_already_has_the_new_password() {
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
