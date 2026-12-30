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

The storage and ownership foundation is defined and validated in [#75][75].
[Integration tests #82][82] still gate the broader menu. A configured client
is needed for automated downloads, but an existing compatible client can fill
that role.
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

## Storage and ownership contract

Paths below are relative to `~/homeserver`. This contract keeps the existing
[Jellyfin mount](../quadlet/jellyfin.container) and
[library paths](../modules/media/next-steps.txt) in place. Do not move, rename
or recursively change permissions on an existing library.

| Host path | Container path | Service and access | Purpose and owner |
| --- | --- | --- |
| `media/` | `/media` | Jellyfin read/write through its existing mount; existing Samba sharing remains as configured. | User library tree. The `media` module retains movies, TV, music and home videos by default. |
| `media/movies` | `/media/movies` | Jellyfin read/write; Radarr read/write; Bazarr read/write only when `BAZARR_LIBRARIES=movies` or `both`. | User-owned movie library and adjacent subtitles. Radarr and Bazarr borrow this path. |
| `media/tv` | `/media/tv` | Jellyfin read/write; Sonarr read/write; Bazarr read/write only when `BAZARR_LIBRARIES=tv` or `both`. | User-owned TV library and adjacent subtitles. Sonarr and Bazarr borrow this path. |
| `media/music`, `media/homevideos` | `/media/music`, `/media/homevideos` | Jellyfin read/write through its existing `/media` mount. | User library paths owned by the `media` module; no companion manager mounts them. |
| `appdata/ID` | Image-specific config path in each Quadlet | Only that application, read/write. | Private app state, database, credentials and cache; the matching module owns it. |
| `downloads/incomplete` | `/downloads/incomplete` | qBittorrent read/write only. | Active staging, shared with the download client and retained on removal. |
| `downloads/complete` | `/downloads/complete` | qBittorrent read/write. | Completed staging, shared with the download client and retained on removal. |
| `downloads/complete/movies` | `/downloads/complete/movies` | Radarr read-only only when `RADARR_IMPORT=yes`. | Copy-import input; qBittorrent remains the writer and source owner. |
| `downloads/complete/tv` | `/downloads/complete/tv` | Sonarr read-only only when `SONARR_IMPORT=yes`. | Copy-import input; qBittorrent remains the writer and source owner. |
| none | none | Prowlarr and Seerr have no media or download mounts. | API-only integration; each module owns only its private `appdata/ID`. |

Bazarr borrows only the selected movie and/or TV directories at the paths
above, with write access for adjacent subtitles and no download mounts.
Explain that directory write access also allows changing media files. Preserve
existing subtitles by default. Never start a bulk search during installation.

Prowlarr and Seerr need API access, **no media or download mounts**. Do not
create download folders until an integration calls for them. An external
client must make completed files available at the agreed paths. Review
staging exclusions with `backup/backup.sh`: its current home-server tree
includes new directories, so downloads could otherwise fill the backup.

**Permissions.** The host account running Dominara owns new shared
directories and files. Companion containers run as UID/GID `1000:1000` with
`UserNS=keep-id:uid=1000,gid=1000`; this maps the container identity back to
the invoking host account. Matching the literal number `1000` to the host
UID is not the contract. Preserve existing Samba group permissions and
existing file ownership. Never recursively chown a library. Keep private app
state in its own appdata directory. `check-shared.py` refuses absent expected
mounts (including `nofail` disks), symlinked paths, incompatible ownership,
missing enabled import categories and read-only library storage before
bootstrap creates folders.

**Imports and filesystems.** The shipped Radarr and Sonarr mounts are
separate bind mounts: `/downloads/complete/{movies,tv}` is read-only input
and `/media/{movies,tv}` is a writable library. The two host paths may be on
different filesystems. Even on one backing filesystem, separate mount
boundaries can make `link(2)` return `EXDEV`. Therefore the supported import
mode is **copy**, with “Use Hardlinks instead of Copy” disabled. Do not
promise hardlinks or use move mode for a seeding download. A copy needs free
space for the second file, leaves the source available to qBittorrent, and
must be checked in the manager's import history and Jellyfin before it is
considered complete. If a copy fails or storage is full, preserve the source,
report the failed import, and retry only after resolving the storage issue.
The standalone disposable harness additionally checks the link boundary and
a verified copy between distinct filesystems. Hardlinks can be reconsidered
only in a separately reviewed layout with a real link test from the manager's
user namespace.

**Removal.** Each companion's `DATA_PATHS` names only its private
`homeserver/appdata/ID`; normal removal keeps that data by default. Shared
libraries and staging are `SHARED_PATHS` (including settings-selected
Radarr/Sonarr inputs and Bazarr libraries), never deletion roots. `FOLDERS`
permits directory creation but grants no deletion ownership. Explicit media
data deletion requires typed confirmation and the existing link and mount
checks; an installed or partially removed borrower blocks deletion of its
paths. Removal of a companion never deletes media, downloads or subtitles.

The manifest parser validates canonical `SHARED_PATHS` values and rejects
overlap with deletion roots. Receipts preserve the paths used by an installed
module, and lifecycle removal checks manifests, receipts and interrupted
removal markers before deleting an owner path. Static checks ensure each
mounted home path is either owned or borrowed by its module. The media and
NAS sharing rule remains in place. Regression tests must cover both removal
orders, retained empty libraries and subtitles, explicit deletion and
interrupted removal.

### Module and shared-resource relationships

| Module | `REQUIRES` | Borrowed paths in `SHARED_PATHS` | Optional relationship |
| --- | --- | --- | --- |
| `media` | none | none; its libraries are retained user data in `DATA_PATHS` | Jellyfin streams existing media. The existing `SHARED_WITH="nas"` guard remains. |
| `qbittorrent` | none | `homeserver/downloads/incomplete`, `homeserver/downloads/complete` | Optional client for Radarr/Sonarr; no VPN and no library mount. |
| `radarr` | none | `homeserver/media/movies`; plus `homeserver/downloads/complete/movies` when `RADARR_IMPORT=yes` | Optional movie manager and read-only completed input. |
| `sonarr` | none | `homeserver/media/tv`; plus `homeserver/downloads/complete/tv` when `SONARR_IMPORT=yes` | Optional TV manager and read-only completed input. |
| `bazarr` | none | Movies and/or TV paths selected by `BAZARR_LIBRARIES` | Optional subtitle writer; no staging path. |
| `prowlarr` | none | none | API connections to individually selected managers; no filesystem access. |
| `jellyseerr` | none | none | API connections to Jellyfin and selected managers; no filesystem access. |

`REQUIRES` expresses install-time dependencies, not optional application
connections. The six companion modules have no required peer; each remains
installable, repairable and removable independently. Shared library and
download data is not owned by a companion.

### Existing installations and migration risk

There is no path migration in this contract. Jellyfin keeps its existing
`~/homeserver/media` host tree and `/media` container mount. Installing or
removing a companion does not move, rename, recursively relabel or recursively
chown existing media. The import mounts are opt-in. If a future layout change
is needed, it requires a separate preview, typed approval, verified copy,
rollback plan and an explicit preservation check before any source removal.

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
   handling, distinct-filesystem fallback and shared-path retention on a
   disposable Ubuntu Server VM. Separately verify one manager initiated import
   and its source retention; a shell copy does not satisfy that evidence.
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
