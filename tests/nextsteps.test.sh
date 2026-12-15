#!/usr/bin/env bash
# "Your turn": modules/*/next-steps.txt, lib/nextsteps.sh and `dominara next`: what is left for a person to do, with ticks the server can check live.
. "$(dirname "$0")/lib.sh"; . "$(dirname "$0")/lib_lifecycle.sh"
FX="$TESTS_DIR/fixtures/machines"
D() { run env HS_WIZARD_PASS="${HS_WIZARD_PASS:-}" HS_NEXT_STEPS_FILE="$SB/NEXT.txt" HS_PROBE_ROOT="$FX/nvidia-box/root" HS_PROBE_FIXTURE="$FX/nvidia-box" LC_ALL=C.UTF-8 TERM=dumb bash "$FAKE/scripts/dominara" "$@"; }
world() {
  lc_sys_world; UD="$HOME/.config/containers/systemd"; mkdir -p "$UD"
  # a web server that answers each port with whatever is in $SB/http-<port>; the web console is answered by its status code
  stub curl 'case "$*" in *"-w"*) [ -f "$SB/http-9091" ] && cat "$SB/http-9091" || printf 000; exit 0 ;; esac; url="${@: -1}"; p="$(printf "%s" "$url" | sed -n "s#.*:\([0-9][0-9]*\)/.*#\1#p")"; [ -f "$SB/http-$p" ] && cat "$SB/http-$p"; exit 0'
  stub qrencode 'echo "qrencode $*" >> "$SB/qr.log"; echo "[a QR code]"'
}
answer() { printf '%s' "$2" > "$SB/http-$1"; }

# ---- the checks ----
check() { run env PORT_JELLYFIN=8096 PORT_IMMICH=2283 PORT_NEXTCLOUD=8081 PORT_GRAFANA=3000 bash -c ". '$FAKE/lib/nextsteps.sh'; ns_check $1"; }
test_a_module_is_done_when_the_server_says_its_first_setup_is_finished() {
  world
  answer 8096 '{"StartupWizardCompleted":true}'; check media; assert_eq done "$O"; answer 8096 '{"StartupWizardCompleted":false}'; check media; assert_eq todo "$O"
  answer 2283 '{"isInitialized":true}'; check photos; assert_eq done "$O"; answer 2283 '{"isInitialized":false}'; check photos; assert_eq todo "$O"
  answer 8081 '{"installed":true}'; check files; assert_eq done "$O"; answer 8081 '{"installed":false}'; check files; assert_eq todo "$O"
  answer 3000 '{"database": "ok"}'; check monitoring; assert_eq done "$O"; answer 3000 '{"database": "failing"}'; check monitoring; assert_eq todo "$O"
  answer 9091 200; check console; assert_eq done "$O"; answer 9091 503; check console; assert_eq todo "$O"
}
test_nothing_is_guessed_when_a_service_does_not_answer_or_cannot_be_checked() {
  world; check media; assert_eq unknown "$O"; check photos; assert_eq unknown "$O"; check console; assert_eq unknown "$O"; check nas; assert_eq unknown "$O"; check backup; assert_eq unknown "$O"
}
test_the_ai_server_ticks_only_when_the_active_model_is_installed() {
  world
  local active="$HOME/homeserver/appdata/ai-config/code/active-model"
  answer 11434 '{"models":[{"name":"qwen3-4b-q4km:latest"}]}'; check ai-server; assert_eq done "$O"
  # a model whose ID merely starts with the active one is not the active model
  answer 11434 '{"models":[{"name":"qwen3-4b-q4km-extra:latest"}]}'; check ai-server; assert_eq todo "$O"
  # another installed model is not the one OpenCode will ask for
  answer 11434 '{"models":[{"name":"qwen3.5-9b-q4km:latest"}]}'; check ai-server; assert_eq todo "$O"
  mkdir -p "$(dirname "$active")"; printf 'qwen3.5-9b-q4km\n' > "$active"; check ai-server; assert_eq done "$O"
  printf '../not-a-model\n' > "$active"; check ai-server; assert_eq todo "$O"
  answer 11434 '{"models":[]}'; check ai-server; assert_eq todo "$O"
  rm -f "$SB/http-11434"; check ai-server; assert_eq unknown "$O"
}

