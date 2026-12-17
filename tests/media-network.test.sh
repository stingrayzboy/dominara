#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
. "$TESTS_DIR/lib_lifecycle.sh"

test_bridges_do_not_reserve_subnets_podman_can_allocate_to_earlier_modules() {
  local bridge unit
  for bridge in media-apps immich nextcloud monitoring; do
    unit="$REPO/quadlet/$bridge.network"
    assert_file "$unit"
    assert_eq "" "$(grep -nE '^[[:space:]]*Subnet[[:space:]]*=' "$unit")" \
      "$bridge must let Podman allocate an unused subnet regardless of install order"
  done
}

test_media_bridge_stays_until_the_last_reference() {
  lc_world
  for unit in jellyfin nextcloud; do
    echo 'Network=media-apps.network' >> "$FAKE/quadlet/$unit.container"
  done
  lc_install jellyfin nextcloud
  mod remove media --yes; assert_rc 0
  assert_file "$UD/media-apps.network"
  assert_not_called 'stop media-apps-network.service'
  mod remove files --yes; assert_rc 0
  assert_no_file "$UD/media-apps.network"
  assert_called 'stop media-apps-network.service'
}

test_companion_ports_only_reserve_selected_services() {
  run bash -c '. "$1/lib/config.sh"; PORT_AI_CLIENT=8180; PORT_QBITTORRENT=8180; SERVICES_ENABLED=jellyfin; _hs_cfg_rules' _ "$REPO"
  assert_rc 0
  run bash -c '. "$1/lib/config.sh"; PORT_AI_CLIENT=8180; PORT_QBITTORRENT=8180; SERVICES_ENABLED=qbittorrent; _hs_cfg_rules' _ "$REPO"
  assert_rc 1; assert_err 'already used'
}

test_loopback_and_tailnet_links_use_the_bind_address() {
  stub tailscale 'echo 100.64.1.4'
  run bash -c '. "$1/lib/render.sh"; EXPOSE_RADARR=localhost; hs_web_address PORT_RADARR 192.168.1.3' _ "$REPO"
  assert_eq 127.0.0.1 "$O"
  run bash -c '. "$1/lib/render.sh"; EXPOSE_RADARR=tailscale; hs_web_address PORT_RADARR 192.168.1.3' _ "$REPO"
  assert_eq 100.64.1.4 "$O"
}
run_tests "$@"
