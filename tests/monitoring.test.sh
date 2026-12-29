#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
monitor() { run bash "$REPO/scripts/dominara" exec monitoring "$@"; }
test_restart_dry_run_lists_the_full_group_without_changing_service_state() {
  stub systemctl 'printf "%s\n" "$*" >> "$CALLS"'
  local before; before="$(find "$HOME" -type f -print | sort)"
  monitor restart --dry-run; assert_rc 0
  assert_out 'restart prometheus.service grafana.service loki.service alloy.service'
  assert_out 'Required (start if inactive): node-exporter.service'
  assert_not_called '^systemctl '
  assert_eq "$before" "$(find "$HOME" -type f -print | sort)" "restart plan changed files"
}
test_no_fallback_to_a_host_listener_when_prometheus_is_down() {
  stub podman 'exit 125'
  stub curl 'exit 0'
  monitor check; assert_rc 1; assert_err "Prometheus is not ready"
  assert_called '^podman exec prometheus wget .*9090/-/ready'
  assert_not_called '^curl .*9090'
}
test_alerts_use_internal_prometheus_api() {
  stub podman 'echo "{\"data\":{\"alerts\":[]}}"'
  monitor alerts; assert_rc 0; assert_out 'Active alerts: 0'
  assert_called '^podman exec prometheus wget .*9090/api/v1/alerts'
  assert_not_called '^curl '
}
test_exporter_relay_restricts_host_access() {
  require_linux || return 0
  run python3 -B "$REPO/tests/exporters.py"
  assert_rc 0
}
test_optional_target_and_required_target_failures() {
  export HS_LC_SYSROOT="$SB/root"
  local config="$HOME/homelab/monitoring/prometheus"
  mkdir -p "$config"
  printf '  - job_name: custom\n' > "$config/prometheus.yml"
  stub curl 'case "$*" in
    */api/health) echo "{\"database\":\"ok\"}" ;;
  esac'
  stub podman 'case "$*" in
    *targets*) printf "{\"data\":{\"activeTargets\":[%s]}}" "$TARGETS" ;;
  esac'
  local node='{"labels":{"job":"node"},"health":"up"}'
  local rest="${node/node/prometheus},${node/node/loki},${node/node/alloy}"
  export TARGETS=""
  monitor check; assert_rc 1; assert_out "node missing"
  TARGETS='{"labels":{"job":"smartctl"},"health":"down"}'
  monitor check; assert_rc 1; assert_out "node missing"
  TARGETS="$TARGETS,$node"
  TARGETS="$TARGETS,$rest"
  monitor check; assert_rc 1; assert_out "custom missing"
  rest="$rest,${node/node/custom}"
  TARGETS="$TARGETS,${node/node/custom}"
  monitor check; assert_rc 0; assert_out optional
  TARGETS="$node,$rest"
  monitor check; assert_rc 0
  TARGETS="${node/up/down},$rest"
  monitor check; assert_rc 1; assert_out down
  mkdir -p "$HS_LC_SYSROOT/etc/containers/systemd"
  touch "$HS_LC_SYSROOT/etc/containers/systemd/smartctl-exporter.container"
  TARGETS="$node,$rest"
  monitor check; assert_rc 1; assert_out "smartctl missing"
  TARGETS="$node,$rest,${node/node/smartctl}"
  monitor check; assert_rc 0
}
test_json_health_distinguishes_loki_failure_from_a_live_scrape_target() {
  local now; now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  export TARGETS="{\"labels\":{\"job\":\"node\"},\"health\":\"up\",\"lastScrape\":\"$now\"}"
  stub podman 'case "$*" in *targets*) printf "{\"data\":{\"activeTargets\":[%s]}}" "$TARGETS" ;; esac'
  stub curl 'case "$*" in *:3100/ready*) printf 503 ;; *:12345/-/ready*) printf 200 ;; */api/health*) echo "{\"database\":\"ok\"}" ;; esac'
  monitor check --json; assert_rc 0
  python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); assert d["result"]=="degraded" and d["readiness"]["loki"]=="503" and d["targets"][0]["health"]=="up"' <<< "$O"
}
test_a_scrapable_service_may_not_be_ready() {
  stub podman 'exit 0'
  stub curl 'case "$*" in *:3100/ready) exit 22 ;; esac'
  monitor check; assert_rc 1; assert_err 'Loki is not ready'
  stub curl 'case "$*" in *:12345/-/ready) exit 22 ;; esac'
  monitor check; assert_rc 1; assert_err 'Alloy is not ready'
}
test_unknown_reading_is_not_zero() {
  stub podman 'echo "{\"data\":{\"result\":[]}}"'
  monitor gpu; assert_rc 1; assert_err 'No readings'
  stub podman 'echo "{\"data\":{\"result\":[{\"metric\":{\"__name__\":\"homeserver_gpu_frequency_mhz\",\"card\":\"card0\"},\"value\":[1,\"0\"]}]}}"'
  local dir="$HOME/homelab/monitoring/textfile"
  mkdir -p "$dir"
  monitor gpu; assert_rc 1; assert_err "missing collector"
  touch -d '5 minutes ago' "$dir/gpu.prom"
  monitor gpu; assert_rc 1; assert_err "stale collector"; assert_not_out '} 0'
  touch "$dir/gpu.prom"
  monitor gpu; assert_rc 0; assert_out card0; assert_out '} 0'
}
test_gpu_json_reports_textfile_freshness_separately_from_prometheus() {
  stub podman 'echo "{\"data\":{\"result\":[{\"metric\":{\"__name__\":\"homeserver_gpu_frequency_mhz\",\"card\":\"private-card-label\"},\"value\":[1,\"900\"]}]}}"'
  local dir="$HOME/homelab/monitoring/textfile"
  mkdir -p "$dir"; touch -d '5 minutes ago' "$dir/gpu.prom"
  monitor gpu --json; assert_rc 0; assert_not_out private-card-label
  python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); assert d["result"]=="degraded" and d["readings"][0]["freshness"]=="stale" and d["readings"][0]["source"]=="gpu.prom"' <<< "$O"
  touch "$dir/gpu.prom"
  monitor gpu --json; assert_rc 0
  python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); assert d["result"]=="partial" and d["readings"][0]["freshness"]=="fresh" and "do not establish" in d["unknown"][-1]' <<< "$O"
}
test_provisioned_dashboards_use_local_files() {
  local dir="$HOME/homelab/monitoring/grafana-provisioning/dashboards"
  mkdir -p "$dir"
  echo '{"uid":"logs","title":"Host logs"}' > "$dir/logs.json"
  monitor dashboards; assert_rc 0; assert_out 'logs Host logs'
}
test_ssd_wear_panel_supports_sata_and_nvme_exporter_metrics() {
  local panel f
  for f in "$REPO/monitoring/grafana/dashboards/performance.json" "$REPO/monitoring/grafana/profiles/nvidia/dashboards/performance.json"; do
    panel="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(next(p["targets"][0]["expr"] for p in d["panels"] if p.get("title")=="SSD life left"))' "$f")"
    assert_contains "$panel" "Percent_Lifetime_Remain|Media_Wearout_Indicator"
    assert_contains "$panel" "smartctl_device_percentage_used"
    assert_contains "$panel" "clamp(100 -"
  done
}
test_failed_monitoring_config_install_is_reported() {
  stub mv 'exit 1'
  run bash "$REPO/scripts/render-units.sh" install "$REPO/monitoring/loki-config.yml" "$SB/loki.yml"
  assert_rc 1; assert_called '^mv '; assert_no_file "$SB/loki.yml"
}
run_tests "$@"