# ---- the screen and the file ----
test_the_list_has_the_address_the_steps_and_a_tick_that_follows_the_server() {
  lc_install jellyfin 2>/dev/null; world; lc_install jellyfin; answer 8096 '{"StartupWizardCompleted":false}'
  D next --plain; assert_rc 0; assert_out "[!] Set up Jellyfin"; assert_out ":8096"; assert_out "1. Open the address above"; assert_out "/media/movies"; assert_not_out "{ADDRESS}"; assert_not_out "{PORT_"
  answer 8096 '{"StartupWizardCompleted":true}'; D next --plain; assert_out "[ok] Set up Jellyfin"; assert_out "(done)"
}
test_a_service_that_cannot_be_checked_says_so_instead_of_a_tick() {
  world; lc_install jellyfin; D next --plain; assert_out "(I cannot check this one: tick it yourself)"
}
test_only_installed_modules_are_listed_and_an_empty_server_is_told_where_to_start() {
  world; D next --plain; assert_rc 0; assert_out "Nothing is installed yet"; assert_out "dominara wizard"; assert_not_out "Jellyfin"
  lc_install jellyfin; D next --plain; assert_out "Jellyfin"; assert_not_out "Immich"; assert_not_out "Nextcloud"
}
test_the_list_is_saved_as_plain_text_with_no_colour_codes_and_no_secrets() {
  world; lc_install jellyfin; answer 8096 '{"StartupWizardCompleted":false}'; D next --plain; assert_rc 0; assert_out "saved in $SB/NEXT.txt"
  assert_file_has "$SB/NEXT.txt" "What is left for you to do"; assert_file_has "$SB/NEXT.txt" "[ ] Set up Jellyfin"; assert_file_has "$SB/NEXT.txt" "dominara next"
  if grep -q $'\033' "$SB/NEXT.txt"; then _fail "colour codes in the file"; fi
}
test_a_qr_code_points_a_phone_at_the_first_thing_still_to_do() {
  world; lc_install jellyfin; answer 8096 '{"StartupWizardCompleted":false}'; D next --plain; assert_out "[a QR code]"; assert_file_has "$SB/qr.log" ":8096"
  rm -f "$SB/qr.log"; answer 8096 '{"StartupWizardCompleted":true}'; D next --plain; assert_not_out "[a QR code]"
}
test_without_qrencode_the_screen_says_how_to_get_one() {
  world; lc_install jellyfin; answer 8096 '{"StartupWizardCompleted":false}'
  # a machine that has no qrencode, whatever this machine has
  run env HS_QRENCODE=no-such-qr-command HS_NEXT_STEPS_FILE="$SB/NEXT.txt" HS_PROBE_ROOT="$FX/nvidia-box/root" HS_PROBE_FIXTURE="$FX/nvidia-box" LC_ALL=C.UTF-8 TERM=dumb bash "$FAKE/scripts/dominara" next --plain
  assert_rc 0; assert_out "sudo apt install qrencode"; assert_not_out "Scan this with your phone"
}
test_the_qr_tool_is_offered_never_installed_unasked() {
  world; lc_install jellyfin; answer 8096 '{"StartupWizardCompleted":false}'
  # at a keyboard: asked, and "no" installs nothing
  run_pty --timeout 20 --expect 'Show a QR code.*=>n' -- env HS_QRENCODE=no-such-qr HS_NEXT_STEPS_FILE="$SB/NEXT.txt" HS_PROBE_ROOT="$FX/nvidia-box/root" HS_PROBE_FIXTURE="$FX/nvidia-box" LC_ALL=C.UTF-8 TERM=xterm-256color bash "$FAKE/scripts/dominara" next
  assert_rc 0; assert_out "installs one small tool (qrencode)"; assert_not_contains "$(cat "$SB/cmds.log")" "apt-get"
  # "yes" installs exactly that one package, without the extras apt would suggest
  : > "$SB/cmds.log"; run_pty --timeout 20 --expect 'Show a QR code.*=>y' -- env HS_QRENCODE=no-such-qr HS_NEXT_STEPS_FILE="$SB/NEXT.txt" HS_PROBE_ROOT="$FX/nvidia-box/root" HS_PROBE_FIXTURE="$FX/nvidia-box" LC_ALL=C.UTF-8 TERM=xterm-256color bash "$FAKE/scripts/dominara" next
  assert_contains "$(cat "$SB/cmds.log")" "apt-get install -y -qq --no-install-recommends qrencode"
  # not at a keyboard (or with --plain): never asked, never installed
  : > "$SB/cmds.log"; D next --plain; assert_not_out "Show a QR code"; assert_not_contains "$(cat "$SB/cmds.log")" "apt-get"
}
test_the_end_of_an_install_shows_the_same_list() {
  world; answer 8096 '{"StartupWizardCompleted":false}'; echo jellyfin.service >> "$SB/active"; HS_WIZARD_PASS="--no-start" D add media --plain --yes; assert_rc 0; assert_out "Your turn"; assert_out "Set up Jellyfin"; assert_out "Open the address above"
}
test_the_shared_folders_step_names_your_real_user_and_says_the_password_is_already_set() {
  world; sys_install nas; D next --plain; assert_rc 0; assert_out "smbpasswd -a $(id -un)"; assert_out "was set during the install"; assert_not_out "YOUR_USER"; assert_not_out "{USER}"
}
test_a_pending_restart_is_mentioned_and_nothing_is_said_when_there_is_none() {
  world; lc_install jellyfin; : > "$SB/needs-restart"
  run env HS_REBOOT_FILE="$SB/needs-restart" HS_NEXT_STEPS_FILE="$SB/NEXT.txt" HS_PROBE_ROOT="$FX/nvidia-box/root" HS_PROBE_FIXTURE="$FX/nvidia-box" LC_ALL=C.UTF-8 TERM=dumb bash "$FAKE/scripts/dominara" next --plain; assert_out "need a restart"; assert_out "sudo reboot"
  run env HS_REBOOT_FILE="$SB/none" HS_NEXT_STEPS_FILE="$SB/NEXT.txt" HS_PROBE_ROOT="$FX/nvidia-box/root" HS_PROBE_FIXTURE="$FX/nvidia-box" LC_ALL=C.UTF-8 TERM=dumb bash "$FAKE/scripts/dominara" next --plain; assert_not_out "need a restart"
}
test_a_terminal_without_the_command_on_its_path_is_told_how_to_use_the_short_name() {
  world; lc_install jellyfin; D next --plain; assert_out 'export PATH="$HOME/.local/bin:$PATH"'
  mkdir -p "$SB/onpath"; printf '#!/bin/sh\n' > "$SB/onpath/dominara"; chmod +x "$SB/onpath/dominara"
  run env PATH="$SB/onpath:$PATH" HS_NEXT_STEPS_FILE="$SB/NEXT.txt" HS_PROBE_ROOT="$FX/nvidia-box/root" HS_PROBE_FIXTURE="$FX/nvidia-box" LC_ALL=C.UTF-8 TERM=dumb bash "$FAKE/scripts/dominara" next --plain; assert_not_out 'export PATH='
}
test_the_command_help_lists_next() { world; D help; assert_out "dominara next"; }

