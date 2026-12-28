#!/usr/bin/env bash
# The hardware step: a probe that reads the machine into plain facts, and a rule set that turns facts into decisions with reasons.
# Design: docs/WIZARD_PLAN.md section 4. Nothing here changes the machine, and nothing needs root (what needs root is reported as "unknown").
#
#   hs_probe_facts      prints KEY=value lines (flat, like the settings)
#   hs_rules            reads those lines on stdin, prints one decision per line:   LEVEL|ID|TEXT|EFFECT
#       LEVEL  ok | info | warn | refuse         (refuse: do not go on until it is fixed)
#       EFFECT set:KEY=value (a setting to write) | drop:UNIT (do not offer or install it) | offer:NAME (ask the person) | none
#
# For tests the machine is pretend: HS_PROBE_ROOT is a folder with proc/, sys/ and dev/ in it, and HS_PROBE_FIXTURE a folder of saved command outputs
# (uname-m.txt lspci.txt virt.txt ip-link.txt ss.txt df.txt). With neither set, the real machine is read. Tested against fixtures of real kinds of machine.
# Bash 4 or newer.

: "${HS_PROBE_ROOT:=}"
: "${HS_PROBE_FIXTURE:=}"

# _probe_cmd NAME COMMAND...: the output of a command, or of its saved copy when the machine is pretend
_probe_cmd() {
  local name="$1"; shift
  if [ -n "$HS_PROBE_FIXTURE" ]; then cat "$HS_PROBE_FIXTURE/$name.txt" 2>/dev/null; return 0; fi
  "$@" 2>/dev/null || true
}

# _probe_chassis VIRT: the kind of case, from the firmware's chassis number (readable without root): tower | compact | laptop | server | vm | unknown
_probe_chassis() {
  local n; [ "$1" = none ] || { echo vm; return; }
  n="$(cat "$HS_PROBE_ROOT/sys/class/dmi/id/chassis_type" 2>/dev/null)"
  case "$n" in 3|6|7) echo tower ;; 4|5|15|16|24|34|35|36) echo compact ;; 8|9|10|11|13|14|30|31|32) echo laptop ;; 17|23) echo server ;; *) echo unknown ;; esac
}
# _probe_vram NVIDIA_MB: the largest readable GPU memory amount in whole MB, using the NVIDIA result already read plus AMD sysfs; else unknown
_probe_vram() {
  local best="${1:-0}" v f
  case "$best" in ''|*[!0-9]*) best=0 ;; esac
  for f in "$HS_PROBE_ROOT"/sys/class/drm/card*/device/mem_info_vram_total; do
    [ -r "$f" ] || continue; v="$(( $(cat "$f" 2>/dev/null || echo 0) / 1048576 ))"; [ "$v" -le "$best" ] || best="$v"
  done
  if [ "$best" -gt 0 ]; then echo "$best"; else echo unknown; fi
}
# _probe_nvidia_vram_pair: total and currently free VRAM from the same NVIDIA card, choosing the one with most free memory.
_probe_nvidia_vram_pair() {
  _probe_cmd nvidia-smi-mem nvidia-smi --query-gpu=memory.total,memory.free --format=csv,noheader,nounits | awk -F, '
    {gsub(/[[:space:]]/,"",$1); gsub(/[[:space:]]/,"",$2); if ($1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && (!found || $2>best)) {total=$1; best=$2; found=1}}
    END {if(found) printf "%s %s\n", total, best; else print "unknown unknown"}'
}
# _probe_ram_slots: "FREE MAXGB" from the firmware's memory table. It takes administrator rights to read: without them both are "unknown".
_probe_ram_slots() {
  _probe_cmd dmidecode-memory dmidecode -t memory | awk '
    /^Memory Device/ {dev++} /Size: No Module Installed/ {free++}
    /Maximum Capacity:/ && !m {m=1; if ($4=="GB") max=$3; else if ($4=="TB") max=$3*1024; else if ($4=="MB") max=int($3/1024)}
    END { if (dev>0) printf "%d %s\n", free+0, (max>0 ? max : "unknown"); else print "unknown unknown" }'
}
# _probe_x16_slot: yes | no | unknown: is there an empty full-length (x16) PCI Express slot? Also administrator rights; unknown without them.
_probe_x16_slot() {
  _probe_cmd dmidecode-slots dmidecode -t slot | awk '
    /^System Slot Information/ {blk++; t=""} /^[[:space:]]*Type:/ {t=$0} /Current Usage:/ { if (t ~ /x16/ && $0 ~ /Available/) free=1 }
    END { if (blk>0) print (free ? "yes" : "no"); else print "unknown" }'
}

