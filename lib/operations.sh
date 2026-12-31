#!/usr/bin/env bash
# Shared by module handlers. Use the manifest for container services; host
# controls select only the explicitly supported subset of system units.
# Map unhandled tool failures (including pipelines) to operational failure.
# Explicit usage exits and delegated argument parsers retain status 2.
trap 'exit 1' ERR
op_error() { echo "$*" >&2; exit 1; }
op_usage() { echo "$*" >&2; exit 2; }
op_confirm() {
  printf 'Type %s to confirm: ' "$1"
  local answer
  [ -t 0 ] && IFS= read -r answer && [ "$answer" = "$1" ] || op_error "Cancelled; nothing changed."
}

op_dry_run() {
  case "$#" in
    0) return 1 ;;
    1) if [ "$1" = --dry-run ]; then return 0; fi ;;
  esac
  op_usage "Expected only an optional --dry-run."
}

# Tool-specific failure codes (including 2) are not CLI usage errors.
op_exec() { "$@" || exit 1; exit 0; }

# Command descriptions are kept with their handlers. Each header line has
# syntax, effect and an optional example separated by two or more spaces.
op_help() {
  local module="$1" scope="$2" topic="$3" prefix
  . "$here/../lib/brand.sh"; hs_brand_load
  prefix="$HS_BRAND_COMMAND exec $module"
  {
    sed -n '2,/^set /s/^# *//p' "$here/$module.sh"
    if [ "$scope" != jobs ]; then echo "status  Inspect service state without starting anything."; fi
    if declare -F media_commands >/dev/null; then
      echo "logs [--lines N]  Show up to 200 redacted service events.  logs --lines 30"
    else
      echo "logs [--lines N] [--follow] [--since TIME] [--errors]  Read the service journal.  logs --lines 30"
    fi
    if [ "$scope" = user ] || [ "$scope" = system ]; then
      local action
      for action in start stop restart; do
        echo "$action [--dry-run]  Preview service targets and dependencies; confirm to apply.  $action --dry-run"
      done
    fi
  } | awk -v topic="$topic" -v prefix="$prefix" -v script="$module.sh " '
    BEGIN { if (!topic) print prefix " COMMAND" }
    {
      line=$0
      if (index(line,script)==1) line=substr(line,length(script)+1)
      split(line,fields,/  +/)
      if (!topic) {print "  " (index($0,script)==1 ? script : "") fields[1] "  " fields[2]; next}
      split(fields[1],words," ")
      if (words[1]!=topic) next
      print prefix " " fields[1]
      if (fields[2]) print fields[2]
      print "Example: " prefix " " (fields[3] ? fields[3] : topic)
      found=1
    }
    END {if (topic && !found) exit 1}
  ' || op_usage "Unknown $module command: $topic"
}

# op_begin MODULE SCOPE SELECTOR "$@" (jobs use user journals only).
op_begin() {
  local module="$1" scope="$2" services="$3" verb="${4:-}" unit roots="" closure=""
  shift 3
  case "$verb" in
    ""|help|-h|--help) op_help "$module" "$scope" ""; exit 0 ;;
  esac
  case "${!#}" in
    -h|--help)
      if [ "$verb" != "${op_detailed_help:-}" ]; then op_help "$module" "$scope" "$verb"; exit 0; fi ;;
  esac
  case "$verb" in
    status|start|stop|restart) if [ "$scope" = jobs ]; then return 0; fi ;;
    logs) ;;
    *) return 0 ;;
  esac
  local -a units=() ctl=(systemctl) journal=(journalctl) flags=()
  . "$here/../lib/render.sh"
  . "$here/../lib/modules.sh"
  hs_mod_read "$module" || op_error "Cannot determine service ownership."
  if [ "$scope" = user ]; then
    ctl+=(--user); journal+=(--user)
    for unit in $MOD_UNITS; do
      if [ "$services" = default ]; then
        if _hs_words_have "$MOD_OPTIONAL_UNITS" "$unit"; then continue; fi
      elif [ "$services" != "$unit.service" ]; then continue
      fi
      roots="${roots:+$roots }$unit"
      units+=("$unit.service")
    done
    closure="$(hs_services_closure "$here/../quadlet" "$roots")"
  elif [ "$scope" = jobs ]; then
    journal+=(--user)
    for unit in $MOD_USER_TIMERS; do units+=("${unit%.timer}.service"); done
  else
    for unit in $services; do
      _hs_words_have "$MOD_SYSTEM_UNITS" "$unit" || op_error "Unmanaged service: $unit"
      units+=("$unit")
    done
  fi
  [ "${#units[@]}" -gt 0 ] || op_error "No managed services for $module."
  case "$verb" in
    status)
      [ "$#" = 1 ] || op_usage "status takes no arguments"
      op_exec "${ctl[@]}" --no-pager --full status "${units[@]}" --lines=0 ;;
    logs)
      shift
      flags=(-n 100)
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --follow) flags+=(-f) ;;
          --errors) flags+=(-p err) ;;
          --lines) [[ ${2:-} =~ ^[0-9]+$ ]] || op_usage "Expected a line count"; flags+=(-n "$2"); shift ;;
          --since) [ -n "${2:-}" ] || op_usage "Expected a time"; flags+=("--since=$2"); shift ;;
          *) op_usage "Unknown log option: $1" ;;
        esac
        shift
      done
      for unit in "${units[@]}"; do flags+=(-u "$unit"); done
      op_exec "${journal[@]}" --no-pager "${flags[@]}" ;;
    start|stop|restart)
      [ "$scope" != inspect ] || op_usage "Use the module-specific controls instead."
      shift
      echo "$verb ${units[*]}"
      for unit in $closure; do
        if ! _hs_words_have "$roots" "$unit"; then
          if [ "$verb" = stop ]; then echo "  Leave running if active: $unit.service"
          else echo "  Required (start if inactive): $unit.service"; fi
        fi
      done
      if [ -n "$MOD_REQUIRES" ]; then echo "  Related modules (unchanged): $MOD_REQUIRES"; fi
      if op_dry_run "$@"; then exit 0; fi
      op_confirm "$module"
      . "$here/../lib/event-log.sh"
      if [ "$scope" = system ]; then
        hs_event_run "service-$verb" "$module" sudo systemctl "$verb" "${units[@]}" || exit 1
      else
        hs_event_run "service-$verb" "$module" "${ctl[@]}" "$verb" "${units[@]}" || exit 1
      fi
      exit 0 ;;
  esac
}