# ---- the step files themselves ----
test_every_installable_module_has_steps_with_a_title_and_at_least_one_step_and_every_placeholder_is_a_real_setting() {
  # placeholders that are not settings: the address and the Tailscale address are filled in by the library
  local d id f bad="" p
  for d in "$REPO"/modules/*/; do id="$(basename "$d")"
    f="$d/next-steps.txt"; [ -f "$f" ] || { bad="$bad $id:missing"; continue; }
    grep -q '^TITLE: ' "$f" || bad="$bad $id:no-title"; grep -q '^STEP: ' "$f" || bad="$bad $id:no-step"
    for p in $(grep -o "{PORT_[A-Z_]*}" "$f" | tr -d "{}" | sort -u); do grep -q "^$p=" "$REPO"/config/network.example.conf || bad="$bad $id:$p"; done
    if grep -qvE '^(#|TITLE: |URL: |WHY: |STEP: |$)' "$f"; then bad="$bad $id:unknown-line"; fi
  done
  assert_eq "" "$bad" "next-steps files with problems:"
}
test_no_step_file_contains_a_password_or_a_real_address() {
  local hit; hit="$(grep -nEi 'password *[:=] *[A-Za-z0-9]|192\.168\.[0-9]+\.[0-9]+|10\.[0-9]+\.[0-9]+\.[0-9]+' "$REPO"/modules/*/next-steps.txt | grep -v 'sudo smbpasswd\|10\.89' || true)"; assert_eq "" "$hit"
}
run_tests "$@"
