#!/usr/bin/env bash
# The wizard's screens: what the person sees and answers. Every action goes through the engine that is already tested (scripts/module.sh, scripts/probe.sh,
# scripts/db.sh); this file only asks, shows and decides what to call. Source it after lib/tui.sh, lib/brand.sh, lib/modules.sh, lib/lifecycle.sh, lib/probe.sh.
# Design: docs/WIZARD_PLAN.md sections 2, 7 and 8. Nothing is changed until the person says so on the review screen.

WIZ_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$WIZ_HERE/lib/profile.sh"
WIZ_STATE_DIR="${HS_WIZARD_STATE_DIR:-$HOME/.config/homeserver}"; WIZ_OFFERS=""; WIZ_HW_ACCEPT=""; WIZ_VIRT=none; WIZ_HW_LOOKED=0; WIZ_HUC_UNKNOWN=0
WIZ_QDIR="$WIZ_HERE/quadlet"; WIZ_UDIR="${HS_LC_UNITDIR:-$HOME/.config/containers/systemd}"
WIZ_QR=1; WIZ_DRY=0; WIZ_YES=0; WIZ_REFUSED=0; WIZ_SETTINGS=""; WIZ_DROP=""
WIZ_MCP_OFFERED=0

wiz_emoji() { case "$1" in media) printf '🎬' ;; photos) printf '📸' ;; files) printf '☁️' ;; monitoring) printf '📈' ;; settop) printf '📺' ;; nas) printf '📁' ;; console) printf '🖥️' ;; remote) printf '🌍' ;; backup) printf '🛟' ;; ai-server) printf '🧠' ;; ai-client) printf '💬' ;; *) printf '•' ;; esac; }
# wiz_addr: this computer's address on the home network (not Podman's, Docker's or Tailscale's)
wiz_addr() {
  local a
  for a in $(hostname -I 2>/dev/null); do
    case "$a" in 10.88.*|10.89.*|172.17.*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*|*:*) continue ;; esac
    printf '%s' "$a"; return 0
  done
  printf 'this-computer'
}
# wiz_group_of KEY: which settings file a key belongs to (host, services, ...)
wiz_group_of() { local f; f="$(grep -l "^$1=" "$WIZ_HERE"/config/*.example.conf 2>/dev/null | head -1)"; [ -n "$f" ] || return 1; basename "$f" .example.conf; }

# ---- the screens ---------------------------------------------------------------------------------------------------------------------
# wiz_status: "Your server today", read-only
wiz_status() {
  local id st rc label sym addr k p line="" ids; addr="$(wiz_addr)"
  tui_banner "$(tui_emoji "🏠")$HS_BRAND_NAME" "your server today"
  echo
  ids="$(hs_mod_ids)"
  for id in $ids; do
    hs_mod_read "$id" >/dev/null || continue
    st="$(hs_mod_state "$WIZ_QDIR" "$WIZ_UDIR" "$id")"; rc="$(hs_receipt_get "$id" SOURCE)"
    case "$st" in
      running|installed) sym="$(tui_c green)$(tui_sym ok)$(tui_c reset)"; label="$st" ;;
      stopped|partial) sym="$(tui_c yellow)$(tui_sym warn)$(tui_c reset)"; label="$st" ;;
      found) sym="$(tui_sym dot)"; label="found: the software is here, nothing was set up by this project" ;;
      *) sym="$(tui_sym dot)"; label="not installed" ;;
    esac
    line="$(tui_emoji "$(wiz_emoji "$id")")$(hs_mod_display_title "$id")"
    printf ' %s %s\n      %s' "$sym" "$line" "$label"
    case "$rc" in installer) printf ' (installed by %s)' "$HS_BRAND_NAME" ;; inferred) printf ' (set up by hand)' ;; esac
    printf '\n'
    case "$st" in running|installed|stopped|partial)
      if [ "$id" = homepage ]; then printf '      http://%s/\n' "$addr"; fi
      for k in $MOD_PORTS; do p="${!k:-}"; [ -n "$p" ] && printf '      %shttp://%s:%s%s\n' "$(tui_c accent)" "$(hs_web_address "$k" "$addr")" "$p" "$(tui_c reset)"; done ;; esac
  done
  echo
  tui_say "Add something:   $(hs_brand_cmd) add        Take something off:   $(hs_brand_cmd) remove        Fix what is broken:   $(hs_brand_cmd) repair"
}

# wiz_hardware: look at this computer and say what it means (the probe's decisions). Sets WIZ_REFUSED, WIZ_SETTINGS, WIZ_DROP.
wiz_hardware() {
  local facts decisions level id text effect mark vendors gen node huc
  WIZ_REFUSED=0; WIZ_SETTINGS=""; WIZ_DROP=""; WIZ_OFFERS=""; WIZ_VIRT=none; WIZ_HW_LOOKED=1; WIZ_HUC_UNKNOWN=0
  facts="$("$WIZ_HERE/scripts/probe.sh" --facts)"; decisions="$("$WIZ_HERE/scripts/probe.sh" --decide)"
  vendors="$(printf '%s\n' "$facts" | sed -n 's/^GPU_VENDORS="\(.*\)"/\1/p' | head -1)"
  gen="$(printf '%s\n' "$facts" | sed -n 's/^INTEL_GEN=//p' | head -1)"
  node="$(printf '%s\n' "$facts" | sed -n 's/^GPU_RENDER_NODE=//p' | head -1)"
  huc="$(printf '%s\n' "$facts" | sed -n 's/^HUC=//p' | head -1)"
  if [ "$vendors" = intel ] && [ "$node" = yes ] && [ "$huc" = unknown ] && [ -n "$gen" ] && [ "$gen" -ge 8 ]; then WIZ_HUC_UNKNOWN=1; fi
  tui_say "I looked at this computer:"
  while IFS='|' read -r level id text effect; do
    [ -n "$level" ] || continue
    case "$level" in ok) mark="$(tui_c green)$(tui_sym ok)$(tui_c reset)" ;; info) mark="$(tui_sym dot)" ;; warn) mark="$(tui_c yellow)$(tui_sym warn)$(tui_c reset)" ;; refuse) mark="$(tui_c red)$(tui_sym err)$(tui_c reset)"; WIZ_REFUSED=1 ;; esac
    printf ' %s %s\n' "$mark" "$text"
    case "$effect" in set:*) WIZ_SETTINGS="$WIZ_SETTINGS ${effect#set:}" ;; drop:*) WIZ_DROP="$WIZ_DROP ${effect#drop:}" ;; offer:*) WIZ_OFFERS="$WIZ_OFFERS ${effect#offer:}" ;; esac
  done <<EOF
