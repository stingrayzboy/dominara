# monitoring: metrics, logs and dashboards

## Scope

Start with `modules/monitoring/module.conf`, `monitoring/prometheus.yml`
and `tests/monitoring.test.sh`. The module owns Prometheus, Grafana, Loki
and Alloy. Shared textfile metrics may be written by other modules.

## Safety

Prometheus stays on `monitoring.network`; node-exporter needs the host
network to see host interfaces and binds loopback. A container cannot
reach host loopback via `host.containers.internal`. Use existing in-container
queries. Check both `localhost` and `127.0.0.1` on dual-stack hosts.

Edit `monitoring/grafana/make_performance_dashboard.py` for generated
dashboards. Regenerate and review the diff; provisioning overwrites browser
edits. Use `scripts/install-grafana-provisioning.sh --confirm-host user@address`
only with approval. Type the intended destination independently of `HOMESERVER`.
Preserve configured data sources and upgrade prerequisites.

## Verification

Run `bash tests/local-ci.sh monitoring gpu-metrics deploy drift`.
Check actual scrape samples and timestamps, not only HTTP success. A
poller once silently collected “No route to host”. Changing target names
splits history by `instance`; test range and instant queries. Do not put
the same measurement in two widgets. Check root-level SMART units in
`/etc/containers/systemd` as well as user services before declaring a gap.
