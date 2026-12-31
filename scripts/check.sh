#!/usr/bin/env bash
# One-command health check, run on the server: compare containers with the selected services and check each supported web endpoint.
#   scripts/check.sh        exits 0 if all selected services are running and healthy, and no unexpected containers exist
bad=0
. "$(dirname "$0")/../lib/config.sh" && hs_config_load services network || exit 1
. "$(dirname "$0")/../lib/render.sh"
root="$(cd "$(dirname "$0")/.." && pwd)"; q="$root/quadlet"; optional_dir="$root/optional"
hs_services_validate "$q" || exit 1
hs_optional_validate "$root" || exit 1
enabled_units="$(hs_services_enabled_units "$root")"
if [ -z "$enabled_units" ]; then
  echo "No service is chosen on this server, so there is nothing to check. (scripts/module.sh status shows what is installed)"
  exit 0
fi
enabled_words="$(printf '%s\n' "$enabled_units" | tr '\n' ' ')"
set -- $(hs_services_expected "$q" "$root"); want_n=$1; want_h=$2
expected_names=""; health_names=""
for u in $enabled_units; do
  f="$(hs_service_file "$q" "$optional_dir" "$u")" || { echo "config: selected service $u has no Quadlet definition" >&2; exit 1; }
  name="$(hs_service_container_name "$q" "$optional_dir" "$u")" || { echo "config: selected service $u has no container name" >&2; exit 1; }
  expected_names="$expected_names $name"
  grep -q '^HealthCmd=' "$f" && health_names="$health_names $name"
done
if ! actual_rows="$(podman ps -a --format '{{.Names}}|{{.State}}|{{.Status}}')"; then
  echo "Could not read container state from Podman." >&2; exit 1
fi
actual_names=" $(printf '%s\n' "$actual_rows" | awk -F'|' 'NF && $1 != "" {print $1}' | tr '\n' ' ') "
missing=""; unhealthy=""; unexpected=""; disabled=""; running=0; healthy=0
while IFS='|' read -r _name state status; do
  [ "$state" = running ] || continue
  running=$((running+1))
  case "$status" in *'(healthy)'*) healthy=$((healthy+1)) ;; esac
done <<< "$actual_rows"
for u in $enabled_units; do
  name="$(hs_service_container_name "$q" "$optional_dir" "$u")"
  row="$(printf '%s\n' "$actual_rows" | awk -F'|' -v n="$name" '$1 == n {print; exit}')"
  if [ -z "$row" ]; then missing="$missing $name (not present)"; continue; fi
  state="${row#*|}"; state="${state%%|*}"; status="$(printf '%s\n' "$row" | cut -d'|' -f3-)"
  if [ "$state" != running ]; then missing="$missing $name ($state)"; continue; fi
  case " $health_names " in *" $name "*) case "$status" in *'(healthy)'*) ;; *) unhealthy="$unhealthy $name" ;; esac ;; esac
done
while IFS='|' read -r name _state _status; do
  [ -n "$name" ] || continue
  case " $expected_names " in *" $name "*) ;; *) unexpected="$unexpected $name" ;; esac
done <<< "$actual_rows"
for u in $(hs_services_known_units "$root"); do
  name="$(hs_service_container_name "$q" "$optional_dir" "$u")" || continue
  case " $expected_names " in *" $name "*) continue ;; esac
  case "$actual_names" in *" $name "*) continue ;; esac
  disabled="$disabled $name"
done
report_list() { if [ -n "$2" ]; then echo "$1: ${2# }"; else echo "$1: none"; fi; }
echo "containers: $running running, $healthy healthy (expect $want_n services, $want_h health checks)"
report_list "Missing required services" "$missing"
report_list "Unhealthy services" "$unhealthy"
report_list "Unexpected services" "$unexpected"
report_list "Intentionally disabled services" "$disabled"
[ -z "$missing$unhealthy$unexpected" ] || bad=1
open=""
for t in jellyfin=$PORT_JELLYFIN:/health:Jellyfin immich-server=$PORT_IMMICH:/api/server/ping:Immich nextcloud=$PORT_NEXTCLOUD:/status.php:Nextcloud grafana=$PORT_GRAFANA:/api/health:Grafana prometheus=9090:/-/ready:Prometheus ai-client=$PORT_AI_CLIENT:/health:OpenWebUI; do
  unit=${t%%=*}; t=${t#*=}
  case " $enabled_words " in *" $unit "*) ;; *) continue ;; esac
  p=${t%%:*}; r=${t#*:}; path=${r%%:*}; name=${r#*:}
  if [ "$unit" = prometheus ]; then
    timeout 10 podman exec prometheus wget -q -T 8 -O /dev/null "http://127.0.0.1:$p$path" && ok=OK || { ok="NOT YET"; bad=1; }
    printf '  %-11s internal   %s\n' "$name" "$ok"
    continue
  fi
  ev=$(_hs_expose_for "$unit"); h=127.0.0.1; [ -z "$ev" ] || h=$(hs_bind_host "$ev")   # a service on only the Tailscale address is asked there
  c=$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 "http://$h:$p$path")
  [ "$c" = 200 ] && ok=OK || { ok="NOT YET"; bad=1; }
  printf '  %-11s port %-5s %s (%s)\n' "$name" "$p" "$ok" "$c"
  open="${open:+$open, }${open:+:}$p ($name)"
done
if [ "$bad" = 0 ]; then
  echo "All good.${open:+ Open http://$( (hostname -I 2>/dev/null || true) | awk '{print $1}')$(printf '%s' "$open" | sed 's/^\([0-9]\)/:\1/').}"
else echo "Not all up yet. Give it a minute and run again; if one stays down: journalctl --user -u <name> -n 50 (see Troubleshooting)."; fi
exit "$bad"