$decisions
EOF
  WIZ_SETTINGS="${WIZ_SETTINGS# }"; WIZ_DROP="${WIZ_DROP# }"
  WIZ_VIRT="$(printf '%s\n' "$facts" | sed -n 's/^ *VIRT=//p' | head -1)"; : "${WIZ_VIRT:=none}"
}
# wiz_write_settings: the hardware step's settings go into the wizard's own layer (never the person's files)
wiz_write_settings() {
  local kv key val g
  for kv in $WIZ_SETTINGS; do
    key="${kv%%=*}"; val="${kv#*=}"; g="$(wiz_group_of "$key")" || { tui_warn "I do not know the setting $key: left out."; continue; }
    hs_wizard_set "$g" "$key" "$val"
  done
}

# wiz_items MODE: the checklist items for a mode (wizard: every module that can be installed; add: not installed yet; remove: installed)
wiz_items() {
  local mode="$1" id st on label heading
  local -a preview=()
  WIZ_ITEMS=()
  for id in $(hs_mod_ids); do
    hs_mod_read "$id" >/dev/null || continue
    st="$(hs_mod_state "$WIZ_QDIR" "$WIZ_UDIR" "$id")"
    case "$mode" in
      add)    case "$st" in absent|found) ;; *) continue ;; esac ;;
      remove) case "$st" in absent|found) continue ;; esac ;;
    esac
    on=0; case "$mode:$id" in wizard:media|wizard:photos|wizard:nas) on=1 ;; esac
    if [ "$#" -gt 1 ]; then
      case " $2 " in *" $id "*) on=1 ;; *) on=0 ;; esac
    fi
    label="$(tui_emoji "$(wiz_emoji "$id")")$MOD_TITLE"
    heading=""
    if hs_media_companion "$id"; then
      [ "${#preview[@]}" -gt 0 ] || heading="Optional media apps (Preview)"
      preview+=("$id|$label|$MOD_SUMMARY (about $MOD_RAM_MB MB of memory; $MOD_DISK_NOTE)|$on|$heading")
      continue
    fi
    WIZ_ITEMS+=("$id|$label|$MOD_SUMMARY (about $MOD_RAM_MB MB of memory; $MOD_DISK_NOTE)|$on|$heading")
  done
  # Append the group so existing numbered choices keep their positions.
  if [ "${#preview[@]}" -gt 0 ]; then WIZ_ITEMS+=("${preview[@]}"); fi
}

