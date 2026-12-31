#!/usr/bin/env bash
# Serialize module changes across the machine and leave a recovery record if a
# process exits before the operation finishes. The kernel releases flock on
# exit or reboot; the record is deliberately kept until a successful retry.

: "${HS_CFG_MACHINE_DIR:=$HOME/.config/homeserver}"
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/event-log.sh"

hs_op_journal() { printf '%s/lifecycle-operation.state' "$HS_CFG_MACHINE_DIR"; }

hs_op_lock_path() {
  local uid home_key root
  uid="$(id -u)"; home_key="$(printf '%s' "$HOME" | cksum | awk '{print $1}')"
  root="${XDG_RUNTIME_DIR:-/tmp}/dominara-lifecycle-$uid"
  printf '%s/operation-%s.lock' "$root" "$home_key"
}

hs_op_recovery() {
  local action="$1" targets="$2"
  case "$action" in
    install|repair) printf 'scripts/module.sh %s %s' "$action" "$targets" ;;
    remove-keep) printf 'scripts/module.sh remove %s' "$targets" ;;
    remove-delete) printf 'scripts/module.sh remove %s --delete-data' "$targets" ;;
    bootstrap) printf 'scripts/bootstrap.sh' ;;
    *) printf 'scripts/module.sh status' ;;
  esac
}

hs_op_arm_traps() {
  trap 'hs_op_signal INT 130' INT
  trap 'hs_op_signal TERM 143' TERM
  trap 'hs_op_finish $?' EXIT
}

hs_op_signal() {
  local signal="$1" code="$2"
  trap - "$signal"
  hs_event_finish interrupted || true
  echo "Module operation interrupted by $signal; its recovery record was kept. After checking the output, retry: $(hs_op_recovery "$HS_OP_ACTION" "$HS_OP_TARGETS")" >&2
  exit "$code"
}

hs_op_finish() {
  local rc="$1" journal
  trap - EXIT
  [ "${HS_OP_ACTIVE:-0}" = 1 ] || return "$rc"
  if [ -n "${HS_EVENT_RUN_ID:-}" ]; then
    if [ -n "${HS_EVENT_SIGNAL_OUTCOME:-}" ]; then hs_event_finish interrupted || true
    elif [ "$rc" = 0 ]; then hs_event_finish succeeded || true
    else hs_event_finish failed || true; fi
  fi
  journal="$(hs_op_journal)"
  if [ "$rc" = 0 ]; then
    rm -f "$journal"
    echo "Module operation completed."
  else
    echo "Module operation did not complete. Recovery record kept; retry: $(hs_op_recovery "$HS_OP_ACTION" "$HS_OP_TARGETS")" >&2
  fi
  return "$rc"
}

hs_op_write() {
  local phase="$1" journal tmp
  journal="$(hs_op_journal)"; tmp="$journal.tmp.$$"
  (umask 077; printf 'ACTION=%s\nTARGETS=%s\nPHASE=%s\n' "$HS_OP_ACTION" "$HS_OP_TARGETS" "$phase" > "$tmp") || return 1
  mv -f "$tmp" "$journal"
}

hs_op_begin() {
  local action="$1" targets="$2" journal old_action old_targets old_phase id event_action event_target
  targets="$(printf '%s\n' $targets | sed '/^$/d' | sort -u | tr '\n' ' ' | sed 's/ $//')"
  [ "${HS_OP_LOCKED:-0}" = 1 ] || { echo "Lifecycle lock was not acquired; nothing was changed." >&2; return 1; }
  mkdir -p "$HS_CFG_MACHINE_DIR" || return 1
  HS_OP_ACTION="$action"; HS_OP_TARGETS="$targets"; HS_OP_ACTIVE=1
  export HS_OP_ACTION HS_OP_TARGETS HS_OP_ACTIVE
  journal="$(hs_op_journal)"
  if [ -L "$journal" ]; then echo "Refusing a linked recovery record: $journal" >&2; return 1; fi
  if [ -f "$journal" ]; then
    old_action="$(sed -n 's/^ACTION=//p' "$journal" | head -1)"
    old_targets="$(sed -n 's/^TARGETS=//p' "$journal" | head -1)"
    old_phase="$(sed -n 's/^PHASE=//p' "$journal" | head -1)"
    case "$old_action" in install|repair|remove-keep|remove-delete|bootstrap) ;; *) echo "The lifecycle recovery record is not recognized. Read $journal and contact the maintainer before changing modules." >&2; return 1 ;; esac
    for id in $old_targets; do [[ "$id" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "The lifecycle recovery record contains an invalid module name. Read $journal before changing modules." >&2; return 1; }; done
    [[ "$old_phase" =~ ^[a-z-]*$ ]] || old_phase=unknown
    if [ "$old_action" != "$action" ] || [ "$old_targets" != "$targets" ]; then
      echo "An earlier module operation was interrupted ($old_action $old_targets, phase ${old_phase:-unknown}). No changes were made. Safe next action: $(hs_op_recovery "$old_action" "$old_targets"); repeat any options from that command." >&2
      return 1
    fi
    echo "Continuing the interrupted module operation ($action $targets, phase ${old_phase:-unknown})."
  else
    hs_op_write starting || return 1
  fi
  event_action="$action"
  case "$action" in remove-keep|remove-delete) event_action=remove ;; esac
  event_target="$(printf '%s' "$targets" | tr ' ' ',')"
  [ -n "$event_target" ] || event_target=server
  hs_event_start "$event_action" "$event_target" || true
  hs_op_arm_traps
}

# Run the lifecycle entry point under util-linux flock. Its close-on-exec
# mode keeps the descriptor in the lock supervisor, not in Podman/systemd or
# other children. It also preserves the lock across module.sh's bootstrap.
hs_op_lock_reexec() {
  local lock rc lock_dir
  [ "${HS_OP_LOCKED:-0}" = 1 ] && return 0
  if ! command -v flock >/dev/null 2>&1; then echo "Module changes need flock (from util-linux); nothing was changed." >&2; return 1; fi
  lock="$(hs_op_lock_path)"; lock_dir="${lock%/*}"
  [ ! -L "$lock_dir" ] || { echo "Refusing a linked lifecycle lock directory: $lock_dir" >&2; return 1; }
  mkdir -p "$lock_dir" || return 1
  chmod 700 "$lock_dir" || return 1
  [ ! -L "$lock" ] || { echo "Refusing a linked lifecycle lock file: $lock" >&2; return 1; }
  (umask 077; : >> "$lock") || return 1
  chmod 600 "$lock" || return 1
  flock -n -E 75 -o "$lock" env HS_OP_LOCKED=1 "$@"
  rc=$?
  if [ "$rc" = 75 ]; then
    echo "Another module operation is running. Wait for it to finish, then check: scripts/module.sh status" >&2
    return 1
  fi
  return "$rc"
}

# bootstrap.sh may be started directly or by module.sh. The flock supervisor
# holds the lock outside the child process tree, so bootstrap joins the same
# transaction instead of trying to lock the file again.
hs_op_bootstrap() {
  local targets="$1"
  if [ "${HS_OP_ACTIVE:-0}" = 1 ]; then
    hs_op_write bootstrap || return 1
    hs_op_arm_traps
  else
    hs_op_begin bootstrap "$targets" || return 1
    hs_op_write bootstrap || return 1
  fi
}
