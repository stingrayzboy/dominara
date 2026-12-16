#!/usr/bin/env bash
# check  Check service readiness, Grafana health and required scrape targets.
# targets  Compare scrape jobs with the installed Prometheus configuration.
# alerts  Show active Prometheus alerts.
# dashboards  List provisioned Grafana dashboards.
# retention  Show configured metrics and log retention.
# storage  Measure monitoring data.
# gpu  Show current GPU utilization or clock readings.
# temperature  Show current hardware and GPU temperatures.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
op_begin monitoring user default "$@"
[ "$#" = 1 ] || op_usage "Expected one monitoring command."
. "$here/../lib/config.sh" && hs_config_load monitoring network || exit 1
. "$here/../lib/render.sh"
home="$HOME/homelab/monitoring"
prom_get() { timeout 12 podman exec prometheus wget -q -T 10 -O - "http://127.0.0.1:9090$1"; }
get() { curl -q -fsS --noproxy '*' --max-time 10 "$@"; }
case "$1" in
  retention)
    echo "Configured: Prometheus $PROM_RETENTION, Loki $LOKI_RETENTION, scrape interval $SCRAPE_INTERVAL"
    exit 0 ;;
  storage) op_exec podman unshare du -sh "$home/"{prometheus/data,grafana,loki,alloy-data} ;;
  dashboards)
    exec python3 - "$home/grafana-provisioning/dashboards" <<'PY'
import json, pathlib, sys
files = sorted(pathlib.Path(sys.argv[1]).glob("*.json"))
if not files:
    sys.exit("No provisioned dashboards found.")
for path in files:
    data = json.loads(path.read_text())
    print(data["uid"], data["title"])
PY
    ;;
  check|targets)
    if [ "$1" = check ]; then
      prom_get /-/ready >/dev/null || op_error "Prometheus is not ready."
      get "http://$(hs_bind_host EXPOSE_LOKI):3100/ready" >/dev/null || op_error "Loki is not ready."
      get "http://$(hs_bind_host EXPOSE_ALLOY):12345/-/ready" >/dev/null || op_error "Alloy is not ready."
      get "http://$(hs_bind_host EXPOSE_GRAFANA):$PORT_GRAFANA/api/health" |
        python3 -c 'import json,sys; sys.exit(0 if json.load(sys.stdin).get("database") == "ok" else 1)'
      echo "Prometheus, Loki and Alloy ready; Grafana database healthy."
    fi
    smart=optional
    if [ -f "${HS_LC_SYSROOT:-}/etc/containers/systemd/smartctl-exporter.container" ]; then smart=configured; fi
    config="$home/prometheus/prometheus.yml"
    if [ ! -e "$config" ]; then config="$here/../monitoring/prometheus.yml"; fi
    # The renderer emits one static target per job in this format.
    jobs="$(awk '$1=="-" && $2=="job_name:" {print $3}' "$here/../monitoring/prometheus.yml" "$config")"
    [ -n "$jobs" ] || op_error "No scrape jobs found in $config."
    prom_get "/api/v1/targets?state=active" | python3 -c '
import json,sys
targets = json.load(sys.stdin)["data"]["activeTargets"]
expected = set(sys.argv[3].split())
if sys.argv[1] == "optional":
    expected.discard("smartctl")
else:
    expected.add("smartctl")
failed = not targets
for target in targets:
    labels = target["labels"]
    expected.discard(labels.get("job"))
    state = target["health"]
    if state != "up":
        if labels.get("job") == "smartctl" and sys.argv[1] == "optional":
            state += " (optional exporter not configured)"
        else:
            failed = True
    print(labels.get("job"), labels.get("instance"), state)
for job in sorted(expected):
    print(job, "missing")
sys.exit(int(bool(failed or expected) and sys.argv[2] == "check"))
' "$smart" "$1" "$jobs"
    exit ;;
  alerts) prom_get /api/v1/alerts | python3 -c '
import json,sys
alerts = json.load(sys.stdin)["data"]["alerts"]
print("Active alerts:", len(alerts))
for alert in alerts:
    print(alert["state"], alert["labels"].get("alertname"), alert["labels"].get("instance", ""))
'
    exit ;;
  gpu) query='homeserver_nvidia_utilization_percent or homeserver_gpu_frequency_mhz' ;;
  temperature) query='node_hwmon_temp_celsius or homeserver_nvidia_temperature_celsius' ;;
  *) op_usage "Unknown monitoring command: $1" ;;
esac
encoded=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "($query) and on(job,instance) (up{job=\"node\"} == 1)")
prom_get "/api/v1/query?query=$encoded" | python3 -c '
import json, pathlib, sys, time
samples = json.load(sys.stdin)["data"]["result"]
if not samples:
    sys.exit("No readings available.")
failed = False
for sample in samples:
    metric = sample["metric"]
    name = metric["__name__"]
    source = None
    if name.startswith("homeserver_nvidia_"):
        source = "nvidia.prom"
    elif name.startswith("homeserver_gpu_"):
        source = "gpu.prom"
    # A successful scrape can repeatedly return the same stale textfile.
    # Allow four cycles of the 15-second gpu-metrics timer.
    if source:
        try:
            age = time.time() - (pathlib.Path(sys.argv[1]) / source).stat().st_mtime
        except OSError:
            age = None
        if age is None or not 0 <= age <= 60:
            print(name, "missing collector file" if age is None else "stale collector file", file=sys.stderr)
            failed = True
            continue
    print(json.dumps(metric, sort_keys=True), sample["value"][1])
sys.exit(int(failed))
' "$home/textfile"