# wiz_remote_explain: remote access changes who can reach the server, so it gets a screen of its own before the question (plan section 3). Returns 0 for yes.
wiz_remote_explain() {
  tui_box "$(tui_emoji "🌍")Reaching your server when you are away from home" \
    "Tailscale makes a private, encrypted link between your own devices, so your phone can open your server from anywhere, as if it were at home. Nothing is opened on your router." "" \
    "$(tui_sym ok) Free for personal use (check their terms). No router settings; works behind any internet provider. Encrypted between your devices." "" \
    "$(tui_sym warn) You need an account with Google, Microsoft, GitHub or Apple. Tailscale (a company) then knows which devices you have and when they connect; it cannot read what they send." \
    "$(tui_sym warn) Every phone or laptop that should connect needs the Tailscale app, signed in to the same account." \
    "$(tui_sym warn) If someone takes over that account they can reach your server: use a strong password and two-step sign-in on it." \
    "$(tui_sym warn) Devices on your account can reach services published to all networks. Localhost-only services stay private." "" \
    "$(tui_sym err) It is not a public link: you cannot send a friend an address. I will never turn on public sharing (Funnel), exit nodes or subnet routing."
  tui_say "You will sign in on your PHONE: I show a link and a QR code. No key or password is typed here or stored."
  tui_yesno "Set up Tailscale?" n
}
# wiz_prereq IDS: what the machine needs before the chosen modules can be installed, in WIZ_PKGS (apt packages), WIZ_LINGER (services at boot) and
# WIZ_GROUPS (graphics access); only for container modules (the others install their own packages). Sets nothing when the machine is ready.
WIZ_PKGS=""; WIZ_LINGER=0; WIZ_GROUPS=0
wiz_prereq() {
  local ids="$1" id cont=0 pk gpu="" media=0 gpu_enabled=1
  WIZ_PKGS=""; WIZ_LINGER=0; WIZ_GROUPS=0
  for id in $ids; do hs_mod_read "$id" >/dev/null; [ "$MOD_KIND" = container ] && cont=1; [ "$id" = media ] && media=1; done
  [ "$cont" = 1 ] || return 0
  for pk in podman curl; do _hs_pkg_installed "$pk" || WIZ_PKGS="$WIZ_PKGS $pk"; done
  case " $WIZ_SETTINGS " in *" HOST_GPU=intel "*) for pk in intel-media-va-driver vainfo; do _hs_pkg_installed "$pk" || WIZ_PKGS="$WIZ_PKGS $pk"; done; gpu=intel ;; esac
  WIZ_PKGS="${WIZ_PKGS# }"
  [ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" = yes ] || WIZ_LINGER=1
  case " $WIZ_SETTINGS " in *" HOST_GPU=none "*) gpu_enabled=0 ;; esac
  if { [ -n "$gpu" ] || { [ "$media" = 1 ] && [ "$gpu_enabled" = 1 ] && [ -e "${HS_PROBE_ROOT:-}/dev/dri/renderD128" ]; }; }; then
    id -nG 2>/dev/null | tr ' ' '\n' | grep -qx render && id -nG 2>/dev/null | tr ' ' '\n' | grep -qx video || WIZ_GROUPS=1
  fi
}
# wiz_prereq_lines: the administrator steps in words, for the review screen
wiz_prereq_lines() {
  [ -z "$WIZ_PKGS" ] || printf 'Install the basics the containers need: %s (administrator rights)\n' "$WIZ_PKGS"
  [ "$WIZ_LINGER" = 0 ] || printf 'Let your services start by themselves at boot (administrator rights)\n'
  [ "$WIZ_GROUPS" = 0 ] || printf 'Let you use the graphics chip for video: add you to the render and video groups (administrator rights; takes effect after the next sign-in)\n'
}
# wiz_prereq_run: do them
wiz_prereq_run() {
  if [ -n "$WIZ_PKGS" ]; then
    tui_say "Installing the basics: $WIZ_PKGS"
    # shellcheck disable=SC2086
    local log; log="$(mktemp)"
    # needrestart (its "Scanning processes..." screens) is suspended for this one command; the output goes to a file and is shown only if it fails
    if ! sudo NEEDRESTART_SUSPEND=1 NEEDRESTART_MODE=a DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $WIZ_PKGS >"$log" 2>&1; then
      tail -20 "$log"; rm -f "$log"; tui_err "I could not install $WIZ_PKGS. Nothing else was started."; return 1
    fi
    rm -f "$log"
  fi
  [ "$WIZ_LINGER" = 0 ] || sudo loginctl enable-linger "$(id -un)" || { tui_err "I could not turn on lingering, so your services would not start at boot. Nothing else was started."; return 1; }
  [ "$WIZ_GROUPS" = 0 ] || sudo usermod -aG render,video "$(id -un)" || tui_warn "I could not add you to the graphics groups: video will use the processor until you do."
  return 0
}
# wiz_immich_gpu_note IDS: point out the optional Intel acceleration path before Immich is installed.
# This is informational only; enabling it remains a separate, explicit host configuration step.
wiz_immich_gpu_note() {
  case " $1 " in *" photos "*) ;; *) return 0 ;; esac
  case " $WIZ_SETTINGS " in
    *" HOST_GPU=intel "*) printf '%s' "Intel graphics are available: Immich can use Quick Sync for video transcoding and OpenVINO for search and face jobs, which may reduce CPU load. This is optional; see docs/HARDWARE_ACCELERATION.md. Other upload work can still use the CPU." ;;
  esac
}
# wiz_ask_updates IDS: Jellyfin updating itself is a behaviour nobody asked for, so it is a question (at a keyboard) and the answer is the safe one, no, otherwise.
# The answer is written to the wizard's own layer as UPDATE_UNITS (empty = nothing updates itself) and said on the review screen.
WIZ_UPDATE_NOTE=""
wiz_ask_updates() {
  WIZ_UPDATE_NOTE=""
  case " $1 " in *" media "*) ;; *) return 0 ;; esac
  if [ "$WIZ_YES" = 0 ] && [ "$WIZ_DRY" = 0 ] && [ "$TUI_PLAIN" = 0 ] && [ -t 0 ] && [ -t 1 ]; then
    echo
    if tui_yesno "Should Jellyfin update itself, every Sunday at 04:00? (An update can change how it behaves, so the usual answer is no: you update it when you choose.)" n; then
      WIZ_UPDATE_NOTE="Jellyfin will update itself every Sunday at 04:00 (you chose this)."; return 0
    fi
  fi
  WIZ_UPDATE_NOTE="Jellyfin will only update when you tell it to."
  case " $WIZ_SETTINGS " in *" UPDATE_UNITS= "*) ;; *) WIZ_SETTINGS="$WIZ_SETTINGS UPDATE_UNITS=" ;; esac
}
# wiz_review IDS: the plan in plain words; returns 0 if the person says go
# ---- hardware offers: what this computer can do that the chosen modules would not use on their own ----------------------------------
# The probe says what the hardware can do; the wizard OFFERS it (never silently). An offer is listed on the review screen, asked about at a keyboard
# (default yes), and skipped with --yes or --dry-run (they say "offered, not done" and name the command for later). Today: NVIDIA for Jellyfin,
# Intel GuC/HuC firmware for Jellyfin, and disk health for Grafana.
wiz_hw_candidates() {
  local ids=" $1 " pending_huc=0; WIZ_HW_CAND=""
  [ -e "$WIZ_STATE_DIR/pending-hardware" ] && grep -qx intel-lowpower "$WIZ_STATE_DIR/pending-hardware" && pending_huc=1
  case " $WIZ_OFFERS " in *" nvidia "*) case "$ids" in *" media "*) WIZ_HW_CAND="$WIZ_HW_CAND nvidia" ;; esac ;; esac
  if [ "$pending_huc" = 0 ]; then
    case " $WIZ_OFFERS " in *" huc-lowpower "*) case "$ids" in *" media "*) WIZ_HW_CAND="$WIZ_HW_CAND intel-lowpower" ;; esac ;; esac
    if [ "$WIZ_HUC_UNKNOWN" = 1 ]; then case "$ids" in *" media "*) WIZ_HW_CAND="$WIZ_HW_CAND intel-lowpower" ;; esac; fi
  fi
  if [ "$WIZ_VIRT" = none ]; then case "$ids" in *" monitoring "*) [ -e "${HS_SMART_UNIT:-/etc/containers/systemd/smartctl-exporter.container}" ] || WIZ_HW_CAND="$WIZ_HW_CAND smart" ;; esac; fi
  WIZ_HW_CAND="${WIZ_HW_CAND# }"
}
wiz_hw_text() {
  case "$1" in
    nvidia) printf '%s' "use the NVIDIA graphics card for video in Jellyfin (installs NVIDIA's driver and container toolkit from NVIDIA's own package source; a restart is needed afterwards)" ;;
    intel-lowpower) printf '%s' "check Intel HuC with administrator access and, if needed, install/update linux-firmware, enable GuC/HuC, and reboot when the server is idle" ;;
    smart) printf '%s' "show your disks' health in Grafana (a small read-only exporter container for the NVMe and SATA disks it finds)" ;;
  esac
}
# wiz_hw_ask IDS: ask about each candidate; sets WIZ_HW_ACCEPT
wiz_hw_ask() {
  local o; WIZ_HW_ACCEPT=""; wiz_hw_candidates "$1"
  [ -n "$WIZ_HW_CAND" ] || return 0
  if [ "$WIZ_YES" = 1 ] || [ "$WIZ_DRY" = 1 ] || [ "$TUI_PLAIN" = 1 ] || ! [ -t 0 ]; then
    tui_say "This computer can also: $WIZ_HW_CAND. Not done now (nothing was asked). To set it up:  $(hs_brand_cmd) hardware"; return 0
  fi
  for o in $WIZ_HW_CAND; do
    echo; tui_say "This computer can do more: $(wiz_hw_text "$o")."
    if tui_yesno "Set that up too?" y; then WIZ_HW_ACCEPT="$WIZ_HW_ACCEPT $o"; fi
  done
  WIZ_HW_ACCEPT="${WIZ_HW_ACCEPT# }"
  [ -n "$WIZ_HW_ACCEPT" ] || tui_say "Left alone. You can set it up later:  $(hs_brand_cmd) hardware"
}
# wiz_hw_run: do what was accepted. A failure here never stops the modules that were chosen: it says so and how to try again.
wiz_hw_run() {
  local o
  for o in $WIZ_HW_ACCEPT; do
    case "$o" in
      nvidia)
        tui_say "Setting up the NVIDIA card (driver and container toolkit) ..."
        wiz_clear_stale_gpu
        if HS_WIZARD_RUN=1 "$WIZ_HERE/scripts/setup-nvidia.sh" --yes; then
          # a new driver only works after a restart; remember that, and finish the setup (Jellyfin, dashboards) by itself the next time
          if ! hs_nvidia_ready; then mkdir -p "$WIZ_STATE_DIR"; grep -qx nvidia "$WIZ_STATE_DIR/pending-hardware" 2>/dev/null || echo nvidia >> "$WIZ_STATE_DIR/pending-hardware"; fi
        else tui_warn "The NVIDIA setup did not finish. Your other choices are not affected. Try again later:  $(hs_brand_cmd) hardware"; fi ;;
      intel-lowpower)
        if "$WIZ_HERE/scripts/setup-intel-lowpower.sh" --check; then
          tui_ok "Intel HuC firmware is already running. Test Jellyfin playback before enabling its low-power H.264 option."
        else
          local check_rc=$?
          if [ "$check_rc" = 1 ]; then
            tui_say "Preparing Intel's low-power encoder support ..."
            if "$WIZ_HERE/scripts/setup-intel-lowpower.sh" --yes; then
              mkdir -p "$WIZ_STATE_DIR"
              grep -qx intel-lowpower "$WIZ_STATE_DIR/pending-hardware" 2>/dev/null || echo intel-lowpower >> "$WIZ_STATE_DIR/pending-hardware"
            else tui_warn "Intel low-power setup did not finish. Your other choices are not affected. Try again later:  $(hs_brand_cmd) hardware"; fi
          else tui_warn "I could not read Intel HuC status with administrator access, so setup was left alone. Try again later:  $(hs_brand_cmd) hardware"; fi
        fi ;;
      smart)
        tui_say "Setting up disk health for Grafana ..."
        "$WIZ_HERE/scripts/setup-smart.sh" --yes || tui_warn "Disk health could not be set up. Your other choices are not affected. Try again later:  $(hs_brand_cmd) hardware" ;;
    esac
  done
}
# wiz_installed_ids: the modules that are on this server now
wiz_installed_ids() {
  local id out=""
  for id in $(hs_mod_ids); do hs_mod_read "$id" >/dev/null 2>&1 || continue; case "$(hs_mod_state "$WIZ_QDIR" "$WIZ_UDIR" "$id")" in running|installed|stopped|partial) out="$out $id" ;; esac; done
  printf '%s' "${out# }"
}
# wiz_stale_gpu: an older wizard wrote HOST_GPU="none" into ITS OWN settings layer when it saw an NVIDIA card that was not ready yet. That value would keep the
# card unused after the driver arrives, so it is cleared (only that exact value, only in the wizard's own layer; a choice made by hand is never touched).
wiz_stale_gpu() { local f; f="$(hs_wizard_file host)"; [ -f "$f" ] && grep -qx 'HOST_GPU="none"' "$f"; }
wiz_clear_stale_gpu() { wiz_stale_gpu || return 0; hs_wizard_unset host HOST_GPU; tui_say "(An older setup had told Jellyfin not to use the graphics card; that is cleared.)"; }
# wiz_finish_hardware: after the restart the NVIDIA driver is running: give Jellyfin the card, switch NVENC on, and use the NVIDIA dashboards. It re-runs the
# normal install for what is already installed (the engine skips what is done), which is where those steps live. It also repairs a server whose card is
# ready but was left switched off by an older setup (the stale HOST_GPU="none" above).
wiz_finish_hardware() {
  local f="$WIZ_STATE_DIR/pending-hardware" id cont="" pend=0 stale=0 media=0 hucpend=0
  [ -e "$f" ] && grep -qx nvidia "$f" && pend=1
  [ -e "$f" ] && grep -qx intel-lowpower "$f" && hucpend=1
  if [ "$hucpend" = 1 ] && "$WIZ_HERE/scripts/setup-intel-lowpower.sh" --verify; then
    awk '$0 != "intel-lowpower"' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    [ -s "$f" ] || rm -f "$f"
    hucpend=0
    WIZ_HUC_UNKNOWN=0
    tui_ok "Intel HuC firmware is running. VAAPI can use it; enable Jellyfin's Intel low-power H.264 option only after a test transcode succeeds. If playback fails, turn that option off again."
  elif [ "$hucpend" = 1 ]; then
    tui_warn "Intel low-power setup is waiting for a reboot. When the server is idle, run:  sudo reboot   Then run  $(hs_brand_cmd) hardware"
  fi
  [ -e "$f" ] && [ "$pend" = 0 ] && [ "$hucpend" = 0 ] && rm -f "$f"
  hs_nvidia_ready && wiz_stale_gpu && stale=1
  [ "$pend" = 1 ] || [ "$stale" = 1 ] || return 0
  if ! hs_nvidia_ready; then tui_warn "The NVIDIA setup is waiting for a restart:  sudo reboot   (then run  $(hs_brand_cmd)  again and it finishes by itself)"; return 0; fi
  for id in $(wiz_installed_ids); do case "$id" in media) media=1 ;; esac; done
  [ "$media" = 1 ] || { rm -f "$f"; return 0; }
  tui_say "The NVIDIA driver is running. Finishing the setup: giving Jellyfin the card and switching on its hardware video ..."
  wiz_clear_stale_gpu
  for id in $(wiz_installed_ids); do hs_mod_read "$id" >/dev/null 2>&1; [ "$MOD_KIND" = container ] && cont="$cont $id"; done
  export HS_QUIET_ENGINE=1 HS_INTERNAL_PASSWORDS=generated
  if "$WIZ_HERE/scripts/module.sh" install ${cont# }; then rm -f "$f"; tui_ok "The NVIDIA card is set up."; else tui_warn "That did not finish. Try:  $(hs_brand_cmd) repair"; fi
}
# wiz_flow_hardware: the same offers for a server that is already set up (also what the wizard asks after showing the status)
wiz_flow_hardware() {
  local inst; wiz_finish_hardware
  [ "$WIZ_HW_LOOKED" = 1 ] || wiz_hardware
  inst="$(wiz_installed_ids)"; [ -n "$inst" ] || { tui_say "Nothing is installed yet, so there is nothing for the hardware to help. Start with:  $(hs_brand_cmd) wizard"; return 0; }
  wiz_hw_candidates "$inst"
  [ -n "$WIZ_HW_CAND" ] || { tui_say "Nothing more to set up for this computer's hardware."; return 0; }
  WIZ_HW_ACCEPT=""
  if [ "$WIZ_DRY" = 1 ]; then tui_say "(dry run) This computer can: $WIZ_HW_CAND. Nothing was changed."; return 0; fi
  if [ "$WIZ_YES" = 1 ]; then WIZ_HW_ACCEPT="$WIZ_HW_CAND"; else wiz_hw_ask "$inst"; fi
  [ -n "$WIZ_HW_ACCEPT" ] || return 0
  wiz_hw_run; wiz_finish_hardware
  [ ! -e "$WIZ_STATE_DIR/pending-hardware" ] || { echo; tui_warn "A RESTART IS NEEDED to finish the NVIDIA setup:  sudo reboot   (then run  $(hs_brand_cmd)  again)"; }
}

