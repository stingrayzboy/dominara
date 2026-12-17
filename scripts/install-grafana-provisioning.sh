#!/usr/bin/env bash
# Copies Grafana's data sources and dashboards to the server. Grafana loads them within ~30 s (data sources: restart grafana once).
#   export HOMESERVER=<user>@<server-ip>
#   scripts/install-grafana-provisioning.sh --confirm-host user@address
set -euo pipefail
HOST="${HOMESERVER:?set HOMESERVER=<user>@<server-ip>, for example: export HOMESERVER=me@192.168.1.50}"
. "$(dirname "$0")/../lib/config.sh"
. "$(dirname "$0")/../lib/remote.sh"
hs_confirm_host "$HOST" "$@" || exit 2
cd "$(dirname "$0")/../monitoring/grafana"
dst='~/homelab/monitoring/grafana-provisioning'
ssh "$HOST" "mkdir -p $dst/datasources $dst/dashboards $dst/plugins $dst/alerting"
scp -q provisioning/datasources/datasources.yml "$HOST:homelab/monitoring/grafana-provisioning/datasources/"
scp -q provisioning/dashboards/dashboards.yml dashboards/performance.json dashboards/logs.json "$HOST:homelab/monitoring/grafana-provisioning/dashboards/"
echo "Copied. If grafana.container is new or changed, run scripts/deploy.sh --apply --confirm-host $HOST, then: systemctl --user restart grafana"
