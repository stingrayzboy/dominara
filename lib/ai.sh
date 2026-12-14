#!/usr/bin/env bash
# Is this computer a good place to run AI? Advice only. Design: docs/AI_PLATFORM.md (decision 8).
#
#   hs_ai_assess    reads the probe's facts (KEY=value lines, lib/probe.sh) on stdin and prints decisions, one per line, in the probe's own format:
#                   LEVEL|ID|TEXT|EFFECT       LEVEL is ok | info | warn          EFFECT is none, or offer:ai-skip when the person should be asked
#
# What it promises, and what it does not:
#   - It NEVER blocks. There is no "refuse" level and no "drop:" effect here, ever. The advice says why this computer is a weak fit and what to buy first;
#     the person can still install the AI modules, and the wizard says so (the last line always does).
#   - The numbers are PLANNING ESTIMATES from the size of well-known model classes, not measurements. They say what should fit in memory, never how fast it is.
#     A measured claim needs a real run on real hardware (docs/AI_PLATFORM.md says which ones have had one).
#   - Anything it could not read is "unknown" and said so; it never fills a gap with a guess (the memory slots and PCI Express slots need administrator rights).
#   - Only NVIDIA graphics are counted as speeding AI up: it is the one vendor this project has verified. Other graphics are treated as processor-only, and said so.
# Bash 4 or newer (the probe is).

# model classes: the memory a quantised (4-bit) model of that size needs, in MB, before the working memory for its context (AI_CONTEXT_MB)
: "${AI_SMALL_MB:=2500}" "${AI_MEDIUM_MB:=6000}" "${AI_LARGE_MB:=10500}" "${AI_XL_MB:=20500}" "${AI_CONTEXT_MB:=1500}"
# memory the computer keeps for itself and the other services before the AI gets any (a person's own choice can change it: HS_AI_RESERVE_MB)
: "${HS_AI_RESERVE_MB:=6144}"
case "$HS_AI_RESERVE_MB" in
  ''|*[!0-9]*) HS_AI_RESERVE_MB=6144 ;;
  *) HS_AI_RESERVE_MB=$((10#$HS_AI_RESERVE_MB)) ;;
esac

_ai_rule() { printf '%s|%s|%s|%s\n' "$1" "$2" "$3" "$4"; }
# _ai_fit MB: the biggest class (0 none, 1 small, 2 medium, 3 large, 4 extra large) that fits in MB of memory with its working memory
_ai_fit() {
  local b="$1"
  if [ "$b" -ge $((AI_XL_MB + AI_CONTEXT_MB)) ]; then echo 4
  elif [ "$b" -ge $((AI_LARGE_MB + AI_CONTEXT_MB)) ]; then echo 3
  elif [ "$b" -ge $((AI_MEDIUM_MB + AI_CONTEXT_MB)) ]; then echo 2
  elif [ "$b" -ge $((AI_SMALL_MB + AI_CONTEXT_MB)) ]; then echo 1
  else echo 0; fi
}
_ai_class_name() {
  case "$1" in
    0) echo "no model at all" ;; 1) echo "small models (about 3 billion parameters)" ;; 2) echo "medium models (about 8 billion)" ;;
    3) echo "large models (about 14 billion)" ;; *) echo "very large models (about 32 billion)" ;;
  esac
}
_ai_gb() { echo $(( ($1 + 512) / 1024 )); }