wiz_review() {
  local ids="$1" id ram=0 addr k p lines=() shown="" kv immich_gpu_note
  addr="$(wiz_addr)"
  wiz_ask_updates "$ids"
  wiz_hw_ask "$ids"
  for id in $ids; do
    hs_mod_read "$id" >/dev/null; ram=$((ram + MOD_RAM_MB))
    lines+=("$(tui_emoji "$(wiz_emoji "$id")")$(hs_mod_display_title "$id")")
    if hs_media_companion "$id"; then
      local unit="$WIZ_QDIR/$id.container" mount peer peers="" exposure
      exposure="$(_hs_expose_for "$id")"
      lines+=("      $id.service on media-apps (rootless bridge); ${!exposure} access"
              "      $(sed -n 's/^Image=//p' "$unit")"
              "      linux/amd64 or arm64; this machine: $(uname -m)"
              "      $MOD_DISK_NOTE")
      while IFS= read -r mount; do
        [ -n "$mount" ] || continue
        lines+=("      $mount")
      done < <({ cat "$unit"; hs_render_dropin "$WIZ_QDIR" "$id"; } | sed -n 's/^Volume=//p' | sed 's/:Z$/:rw (private)/')
      case "$id" in
        qbittorrent) lines+=("      Ordinary connection — no VPN. Choose an admin password at the terminal. No inbound peer ports."
                             "      Nightly backup excludes incomplete and completed staging while installed.") ;;
        radarr|sonarr) peers="qbittorrent prowlarr"; lines+=("      Configure login on localhost, then choose a library and test connections.") ;;
        prowlarr) peers="radarr sonarr"; lines+=("      Configure login on localhost, then choose indexers and sync targets.") ;;
        bazarr) peers="radarr sonarr"; lines+=("      Choose an admin password. Libraries: $BAZARR_LIBRARIES. Directory write access includes videos."
                                              "      Connect a manager and select languages and providers.") ;;
        jellyseerr) peers="media radarr sonarr"; lines+=("      Finish setup on localhost with Jellyfin. Choose requesters and approvers.") ;;
      esac
      for peer in $peers; do
        case " $ids " in *" $peer "*) continue ;; esac
        [ "$(hs_mod_state "$WIZ_QDIR" "$WIZ_UDIR" "$peer")" != absent ] ||
          lines+=("      $peer not selected locally. Use an existing server or configure later.")
      done
    fi
    if [ "$id" = homepage ]; then lines+=("      http://$addr/ (port 80, private IPv4, no login for the links)"); fi
    if [ "$MOD_KIND" = system ] && [ -n "$MOD_SYS_PACKAGES" ]; then
      local newp="" pk2; for pk2 in $MOD_SYS_PACKAGES; do _hs_pkg_installed "$pk2" || newp="$newp $pk2"; done
      if [ -n "$newp" ]; then set -- $newp; if [ "$#" = 1 ]; then lines+=("      adds the package:${newp} (and what it needs)"); else lines+=("      adds the packages:${newp} (and what they need)"); fi; fi
    fi
    for k in $MOD_PORTS; do p="${!k:-}"; [ -n "$p" ] && lines+=("      will be at http://$(hs_web_address "$k" "$addr"):$p"); done
  done
  for id in $WIZ_HW_ACCEPT; do lines+=("" "Also, because of this computer: $(wiz_hw_text "$id")"); done
  immich_gpu_note="$(wiz_immich_gpu_note "$ids")"
  [ -z "$immich_gpu_note" ] || lines+=("" "Optional for Immich: $immich_gpu_note")
  wiz_prereq "$ids"
  local pre=(); while IFS= read -r a; do [ -z "$a" ] || pre+=("$a"); done < <(wiz_prereq_lines)
  tui_box "This is what I will do" "${lines[@]}" "" "About $ram MB of memory in all. Nothing is installed until you say yes." ${WIZ_UPDATE_NOTE:+"$WIZ_UPDATE_NOTE"} ${pre[@]+"" "First, with your administrator password:" "${pre[@]}"}
  # (the update choice has its own line in the box above, so it is not repeated here)
  for kv in $WIZ_SETTINGS; do case "$kv" in UPDATE_UNITS=*) ;; *) shown="$shown $kv" ;; esac; done
  [ -z "$shown$WIZ_DROP" ] || tui_say "Because of this computer I will also set: ${shown:- nothing}${WIZ_DROP:+   and leave out: $WIZ_DROP}"
  [ "$WIZ_DRY" = 0 ] || { tui_say "(dry run: nothing will be changed)"; return 1; }
  [ "$WIZ_YES" = 1 ] && return 0
  tui_yesno "Go ahead and install?" n
}

