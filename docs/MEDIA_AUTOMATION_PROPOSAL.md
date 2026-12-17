# Proposal: optional apps alongside Jellyfin

**Accepted scope:** group six independently selectable apps with Jellyfin
in the install and add menus. Keep Jellyfin alone as the default media choice.
This is the implementation plan. No new service is available yet.

See the [draft setup tutorials](MEDIA_AUTOMATION_SETUP.md) for the browser
steps, connection tests and troubleshooting that should accompany the rollout.

## What the owner sees

```text
Movies, TV and music
  [x] Jellyfin                  Play my media
  Optional apps                 Choose any combination, or leave all six off
  [ ] qBittorrent               Receive files over BitTorrent (no VPN)
  [ ] Radarr                    Organize movies
  [ ] Sonarr                    Organize TV series
  [ ] Prowlarr                  Manage my indexers in one place
  [ ] Bazarr                    Manage subtitles
  [ ] Seerr (formerly Jellyseerr)  Let household members request movies or shows
```

Use one visual group in both the interactive and plain checklists. The heading
is not selectable. Selecting Jellyfin never checks another box. Unchecking it
leaves deliberate selections intact: someone with a Jellyfin server elsewhere
can install just the request portal. Explain any missing connections on review.
Going back preserves the draft; cancelling discards it without changes.

For an existing Jellyfin installation, `add` shows **Jellyfin — installed**
as context and offers only missing apps. For example, choosing the movie manager adds
one service with access to movies, not TV, indexers or a download client.
`add MODULE` also works directly. `status`, `repair`, `remove` and `exec`
refer to individual modules. Removing Jellyfin never cascades into these apps.
Warn about connections that will stop working before confirmation.

Implement grouping in [`wiz_items`](../lib/wizard.sh) and the checklist
renderer, keeping real module IDs as the only selections. Reuse the existing
review, dependency and installation engine. A future named preset can fill
in editable boxes; it gets no manifest, receipt or running service of its own.
Leave `SERVICES_ENABLED`, the other wizard defaults and automatic updates
unchanged. These are tracked modules, not local `optional/` units or optional
units owned by `media`.

## Scope and issue map

