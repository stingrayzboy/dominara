# Managing installed modules

Run `dominara exec` for the available handlers, then `dominara exec MODULE --help`
for the syntax. `dominara exec MODULE VERB --help` gives an example without
contacting the server. The shorthand examples below omit the `dominara` prefix. Exit codes:
0 success, 1 operational failure, 2 usage error.
`status` and `logs` use the module's systemd units. Logs accept `--follow`,
`--since TIME`, `--errors` and `--lines N`. Where offered, `start`, `stop`
and `restart` accept `--dry-run` and require confirmation. These act on the
listed services. The plan distinguishes direct targets from dependencies that
systemd may start and leaves running dependencies alone on stop.

## AI server

Use `exec ai-server catalog` for offline choices, `list` for live listings,
`install MODEL` to import and activate, and `use MODEL` to switch. `show MODEL`
reports the installed tag, downloaded file, loaded state and active selection.
`verify MODEL` checks a recorded GGUF. `storage` measures local files. `ps`,
`load MODEL`, `unload MODEL`, `run MODEL`, `benchmark MODEL`, `check [MODEL]`
and `gpu stats` distinguish memory residency, interactive use, a timed sample,
an inference check and NVIDIA usage. GPU access remains opt-in.

Preview `exec ai-server remove MODEL --dry-run` before removing a model.
Check the installed, downloaded, active and loaded states. Offline cleanup
reports runtime state as unknown. A mounted model store or a linked source
blocks deletion. Use an exact local ID (`:latest` is implicit). Unload first. Switch active
models first or specify `--clear-active` to leave no selected model. Confirm
with the displayed ID. Ollama manages its shared layers. The command also
removes the matching verified catalog or newly recorded live GGUF unless
`--keep-download` is set. `--download-only` works with the runtime offline.
Older live files without records are preserved; no conversations are removed.

## Chat client

`exec ai-client check` tests Open WebUI readiness (including its database)
and then the container's configured
Ollama endpoint from inside the container. `backend` shows its environment
setting, `models` lists that backend's models and `storage` measures chat
data. These probe the configured server, not per-user permissions or any
extra connections added in the web UI.

## Media

Use `exec media check` for the public health endpoint. For authenticated
operations create a Jellyfin API key in the administration dashboard and
save it with a private editor in `~/.config/homeserver/media.key` (one
line, owned by your account, permissions 600). Revoke it in Jellyfin when
no longer needed. Queries use the configured local address and port.

`libraries`, `sessions`, `activity` and `transcodes` help explain a missing
film or high CPU use. `scan` requests a library refresh. `storage` includes
shared media. `hwaccel status` and `hwaccel check` preview the hardware
helper's decision; `hwaccel enable` can restart playback services. Check a
real stream with `transcodes` after changing acceleration.

## Photos

`exec photos check` pings Immich. Create an API key in account settings for
the queries you need and save it privately in `~/.config/homeserver/photos.key`
(one line, mode 600, owned by you). Revoke it in account settings. Some
queries require an administrator. Use `statistics`, `users`, `jobs`,
`thumbnails status` and `libraries` to inspect activity. Use the UUID from
`libraries` for `scan UUID`. This queues a scan of one external library.

`storage` measures both uploads and application data. Service controls target
the application; `ml check`, `ml status`, `ml logs` and `ml restart` target
only the optional machine learning service. A successful ping does not prove
that a phone upload or a machine learning job succeeded.

## Network shares

`exec nas check` validates Samba configuration and service state. `shares`,
`connections`, `users`, `permissions` and `storage` inspect share paths,
clients, Samba accounts and local folders. `password` changes your existing
Samba password in a terminal. Choose a permanent whole-disk path from
`disks` for `smart /dev/disk/by-id/ID` when SMART tools are installed.
Service changes affect `smbd` only and can interrupt transfers.

## Files

`exec files check` runs Nextcloud's own status check. `users`, `apps`,
`storage`, `cron status` and `maintenance status` inspect the installation.
`scan USER` indexes one account; `scan` indexes all accounts. `maintenance
enable` prevents normal access until `maintenance disable`. `repair` runs
Nextcloud's application repair rather than reinstalling a module.

## Optional media apps

Each companion has its own `exec ID status`, `check`, `logs --lines 30`,
`start`, `stop` and `restart`. Preview changes with `--dry-run`. Logs show
only event categories to avoid disclosing passwords and provider URLs.
Use `next` for the actual address and SSH tunnel. Presence on the bridge
does not verify credentials or connections.

### qBittorrent

