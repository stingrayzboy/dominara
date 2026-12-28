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
[ "$#" = 1 ] || { [ "$#" = 2 ] && [ "$2" = --json ] && { [ "$1" = check ] || [ "$1" = gpu ]; }; } || op_usage "Expected one monitoring command."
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
    if [ "$1" = check ] && [ "${2:-}" = --json ]; then
      smart=optional
      if [ -f "${HS_LC_SYSROOT:-}/etc/containers/systemd/smartctl-exporter.container" ]; then smart=configured; fi
      config="$home/prometheus/prometheus.yml"
      [ -e "$config" ] || config="$here/../monitoring/prometheus.yml"
      jobs="$(awk '$1=="-" && $2=="job_name:" {print $3}' "$here/../monitoring/prometheus.yml" "$config")"
      prom_headers="$(timeout 12 podman exec prometheus wget -q -S -T 10 -O /dev/null http://127.0.0.1:9090/-/ready 2>&1 || true)"
      prom_code="$(printf '%s\n' "$prom_headers" | sed -nE 's/^[[:space:]]*HTTP\/[0-9.]+[[:space:]]+([0-9]{3}).*/\1/p' | tail -1)"
      case "$prom_code" in 2??) prometheus=ready ;; '') prometheus=unavailable ;; *) prometheus=unhealthy ;; esac
      loki="$(curl -q -sS -o /dev/null -w '%{http_code}' --noproxy '*' --max-time 10 "http://$(hs_bind_host EXPOSE_LOKI):3100/ready" 2>/dev/null || echo 000)"
      alloy="$(curl -q -sS -o /dev/null -w '%{http_code}' --noproxy '*' --max-time 10 "http://$(hs_bind_host EXPOSE_ALLOY):12345/-/ready" 2>/dev/null || echo 000)"
      grafana_raw="$(curl -q -sS -w '\n%{http_code}' --noproxy '*' --max-time 10 "http://$(hs_bind_host EXPOSE_GRAFANA):$PORT_GRAFANA/api/health" 2>/dev/null || true)"
      grafana="$(GRAFANA_RAW="$grafana_raw" python3 -c 'import json,os; raw=os.environ["GRAFANA_RAW"]; body,_,code=raw.rpartition("\n"); print("unknown" if code=="000" or not code else "unhealthy" if not code.startswith("2") else "ok" if json.loads(body).get("database")=="ok" else "unhealthy")' 2>/dev/null || echo unknown)"
      target_json=''
      if target_json="$(prom_get "/api/v1/targets?state=active" 2>/dev/null)"; then target_available=true; else target_available=false; fi
      target_file="$(mktemp)"; trap 'rm -f "$target_file"' EXIT
      printf '%s' "$target_json" > "$target_file"
      python3 - "$prometheus" "$loki" "$alloy" "$grafana" "$smart" "$jobs" "$target_available" "$SCRAPE_INTERVAL" "$target_file" <<'PY'
import datetime, json, sys, time
import re
prometheus, loki, alloy, grafana, smart, jobs, target_available, interval, target_file = sys.argv[1:]
unit_seconds={"s":1,"m":60,"h":3600,"d":86400,"w":604800,"y":31536000}
match=re.fullmatch(r"([0-9]+)([smhdwy])", interval)
stale_after=max(60,4*int(match.group(1))*unit_seconds[match.group(2)]) if match else 60
targets=[]; target_json_ok=False
try:
    with open(target_file, encoding="utf-8") as stream: payload=json.load(stream)
    if payload.get("status","success")=="success" and isinstance(payload.get("data",{}).get("activeTargets"),list):
        target_json_ok=True
        expected=set(jobs.split())
        if smart=="optional": expected.discard("smartctl")
        else: expected.add("smartctl")
        for item in payload["data"]["activeTargets"]:
            labels=item.get("labels",{}); job=labels.get("job")
            if not isinstance(job,str) or not job.replace("_", "").replace("-", "").isalnum(): continue
            expected.discard(job)
            health=item.get("health") if item.get("health") in {"up","down","unknown"} else "unknown"
            raw_time=item.get("lastScrape")
            observed_at=None
            try:
                observed=datetime.datetime.fromisoformat(raw_time.replace("Z","+00:00")).timestamp()
                observed_at=datetime.datetime.fromtimestamp(observed,datetime.timezone.utc).isoformat(timespec="seconds").replace("+00:00","Z")
                raw_age=int(time.time()-observed)
                age=raw_age if raw_age>=0 else None
                freshness="unknown" if age is None else "stale" if age>stale_after else "fresh"
            except (AttributeError,TypeError,ValueError): age=None; freshness="unknown"
            targets.append({"job":job,"health":health,"observed_at":observed_at,"age_seconds":age,"freshness":freshness})
        targets.extend({"job":job,"health":"missing","observed_at":None,"age_seconds":None,"freshness":"unknown"} for job in sorted(expected))
