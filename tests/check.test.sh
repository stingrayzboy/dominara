#!/usr/bin/env bash
# scripts/check.sh: the one-command health check. podman, curl and hostname are stand-ins; the script's logic is real.
. "$(dirname "$0")/lib.sh"
C="$REPO/scripts/check.sh"

check_repo() {
  if [ -z "${FAKE:-}" ] || [ ! -d "$FAKE" ]; then
    mkrepo
    C="$FAKE/scripts/check.sh"
  fi
}

default_rows() {
  cat <<'ROWS'
jellyfin|running|Up 3 hours (healthy)
immich-server|running|Up 3 hours (healthy)
immich-machine-learning|running|Up 3 hours (healthy)
immich-database|running|Up 3 hours (healthy)
immich-redis|running|Up 3 hours (healthy)
nextcloud|running|Up 3 hours (healthy)
nextcloud-database|running|Up 3 hours (healthy)
nextcloud-redis|running|Up 3 hours (healthy)
prometheus|running|Up 3 hours (healthy)
node-exporter|running|Up 3 hours (healthy)
grafana|running|Up 3 hours (healthy)
loki|running|Up 3 hours
alloy|running|Up 3 hours
ROWS
}

world() {
  check_repo
  export T_ROWS="$1"; shift
  stub podman 'case "$*" in
    "exec prometheus wget "*) [ "${CODE_9090:-200}" = 200 ] ;;
    *"ps -a --format "*) printf "%s\n" "$T_ROWS" ;;
  esac'
  local kv; for kv in "$@"; do export "CODE_${kv%%=*}=${kv#*=}"; done
  stub curl 'url="${@: -1}"; port=${url#http://*:}; port=${port%%/*}; v="CODE_$port"; echo "${!v:-200}"'
  stub hostname 'echo "192.168.1.50 10.88.0.1"'
}

test_default_service_set_passes_and_keeps_the_service_specific_urls() {
  world "$(default_rows)"; run bash "$C"; assert_rc 0
  assert_out "13 running, 11 healthy (expect 13 services, 11 health checks)"; assert_out "Missing required services: none"; assert_out "Unexpected services: none"; assert_out "All good"; assert_out "http://192.168.1.50:8096"
  assert_out "Jellyfin"; assert_out "Immich"; assert_out "Nextcloud"; assert_out "Grafana"; assert_out "Prometheus"
}

test_each_existing_web_endpoint_is_checked_on_its_own_port_and_path() {
  world "$(default_rows)"; run bash "$C"
  assert_called 'curl .*http://127.0.0.1:8096/health'; assert_called 'curl .*http://127.0.0.1:2283/api/server/ping'
  assert_called 'curl .*http://127.0.0.1:8081/status.php'; assert_called 'curl .*http://127.0.0.1:3000/api/health'
  assert_called 'podman exec prometheus wget .*http://127.0.0.1:9090/-/ready'
}

test_a_missing_required_service_fails_by_name() {
  world "$(default_rows | awk -F'|' '$1 != "jellyfin"')"; run bash "$C"; assert_rc 1
  assert_out "Missing required services: jellyfin (not present)"; assert_not_out "All good"
}

test_a_stopped_required_service_fails_by_name() {
  rows="$(default_rows | sed 's/jellyfin|running|Up 3 hours (healthy)/jellyfin|exited|Exited (0) 2 minutes ago/')"
  world "$rows"; run bash "$C"; assert_rc 1; assert_out "Missing required services: jellyfin (exited)"
}

test_an_unhealthy_required_service_fails_by_name() {
  rows="$(default_rows | sed 's/jellyfin|running|Up 3 hours (healthy)/jellyfin|running|Up 3 hours (unhealthy)/')"
  world "$rows"; run bash "$C"; assert_rc 1; assert_out "Unhealthy services: jellyfin"; assert_not_out "All good"
}

test_a_stale_unexpected_container_fails_and_is_named() {
  rows="$(default_rows)
ghost|running|Up 3 hours (healthy)"
  world "$rows"; run bash "$C"; assert_rc 1; assert_out "Unexpected services: ghost"; assert_not_out "All good"
}

test_a_selected_subset_ignores_disabled_units_but_flags_one_that_is_present() {
  usercfg services 'SERVICES_ENABLED="immich-server"'
  rows="$(cat <<'ROWS'
immich-server|running|Up 3 hours (healthy)
immich-database|running|Up 3 hours (healthy)
immich-redis|running|Up 3 hours (healthy)
ROWS
)"
  world "$rows"; run bash "$C"; assert_rc 0
  assert_out "3 running, 3 healthy (expect 3 services, 3 health checks)"; assert_out "Intentionally disabled services:"; assert_not_out "Unexpected services: jellyfin"
  assert_not_called 'curl .*:8096'; assert_not_called 'curl .*:3000'; assert_called 'curl .*http://127.0.0.1:2283/api/server/ping'
  world "$rows
