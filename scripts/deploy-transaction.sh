#!/usr/bin/env bash
# Remote state journal used by deploy.sh. Keep this interface internal: deploy.sh
# sends the script over SSH, and recovery records live under the user's state dir.
set -euo pipefail

usage() {
  echo "usage: deploy-transaction.sh ACTION ID COMMAND [ACTION ARGUMENTS...]" >&2
  exit 2
}

[ "$#" -ge 3 ] || usage
action="$1"; id="$2"; brand_command="$3"; shift 3
case "$id" in ''|*[!A-Za-z0-9._-]*|.*) echo "deploy: invalid recovery ID" >&2; exit 2 ;; esac
case "$brand_command" in ''|[!a-z]*|*[!a-z0-9_-]*) echo "deploy: invalid command name" >&2; exit 2 ;; esac
state_root="$HOME/.local/state/$brand_command/deployments"
record="$state_root/$id"
quadlet="$HOME/.config/containers/systemd"
timer="$HOME/.config/systemd/user/podman-auto-update.timer.d"
before_q="$record/before/quadlet"
intended_q="$record/intended/quadlet"
before_t="$record/before/timer"
intended_t="$record/intended/timer"
manifest="$record/manifest"

value() { awk -F= -v key="$1" '$1 == key {sub(/^[^=]*=/, ""); print; exit}' "$manifest"; }
set_value() {
  local key="$1" val="$2" tmp="$manifest.tmp"
  { [ ! -f "$manifest" ] || awk -F= -v key="$key" '$1 != key' "$manifest"; printf '%s=%s\n' "$key" "$val"; } > "$tmp"
  chmod 600 "$tmp"; mv -f "$tmp" "$manifest"
}
need_record() { [ -f "$manifest" ] || { echo "deploy: no recovery record for $id" >&2; exit 1; }; }
no_links() {
  local dir="$1" links
  [ -d "$dir" ] || return 0
  links="$(find "$dir" -type d -name '*.d' -prune -o -type l -print)"
  [ -z "$links" ] || { echo "deploy: refusing symlink in managed state: ${links%%$'\n'*}" >&2; return 1; }
}
list_entries() {
  [ ! -d "$1" ] || find "$1" -mindepth 1 -type d -name '*.d' -prune -o -print | sed "s#^$1/##"
}
entry_state() {
  local root="$1" rel="$2" path="$1/$2"
  if [ -L "$path" ]; then printf 'SYMLINK:%s' "$(readlink "$path")"
  elif [ -f "$path" ]; then sha256sum "$path" | awk '{print $1}'
  elif [ -d "$path" ]; then printf DIR
  elif [ -e "$path" ]; then printf OTHER
  else printf ABSENT
  fi
}
safe_rel() {
  case "$1" in ''|/*|*'..'*|*[!A-Za-z0-9._/-]*) return 1 ;; esac
  return 0
}
state_matches() {
  local current="$1" old="$2" new="$3" rel a b c failed=0
  no_links "$current" || return 1
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    safe_rel "$rel" || { echo "deploy: unsafe path in managed state" >&2; return 1; }
    a="$(entry_state "$current" "$rel")"; b="$(entry_state "$old" "$rel")"; c="$(entry_state "$new" "$rel")"
    if [ "$a" != "$b" ] && [ "$a" != "$c" ]; then
      echo "deploy: rollback stopped; $rel changed after the deployment or has an unknown state" >&2
      failed=1
    fi
  done < <({ list_entries "$current"; list_entries "$old"; list_entries "$new"; } | sort -u)
  [ "$failed" = 0 ]
}
tree_plan() {
  local prefix="$1" old="$2" new="$3" rel a b
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    safe_rel "$rel" || { echo "deploy: unsafe path in managed state" >&2; return 1; }
    a="$(entry_state "$old" "$rel")"; b="$(entry_state "$new" "$rel")"
    [ "$a" = "$b" ] || printf '%s%s\t%s\t%s\n' "$prefix" "$rel" "$a" "$b"
  done < <({ list_entries "$old"; list_entries "$new"; } | sort -u)
}
image_for() {
  [ -f "$1" ] || return 0
  sed -n 's/^Image=//p' "$1" | head -1
}

case "$action" in
  prepare)
    [ "$#" = 3 ] || usage
    host="$1"; stage="$2"; timer_stage="$3"
    [ -d "$stage" ] && [ -d "$timer_stage" ] || { echo "deploy: staged units or timer directory missing" >&2; exit 1; }
    [ ! -e "$record" ] || { echo "deploy: recovery record already exists for $id" >&2; exit 1; }
    [ ! -L "$state_root" ] && [ ! -L "$quadlet" ] && [ ! -L "$timer" ] || { echo "deploy: refusing a symlinked state or destination directory" >&2; exit 1; }
    no_links "$quadlet" || exit 1
    no_links "$timer" || exit 1
    mkdir -p "$state_root" "$record/before" "$record/intended"
    chmod 700 "$state_root" "$record" "$record/before" "$record/intended"
    mkdir -p "$before_q" "$intended_q" "$before_t" "$intended_t"
    q_present=0; t_present=0
    if [ -d "$quadlet" ]; then q_present=1; cp -a "$quadlet/." "$before_q/"; fi
    if [ -d "$timer" ]; then t_present=1; cp -a "$timer/." "$before_t/"; fi
    cp -a "$before_q/." "$intended_q/"
    cp -a "$before_t/." "$intended_t/"
    rsync -a --checksum --delete --exclude='*.d/' --exclude='*.d' "$stage/" "$intended_q/"
    rsync -a --checksum "$timer_stage/" "$intended_t/"
    {
      printf 'FORMAT=1\nID=%s\nHOST=%s\nSTATE=prepared\nCREATED_UTC=%s\nLAST_STEP=prepared\n' "$id" "$host" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      printf 'BEFORE_QUADLET_PRESENT=%s\nBEFORE_TIMER_PRESENT=%s\n' "$q_present" "$t_present"
    } > "$manifest"
    : > "$record/completed.log"; : > "$record/plan.tsv"; : > "$record/units.tsv"; : > "$record/images.tsv"
    : > "$record/deploy-files.txt"
    chmod 600 "$manifest" "$record/completed.log" "$record/plan.tsv" "$record/units.tsv" "$record/images.tsv"
    { tree_plan 'quadlet/' "$before_q" "$intended_q"; tree_plan 'timer/' "$before_t" "$intended_t"; } > "$record/plan.tsv"
    while IFS=$'\t' read -r path old_state new_state; do
      case "$path" in quadlet/*) [ "$new_state" = ABSENT ] || printf '%s\n' "$path" >> "$record/deploy-files.txt" ;; esac
      case "$path" in quadlet/*.container)
        unit="${path#quadlet/}"; unit="${unit%.container}"
        old_present=0; new_present=0
        [ "$old_state" = ABSENT ] || old_present=1
        [ "$new_state" = ABSENT ] || new_present=1
        if [ "$old_present" = 1 ]; then old_active=0; systemctl --user is-active --quiet "$unit.service" && old_active=1 || true; else old_active=0; fi
        old_image="$(image_for "$before_q/$unit.container")"; new_image="$(image_for "$intended_q/$unit.container")"
        printf '%s\t%s\t%s\t%s\n' "$unit" "$old_present:$old_active" "$new_present" "$old_image\t$new_image" >> "$record/units.tsv"
        printf '%s\t%s\t%s\n' "$unit" "$old_image" "$new_image" >> "$record/images.tsv"
        ;;
      esac
    done < "$record/plan.tsv"
    sort -u "$record/deploy-files.txt" -o "$record/deploy-files.txt"
    printf 'FILES=%s\nUNITS=%s\n' "$(wc -l < "$record/plan.tsv" | tr -d ' ')" "$(cut -f1 "$record/units.tsv" | tr '\n' ' ' | sed 's/ *$//')" >> "$manifest"
    echo "Prepared recovery record $id (files: $(wc -l < "$record/plan.tsv" | tr -d ' '); units: $(cut -f1 "$record/units.tsv" | tr '\n' ' ' | sed 's/ *$//'))."
    ;;
  mark)
    [ "$#" = 1 ] || usage; need_record
    step="$1"; case "$step" in *[!A-Za-z0-9._-]*|'') echo "deploy: invalid step" >&2; exit 2 ;; esac
    printf '%s\n' "$step" >> "$record/completed.log"; chmod 600 "$record/completed.log"
    set_value STATE applying; set_value LAST_STEP "$step"
    ;;
  files|units)
    [ "$#" = 0 ] || usage; need_record
    if [ "$action" = files ]; then cat "$record/deploy-files.txt"; else cat "$record/units.tsv"; fi
    ;;
  fail)
    [ "$#" = 2 ] || usage; need_record
    set_value STATE failed; set_value FAILED_STEP "$1"; set_value EXIT_CODE "$2"; set_value LAST_STEP "$1"
    ;;
  complete)
    [ "$#" = 0 ] || usage; need_record
    set_value STATE succeeded; set_value LAST_STEP verified
    ;;
  preview)
    [ "$#" = 0 ] || usage; need_record
    echo "Deployment $id: $(value STATE) (last step: $(value LAST_STEP))"
    echo "Files and images recorded: $(wc -l < "$record/plan.tsv" | tr -d ' ') file changes, $(wc -l < "$record/images.tsv" | tr -d ' ') container units."
    echo "Completed steps: $(tr '\n' ' ' < "$record/completed.log" | sed 's/ *$//')"
    state_matches "$quadlet" "$before_q" "$intended_q" || exit 1
    state_matches "$timer" "$before_t" "$intended_t" || exit 1
    echo "Live managed files match either the recorded previous or intended state."
    echo "Rollback restores the recorded unit files and service active states. It does not restore application data or undo database migrations."
    echo "Machine-specific *.d overrides and all application data are left untouched."
    ;;
  rollback)
    [ "$#" = 0 ] || usage; need_record
    state_matches "$quadlet" "$before_q" "$intended_q" || exit 1
    state_matches "$timer" "$before_t" "$intended_t" || exit 1
    set_value STATE rolling_back; set_value LAST_STEP rollback-started
    while IFS=$'\t' read -r unit old_state new_present images; do
      [ -n "$unit" ] || continue
      if systemctl --user is-active --quiet "$unit.service"; then systemctl --user stop "$unit.service"; fi
    done < "$record/units.tsv"
    mkdir -p "$quadlet" "$timer"
    rsync -a --checksum --delete --exclude='*.d/' --exclude='*.d' "$before_q/" "$quadlet/"
    rsync -a --checksum --delete "$before_t/" "$timer/"
    [ "$(value BEFORE_QUADLET_PRESENT)" = 1 ] || rmdir "$quadlet" 2>/dev/null || true
    [ "$(value BEFORE_TIMER_PRESENT)" = 1 ] || rmdir "$timer" 2>/dev/null || true
    systemctl --user daemon-reload
    start_units=""; stop_units=""
    while IFS=$'\t' read -r unit old_state new_present images; do
      [ -n "$unit" ] || continue
      old_present="${old_state%%:*}"; old_active="${old_state#*:}"
      if [ "$old_present" = 1 ] && [ "$old_active" = 1 ]; then start_units="$start_units $unit.service"
      elif [ "$old_present" = 0 ] || [ "$old_active" = 0 ]; then stop_units="$stop_units $unit.service"; fi
    done < "$record/units.tsv"
    [ -z "$stop_units" ] || for unit in $stop_units; do
      if systemctl --user is-active --quiet "$unit"; then systemctl --user stop "$unit"; fi
      systemctl --user is-active --quiet "$unit" && { echo "deploy: $unit is still active after rollback" >&2; exit 1; } || true
    done
    [ -z "$start_units" ] || systemctl --user start $start_units
    for unit in $start_units; do systemctl --user is-active --quiet "$unit" || { echo "deploy: could not restore active unit $unit" >&2; exit 1; }; done
    set_value STATE rolled_back; set_value LAST_STEP rollback-verified
    echo "Rollback $id complete. Previous unit files and service active states are restored; application data and images were left in place."
    ;;
  *) usage ;;
esac