# wiz_storage_gate: the storage check (read-only), BEFORE anything is installed, so a problem is found and fixed first and nothing is left half done.
# Where the fix is the documented one (use all of the disk), offer to do it. Returns 1 when the install must not go on.
wiz_storage_gate() {
  local pf="${HS_PREFLIGHT:-$WIZ_HERE/scripts/preflight.sh}" out fixline fix
  out="$("$pf" 2>&1)" && return 0
  tui_say ""; tui_err "Before I install anything, your storage needs attention:"
  printf '%s\n' "$out" | grep -E '✘|^ +(Use all|Run|Mount|Fix|Free)|^    ' | sed 's/^/   /'
  fixline="$(printf '%s\n' "$out" | sed -n 's/^ *Use all of it: *//p' | head -1)"
  # only the one documented command is ever run, and only when it has exactly the expected shape
  if [[ $fixline =~ ^sudo\ lvextend\ -r\ -l\ \+100%FREE\ /dev/[A-Za-z0-9_/.-]+$ ]]; then
    fix="$fixline"
    tui_say ""; tui_say "The Ubuntu installer left part of your disk unused. I can fix that now: it grows the volume to the whole disk, online, with no downtime and no data change."
    tui_say "  $fix"
    if tui_yesno "Use the whole disk now? (you will be asked for your administrator password)" y; then
      # shellcheck disable=SC2086
      if $fix; then tui_ok "The volume now uses the whole disk."; out="$("$pf" 2>&1)" && return 0; tui_err "There is still something to fix:"; printf '%s\n' "$out" | grep '✘' | sed 's/^/   /'; fi
    fi
  fi
  tui_say ""; tui_say "Nothing was installed. Fix the storage as shown above, then run  $(hs_brand_cmd) add  (or the wizard) again."
  return 1
}
# wiz_install IDS: hand over to the engine with the terminal attached (it may ask for sudo and for the passwords a person uses)
wiz_install() {
  local ids="$1" cont="" sys="" id extra=()
  for id in $ids; do hs_mod_read "$id" >/dev/null; if [ "$MOD_KIND" = system ]; then sys="$sys $id"; else cont="$cont $id"; fi; done
  [ -z "$cont" ] || wiz_storage_gate || return 1
  wiz_write_settings
  wiz_prereq "$ids"; wiz_prereq_run || return 1
  export HS_DROP_UNITS="$WIZ_DROP"
  [ -z "$WIZ_HW_ACCEPT" ] || wiz_hw_run
  export HS_QUIET_ENGINE=1   # the engine's own words ("bootstrap.sh will install ... no choice is stored") are for people who run it by hand, not for the wizard's screens
  export HS_INTERNAL_PASSWORDS=generated   # the databases' passwords are made and kept, never asked for or shown: dominara db is the way in
  if [ -n "$sys" ]; then "$WIZ_HERE/scripts/module.sh" install ${sys# } || { tui_err "Something did not finish. Nothing else was started. Read the lines above, then run  $(hs_brand_cmd) add ${sys# }  again."; return 1; }; fi
  # HS_WIZARD_PASS: extra options for bootstrap.sh (tests use --no-start; a person never needs it)
  local pass=(); [ -z "${HS_WIZARD_PASS:-}" ] || { pass=(--); read -r -a extra <<< "$HS_WIZARD_PASS"; pass+=("${extra[@]}"); }
  if [ -n "$cont" ]; then "$WIZ_HERE/scripts/module.sh" install ${cont# } ${pass[@]+"${pass[@]}"} || { tui_err "The install stopped. Read the lines above: they say what to fix. Then run  $(hs_brand_cmd) add $cont  again (what already installed is kept; nothing is done twice)."; return 1; }; fi
  return 0
}

# wiz_offer_qr: the QR code needs a small tool (qrencode) that nobody asked for, so it is offered, never installed unasked. Only at a keyboard.
wiz_offer_qr() {
  local qr="${HS_QRENCODE:-qrencode}"
  command -v "$qr" >/dev/null 2>&1 && return 0
  [ "$WIZ_YES" = 0 ] && [ "$WIZ_DRY" = 0 ] && [ "$TUI_PLAIN" = 0 ] && [ -t 0 ] && [ -t 1 ] && [ -z "${HS_NO_QR_OFFER:-}" ] || return 0
  echo
  if tui_yesno "Show a QR code your phone can scan? That installs one small tool (qrencode)." n; then
    local log; log="$(mktemp)"
    if sudo NEEDRESTART_SUSPEND=1 NEEDRESTART_MODE=a DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends qrencode >"$log" 2>&1; then tui_ok "qrencode is installed."; else tail -10 "$log"; tui_warn "I could not install qrencode: the address above works without it."; fi
    rm -f "$log"
  fi
  return 0
}
# wiz_next: "Your turn": what only you can do, with the ticks brought up to date, written to ~/SERVER-NEXT-STEPS.txt too
wiz_pending_restart_note() {
  [ -e "$WIZ_STATE_DIR/pending-hardware" ] || return 0
  tui_say ""; tui_warn "A RESTART IS NEEDED to finish the NVIDIA setup:  sudo reboot   (then run  $(hs_brand_cmd)  again: it gives Jellyfin the card by itself)"
}
wiz_next() {
  local addr file; addr="$(wiz_addr)"
  tui_banner "$(tui_emoji "🙋")Your turn" "what is left for you"
  echo
  ns_render screen "$addr"
  if [ "$NS_ANY" = 0 ]; then
    tui_say "Nothing is installed yet, so there is nothing for you to do. Start with:  $(hs_brand_cmd) wizard"
    wiz_pending_restart_note; return 0
  fi
  file="$(ns_write_file "$addr")"
  tui_say "This list is saved in $file"
  [ -z "$NS_FIRST_TODO_URL" ] || { [ "$WIZ_QR" = 0 ] || { wiz_offer_qr; ns_qr "$NS_FIRST_TODO_URL"; }; }
  tui_say "See it again, with the ticks brought up to date:  $(hs_brand_cmd) next"
  tui_say "Optional read-only assistant tools: scripts/setup-mcp-observe.sh (details: docs/MCP_OBSERVE.md)"
  # Ubuntu asks for a restart after it installs a new kernel; the services start again by themselves
  if [ -e "${HS_REBOOT_FILE:-/var/run/reboot-required}" ]; then
    tui_say ""; tui_warn "Ubuntu installed updates that need a restart (a new kernel). Restart when it suits you:  sudo reboot   (your services start again by themselves)"
  fi
  wiz_pending_restart_note
  # a terminal that was open before the install does not have ~/.local/bin on its PATH yet
  if ! command -v "$HS_BRAND_COMMAND" >/dev/null 2>&1; then
    tui_say ""; tui_say "To type just  $HS_BRAND_COMMAND  in this terminal, run once:  export PATH=\"\$HOME/.local/bin:\$PATH\"   (a new terminal has it already)"
  fi
}
# wiz_offer_mcp: optional local assistant tools; never install without a clear yes.
wiz_offer_mcp() {
  local env="${HS_MCP_OBSERVE_ENV:-$HOME/.local/share/dominara-mcp}"
  [ "$WIZ_YES" = 0 ] && [ "$WIZ_DRY" = 0 ] && [ "$TUI_PLAIN" = 0 ] && [ -t 0 ] && [ -t 1 ] || return 0
  [ "$WIZ_MCP_OFFERED" = 0 ] || return 0
  WIZ_MCP_OFFERED=1
  if [ -x "$env/bin/python" ] && [ -f "$env/.dominara-mcp-observe" ]; then
    tui_say "Optional MCP OBSERVE tools are already set up; see docs/MCP_OBSERVE.md to connect a client."
    return 0
  fi
  echo
  tui_box "Optional read-only AI assistant tools" \
    "A compatible MCP client can ask Dominara about hardware, installed modules and monitoring health." \
    "This sets up an isolated Python environment for the adapter. It does not install an AI model, open a port, or change your services." \
    "If Ubuntu needs Python venv support, setup asks separately before installing the matching system package with sudo." \
    "You will still need to connect a compatible MCP client. See docs/MCP_OBSERVE.md for details." ""
  if tui_yesno "Set up the optional MCP OBSERVE adapter now? It downloads a pinned Python package; missing Python venv support may be offered as a separate system package install." n; then
    if ! "$WIZ_HERE/scripts/setup-mcp-observe.sh" --yes; then
      tui_warn "MCP OBSERVE setup did not finish. Your Dominara services were not changed. See docs/MCP_OBSERVE.md."
    fi
  else
    tui_say "You can set it up later with scripts/setup-mcp-observe.sh from this checkout."
  fi
}
wiz_done() { echo; wiz_next; wiz_offer_mcp; }
# wiz_fresh_shell: a program cannot change the PATH of the terminal that started it, so when the short command is not usable yet, offer to open a fresh
# shell with it ready (the old one is still underneath: exit returns to it). Only at a keyboard, never with --yes, --dry-run or --plain.
wiz_fresh_shell() {
  [ -z "${HS_NO_SHELL_RESTART:-}" ] && [ "$WIZ_YES" = 0 ] && [ "$WIZ_DRY" = 0 ] && [ "$TUI_PLAIN" = 0 ] && [ -t 0 ] && [ -t 1 ] || return 0
  command -v "$HS_BRAND_COMMAND" >/dev/null 2>&1 && return 0
  echo
  if tui_yesno "Open a fresh terminal session now, so you can just type  $HS_BRAND_COMMAND ?  (type  exit  to come back to this one)" y; then
    export PATH="$HOME/.local/bin:$PATH"
    exec "${SHELL:-/bin/bash}" -l
  fi
  return 0
}

# ---- the flows -----------------------------------------------------------------------------------------------------------------------
# wiz_pick MODE TITLE [IDS]: named additions skip the initial checklist.
wiz_pick() {
  local mode="$1" title="$2" id explained=0
  WIZ_PICKED="${3:-}"
  if [ -z "$WIZ_PICKED" ]; then wiz_items "$mode"; fi
  while :; do
    if [ -z "$WIZ_PICKED" ]; then
      [ "${#WIZ_ITEMS[@]}" -gt 0 ] || return 2
      tui_checklist "$title" "${WIZ_ITEMS[@]}" || return 1
      WIZ_PICKED="$TUI_SELECTED"
    fi
    [ "$mode" != remove ] || return 0
    for id in $WIZ_PICKED; do
      hs_media_companion "$id" || continue
      if [ "$explained" = 0 ]; then
        tui_box "Optional media apps (Preview)" \
          "Some installation and recovery scenarios are still being tested." \
          "You can review the plan before installing anything."
        explained=1
      fi
      [ "$WIZ_DRY" = 0 ] && [ "$WIZ_YES" = 0 ] || return 0
      if tui_choose "Continue with preview apps?" \
        "continue|Continue|Review the installation plan." \
        "back|Go back|Change your selections."; then
        [ "$TUI_CHOICE" != continue ] || return 0
      elif [ "$TUI_NAV" != back ]; then return 1; fi
      wiz_items "$mode" "$WIZ_PICKED"
      WIZ_PICKED=""
      continue 2
    done
    return 0
  done
}

wiz_flow_wizard() {
  tui_banner "$(tui_emoji "🏠")$HS_BRAND_NAME" "$HS_BRAND_TAGLINE"
  tui_box "" "I will ask what you want your server to do, then set it up for you. Nothing is installed until you say so at the end."
  wiz_hardware
  if [ "$WIZ_REFUSED" = 1 ]; then echo; tui_err "I cannot go on until that is fixed. Nothing was changed."; return 1; fi
  local any=0 id
  for id in $(hs_mod_ids); do hs_mod_read "$id" >/dev/null; case "$(hs_mod_state "$WIZ_QDIR" "$WIZ_UDIR" "$id")" in running|installed|stopped|partial) any=1 ;; esac; done
  if [ "$any" = 1 ]; then echo; tui_say "This server already has things installed."; wiz_finish_hardware; wiz_status
    # what this computer can do that the installed modules are not using yet (asked at a keyboard only)
    if [ "$WIZ_YES" = 0 ] && [ "$WIZ_DRY" = 0 ] && [ "$TUI_PLAIN" = 0 ] && [ -t 0 ]; then wiz_hw_candidates "$(wiz_installed_ids)"; [ -z "$WIZ_HW_CAND" ] || { echo; wiz_flow_hardware; }; fi
    # at a keyboard, offer the picker right away (a person who ran the wizard wants to choose something); never with --yes or --dry-run
    if [ "$WIZ_YES" = 0 ] && [ "$WIZ_DRY" = 0 ] && [ "$TUI_PLAIN" = 0 ] && [ -t 0 ] && tui_yesno "Add something else now?" y; then echo; wiz_flow_add; fi
    return 0; fi
  echo; wiz_pick wizard "What should your server do for you?" || { tui_say "Nothing was changed."; return 0; }
  [ -n "$WIZ_PICKED" ] || { tui_say "You did not choose anything, so there is nothing to do. Nothing was changed."; return 0; }
  WIZ_PICKED="$(wiz_confirm_remote "$WIZ_PICKED")"
  [ -n "$WIZ_PICKED" ] || { tui_say "Nothing chosen, nothing changed."; return 0; }
  wiz_review "$WIZ_PICKED" || { tui_say "Nothing was changed."; return 0; }
  wiz_install "$WIZ_PICKED" || return 1
  wiz_done
}
# wiz_confirm_remote IDS: if remote access is among them, explain it and drop it unless the answer is yes; prints the ids to go on with
wiz_confirm_remote() {
  local ids="$1" id out=""
  case " $ids " in *" remote "*) wiz_remote_explain >&2 || { for id in $ids; do [ "$id" = remote ] || out="$out $id"; done; ids="${out# }"; tui_say "Remote access was left out. You can add it later:  $(hs_brand_cmd) add remote" >&2; } ;; esac
  printf '%s' "$ids"
}
wiz_flow_add() {
  wiz_pick add "What would you like to add?" "$*"; case $? in 2) tui_say "Everything is already installed."; return 0 ;; 1) tui_say "Nothing was changed."; return 0 ;; esac
  WIZ_PICKED="$(wiz_confirm_remote "$WIZ_PICKED")"
  [ -n "$WIZ_PICKED" ] || { tui_say "Nothing chosen, nothing changed."; return 0; }
  local hw; hw="$(mktemp)"; wiz_hardware > "$hw"   # to a file, not a sub-shell: the decisions have to stay in this shell
  if [ "$WIZ_REFUSED" = 1 ]; then tui_err "This computer cannot take that right now:"; cat "$hw"; rm -f "$hw"; return 1; fi
  rm -f "$hw"
  wiz_review "$WIZ_PICKED" || { tui_say "Nothing was changed."; return 0; }
  wiz_install "$WIZ_PICKED" || return 1
  wiz_done
}
wiz_flow_remove() {
  local ids="" flags=() a asked=0 del=0
  while [ $# -gt 0 ]; do
    a="$1"; shift
    case "$a" in
      --confirm-delete|--copy-to) flags+=("$a"); [ $# -eq 0 ] || { flags+=("$1"); shift; } ;;   # these take a value
      -*) flags+=("$a") ;;
      *) ids="$ids $a" ;;
    esac
  done
  ids="${ids# }"
  if [ -z "$ids" ]; then
    wiz_pick remove "What would you like to take off this server?"; case $? in 2) tui_say "There is nothing installed to remove."; return 0 ;; 1) tui_say "Nothing was changed."; return 0 ;; esac
    ids="$WIZ_PICKED"
  fi
  [ -n "$ids" ] || { tui_say "Nothing chosen, nothing changed."; return 0; }
  for a in $ids; do
    if hs_media_companion "$a" || [ "$a" = media ]; then
      tui_warn "Removing $a breaks connections to it. Other media apps stay installed."
    fi
  done
  # the question about the data is asked unless the person already answered it with a flag, or said --yes (then the safe answer, keep, is taken)
  for a in ${flags[@]+"${flags[@]}"}; do case "$a" in --delete-data|--keep-data) asked=1 ;; esac; done
  if [ "$asked" = 0 ] && [ "$WIZ_YES" = 0 ]; then
    tui_choose "What about your data (photos, files, settings) for these?" "keep|Remove it but KEEP my data (the safe choice)|Everything you stored stays where it is; adding it back later picks it up again." "delete|Remove it and DELETE its data too|This cannot be undone. You will be asked to type its name, and I can copy the data somewhere first." || { tui_say "Nothing was changed."; return 0; }
    [ "$TUI_CHOICE" != delete ] || del=1
    [ "$del" = 0 ] || flags+=(--delete-data)
  fi
  [ "$WIZ_DRY" = 0 ] || flags+=(--dry-run)
  [ "$WIZ_YES" = 0 ] || flags+=(--yes)
  # shellcheck disable=SC2086
  "$WIZ_HERE/scripts/module.sh" remove $ids ${flags[@]+"${flags[@]}"}
}
wiz_flow_repair() {
  if [ "$WIZ_DRY" = 1 ]; then set -- --dry-run "$@"; else wiz_finish_hardware; fi
  "$WIZ_HERE/scripts/module.sh" repair "$@"
}