hs_ai_assess() {
  local ARCH="" MEM_MB=0 MEM_AVAILABLE_MB=unknown DISK_FREE_GB=0 VIRT=none GPU_VENDORS=none NVIDIA_READY=no CHASSIS=unknown GPU_VRAM_MB=unknown NVIDIA_VRAM_MB=unknown NVIDIA_VRAM_FREE_MB=unknown RAM_SLOTS_FREE=unknown RAM_MAX_GB=unknown PCIE_X16_FREE=unknown
  local v line rq='^([A-Z_0-9]+)="([^"]*)"$' rp='^([A-Z_0-9]+)=([A-Za-z0-9._-]*)$' k
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ $line =~ $rq ]]; then k="${BASH_REMATCH[1]}"; v="${BASH_REMATCH[2]}"; elif [[ $line =~ $rp ]]; then k="${BASH_REMATCH[1]}"; v="${BASH_REMATCH[2]}"; else continue; fi
    case "$k" in ARCH|MEM_MB|MEM_AVAILABLE_MB|DISK_FREE_GB|VIRT|GPU_VENDORS|NVIDIA_READY|CHASSIS|GPU_VRAM_MB|NVIDIA_VRAM_MB|NVIDIA_VRAM_FREE_MB|RAM_SLOTS_FREE|RAM_MAX_GB|PCIE_X16_FREE) printf -v "$k" '%s' "$v" ;; esac
  done
  case "$MEM_MB" in ''|*[!0-9]*) MEM_MB=0 ;; esac; case "$DISK_FREE_GB" in ''|*[!0-9]*) DISK_FREE_GB=0 ;; esac

  # Estimate available capacity conservatively: keep the configured reserve free, and never budget more than current MemAvailable.
  local maxtxt=""; case "$RAM_MAX_GB" in unknown|'') ;; *) maxtxt=" (the board takes up to $RAM_MAX_GB GB)" ;; esac
  local cpu_budget=0 available_budget=0 gpu_budget=0 cpu_k=0 gpu_k=0 gpu_note="" nvidia=no cpu_known=no gpu_known=no verdict why
  case "$MEM_AVAILABLE_MB" in ''|*[!0-9]*|unknown) ;; *)
    cpu_known=yes
    available_budget=$(( MEM_AVAILABLE_MB - HS_AI_RESERVE_MB )); [ "$available_budget" -gt 0 ] || available_budget=0
    cpu_budget=$(( MEM_MB - HS_AI_RESERVE_MB )); [ "$cpu_budget" -gt 0 ] || cpu_budget=0
    [ "$available_budget" -ge "$cpu_budget" ] || cpu_budget="$available_budget"
    cpu_k="$(_ai_fit "$cpu_budget")" ;;
  esac
  case " $GPU_VENDORS " in *" nvidia "*) nvidia=yes ;; esac
  if [ "$nvidia" = yes ]; then
    case "$NVIDIA_VRAM_FREE_MB" in ''|*[!0-9]*|unknown) ;; *) gpu_known=yes; gpu_budget="$NVIDIA_VRAM_FREE_MB"; gpu_k="$(_ai_fit "$gpu_budget")" ;; esac
  fi

  case "$ARCH" in
    x86_64) ;;
    aarch64) _ai_rule warn ai-arch "This is an ARM computer. The AI software is built for it, but this project has not tested AI on one, so treat any result as experimental." none ;;
    *) _ai_rule warn ai-arch "This computer's processor type ($ARCH) is not one the AI software is built for." none ;;
  esac

  if [ "$cpu_known" = yes ]; then
    _ai_rule info ai-memory "This computer has about $(_ai_gb "$MEM_MB") GB total and $(_ai_gb "$MEM_AVAILABLE_MB") GB available now. Keeping about $(_ai_gb "$HS_AI_RESERVE_MB") GB free for the system and other services leaves an estimated $(_ai_gb "$cpu_budget") GB for a processor model. That estimate fits $(_ai_class_name "$cpu_k") with the one-request allowance below." none
  else
    _ai_rule info ai-memory "This computer has about $(_ai_gb "$MEM_MB") GB total, but current available memory could not be read, so I cannot estimate processor model capacity." none
  fi
  _ai_rule info ai-fit-limits "These are planning estimates for one request with ${AI_CONTEXT_MB} MB of working memory. Longer context, concurrent requests, runtime overhead and current workload can require more; actual fit and speed need a real run." none

  if [ "$nvidia" = yes ] && [ "$gpu_known" = yes ]; then
    if [ "$NVIDIA_READY" = yes ]; then gpu_note="Its driver is set up."; else gpu_note="Its driver is not set up yet (the setup can do that and asks first)."; fi
    _ai_rule ok ai-gpu "An NVIDIA graphics card with about $(_ai_gb "$NVIDIA_VRAM_MB") GB total video memory has about $(_ai_gb "$NVIDIA_VRAM_FREE_MB") GB free right now. That free memory is estimated to hold $(_ai_class_name "$gpu_k") with the single-request allowance above; other GPU work can change this. $gpu_note" none
  elif [ "$nvidia" = yes ]; then
    _ai_rule info ai-gpu "An NVIDIA graphics card was found, but its currently free video memory could not be read, so I cannot estimate model capacity on the card." none
  elif [ "$GPU_VENDORS" != none ] && [ -n "$GPU_VENDORS" ]; then
    _ai_rule info ai-gpu "A graphics chip was found ($GPU_VENDORS), but this project has only verified NVIDIA cards for AI, so it is not counted: AI would run on the processor." none
  else
    _ai_rule info ai-gpu "There is no graphics card that can speed up AI, so it would run on the processor, which is much slower than a graphics card." none
  fi
  [ "$VIRT" = none ] || _ai_rule info ai-virtual "This is a virtual machine ($VIRT). A graphics card is normally not shared with it, so AI would run on its processor and share its memory." none
  if [ "$DISK_FREE_GB" -lt 15 ]; then
    _ai_rule warn ai-disk "Only $DISK_FREE_GB GB is free on the main disk. A model takes about 2 to 20 GB and the AI software 1 to 3 GB, so there is very little room." none
  fi

  # the verdict
  if [ "$cpu_known" = no ] && { [ "$nvidia" = no ] || [ "$gpu_known" = no ] || [ "$gpu_k" -lt 1 ]; }; then verdict=unknown
  elif [ "$gpu_k" -ge 3 ]; then verdict=strong; elif [ "$gpu_k" -ge 2 ] || [ "$cpu_k" -ge 3 ]; then verdict=capable
  elif [ "$cpu_k" -ge 2 ]; then verdict=capable_slow; elif [ "$gpu_k" -ge 1 ] || [ "$cpu_k" -ge 1 ]; then verdict=weak; else verdict=unsuitable; fi
  case "$verdict" in
    strong) _ai_rule ok ai-verdict "This computer is a good place for AI based on the current estimate: free NVIDIA memory may hold large models." none ;;
    capable) if [ "$gpu_k" -ge 2 ]; then _ai_rule ok ai-verdict "This computer is a reasonable place for AI based on the current estimate: free NVIDIA memory may hold medium models." none
             else _ai_rule ok ai-verdict "This computer is a reasonable place for AI based on the current estimate: available system memory may hold $(_ai_class_name "$cpu_k") on the processor, which is slower than a supported graphics card." none; fi ;;
    capable_slow) _ai_rule warn ai-verdict "This computer's current estimate may fit medium models in available system memory for processor inference, but answers may arrive slowly. It is fine to try; a supported graphics card could help." none ;;
    unknown) _ai_rule warn ai-verdict "I cannot estimate whether a model fits because current available system memory and NVIDIA video memory could not be read. This advice is incomplete." "offer:ai-skip" ;;
    weak) _ai_rule warn ai-verdict "This computer is a weak place for AI: the current estimate may fit only small models, which are less capable. It is fine for trying things out, not for regular use." "offer:ai-skip" ;;
    unsuitable) why="the current estimate does not leave enough memory for even a small model beside the system and your other services"; _ai_rule warn ai-verdict "This computer is not the right machine for AI: $why." "offer:ai-skip" ;;
  esac

  # what would help, cheapest and most effective first. Only for machines that are not already good.
  if [ "$verdict" != strong ] && [ "$verdict" != capable ]; then
    local first=""
    case "$CHASSIS" in
      tower|server)
        case "$PCIE_X16_FREE" in
          yes) first=gpu; _ai_rule info ai-upgrade-gpu "BUY FIRST: an NVIDIA graphics card with 12 GB or more of video memory. There is an empty full-length PCI Express slot for it. Check that the power supply has the watts and connectors the card needs, and that it fits in the case." none ;;
          no) _ai_rule info ai-upgrade-gpu "There is no empty full-length PCI Express slot, so a new card would have to replace the one that is there. A card with 12 GB or more of video memory is what AI wants." none ;;
          *) _ai_rule info ai-upgrade-gpu "This case is large enough for a graphics card, but I could not see whether a full-length PCI Express slot is free (it takes administrator rights to look). Check the motherboard for an empty long slot. An NVIDIA card with 12 GB or more of video memory is what AI wants." none ;;
        esac
        case "$RAM_SLOTS_FREE" in
          unknown) _ai_rule info ai-upgrade-ram "I could not read the memory slots (it takes administrator rights), so I cannot say whether more memory fits. Aim for 32 GB or more if you stay with the processor." none ;;
          0) _ai_rule info ai-upgrade-ram "Every memory slot is in use. More memory means replacing modules with bigger ones$maxtxt. Aim for 32 GB or more if you stay with the processor." none ;;
          *) [ -n "$first" ] || first=ram
             _ai_rule info ai-upgrade-ram "$( [ "$first" = ram ] && printf 'BUY FIRST: ' )More memory: $RAM_SLOTS_FREE memory slot(s) are empty${maxtxt:+ and the board takes up to $RAM_MAX_GB GB}. Aim for 32 GB in all if you stay with the processor." none ;;
        esac ;;
      compact) _ai_rule info ai-upgrade "A small case rarely takes a full-size graphics card. Its memory can often be replaced with bigger modules (check the maker's limit); 32 GB is what AI wants on the processor." none ;;
      laptop) _ai_rule info ai-upgrade "Laptops and all-in-one computers rarely allow more memory or a graphics card. A different computer is the practical answer for AI." none ;;
      vm) _ai_rule info ai-upgrade "Give this virtual machine more memory, or run AI on the real computer under it." none ;;
      *) _ai_rule info ai-upgrade "I could not tell what kind of case this is, so I cannot say what can be upgraded." none ;;
    esac
    _ai_rule info ai-target "What would make a good AI computer: an NVIDIA graphics card with 12 GB or more of video memory (best), or 32 GB or more of memory for the processor (slower)." none
  fi
  _ai_rule info ai-your-choice "This is advice, never a block. If you want the AI modules anyway, you can install them: nothing here stops you, and you can remove them again (your data is kept)." none
  return 0
}