# hs_probe_facts: KEY=value lines
hs_probe_facts() {
  local r="$HS_PROBE_ROOT" arch model cores mem memavail free virt line vendors="" v node huc="unknown" f st gen="" nets="" kinds="" t max=0 temp ports="" l p
  arch="$(_probe_cmd uname-m uname -m | head -1)"; [ -n "$arch" ] || arch=unknown
  model="$(sed -n 's/^model name[[:space:]]*:[[:space:]]*//p' "$r/proc/cpuinfo" 2>/dev/null | head -1)"
  [ -n "$model" ] || model="$(sed -n 's/^\(Model\|Hardware\)[[:space:]]*:[[:space:]]*//p' "$r/proc/cpuinfo" 2>/dev/null | head -1)"
  [ -n "$model" ] || model=unknown
  cores="$(grep -c '^processor' "$r/proc/cpuinfo" 2>/dev/null)"; [ "${cores:-0}" -gt 0 ] || cores=1
  mem="$(awk '/^MemTotal:/ {printf "%d", $2/1024}' "$r/proc/meminfo" 2>/dev/null)"; [ -n "$mem" ] || mem=0
  memavail="$(awk '/^MemAvailable:/ {printf "%d", $2/1024}' "$r/proc/meminfo" 2>/dev/null)"; [ -n "$memavail" ] || memavail=unknown
  free="$(_probe_cmd df df -Pk / | awk 'NR==2 {printf "%d", $4/1048576}')"; [ -n "$free" ] || free=0
  virt="$(_probe_cmd virt systemd-detect-virt | head -1)"; [ -n "$virt" ] || virt=none
  # graphics: the vendor ids in lspci -nn lines for a display controller
  while IFS= read -r line; do
    case "$line" in *VGA*|*3D\ controller*|*Display\ controller*) ;; *) continue ;; esac
    case "$line" in *"[8086:"*) v=intel ;; *"[1002:"*) v=amd ;; *"[10de:"*) v=nvidia ;; *) v=other ;; esac
    case " $vendors " in *" $v "*) ;; *) vendors="$vendors $v" ;; esac
  done <<EOF
