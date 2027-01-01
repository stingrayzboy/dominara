# Network exposure inventory

This is the source-level inventory for network listeners installed or defined by Dominara. The machine-readable rows live in [`config/exposure.example.tsv`](../config/exposure.example.tsv); each row records its source, listener, bind address, default audience, setting and purpose. [`scripts/check-exposure.sh`](../scripts/check-exposure.sh) compares them with tracked Quadlet port mappings, host-network listeners, systemd sockets and Samba's port configuration. The static test suite runs the check on every change and fails on an unlisted port, host-network unit or weakened socket filter.

## What can reach each listener

| Listener | Default audience | Why it is present | Control and limitation |
| --- | --- | --- | --- |
| Jellyfin TCP 8096 and UDP 7359 | LAN | Web playback and app discovery | `EXPOSE_JELLYFIN` can bind to LAN, localhost or Tailscale. |
| Immich TCP 2283 | LAN | Photo library and phone upload | `EXPOSE_IMMICH` can bind to LAN, localhost or Tailscale. |
| Nextcloud TCP 8081 | LAN | Files, calendar and contacts | `EXPOSE_NEXTCLOUD` can bind to LAN, localhost or Tailscale. |
| Grafana TCP 3000 | LAN | Monitoring dashboards | `EXPOSE_GRAFANA` can bind to LAN, localhost or Tailscale. |
| Ollama TCP 11434 and AI config TCP 11435 | LAN | Local model API and OpenCode configuration | Both follow `EXPOSE_AI_SERVER`. Ollama has no login; any allowed client can run or delete models. |
| Open WebUI TCP 8080 | LAN | Browser chat interface | `EXPOSE_AI_CLIENT` can bind to LAN, localhost or Tailscale. The first account becomes administrator. |
| qBittorrent 8180, Radarr 7878, Sonarr 8989, Prowlarr 9696, Bazarr 6767, Seerr 5055 | Localhost | Optional media automation interfaces | Each has its own `EXPOSE_*` setting and defaults to loopback. |
| Loki TCP 3100 and Alloy TCP 12345 | Localhost | Local logs and metrics pipeline | Each has its own `EXPOSE_*` setting and defaults to loopback. Neither endpoint has an application login. |
| SMART exporter TCP 9633 | Localhost | Prometheus reads disk metrics | The host-side port is explicitly bound to `127.0.0.1`. |
| Node exporter TCP 9100 | Localhost | Prometheus reads host metrics | The container uses host networking, but its listener is explicitly bound to `127.0.0.1`; the inventory test requires this exception. |
| Service homepage TCP 80 (`0.0.0.0`) | LAN and Tailscale | Private links to installed apps | The wildcard socket uses a systemd IP address filter allowing loopback, private IPv4 and unique-local IPv6 sources. |
| Cockpit TCP 9091 (wildcard) | LAN and Tailscale | Host administration | Its wildcard socket uses the same systemd IP address filter. Cockpit can run commands as root. |
| Samba TCP 445 and 139 (host wildcard) | LAN and Tailscale | Authenticated file shares | NetBIOS is disabled. Samba binds on the host; access also depends on the host and router network policy. |

SSH is an Ubuntu host service, not installed or configured by the inventory check. Tailscale's encrypted peer transport uses a dynamic UDP port and its own account/device policy; Dominara does not add router port forwarding. Check Ubuntu, router and Tailscale settings separately.

## Settings and firewall limits

- `EXPOSE_*=localhost` binds the host port to `127.0.0.1`. `EXPOSE_*=tailscale` binds it to this server's Tailscale IPv4 address and setup refuses to apply the setting without that address.
- `EXPOSE_*=lan` keeps the current wildcard host binding so devices on the home network can connect. This does not restrict the listener to RFC1918 networks: if the host has a globally routable address, an upstream route or firewall may make it reachable from outside. Dominara does not create router forwarding or a general UFW/nftables policy, and this inventory check does not inspect either one.
- The homepage and Cockpit socket filters allow loopback, RFC1918 IPv4, Tailscale IPv4 (`100.64.0.0/10`) and unique-local IPv6 (`fc00::/7`, including Tailscale's IPv6 range). A home LAN using globally addressed IPv6 will need IPv4 or another owner-managed policy for these two services. The filters depend on systemd/kernel cgroup BPF support; if the host reports that support is unavailable, do not treat the filters as enforced.
- The checker is read-only. It reads tracked files only; it does not inspect a running machine, query interfaces, scan the LAN, change a firewall, or prove that a router blocks public access. Its tests catch repository drift, not runtime reachability.

For a smaller trusted network boundary, set the relevant `EXPOSE_*` values to `localhost` or `tailscale`. Keep every app's own authentication enabled. Never expose the Ollama API or unauthenticated monitoring endpoints to an untrusted network.

When changing listeners, bind addresses, host networking, socket filters, router/firewall assumptions or remote access, update the TSV inventory and this explanation in the same change. Include the expected audience and the evidence used to verify it. See the [home-server threat model](THREAT_MODEL.md#review-trigger).
