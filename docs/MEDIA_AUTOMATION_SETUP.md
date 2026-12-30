# Set up Jellyfin and its optional media apps

**Preview.** The six optional apps are available in setup and Add.
Use the addresses on your installation's **Next steps** screen. The
[release checks](MEDIA_AUTOMATION_PROPOSAL.md#delivery-and-acceptance)
include a disposable Ubuntu Server walkthrough that is still outstanding.

## Choose a starting point

| What you want | Follow these steps |
| --- | --- |
| Play files you already own | [Jellyfin](#1-check-playback-in-jellyfin) only |
| Organize an existing library | Add the [movie or TV manager](#3-set-up-movies-or-tv). Skip the client and indexers. |
| Receive files via BitTorrent | Set up the [download client](#2-set-up-the-download-client). It can run alone. |
| Import completed files automatically | Connect the client to one or both managers, then [verify an import](#6-verify-one-import). |
| Manage your own search sources | Add the [indexer manager](#4-connect-the-indexer-manager). |
| Add subtitles | Connect [Bazarr](#7-set-up-bazarr-for-subtitles) to Radarr, Sonarr or both. |
| Take household requests | Add [Seerr](#5-set-up-seerr-with-approval). Give people request access, not admin access. |

Use only media you have permission to obtain and share. The ordinary download
client uses your regular internet connection. **It does not include a VPN.**
If you require a protected connection, skip the download steps until
[protected mode](https://github.com/stingrayzboy/dominara/issues/81) is available.

### Open the right address

Use `add` and look for **Optional media apps (Preview)**, or use `add ID`
for one app. All six start unchecked. Choose **Continue** to review the
plan or **Go back** to edit your selections. Installation still requires
confirmation unless you pass `--yes`.
The IDs are `qbittorrent`, `radarr`, `sonarr`, `prowlarr`, `bazarr` and
`jellyseerr` (Seerr). Both qBittorrent and Bazarr ask for a new admin
password at the terminal. Use a different password for each. Review the
folders each can change, free space, ports and network exposure before
confirming. An existing Jellyfin installation can stay as it is.

### What has been verified

All six pinned images passed Podman health checks together on a rootless
Ubuntu x86_64 VM with no host ports. Radarr and Sonarr tested a private
qBittorrent connection without saving it. A synthetic clip went through
Radarr's native manual-import API in copy mode from its read-only category
mount into the writable library mount. The source remained, the copy had the
expected host UID/GID, and Jellyfin's FFmpeg decoded it. The harness also
confirmed that separate bind mounts reject hardlinks and that copy fallback
works across filesystems. It did not test Sonarr's native import, Jellyfin
library discovery, household approvals or a backup restore.

### Access and recovery

Every companion starts on loopback by default. To change this after setting
up authentication, set the corresponding `EXPOSE_…` key in
`~/.config/homeserver/network.conf` to `tailscale` or `lan`, run `apply`,
then restart that app. LAN publishing uses HTTP on all host interfaces.
Prefer an SSH tunnel for administration. Never forward these ports on the
router. The homepage lists only reachable, running interfaces.

Before changing versions, verify a restore of private app state to an empty
temporary directory. The nightly backup excludes completed and incomplete
staging while the client receipt is present. Keep another copy of any
irreplaceable files there. Removing an app keeps private data by default;
even explicit deletion of its settings must leave borrowed libraries and
downloads intact. Stop and review remaining integrations before removal.

### Local browser tunnel

For a localhost-only UI, run this example on **your laptop**, replacing
`USER` and `SERVER` with your SSH login and server address:

```sh
ssh -N -L 127.0.0.1:8180:127.0.0.1:8180 USER@SERVER
```

Keep the terminal open and visit `http://127.0.0.1:8180` on the laptop.
Use the corresponding UI port for other apps. Close the tunnel with Ctrl+C.
If the laptop port is busy, change only the first port and the browser URL.

**Inside another app**, use the internal service name and port from Next
steps. `localhost` means that app's own container. For a server on another
machine, use its reachable private address. Do not expose an admin UI on the
internet to fix a connection. Enter credentials directly in the relevant
settings field; keep them out of URLs, screenshots and support logs.

## 1. Check playback in Jellyfin

1. Open Jellyfin (normally port `8096`). In **Dashboard → Libraries**, check
   that a Movies library uses `/media/movies` and a Shows library uses
   `/media/tv`. Add only missing libraries. Keep your existing files in place.
2. Use one known playable file. For example, `~/homeserver/media/movies/Film
   (2025)/Film (2025).mkv` appears inside Jellyfin under `/media/movies`.
   For TV, use a series folder, `Season 01` and an episode name containing
   `S01E01`. See Jellyfin's [movie][movies] and [TV][shows] naming guides.
3. Scan the relevant library and play the item. If playback fails here,
   resolve that first. Adding an indexer or a request portal cannot fix it.

## 2. Set up the download client

Use [qBittorrent][client]. Its default Web UI port is `8180`,
not `8080` (used by the chat service). This is not a peer-transfer port.

1. Sign in as `admin` with the password chosen during installation. Verify
   it with `exec qbittorrent check --login`. Keep authentication
   enabled, including for local clients. Do not disable CSRF or host checks.
   Confirm router port forwarding is off under both **Connection** and **Web UI**.
2. Under **Options → Downloads**, set **Default Save Path** to
   `/downloads/complete`. Enable the separate incomplete path and enter
   `/downloads/incomplete`. Save. Neither path is a Jellyfin library.
3. In **Categories**, add `movies` with save path `/downloads/complete/movies`
   and `tv` with `/downloads/complete/tv` as needed. For new transfers that
   should follow category paths, use **Automatic** torrent management. Do not
   switch existing jobs in bulk: changing category paths can move files.
4. **Optional connectivity test:** choose an official [Ubuntu torrent][ubuntu]
   if you have enough space and bandwidth. This transfers data and may upload
   to peers. Leave it uncategorized, verify the save location, then pause it.
   An ISO tests the client, not media importing. Never put it in a library.

**Checkpoint:** after signing back in, the paths persist and the client can
write to staging. Keep completed items until you have verified the import.
If you already have a client, make sure the manager can actually read the
same completed files at the same paths before connecting it.

## 3. Set up movies or TV

The [two library managers][managers] are independent. Complete this once for
each one you selected. Set up authentication first.

| Setting | Movies | TV |
| --- | --- | --- |
| Browser port | `7878` | `8989` |
| Root folder | `/media/movies` | `/media/tv` |
| Download client category | `movies` | `tv` |
| Expected completed path | `/downloads/complete/movies` | `/downloads/complete/tv` |

For imports, first make sure the corresponding completed folder exists
under `~/homeserver/downloads/complete` on the server. Add `RADARR_IMPORT=yes`
or `SONARR_IMPORT=yes` to `~/.config/homeserver/services.conf`, run `apply`
and restart the affected manager with `exec ID restart`. Without this choice
the manager sees its library only. On the private network use `qbittorrent`
and port `8180` (or your `PORT_QBITTORRENT` override).

1. In **Settings → Media Management → Root Folders**, add the corresponding
   library root. Leave bulk rename and library import alone until you review
   the proposed changes. For an existing collection, try **Library Import**
   with one correctly matched title, monitoring and automatic search off.
2. Choose a quality profile appropriate to your storage and players. For TV,
   decide which seasons to monitor rather than selecting every episode.
3. If using a client, go to **Settings → Download Clients → Add**, select
   its type and enter the internal host, Web UI port, credentials and category
   from the table. Use **Test**, then **Save**. Repeat with a distinct category
   in the other manager. The client never needs write access to the library.
4. Check **Completed Download Handling**. Leave automatic removal off. For the
   read-only source mounts, use copy imports; disable hardlinks for
   this first test. If the app requires a move or a writable source, stop
   and report the mismatch rather than granting access to the whole disk.

**Checkpoint:** a passing client test proves API access. It does not prove
the manager can read a completed file. Check [one import](#6-verify-one-import)
before enabling ongoing automation.

## 4. Connect the indexer manager

1. Open the [indexer manager][indexers] on port `9696`. Configure authentication.
   Under **Indexers → Add**, enter a source you are authorized to use. Test it
   before saving. Skip this step if you only organize existing files.
2. In **Settings → Apps → Add**, choose the installed movie or TV manager.
   Enter two URLs: the indexer manager address **as the library manager sees
   it**, and the library manager address **as the indexer manager sees it**.
   Include the scheme, internal port and any configured base path.
3. Obtain the destination manager's API key from **Settings → General** and
   enter it privately in the app connection. Start with **Add and Remove
   Only** after reviewing existing entries. Full Sync can overwrite local
   changes. Use **Test**, save, then sync to that one manager.
4. Open **Settings → Indexers** in the receiving manager. Confirm the expected
   entry arrived and passes its own test. Repeat for the other app if needed.

**Checkpoint:** a successful source test and a successful app sync are
different results. If entries are missing, check category support, tags and
both URL directions before changing credentials.

## 5. Set up Seerr with approval

Seerr is the successor to Jellyseerr. For an existing installation, read the
[migration guide][migration] and back up its state before considering a change.

1. Open port `5055`. As the owner, select Jellyfin, supply its reachable
   private address and sign in. Choose the libraries to synchronize. Confirm a
   title from step 1 appears as available.
2. In **Settings → Services**, add only the managers you use. Supply each
   internal address and API key, test connectivity, choose the correct root
   folder and quality profile, and complete the required availability fields.
   Mark a default server for each media type you intend to send. Leave
   automatic search off during setup.
3. In **Settings → Users**, review default permissions **before** inviting
   anyone. Disable automatic first-time sign-in for uninvited media users.
   Give a test user permission to request only the intended type. Keep
   auto-approval, request management and administrator rights off.
4. As that user, request an authorized test title. Confirm it stays pending
   and no job starts. Decline it and check the manager queue. Only if you
   intend to send a request, approve a separate test and verify the correct
   manager receives it. Approval can trigger downstream activity.

See Seerr's [service settings][services] and [user settings][users]. A pending
request, a manager entry, a completed download and playable media are four
different states.

## 6. Verify one import

Use a small, correctly named public-domain movie or episode you already have.
Keep a separate original. Allow enough room for both source and library copy.

1. Put a test copy inside the matching completed category folder on the host,
   for example `~/homeserver/downloads/complete/movies/`. Confirm the manager
   sees it under `/downloads/complete/movies/`.
2. Use the manager's manual import preview. Check title, year or episode,
   quality and destination. Choose **Copy** if offered; cancel if it proposes
   deleting, moving or overwriting anything unexpectedly.
3. Verify the source is intact, the destination file is complete and the new
   item plays in Jellyfin after a library scan. Check Seerr after a library sync.
4. This proves the file path, not the automatic handoff. For an authorized
   manager-initiated transfer, also check the category in the client, the
   exact completed path, **Activity → Queue** and the manager's import history.

| Symptom | Check first |
| --- | --- |
| Browser works, app test fails | Check internal DNS name and port, not the laptop tunnel. A loopback-only Jellyfin listener may be unreachable from a container. |
| Transfer finished, nothing imported | Compare the category and reported path exactly. Confirm the item is tracked by the right manager. |
| Permission denied or disk full | Check the intended drive is mounted, source readable and library writable by the mapped user. Check free space for a copy. Do not recursively change permissions. |
| Request approved, no job | Check the default manager, required profile, search policy and integration tests. Do not enable automatic approval as a workaround. |
| Import succeeded, title missing | Check the Jellyfin library path and file naming, then scan the affected library. |

## 7. Set up Bazarr for subtitles

1. Set `BAZARR_LIBRARIES` to `movies`, `tv` or `both` in
   `~/.config/homeserver/services.conf` (default `none`). Run `apply` and
   `exec bazarr restart` after changing it. Bazarr needs
   write access there to save subtitles alongside videos. It does not need downloads.
2. Open port `6767` through the tunnel described above. Sign in as `admin`
   using the password chosen at the terminal.
   Connect at least one manager. For local companions use `radarr:7878`
   or `sonarr:8989` and test each connection. Enter API keys only in the private UI.
3. Confirm `/media/movies` and `/media/tv` match the selected managers' paths.
   Choose a subtitle provider and language profile. Leave bulk searches and
   replacement of existing subtitles off.
4. Try one title missing subtitles. Check free space, verify the new file
   beside the video and select the language during Jellyfin playback.
   Removing Bazarr should leave these files in place.

## Walkthrough and sources

TechHut's [video][video] and [companion guide][guide] explain the workflow.
Jump to [folders and permissions](https://youtu.be/twJDyoj0tDc?t=237),
[download client](https://youtu.be/twJDyoj0tDc?t=719),
[indexers](https://youtu.be/twJDyoj0tDc?t=995),
[library managers](https://youtu.be/twJDyoj0tDc?t=1172) or
[requests](https://youtu.be/twJDyoj0tDc?t=1589).
The video uses Compose, a shared `/data` tree and VPN routing. Use the
installer's narrower mounts, addresses and ports here. The video's network
and VPN tests do not establish protection for this design.

The [proposal review][review] links the exact client options and upstream
manager quick starts. Before release, verify labels and paths on the pinned
images and add redacted screenshots of the category, connection and approval
screens. Link each app's Next steps and wiki manual to its section.

[client]: https://github.com/stingrayzboy/dominara/issues/76
[managers]: https://github.com/stingrayzboy/dominara/issues/77
[indexers]: https://github.com/stingrayzboy/dominara/issues/78
[review]: https://github.com/stingrayzboy/dominara/pull/110
[movies]: https://jellyfin.org/docs/general/server/media/movies/
[shows]: https://jellyfin.org/docs/general/server/media/shows/
[ubuntu]: https://ubuntu.com/download/alternative-downloads
[migration]: https://docs.seerr.dev/migration-guide/
[services]: https://docs.seerr.dev/using-seerr/settings/services/
[users]: https://docs.seerr.dev/using-seerr/settings/users/
[video]: https://youtu.be/twJDyoj0tDc
[guide]: https://github.com/TechHutTV/homelab/tree/main/media