$(_probe_cmd lspci lspci -nn)
EOF
  vendors="${vendors# }"; [ -n "$vendors" ] || vendors=none
  node=no; [ -e "$r/dev/dri/renderD128" ] && node=yes
  # NVIDIA is ready for containers when its driver is loaded AND the container toolkit has written a CDI description of the card
  nvready=no; [ -e "$r/proc/driver/nvidia/version" ] && { [ -e "$r/etc/cdi/nvidia.yaml" ] || [ -e "$r/var/run/cdi/nvidia.yaml" ]; } && nvready=yes
  # Intel's low-power encoder firmware: only readable by root; anything else is "unknown", never a guess
  for f in "$r"/sys/kernel/debug/dri/*/gt*/uc/huc_info "$r"/sys/kernel/debug/dri/*/i915_huc_load_status; do
    [ -r "$f" ] || continue
    st="$(grep -i 'status' "$f" 2>/dev/null | head -1)"
    case "$st" in *RUNNING*|*running*) huc=running ;; '') huc=unknown ;; *) huc=not_running ;; esac
    break
  done
  # the Intel Core generation from the model name: "11th Gen ... i7-1165G7" says it; otherwise i5-8500T is 8th and i7-10510U is 10th
  local rg='^([0-9]+)(st|nd|rd|th) Gen' rn='Core\(TM\) i[3579]-([0-9]{4,5})'
  if [[ $model =~ $rg ]]; then gen="${BASH_REMATCH[1]}"
  elif [[ $model =~ $rn ]]; then f="${BASH_REMATCH[1]}"; case "${#f}" in 4) gen="${f:0:1}" ;; 5) gen="${f:0:2}" ;; esac; fi
  # network: wired and wireless interfaces (not loopback, bridges, containers or tunnels)
  while IFS= read -r line; do
    l="$(printf '%s' "$line" | sed -n 's/^[0-9]*: \([^:@ ]*\).*/\1/p')"
    case "$l" in en*|eth*) case " $kinds " in *" wired "*) ;; *) kinds="$kinds wired" ;; esac ;; wl*) case " $kinds " in *" wireless "*) ;; *) kinds="$kinds wireless" ;; esac ;; esac
  done <<EOF
$(_probe_cmd ip-link ip -o link)
EOF
  kinds="${kinds# }"; case "$kinds" in 'wired wireless'|'wireless wired') kinds=both ;; '') kinds=none ;; esac
  # temperature now (the hottest sensor), whole degrees
  for t in "$r"/sys/class/thermal/thermal_zone*/temp; do [ -r "$t" ] || continue; temp="$(( $(cat "$t" 2>/dev/null || echo 0) / 1000 ))"; [ "$temp" -le "$max" ] || max="$temp"; done
  # AMD (and some Intel) machines report the processor only through hwmon (k10temp, coretemp, zenpower), with no thermal zone at all
  for t in "$r"/sys/class/hwmon/hwmon*/temp*_input; do
    [ -r "$t" ] || continue
    case "$(cat "$(dirname "$t")/name" 2>/dev/null)" in k10temp|coretemp|zenpower|acpitz) ;; *) continue ;; esac
    temp="$(( $(cat "$t" 2>/dev/null || echo 0) / 1000 ))"; [ "$temp" -le "$max" ] || max="$temp"
  done
  # TCP ports something is already listening on
  ports="$(_probe_cmd ss ss -ltnH | awk '{n=split($4,a,":"); print a[n]}' | grep -E '^[0-9]+$' | sort -n | uniq | tr '\n' ' ' | sed 's/ $//')"
  # what the computer could be upgraded with (for the AI assessment, lib/ai.sh). Everything here is "unknown" when it cannot be read: never a guess.
  local chassis vram nvidia_vram nvidia_vram_free ramslots rammax x16
  chassis="$(_probe_chassis "$virt")"
  read -r nvidia_vram nvidia_vram_free <<EOF
$(_probe_nvidia_vram_pair)
EOF
  vram="$(_probe_vram "$nvidia_vram")"
  read -r ramslots rammax <<EOF
$(_probe_ram_slots)
EOF
  x16="$(_probe_x16_slot)"
  printf 'ARCH=%s\nCPU_MODEL="%s"\nCPU_CORES=%s\nINTEL_GEN=%s\nMEM_MB=%s\nMEM_AVAILABLE_MB=%s\nDISK_FREE_GB=%s\nVIRT=%s\nGPU_VENDORS="%s"\nGPU_RENDER_NODE=%s\nNVIDIA_READY=%s\nHUC=%s\nNETWORK=%s\nTHERMAL_MAX_C=%s\nPORTS_IN_USE="%s"\nCHASSIS=%s\nGPU_VRAM_MB=%s\nNVIDIA_VRAM_MB=%s\nNVIDIA_VRAM_FREE_MB=%s\nRAM_SLOTS_FREE=%s\nRAM_MAX_GB=%s\nPCIE_X16_FREE=%s\n' \
    "$arch" "${model//\"/}" "$cores" "$gen" "$mem" "$memavail" "$free" "$virt" "$vendors" "$node" "$nvready" "$huc" "$kinds" "$max" "$ports" "$chassis" "$vram" "${nvidia_vram:-unknown}" "${nvidia_vram_free:-unknown}" "${ramslots:-unknown}" "${rammax:-unknown}" "$x16"
}