`add qbittorrent` needs a terminal for the first admin password. **Ordinary
connection, no VPN.** The UI defaults to localhost:8180. `PORT_QBITTORRENT`
changes the listener and published port together. Use `exec qbittorrent
check --login` to verify the API and automatic port forwarding settings.
Peer port 6881 (TCP/UDP) stays unpublished; incoming connections may be limited.
Review the [category paths](MEDIA_AUTOMATION_SETUP.md#2-set-up-the-download-client)
before adding a transfer. Removal keeps incomplete and completed downloads,
even when deleting private application settings.

### Radarr

`add radarr` gives Radarr write access to `/media/movies` only, plus its
private settings. Start on localhost:7878, configure authentication for all
addresses, then use `EXPOSE_RADARR` if needed. Test a manager connection at
`http://radarr:7878` from the bridge. The optional `RADARR_IMPORT=yes` in
`services.conf` adds **read-only** access to `/downloads/complete/movies`.
Prepare the input first, then apply settings and restart Radarr. Configure
copy imports, not moves or hardlinks. Verify one movie before enabling automation.

### Sonarr

`add sonarr` grants access to `/media/tv`. Require login for all addresses
on localhost:8989 before changing `EXPOSE_SONARR`. `SONARR_IMPORT=yes` in
`services.conf` adds only the existing `/downloads/complete/tv` directory
read-only. Apply, restart Sonarr and test a copy of one episode. Use
`http://sonarr:8989` from the bridge.

### Prowlarr

`add prowlarr` needs no library or download directory. Set a private login
on localhost:9696 before changing `EXPOSE_PROWLARR`. Test each indexer and
each manager separately before enabling sync. The internal address is
`http://prowlarr:9696`.

### Bazarr

`add bazarr` prompts for the admin password. Use localhost:6767 over SSH;
Basic authentication needs a trusted encrypted connection. Set
`BAZARR_LIBRARIES=movies`, `tv` or `both` in `services.conf` and apply
then restart to grant library access. The default `none` mounts no media.
Write access includes the videos themselves. Test the manager, set a language
profile and try one missing subtitle before scheduling searches.

### Seerr

`add jellyseerr` installs Seerr. Start on localhost:5055. Connect a reachable
Jellyfin server and finish the administrator setup before changing
`EXPOSE_JELLYSEERR`. Assign request and approval rights separately. Keep
automatic approvals off. Existing unrecognized data needs manual migration;
back up the original database before following the upstream migration guide.

## Monitoring

Open Grafana (port 3000 by default). Grafana queries `http://prometheus:9090`
on the private monitoring network. Prometheus publishes no host port. The CLI
queries it inside its container. Node and optional SMART metrics stay on host
loopback; `monitoring-exporters.service` relays only `/metrics` to Prometheus's
own loopback. Check `journalctl --user -u monitoring-exporters.service` if
both jobs go down.

**Upgrading from host networking:** with monitoring selected, run
`scripts/bootstrap.sh` on the server from the updated checkout before using
`scripts/deploy.sh`. This installs the relay and both configurations and
restarts the old monitoring services. After a scrape interval, verify
`exec monitoring check` and a Grafana dashboard. `podman port prometheus`
should print nothing and `podman inspect --format '{{.HostConfig.NetworkMode}}' prometheus`
must not say `host`. Check `ss -ltn 'sport = :9090'` for any other listener.

`exec monitoring check` checks Prometheus, Loki and Alloy readiness, Grafana
database health and required scrape jobs. `targets` reports missing jobs and
distinguishes the optional SMART exporter. `alerts`, `gpu` and `temperature`
query Prometheus. GPU readings require a healthy node exporter and a collector
file no more than a minute old (four 15-second collection cycles).
`retention` displays configured durations; `dashboards` reads installed
provisioning files rather than browser edits. `storage` measures local data.

## Backup

`exec backup status` reports the marked drive, most recent backup outcome,
the latest restore attempt, the last successful restore test and timers.
The verifier retains that success timestamp across subsequent failures.
The freshness thresholds assume a nightly
backup and weekly verification (two and eight days of grace respectively).
Missing metrics mean unverified. `run` and `verify` queue jobs; see `history`
for results and `schedule` for timers. `snapshots`, `browse latest [PATH]`
and `restore latest EMPTY_FOLDER [PATH ...]` use the existing restore tool.
Choose a scratch folder outside live data and the backup drive. This restores
files only and never loads a database.

## Remote access

`exec remote status` checks the daemon; `check` checks Tailscale's connection
state. `ip` shows local addresses and `devices` lists peers. `connect` and
`disconnect` use the installed client. Disconnect at a physical Linux console
with a matching local logind session. SSH, browser terminals and unverified
sessions are refused. Disconnecting keeps the account but makes services
bound to Tailscale unavailable.

## Service homepage

Choose `add homepage` and bookmark `http://<server-ip>/` using the address
from `next`. The installer checks for a conflict on TCP 80 before writing
files. If another web server is using it, keep using your individual app
links. No other app needs to change ports.

The page is a launcher, not a proxy. Anyone on the private network who can
reach port 80 can see the links. App logins still apply. Do not forward
port 80 on your router. The page supports private IPv4 addresses, including
Tailscale IPv4 and loopback. It uses the server address of the connection,
not a hostname supplied in a request.

The page checks installed app units and their web endpoints. It supports
Jellyfin, Immich, Nextcloud, Open WebUI, Grafana and the Cockpit HTTPS socket.
Monitoring links to Grafana only. AI chat links to Open WebUI only.
Prometheus, the model API and the AI configuration endpoint never appear,
even when running. A Tailscale-only app appears on the Tailscale address, not on
the LAN page. Localhost-only apps stay local. Database ports, API-only
services and file shares are not browser shortcuts. The page needs no
external assets. It refreshes every 15 seconds while visible; with JavaScript
off use Refresh. Discovery results can be cached for five seconds.

Use `exec homepage check` to test the page itself. If an app is missing,
check its own `exec MODULE status` and `check`, then confirm its port and
exposure. Apply and restart the app after changing settings. For homepage
diagnostics use `exec homepage logs --lines 30`. `exec homepage restart
--dry-run` previews the socket and service. To refresh the installed page
after an upgrade run `module install homepage`. `remove homepage` takes
down just the launcher; other services keep running.

## Administration console

`exec console url` lists candidate IPv4 URLs; choose the address on your home
network. `check` tests socket activation and an unauthenticated local Cockpit
ping. `sessions` lists Cockpit login sessions. Service actions control the
listening socket and do not sign users out.

## TV appliance

`exec settop display` reports DRM connectors; `audio` lists ALSA devices.
`check` checks the Kodi unit, connected display and Jellyfin endpoint.
`restart` restarts the appliance without restarting Jellyfin.
