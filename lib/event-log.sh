#!/usr/bin/env bash
# Safe metadata-only operation events. Callers pass only fixed operation names
# and module/service IDs; command output, arguments and environment are never accepted.
HS_EVENT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HS_EVENT_TOOL="$HS_EVENT_LIB_DIR/../scripts/event-history.py"
[ -f "$HS_EVENT_TOOL" ] || HS_EVENT_TOOL="$HS_EVENT_LIB_DIR/../event-history.py"

hs_event_start() {
  local operation="$1" target="$2" run_id
  run_id="$(python3 "$HS_EVENT_TOOL" start "$operation" "$target" 2>/dev/null)" || {
    echo "history: could not record operation start; continuing without an event record." >&2
    return 1
  }
  [[ "$run_id" =~ ^[a-f0-9]{32}$ ]] || { echo "history: invalid event identifier." >&2; return 1; }
  HS_EVENT_RUN_ID="$run_id" HS_EVENT_OPERATION="$operation" HS_EVENT_TARGET="$target" HS_EVENT_ACTIVE=1
  export HS_EVENT_RUN_ID HS_EVENT_OPERATION HS_EVENT_TARGET HS_EVENT_ACTIVE
}

hs_event_finish() {
  local outcome="$1"
  [ "${HS_EVENT_ACTIVE:-0}" = 1 ] || return 0
  HS_EVENT_ACTIVE=0
  export HS_EVENT_ACTIVE
  python3 "$HS_EVENT_TOOL" finish "$HS_EVENT_RUN_ID" "$HS_EVENT_OPERATION" "$HS_EVENT_TARGET" "$outcome" >/dev/null 2>&1 ||
    echo "history: operation outcome could not be recorded; check event-history storage." >&2
}

hs_event_run() {
  local operation="$1" target="$2" rc
  shift 2
  hs_event_start "$operation" "$target" || true
  if "$@"; then
    hs_event_finish succeeded || true
    return 0
  else
    rc=$?
    hs_event_finish failed || true
    return "$rc"
  fi
}

hs_event_exit() {
  local rc="$1" outcome
  outcome="${HS_EVENT_SIGNAL_OUTCOME:-}"
  if [ -z "$outcome" ]; then [ "$rc" = 0 ] && outcome=succeeded || outcome=failed; fi
  hs_event_finish "$outcome"
}

hs_event_signal() {
  local signal="$1" code="$2"
  HS_EVENT_SIGNAL_OUTCOME=interrupted
  export HS_EVENT_SIGNAL_OUTCOME
  trap - "$signal"
  exit "$code"
}

hs_event_arm() {
  trap 'hs_event_exit $?' EXIT
  trap 'hs_event_signal INT 130' INT
  trap 'hs_event_signal TERM 143' TERM
}
