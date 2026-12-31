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
  stub python3 'if [ "$1" = "-c" ] && [ -f "$SB/python-fails" ]; then rm -f "$SB/python-fails"; exit 79; fi; exec "$TEST_REAL_PYTHON3" "$@"'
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
  dbworld; TEST_REAL_MV="$(PATH="$ORIG_PATH" command -v mv)"; export TEST_REAL_MV; stub mv 'for arg in "$@"; do case "$arg" in */nextcloud/server.env) if [ -f "$SB/mv-fails" ]; then rm "$SB/mv-fails"; exit 1; fi ;; esac; done; "$TEST_REAL_MV" "$@"'; touch "$SB/mv-fails"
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