jellyfin|running|Up 3 hours (healthy)"; run bash "$C"; assert_rc 1; assert_out "Unexpected services: jellyfin"
}

test_an_enabled_optional_service_is_expected() {
  check_repo
  printf '[Container]\nImage=example/extra:1\nContainerName=extra\nHealthCmd=true\n' > "$FAKE/optional/extra.container"
  printf 'extra\n' > "$FAKE/optional/enabled"
  usercfg services 'SERVICES_ENABLED="loki alloy"'
  world "$(cat <<'ROWS'
loki|running|Up 3 hours
alloy|running|Up 3 hours
extra|running|Up 3 hours (healthy)
ROWS
)"
  run bash "$C"; assert_rc 0; assert_out "3 running, 1 healthy (expect 3 services, 1 health checks)"
  assert_out "Unexpected services: none"; assert_not_out "Intentionally disabled services: extra"
}

test_optional_services_enabled_in_settings_are_expected() {
  check_repo
  printf '[Container]\nImage=example/extra:1\nContainerName=extra\nHealthCmd=true\n' > "$FAKE/optional/extra.container"
  usercfg services 'SERVICES_ENABLED="loki alloy"' 'SERVICES_OPTIONAL="extra"'
  world "$(cat <<'ROWS'
loki|running|Up 3 hours
alloy|running|Up 3 hours
extra|running|Up 3 hours (healthy)
ROWS
)"
  run bash "$C"; assert_rc 0; assert_out "3 running, 1 healthy (expect 3 services, 1 health checks)"
  assert_out "Unexpected services: none"; assert_not_out "Intentionally disabled services: extra"
}

test_an_available_optional_service_is_intentionally_disabled_until_selected() {
  check_repo
  printf '[Container]\nImage=example/extra:1\nContainerName=extra\nHealthCmd=true\n' > "$FAKE/optional/extra.container"
  usercfg services 'SERVICES_ENABLED="loki alloy"'
  world "$(cat <<'ROWS'
loki|running|Up 3 hours
alloy|running|Up 3 hours
ROWS
)"
  run bash "$C"; assert_rc 0; assert_out "2 running, 0 healthy (expect 2 services, 0 health checks)"
  assert_out "Intentionally disabled services:"; grep -F "Intentionally disabled services:" "$OUT" | grep -q 'extra' || _fail "disabled optional service is not named"
  assert_out "Unexpected services: none"
}

test_a_set_without_web_pages_checks_only_selected_containers() {
  usercfg services 'SERVICES_ENABLED="loki alloy"'
  world "$(cat <<'ROWS'
loki|running|Up 3 hours
alloy|running|Up 3 hours
ROWS
)"
  run bash "$C"; assert_rc 0; assert_out "2 running, 0 healthy (expect 2 services, 0 health checks)"; assert_out "All good."
  assert_not_called '^curl'
}

test_an_invalid_service_is_refused_before_podman_is_called() {
  usercfg services 'SERVICES_ENABLED="plex"'; world "$(default_rows)"; run bash "$C"; assert_rc 1
  assert_err 'SERVICES_ENABLED lists "plex"'; assert_not_called '^podman '
}

test_ports_still_follow_settings_and_a_failed_endpoint_still_fails() {
  usercfg network 'PORT_JELLYFIN=8920' 'PORT_GRAFANA=3300'
  world "$(default_rows)"; run bash "$C"; assert_rc 0
  assert_called 'curl .*http://127.0.0.1:8920/health'; assert_called 'curl .*http://127.0.0.1:3300/api/health'
  assert_not_called 'curl .*:8096/'; assert_not_called 'curl .*:3000/'
  assert_out "port 8920"; assert_out "http://192.168.1.50:8920"
  world "$(default_rows)" 3300=503; run bash "$C"; assert_rc 1; assert_out "NOT YET"; assert_out "503"
  echo "$O" | grep -E 'Grafana' | grep -q 'NOT YET' || _fail "the line for Grafana should say NOT YET"
  echo "$O" | grep -E 'Jellyfin' | grep -q 'OK' || _fail "Jellyfin is up and should say OK"
}

test_prometheus_internal_readiness_failure_is_still_reported() {
  world "$(default_rows)" 9090=502; run bash "$C"; assert_rc 1; assert_out "Prometheus  internal   NOT YET"; assert_out "Not all up yet"
}

usercfg() { local g="$1"; shift; mkdir -p "$HOME/.config/homeserver"; printf '%s\n' "$@" > "$HOME/.config/homeserver/$g.conf"; }
run_tests "$@"
