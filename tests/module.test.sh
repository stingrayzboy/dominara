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
graph_module() {
  local id="$1" requires="${2:-}" data="${3:-}" config="${4:-}" shared="${5:-}" shared_with="${6:-}" order="${7:-90}"
  mkdir -p "$FAKE/modules/$id"
  cat > "$FAKE/modules/$id/module.conf" <<CONF
TITLE="$id"
SUMMARY="Synthetic graph fixture."
KIND=container
ORDER=$order
UNITS="$id"
REQUIRES="$requires"
DATA_PATHS="$data"
CONFIG_PATHS="$config"
SHARED_PATHS="$shared"
SHARED_WITH="$shared_with"
CONF
}
DEFAULT="jellyfin immich-server immich-machine-learning nextcloud prometheus grafana loki alloy"
RC_DIR() { echo "$HOME/.config/homeserver/receipts"; }

test_list_describes_every_module_in_plain_words() {
  setup; mod list; assert_rc 0; assert_out "Stream my movies and music"; assert_out "Jellyfin: your own Netflix"; assert_out "Back up my family's photos"; assert_out "Replace Google Drive"
  assert_out "Be the box under my TV"; assert_out "needs: media"; assert_out "Reach my server when I am away"; assert_out "AI assistant tools (MCP)"; assert_out "about 1024 MB of memory"
}
test_graph_shows_direct_transitive_and_reverse_dependencies() {
  setup
  graph_module graph-a graph-b "" "" "" "" 91
  graph_module graph-b graph-c "" "" "" "" 92
  graph_module graph-c "" "" "" "" "" 93
  graph_module graph-d graph-a "" "" "" "" 94
  graph_module graph-e graph-d "" "" "" "" 95
  mod graph graph-a
  assert_rc 0; assert_out "Direct dependencies: graph-b"
  assert_out "Transitive dependencies (direct and indirect): graph-b graph-c"
  assert_out "Direct reverse dependencies: graph-d"
  assert_out "Transitive reverse dependencies (direct and indirect): graph-d graph-e"
}
test_graph_lists_declared_and_overlapping_resources_in_plain_mode() {
  setup
  graph_module graph-resource "" "homeserver/appdata/graph-resource" "" "homeserver/media/movies" "media" 91
  mod graph --plain graph-resource
  assert_rc 0; assert_out "$(printf 'module\tid\tdirect_dependencies\ttransitive_dependencies')"
  assert_out "$(printf 'module\tgraph-resource\t-\t-\t-\t-\thomeserver/appdata/graph-resource\t-\thomeserver/media/movies\tmedia')"
  assert_out "$(printf 'shared-path\tmedia\tdata\thomeserver/media/movies\tgraph-resource\tshared\thomeserver/media/movies')"
  local first="$O"; mod graph --plain graph-resource; assert_eq "$first" "$O" "plain graph output changed between reads"
  assert_not_called 'systemctl|podman|sudo|apt-get'
}
test_graph_refuses_missing_manifest_references() {
  setup
  graph_module graph-b missing-module "" "" "" missing-shared-module 91
  run bash "$M" graph graph-b --units "$FAKE/quadlet" --installed "$UD"
  assert_rc 1; assert_err 'REQUIRES references missing module "missing-module"'; assert_err 'SHARED_WITH references missing module "missing-shared-module"'
  mod graph unknown-module; assert_rc 1; assert_err 'no module called "unknown-module"'
}
test_graph_refuses_dependency_cycles() {
  setup
  graph_module graph-a graph-b "" "" "" "" 91
  graph_module graph-b graph-a "" "" "" "" 92
  run bash "$M" graph --units "$FAKE/quadlet" --installed "$UD"
  assert_rc 1; assert_err "module dependency cycle: graph-a -> graph-b -> graph-a"
}
test_graph_does_not_write_module_or_settings_state() {
  setup
  graph_module graph-resource "" "homeserver/appdata/graph-resource" "" "homeserver/media/movies" "media" 91
  local before; before="$(find "$HOME" -type f -print | sort)"
  mod graph --plain graph-resource
  assert_rc 0; assert_eq "$before" "$(find "$HOME" -type f -print | sort)" "graph created a file in HOME"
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
  run bash "$M" remove media --yes --units "$FAKE/quadlet" --installed "$UD"; assert_rc 1; assert_err "Another module operation is running"
  assert_file_has "$HOME/.config/homeserver/wizard/services.conf" 'SERVICES_ENABLED="jellyfin"'
  touch "$SB/bootstrap-release"; wait "$pid"; assert_eq 0 "$?" "first operation exit status"
  assert_no_file "$HOME/.config/homeserver/lifecycle-operation.state"
}
test_sigterm_leaves_recovery_record_and_matching_retry_clears_it() {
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
  kill -TERM "$(cat "$SB/bootstrap-pid")"; wait "$pid" || true
  assert_file_has "$HOME/.config/homeserver/lifecycle-operation.state" 'ACTION=install'
  cat > "$FAKE/scripts/bootstrap.sh" <<'SH'
#!/usr/bin/env bash
cd "$(dirname "$0")/.."
. lib/operation-lock.sh
hs_op_bootstrap media
SH
  chmod +x "$FAKE/scripts/bootstrap.sh"
  run bash "$M" install media --units "$FAKE/quadlet" --installed "$UD"
  assert_rc 0; assert_out "Continuing the interrupted module operation"; assert_no_file "$HOME/.config/homeserver/lifecycle-operation.state"
}
test_sigint_and_simulated_crash_release_lock_but_preserve_recovery_record() {
  local signal
  for signal in INT KILL; do
    setup
    rm -f "$SB/bootstrap-entered" "$SB/bootstrap-release"
    cat > "$FAKE/scripts/bootstrap.sh" <<'SH'
#!/usr/bin/env bash
cd "$(dirname "$0")/.."
. lib/operation-lock.sh
hs_op_bootstrap media || exit 1
echo "$$" > "$SB/bootstrap-pid"
touch "$SB/bootstrap-entered"
while :; do sleep 1; done
SH
    chmod +x "$FAKE/scripts/bootstrap.sh"
    if [ "$signal" = INT ]; then
      (trap - INT; exec bash "$M" install media --units "$FAKE/quadlet" --installed "$UD") > "$SB/first.out" 2> "$SB/first.err" & local pid=$!
    else
      bash "$M" install media --units "$FAKE/quadlet" --installed "$UD" > "$SB/first.out" 2> "$SB/first.err" & local pid=$!
    fi
    for _ in $(seq 1 100); do [ -e "$SB/bootstrap-entered" ] && break; sleep 0.05; done
    kill -"$signal" "$(cat "$SB/bootstrap-pid")"; wait "$pid" 2>/dev/null || true
    assert_file_has "$HOME/.config/homeserver/lifecycle-operation.state" 'ACTION=install'
    cat > "$FAKE/scripts/bootstrap.sh" <<'SH'
#!/usr/bin/env bash
cd "$(dirname "$0")/.."
. lib/operation-lock.sh
hs_op_bootstrap media
SH
    chmod +x "$FAKE/scripts/bootstrap.sh"
    run bash "$M" install media --units "$FAKE/quadlet" --installed "$UD"
    assert_rc 0; assert_no_file "$HOME/.config/homeserver/lifecycle-operation.state"
  done
}
test_retrying_a_partly_completed_multi_module_removal_keeps_the_original_targets() {
  setup; all_units
  mod remove media --yes; assert_rc 0
  local journal="$HOME/.config/homeserver/lifecycle-operation.state"
  printf 'ACTION=remove-keep\nTARGETS=media photos\nPHASE=removing\n' > "$journal"
  mod remove media photos --yes; assert_rc 0
  assert_out "Continuing the interrupted module operation (remove-keep media photos"
  assert_no_file "$journal"
  assert_no_file "$UD/jellyfin.container"
  assert_no_file "$UD/immich-server.container"
}
test_system_module_installer_runs_inside_the_recovery_transaction() {
  setup
  printf '#!/usr/bin/env bash\n[ -f "$HOME/.config/homeserver/lifecycle-operation.state" ] || exit 71\ntouch "$SB/system-installer-saw-journal"\n' > "$HS_INSTALLERS/setup-backup.sh"
  chmod +x "$HS_INSTALLERS/setup-backup.sh"
  mod install backup; assert_rc 0
  assert_file "$SB/system-installer-saw-journal"
  assert_no_file "$HOME/.config/homeserver/lifecycle-operation.state"
}
test_system_module_install_is_blocked_by_an_unrelated_pending_transaction() {
  setup; mkdir -p "$HOME/.config/homeserver"
  printf 'ACTION=remove-keep\nTARGETS=media photos\nPHASE=removing\n' > "$HOME/.config/homeserver/lifecycle-operation.state"
  mod install backup; assert_rc 1; assert_err "An earlier module operation was interrupted"
  assert_no_file "$SB/installer.log"
}
test_interrupted_operation_refuses_different_mutation_and_reports_safe_retry() {
  setup; mkdir -p "$HOME/.config/homeserver"
  printf 'ACTION=install\nTARGETS=media\nPHASE=bootstrap\n' > "$HOME/.config/homeserver/lifecycle-operation.state"
  run bash "$M" install photos --units "$FAKE/quadlet" --installed "$UD"
  assert_rc 1; assert_err "An earlier module operation was interrupted"; assert_err "Safe next action: scripts/module.sh install media"
  assert_no_file "$HOME/.config/homeserver/wizard/services.conf"
}
test_a_broken_manifest_stops_every_command_with_its_file_and_line() {
  setup; printf 'BOGUS="x"\n' >> "$FAKE/modules/media/module.conf"; mod status; assert_rc 1; assert_err "modules/media/module.conf:"; assert_err "unknown key BOGUS"
}
test_status_changes_nothing() {
  setup; all_units; local before; before="$(find "$SB" "$HOME" -type f -not -name calls.log 2>/dev/null | sort | xargs cat 2>/dev/null | wc -c)"; mod status; mod list; mod select media --dry-run; mod adopt --dry-run
  assert_eq "$before" "$(find "$SB" "$HOME" -type f -not -name out.txt -not -name err.txt -not -name calls.log 2>/dev/null | sort | xargs cat 2>/dev/null | wc -c)" "files changed"
}

run_tests "$@"