The parent [#74][74] describes a larger workflow. This first group covers:

| Issue | App | Proposed UI port (TCP) | Optional connections and first-run work |
| --- | --- | ---: | --- |
| [#76][76] | qBittorrent | 8180 | Secure the Web UI, set staging and completed paths, then test categories. Ordinary outbound traffic, no VPN. |
| [#77][77] | Radarr | 7878 | Select `/media/movies`; optionally connect a download client and indexer manager. |
| [#77][77] | Sonarr | 8989 | Select `/media/tv`; configure its own client category and indexers. |
| [#78][78] | Prowlarr | 9696 | Add user-chosen indexers, then test and enable sync separately for each manager. |
| [#79][79] | Bazarr | 6767 | Connect Radarr, Sonarr or both; choose languages and subtitle providers. |
| [#80][80] | Seerr | 5055 | Connect Jellyfin, choose requesters and approvers, then optionally link a movie or TV manager. |

**Repository policy:** track module source, examples, instructions and synthetic
tests. Keep personal settings, provider and indexer details, credentials,
databases, transfer metadata and actual downloads outside git. The
[static checks](../tests/static.test.sh) also check for forced additions.

**Naming decision:** retain the `jellyseerr` ID requested in #80 for the CLI, paths and
receipts, but display **Seerr (formerly Jellyseerr)** and evaluate the
[current upstream project](https://github.com/seerr-team/seerr). Upstream
publishes a [migration guide](https://docs.seerr.dev/migration-guide) for
Jellyseerr users. Use one implementation. Do not adopt or migrate existing
databases automatically. Verify the selected release against the shipped
Jellyfin image and both manager versions before advertising compatibility.

[Storage and ownership #75][75] blocks implementation. [Integration tests
#82][82] gate the menu. A configured client is needed for automated downloads,
but an existing compatible client can fill that role.
[Gluetun #81][81] remains separate work. Do not bundle a VPN, providers
or indexers. NZBGet is outside the parent scope.

## What gets installed

Each new module owns one `modules/ID/module.conf`, `next-steps.txt`,
`quadlet/ID.container`, private state directory, receipt and command handler.
Use rootless Podman and systemd Quadlet only. Leave `REQUIRES` empty for these
six: API connections are optional, including when the peer is on another
machine. An absent peer may block a particular workflow or first-run setup;
it must not prevent independent service management.

Before approval, show the exact units and networks, image and architecture,
estimated memory and disk use, host bind address and port, every mount with
access mode, credentials needed, missing peers and remaining browser steps.
Run the hardware probe and storage preflight. Reject port conflicts. Show
unknown measurements explicitly; obtain documented or measured estimates
before shipping each manifest.

- Follow the existing image registry policy. Verify a maintained version and
  digest, supported architectures, config path, effective user and a working
  application probe inside each actual image. Record the update and rollback
  procedure, including database compatibility. No image is selected here.
- Add `PORT_*` and `EXPOSE_*` to the network schema and render drop-ins through
  `lib/render.sh`. Default new UIs to localhost, with explicit LAN or Tailscale
  access. Explain how to reach first setup over an SSH tunnel. Never change
  Jellyfin's existing bind, open router ports or enable host networking.
- Use a named rootless bridge for selected companions. Address peers by
  network name and internal port, not container `localhost`. For Jellyfin use
  its existing reachable private URL. A host-loopback-only bind may prevent
  container access; report that and let the owner choose. Test DNS, outbound
  metadata access and reachability on the target host. Remove the bridge
  only after its last user leaves.

### Download client decisions (#76)

- Use a private Web UI on TCP 8180 to avoid Open WebUI (8080) and Nextcloud
  (8081). Keep the client listener and published port aligned for host-header
  and CSRF checks. Show the actual rendered URL in `next`. Require authenticated
  access even on the bridge. Some images print a temporary password on first
  start. Require a tested private credential setup **before** starting the
  service; reject images that expose credentials through logs or arguments.
- Treat peer traffic separately from the UI. Document the chosen internal
  TCP/UDP peer port at image review. Publish neither protocol on the host by
  default. Disable both Web UI and peer UPnP/NAT-PMP before first start. No
  router changes. Explain that inbound connectivity may be limited.
- Label the selection **ordinary connection — no VPN** in review and status.
  If protection is required, stop before adding a transfer. A future protected
  mode must replace the normal route, never add a second one. Gate it on #81
  and #82, including DNS, tunnel loss, restart, reboot and removal tests.
- Test authenticated API readiness, persistent login after restart, credential
  redaction, interrupted installation and retention of partial and completed
  downloads after removal. Never start a transfer during installation.

## Storage contract to prove first

Paths below are relative to `~/homeserver`. Keep the existing
[Jellyfin mount](../quadlet/jellyfin.container) and [library paths](../modules/media/next-steps.txt).
Do not move, rename or recursively change permissions on a library.

| Host path | Container path | Access and ownership |
| --- | --- | --- |
| `media/` | `/media` | Jellyfin's existing mount. Movies, TV, music and home videos stay in place. Samba keeps its existing shares. |
| `media/movies` | `/media/movies` | Movie manager read/write; user-owned movies and adjacent subtitle files. |
| `media/tv` | `/media/tv` | TV manager read/write; user-owned series and adjacent subtitle files. |
| `appdata/ID` | Image-specific config directory, to verify per image | Only that app, read/write. Private persistent settings, database and credentials. |
| `downloads/incomplete` | `/downloads/incomplete` | Download client read/write only. |
| `downloads/complete` | `/downloads/complete` | Download client read/write, including the two category folders below. No library access. |
| `downloads/complete/movies` | `/downloads/complete/movies` | Movie manager read-only for copy import when explicitly configured. |
| `downloads/complete/tv` | `/downloads/complete/tv` | TV manager read-only for copy import when explicitly configured. |

Bazarr borrows only the selected movie and/or TV directories at the paths
above, with write access for adjacent subtitles and no download mounts.
Explain that directory write access also allows changing media files. Preserve
existing subtitles by default. Never start a bulk search during installation.

The indexer manager and Seerr need API access, **no media or download mounts**. Do not
create download folders until an integration calls for them. An external
client must make completed files available at the agreed paths. Confirm
copy-only import works with the chosen client and manager before offering it.
Review staging exclusions with `backup/backup.sh`: its current home-server
tree includes new directories, so downloads could otherwise fill the backup.

**Permissions.** Use the installing account's host UID and primary GID for
new shared directories. Map each writer to that identity where supported
and verify from both namespaces. Preserve existing Samba group permissions.
Keep app state private to the mapped app user; set ownership with
`podman unshare` only on new private directories. Block incompatible mappings
instead of relaxing access. Validate shared mount labels: Jellyfin currently
uses private `:Z`; a second private relabel can break another reader on an
enforcing host. Require an independently reviewed shared-label solution there.

**Imports.** Separate bind mounts can prevent hardlinks even on one disk.
Start with verified copies. Check free space, copy to a temporary destination,
verify content, then rename within the destination. Preserve the source on
failure and report partial imports. Prove the application's behavior before
enabling automation. Only offer hardlinks after a real link test in the
writer's namespace on a compatible mount; never widen access just to get them.
Refuse missing expected mounts (including `nofail` disks), symlink escapes,
read-only destinations and wrong ownership before bootstrap creates folders.

**Removal.** Put only `homeserver/appdata/ID` in each new module's `DATA_PATHS`
so normal removal retains its settings. `CONFIG_PATHS` is for disposable
copies. Explicit deletion requires typed confirmation and the existing link
and mount checks. Neither deletion nor empty-directory cleanup may touch
borrowed libraries, downloads or subtitles.

Today [`lib/lifecycle.sh`](../lib/lifecycle.sh) protects `homeserver/media/*`
using `SHARED_WITH`, and [static checks](../tests/static.test.sh) expect home
mounts to be owned paths. Extend the manifest parser, validation, receipts
and tests with a non-deletable `SHARED_PATHS` list for borrowed paths. Reject
overlap with an app's deletion roots. Protect the owning module's matching
paths while another installed or partially installed module uses them,
including empty directories. Preserve the existing `media`/`nas` guard.
Test removal in both orders, including explicit deletion and interrupted runs.

## After installation

Use `next` for first login, private credential setup and connection tests.
Do not provision users, enable automatic approval, sync providers, rename
files, trigger a bulk scan or initiate downloads during installation. Use
the applications' authenticated browser setup. Never put API keys, provider
details or credential-bearing URLs in arguments, logs, receipts or reports.

Offer `exec ID status`, `check`, bounded redacted `logs`, `start`, `stop`
and `restart` with the existing preview and confirmation rules for changes.
Distinguish **running**, **application ready**, and **integration verified**.
Report missing configuration separately from an unreachable configured peer.
For example, a healthy portal connected only to a movie manager can still lack a TV
request destination. Explain how to complete setup later. Verify imports
through Jellyfin's library view; offer `exec media scan --dry-run` if needed
instead of assuming a webhook exists.

## Delivery and acceptance

1. **Contract (#75).** Prove mapped ownership, mount boundaries, copy failure
   handling and shared-path retention on a disposable Ubuntu Server VM.
   Record actual filesystem and Podman, Quadlet, systemd and kernel versions.
2. **Modules (#76, #77, #78, #79, #80).** Review each app separately with its tests,
   first-run instructions and CLI manual. Test every app alone, each manager
   with the client and indexer manager, Bazarr with each library selection,
   and Seerr with Jellyfin and either or both managers.
   Walk through the tutorials with a first-time user on the pinned versions.
3. **Integration (#82).** Use synthetic or public-domain fixtures. Verify
   denied requests cause no action, approved requests reach only the intended
   configured manager, and a test import becomes playable. Exercise unhealthy
   peers, restart, repair, interrupted removal, restore and reinstall. Check
   private settings survive and unrelated files remain byte-identical.
4. **Menu (#74).** Gate release on the preceding checks. Cover both checklists,
   add-later, Back, Cancel and exact review output in sandbox tests. Compare a
   Jellyfin-only install before and after: no extra units, folders, images,
   ports, packages, timers or firewall changes. Publish the supported matrix
   and remaining limits in the README and wiki.

The broader profile and VPN tests remain open. Unit tests alone cannot
establish live service compatibility. The original workflow inspiration is
[TechHut's walkthrough](https://youtu.be/twJDyoj0tDc), credited in [#74][74].

[74]: https://github.com/stingrayzboy/dominara/issues/74
[75]: https://github.com/stingrayzboy/dominara/issues/75
[76]: https://github.com/stingrayzboy/dominara/issues/76
[77]: https://github.com/stingrayzboy/dominara/issues/77
[78]: https://github.com/stingrayzboy/dominara/issues/78
[79]: https://github.com/stingrayzboy/dominara/issues/79
[80]: https://github.com/stingrayzboy/dominara/issues/80
[81]: https://github.com/stingrayzboy/dominara/issues/81
[82]: https://github.com/stingrayzboy/dominara/issues/82
