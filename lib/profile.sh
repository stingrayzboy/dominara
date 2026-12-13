#!/usr/bin/env bash
# The hardware profile: which set of Grafana dashboards a machine gets. Source it, then:
#   hs_profile              prints  default  or  nvidia
#   hs_profile_dashdir      prints the repo folder holding that profile's dashboards (relative to the repo root)
# HOST_PROFILE (a setting): auto = by the hardware, default or nvidia = forced. "auto" gives the nvidia dashboards only to a machine whose NVIDIA driver is
# loaded AND whose container toolkit has described the card (the same test the GPU step uses), so everything else keeps the default dashboards, the ones
# built and verified on an Intel mini PC. A profile is a whole set of dashboards: nothing is shared by editing the default.
# hs_nvidia_ready: the NVIDIA driver is loaded AND the container toolkit has described the card (the one test the GPU step, the profile and the wizard share)
hs_nvidia_ready() {
  [ -e "${HS_NV_ROOT:-}/proc/driver/nvidia/version" ] && { [ -e "${HS_NV_ROOT:-}/etc/cdi/nvidia.yaml" ] || [ -e "${HS_NV_ROOT:-}/var/run/cdi/nvidia.yaml" ]; }
}
hs_profile() {
  case "${HOST_PROFILE:-auto}" in default) echo default; return 0 ;; nvidia) echo nvidia; return 0 ;; esac
  if hs_nvidia_ready; then echo nvidia; else echo default; fi
}
hs_profile_dashdir() { case "$(hs_profile)" in nvidia) echo monitoring/grafana/profiles/nvidia/dashboards ;; *) echo monitoring/grafana/dashboards ;; esac; }
