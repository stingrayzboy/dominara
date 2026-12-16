#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
monitor() { run bash "$REPO/scripts/dominara" exec monitoring "$@"; }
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
test_provisioned_dashboards_use_local_files() {
  local dir="$HOME/homelab/monitoring/grafana-provisioning/dashboards"
  mkdir -p "$dir"
  echo '{"uid":"logs","title":"Host logs"}' > "$dir/logs.json"
  monitor dashboards; assert_rc 0; assert_out 'logs Host logs'
}
test_failed_monitoring_config_install_is_reported() {
  stub mv 'exit 1'
  run bash "$REPO/scripts/render-units.sh" install "$REPO/monitoring/loki-config.yml" "$SB/loki.yml"
  assert_rc 1; assert_called '^mv '; assert_no_file "$SB/loki.yml"
}
run_tests "$@"
