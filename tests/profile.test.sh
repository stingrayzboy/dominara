#!/usr/bin/env bash
# Hardware profiles (lib/profile.sh, monitoring/grafana/profile_nvidia.py): a machine with a ready NVIDIA card gets its own dashboards, and the default
# dashboards, the ones verified on an Intel mini PC, are never changed by that.
. "$(dirname "$0")/lib.sh"

P() { run bash -c ". '$REPO/lib/profile.sh'; HOST_PROFILE='${1:-auto}' HS_NV_ROOT='${2:-/nonexistent}' hs_profile"; }
test_a_forced_profile_is_used_whatever_the_hardware() { P default; assert_eq "default" "$O"; P nvidia; assert_eq "nvidia" "$O"; }
test_auto_gives_the_nvidia_profile_only_with_the_driver_loaded_and_the_card_described() {
  local r="$SB/root"; mkdir -p "$r/proc/driver/nvidia" "$r/etc/cdi"
  P auto "$r"; assert_eq "default" "$O" "nothing there"
  : > "$r/proc/driver/nvidia/version"; P auto "$r"; assert_eq "default" "$O" "a driver but no card description"
  : > "$r/etc/cdi/nvidia.yaml"; P auto "$r"; assert_eq "nvidia" "$O" "driver and card description"
  rm "$r/proc/driver/nvidia/version"; P auto "$r"; assert_eq "default" "$O" "a description but no loaded driver"
}
test_each_profile_names_its_own_dashboard_folder() {
  run bash -c ". '$REPO/lib/profile.sh'; HOST_PROFILE=default hs_profile_dashdir; HOST_PROFILE=nvidia hs_profile_dashdir"
  assert_out "monitoring/grafana/dashboards"; assert_out "monitoring/grafana/profiles/nvidia/dashboards"
}
test_building_the_default_dashboards_again_changes_nothing_in_them() {
  mkdir -p "$SB/g"; cp -R "$REPO/monitoring/grafana/." "$SB/g/"
  run python3 -I "$SB/g/make_performance_dashboard.py"; assert_rc 0
  cmp -s "$REPO/monitoring/grafana/dashboards/performance.json" "$SB/g/dashboards/performance.json" || _fail "the default performance dashboard is not what the generator makes"
  cmp -s "$REPO/monitoring/grafana/dashboards/logs.json" "$SB/g/dashboards/logs.json" || _fail "the default logs dashboard is not what the generator makes"
}
test_the_nvidia_profile_is_checked_in_current_and_is_its_own_set_of_dashboards() {
  mkdir -p "$SB/g"; cp -R "$REPO/monitoring/grafana/." "$SB/g/"
  run python3 -I "$SB/g/make_performance_dashboard.py" nvidia; assert_rc 0
  for f in performance logs; do cmp -s "$REPO/monitoring/grafana/profiles/nvidia/dashboards/$f.json" "$SB/g/profiles/nvidia/dashboards/$f.json" || _fail "profiles/nvidia/dashboards/$f.json is out of date: run  python3 monitoring/grafana/make_performance_dashboard.py nvidia"; done
  local d="$REPO/monitoring/grafana/profiles/nvidia/dashboards/performance.json" l="$REPO/monitoring/grafana/profiles/nvidia/dashboards/logs.json"
  assert_file_has "$d" "GPU (NVIDIA)"; assert_file_has "$d" "homeserver_nvidia_utilization_percent"; assert_file_has "$d" "k10temp"; assert_file_has "$d" "smartctl_device_percentage_used"
  assert_file_has "$l" "NVIDIA driver"
  ! grep -q "rc6_seconds\|platform_coretemp_0\|cpu_throttle" "$d" || _fail "an Intel-only query is in the NVIDIA profile"
  ! grep -q "homeserver_nvidia" "$REPO/monitoring/grafana/dashboards/performance.json" || _fail "the default dashboard mentions NVIDIA: it must not change"
}
run_tests "$@"