# _rule LEVEL ID TEXT EFFECT
_rule() { printf '%s|%s|%s|%s\n' "$1" "$2" "$3" "$4"; }

# hs_rules: facts on stdin, decisions on stdout. HS_WANTED_PORTS (a list) is checked against what already listens, except HS_OURS_PORTS (ours already).
hs_rules() {
  local k v line gb p clash=""
  ARCH=""; CPU_MODEL=""; CPU_CORES=0; INTEL_GEN=""; MEM_MB=0; DISK_FREE_GB=0; VIRT=none; GPU_VENDORS=none; GPU_RENDER_NODE=no; NVIDIA_READY=no; HUC=unknown; NETWORK=none; THERMAL_MAX_C=0; PORTS_IN_USE=""
  local rq='^([A-Z_]+)="([^"]*)"$' rp='^([A-Z_]+)=([A-Za-z0-9._-]*)$'
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ $line =~ $rq ]]; then printf -v "${BASH_REMATCH[1]}" '%s' "${BASH_REMATCH[2]}"
    elif [[ $line =~ $rp ]]; then printf -v "${BASH_REMATCH[1]}" '%s' "${BASH_REMATCH[2]}"; fi
  done
  gb=$(( (MEM_MB + 1023) / 1024 ))

  case "$ARCH" in
    x86_64) _rule ok arch "This is a standard 64-bit PC ($ARCH), which every part of the server supports." none ;;
    aarch64) _rule warn arch "This is an ARM computer (aarch64). The server images exist for it, but this project has not been tested on one." none ;;
    *) _rule refuse arch "This computer's processor type ($ARCH) is not one the server's software is built for." none ;;
  esac

  if [ "$MEM_MB" -lt 7000 ]; then
    _rule warn memory "This computer has about $gb GB of memory. That is too little for the photo module's face and object recognition (machine learning), so it will not be offered, and the heavy services get a memory ceiling so one cannot starve the rest." "drop:immich-machine-learning"
    _rule info memory-limit "Memory ceilings for the heavy services." "set:SVC_IMMICH_SERVER_MEMORY_MAX=1g"
  elif [ "$MEM_MB" -lt 15000 ]; then
    _rule ok memory "This computer has about $gb GB of memory: enough for everything, with the usual ceilings." none
  else
    _rule ok memory "This computer has about $gb GB of memory: plenty, so no memory ceilings are set." none
  fi

  if [ "$DISK_FREE_GB" -lt 20 ]; then
    _rule refuse disk "Only $DISK_FREE_GB GB is free on the main disk. The install needs at least 20 GB (the storage check refuses less). Free some space, or check that the whole disk is in use: scripts/preflight.sh says how." none
  elif [ "$DISK_FREE_GB" -lt 50 ]; then
    _rule warn disk "$DISK_FREE_GB GB is free on the main disk. That is enough to install, but movies and photos will fill it quickly." none
  else
    _rule ok disk "$DISK_FREE_GB GB is free on the main disk." none
  fi

  case "$VIRT" in
    none) ;;
    *) _rule info virtual "This is a virtual machine ($VIRT): graphics steps are skipped, and the TV box would need a screen attached to the real computer." none ;;
  esac

  case " $GPU_VENDORS " in
    *" none "*) [ "$VIRT" != none ] || _rule info gpu "No graphics chip was found. Video will be converted by the processor, which is slow for 4K." "set:HOST_GPU=none" ;;
    *) if [ "$(printf '%s\n' $GPU_VENDORS | grep -c .)" -gt 1 ]; then
         _rule warn gpu "More than one graphics chip was found ($GPU_VENDORS). Tell me which one should do the video work." "offer:choose-gpu"
       else
         case "$GPU_VENDORS" in
           intel) if [ "$GPU_RENDER_NODE" = yes ]; then _rule ok gpu "Intel graphics found. Jellyfin will use it for video, which saves a lot of heat and power." "set:HOST_GPU=intel"
                  else _rule warn gpu "Intel graphics found but the video device is missing. Jellyfin will use the processor until that is fixed (see the hardware acceleration guide)." "set:HOST_GPU=none"; fi ;;
           amd) _rule warn gpu "AMD graphics found. The server can use it for video, but this project has only tested Intel, so treat it as experimental." "set:HOST_GPU=amd" ;;
           nvidia) if [ "$NVIDIA_READY" = yes ]; then _rule ok gpu "NVIDIA graphics found, with its driver and the container toolkit already set up. Jellyfin will use it for video (NVENC), which saves a lot of heat and power." "set:HOST_GPU=nvidia"
                   else _rule info gpu "NVIDIA graphics found, but its driver and container toolkit are not installed, so Jellyfin would use the processor. The setup can install them for you (it asks first, and a restart is needed afterwards)." "offer:nvidia"; fi ;;
           *) [ "$VIRT" != none ] || _rule info gpu "A graphics chip was found that I do not recognise ($GPU_VENDORS). Jellyfin will use the processor." "set:HOST_GPU=none" ;;
         esac
       fi ;;
  esac

  if [ "$GPU_VENDORS" = intel ]; then
    case "$HUC" in
      running) _rule ok huc "Intel's low-power video encoder is on." none ;;
      not_running)
        if [ -n "$INTEL_GEN" ] && [ "$INTEL_GEN" -ge 8 ]; then
          _rule warn huc "Intel's low-power video encoder is off, and this processor supports it. Turning it on kept a real server about 8 degrees cooler while converting video. The optional setup installs firmware, prepares the kernel, and needs a reboot." "offer:huc-lowpower"
        else _rule info huc "Intel's low-power video encoder is off, and this processor is too old to be sure it supports it, so it is left alone." none; fi ;;
      *) _rule info huc "I could not tell whether Intel's low-power video encoder is on (it takes administrator rights to look)." none ;;
    esac
  fi

  case "$NETWORK" in
    wired|both) _rule ok network "A wired network connection was found." none ;;
    wireless) _rule warn network "Only Wi-Fi was found. Streaming and backups work much better over a cable. If you keep Wi-Fi, reserve this computer's address on your router so it never changes." none ;;
    *) _rule warn network "No network connection was found. The install downloads about 7 GB, so it needs one." none ;;
  esac

  if [ "$THERMAL_MAX_C" -ge 75 ]; then
    _rule warn thermal "This computer is already at ${THERMAL_MAX_C} degrees while doing nothing. It will be tight under load: the transcode throttle and the backup heat guard are recommended." "offer:throttle"
  elif [ "$THERMAL_MAX_C" -gt 0 ]; then
    _rule ok thermal "Temperature is ${THERMAL_MAX_C} degrees at the moment: fine." none
  fi

  for p in ${HS_WANTED_PORTS:-}; do
    case " ${HS_OURS_PORTS:-} " in *" $p "*) continue ;; esac
    case " $PORTS_IN_USE " in *" $p "*) clash="$clash $p" ;; esac
  done
  if [ -n "$clash" ]; then _rule refuse ports "Something else on this computer already uses port${clash}. Pick other ports (the PORT_ settings) or stop what is using them, before installing." none
  elif [ -n "${HS_WANTED_PORTS:-}" ]; then _rule ok ports "No other program is using the ports the server needs (${HS_WANTED_PORTS})." none; fi
  return 0
}