except (json.JSONDecodeError, TypeError, AttributeError): pass
statuses={"prometheus":prometheus,"loki":loki,"alloy":alloy,"grafana":grafana}
known_bad=(prometheus=="unhealthy" or any(x.isdigit() and x not in {"200","204"} for x in (loki,alloy)) or grafana=="unhealthy" or any(t["health"] in {"down","missing"} or t["freshness"]=="stale" for t in targets))
available=sum((prometheus=="ready",loki in {"200","204"},alloy in {"200","204"},grafana=="ok",target_json_ok))
truncated=len(targets)>20
targets=targets[:20]
partial=not target_json_ok or grafana=="unknown" or prometheus=="unavailable" or any(x=="000" for x in (loki,alloy)) or any(t["health"]=="unknown" or t["freshness"]=="unknown" for t in targets) or truncated
result="degraded" if known_bad else "unavailable" if available==0 else "partial" if partial else "healthy"
print(json.dumps({"schema":1,"ok":True,"result":result,"readiness":statuses,"targets":targets,"truncated":truncated},separators=(",",":")))
PY
      exit 0
    fi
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
json=0; [ "${2:-}" != --json ] || json=1
prom_get "/api/v1/query?query=$encoded" | python3 -c '
import datetime, json, math, pathlib, sys, time
payload=json.load(sys.stdin)
samples=payload["data"]["result"]
json_mode=sys.argv[2]=="1"
readings=[]; failed=False; names={"homeserver_nvidia_utilization_percent","homeserver_gpu_frequency_mhz"}
for sample in samples:
    metric=sample.get("metric",{}); name=metric.get("__name__")
    if name not in names: continue
    try:
        value=float(sample["value"][1])
        if not math.isfinite(value): continue
    except (KeyError,TypeError,ValueError): continue
    source="nvidia.prom" if name.startswith("homeserver_nvidia_") else "gpu.prom"
    try:
        stat=(pathlib.Path(sys.argv[1])/source).stat()
        raw_age=int(time.time()-stat.st_mtime)
        age=raw_age if raw_age>=0 else None
        observed=datetime.datetime.fromtimestamp(stat.st_mtime,datetime.timezone.utc).isoformat(timespec="seconds").replace("+00:00","Z")
        freshness="unknown" if age is None else "stale" if age>60 else "fresh"
    except OSError:
        age=None; observed=None; freshness="unknown"
    readings.append({"name":name,"value":value,"source":source,"observed_at":observed,"age_seconds":age,"freshness":freshness,"metric":metric,"raw_value":sample["value"][1]})
    if freshness in {"unknown","stale"}: failed=True
if json_mode:
    truncated=len(readings)>20
    readings=readings[:20]
    result="degraded" if any(x["freshness"]=="stale" for x in readings) else "partial"
    if truncated: result="partial"
    unknown=[]
    if not readings: unknown.append("No GPU metric sample was available.")
    unknown.append("GPU metrics do not establish whether an active service workload is using hardware acceleration.")
    safe=[{key:item[key] for key in ("name","value","source","observed_at","age_seconds","freshness")} for item in readings]
    print(json.dumps({"schema":1,"ok":True,"result":result,"readings":safe,"unknown":unknown,"truncated":truncated},separators=(",",":")))
    sys.exit(0)
if not samples: sys.exit("No readings available.")
for item in readings:
    if item["freshness"] in {"unknown","stale"}:
        print(item["name"], "missing collector file" if item["freshness"]=="unknown" else "stale collector file", file=sys.stderr)
        continue
    print(json.dumps(item["metric"],sort_keys=True), item["raw_value"])
sys.exit(int(failed))
' "$home/textfile" "$json"
