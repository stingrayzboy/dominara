# Monitoring configuration

The [monitoring module](../modules/monitoring/README.md) installs the services. This directory supplies their defaults:

- [`prometheus.yml`](prometheus.yml), [`exporters.py`](exporters.py) and [`gpu-metrics.sh`](gpu-metrics.sh) define metric collection and exporter access.
- [`loki-config.yml`](loki-config.yml) and [`alloy.alloy`](alloy.alloy) configure log collection and storage.
- [`grafana/`](grafana/) holds provisioning and dashboards, including the [hardware-specific profile](../docs/HARDWARE_PROFILES.md).

See [settings](../config/README.md) for retention and port overrides.
