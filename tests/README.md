# Tests

## Safety checks

The [safety contract](../docs/contracts/safety.md) lists the required
passing tests for each invariant. The full runner compares those names
with actual results; targeted runs check only the areas requested.
`bash tests/local-ci.sh safety` exercises the repository policy against
synthetic staged credentials, malformed image references and missing evidence.
It also discovers every `modules/*/module.conf` and checks the adjacent
guide, root link, required sections and named test suites against the
[module guide format](../skills/module-development/SKILL.md).
Both GitHub Actions and local CI run the suite inside the same unprivileged
Ubuntu 26.04 image with the network disabled and no host mounts.

The slower [integration workflow](../.github/workflows/integration.yml) runs
separately on a disposable Ubuntu 26.04 GitHub-hosted VM. It uses the
ephemeral runner's rootless account, the installed Podman Quadlet generator
and that account's systemd manager. It installs, updates and removes a synthetic media module with real
BusyBox containers, checks an expected failed unit start, then runs the backup,
verification and restore commands against a synthetic Restic repository on a
temporary `tmpfs`. It has no production mounts, credentials or persistent user
data. The workflow stops its temporary user manager and unmounts the backup
filesystem even when a check fails.

## Optional media apps

`media-network`, `qbittorrent`, `radarr`, `sonarr`, `prowlarr`, `bazarr`
and `jellyseerr` exercise opt-in selection, storage, exposure, setup and
removal using the sandbox runner. `wizard` and `homepage` cover discovery.
`shared-storage` exercises storage preflight refusals for missing mounts,
wrong ownership, read-only storage, symlinked paths and a missing enabled
completed-download category. The Radarr suite also checks borrowed-library
retention in both removal orders.

For a separate integration run, use a disposable Linux VM as a regular
rootless Podman user. Cache the exact `Image=` references from the six
companion Quadlets and Jellyfin first. Run:

```bash
python3 tests/media-integration.py --disposable-vm
```

The harness uses a temporary directory, a randomly named internal network
and no published ports. For a metadata lookup it briefly attaches Radarr to a
second temporary egress network, then disconnects it before import. It runs
the app health commands, authenticates the managers against the client using
their connection-test endpoints, and queues a synthetic Star Wars fixture
through Radarr's native manual-import API in copy mode. It verifies the source
remains, content matches, the copy has the rootless host UID/GID, and Jellyfin
FFmpeg can decode it. It also checks that the separate bind mounts reject
hardlinks and exercises copy fallback across distinct filesystems in a small
container. The cross-filesystem fallback is a filesystem-level test, not a
Radarr or Sonarr import. Sonarr's native import is not covered. Complete the
[remaining acceptance checks](../docs/MEDIA_AUTOMATION_PROPOSAL.md#delivery-and-acceptance)
on a booted disposable Ubuntu Server before removing the Preview label.

Use a throwaway Linux VM for the commands below. When one isn't available,
use [local Podman CI](#local-ci-on-macos-podman) for all unit tests.

```bash
tests/run.sh                  # everything
tests/run.sh secrets backup   # only tests/secrets.test.sh and tests/backup.test.sh
tests/run.sh -v               # also show each test's output (default: only failures are shown)
tests/run.sh -j 4 --timing    # show file times and tests taking at least two seconds
```

Most tests need **Linux** (the scripts use GNU tools, `systemd` and `/sys`). On another system those tests print `SKIP`; the checks that
read the repository itself still run. GitHub Actions runs the full suite on every pull request (`.github/workflows/tests.yml`).

## Local CI on macOS (Podman)

Use a dedicated disposable Linux machine. With Podman installed, from the repository root:

```bash
podman machine init --cpus 4 --memory 4096 --disk-size 20 --volume '' --now local-ci
bash tests/local-ci.sh                 # full suite, four workers
bash tests/local-ci.sh -v secrets      # any tests/run.sh arguments
podman machine stop local-ci           # when finished
podman machine start local-ci          # next session
```

The build downloads Ubuntu 26.04 and test tools, then reuses cached layers.
Each run sends the current commit's history and tracked working-tree changes
to a new offline, non-root container. Stage new files to include them. The
checkout is private to the container and disappears on exit. The runner
returns the test command's exit status.

This uses Ubuntu 26.04 userspace on the Podman machine's kernel. GitHub Actions
uses Ubuntu 26.04 for the integration lane. Use a booted Ubuntu Server VM for real installer, reboot,
systemd and service integration checks.

### Pre-commit hook

After setting up `local-ci`, enable the tracked hook once per clone. If you
already use custom hooks, integrate `.githooks/pre-commit` into your existing
hook instead of replacing your hooks path.

```bash
git config --local core.hooksPath .githooks
```

Every `git commit` on branches containing the hook runs the full suite,
including documentation-only commits. It tests the index Git is committing,
including partially staged files. Unstaged edits stay out of the test checkout.
Before starting Podman, the hook checks that the staged Docker build in
`.github/workflows/tests.yml` explicitly selects `tests/ci/Containerfile`
with context `tests/ci` and that the build inputs are tracked. Docker defaults
to `Dockerfile`, even when the same build works locally with Podman.
Run `bash .githooks/pre-commit` to reproduce both checks without committing.

Failed tests or an unavailable runner block the commit. If the machine is
stopped, run `podman machine start local-ci`, then retry the commit.
GitHub Actions still checks pushed changes independently.

## Disposable Ubuntu integration checks

`tests/integration/run.sh` needs a disposable Ubuntu 26.04 VM, an active
rootless `systemd --user` manager, Podman with its Quadlet generator, and
Restic. Run it only as a dedicated disposable account with an empty
`~/homeserver`, `~/homelab`, `~/backup-dumps`, `~/backup-host` and user
Quadlet directory. The backup target must be a temporary `tmpfs` mounted for
this test and contain `.homeserver-backup`; the script refuses any other
filesystem. The GitHub workflow creates and removes both isolation boundaries.

Example on a throwaway Ubuntu VM:

```bash
sudo apt-get install podman restic fuse-overlayfs slirp4netns uidmap
sudo mkdir -p /mnt/dominara-integration
sudo mount -t tmpfs -o size=512m tmpfs /mnt/dominara-integration
sudo chown "$USER:$USER" /mnt/dominara-integration
touch /mnt/dominara-integration/.homeserver-backup
BACKUP_MOUNT=/mnt/dominara-integration tests/integration/run.sh
sudo umount /mnt/dominara-integration
```

The harness validates the repository's tracked Quadlets with the installed
generator, then exercises module install/update/remove through the real
`module.sh` and `bootstrap.sh` entry points. Its backup portion uses synthetic
files and database dump output, but real Restic encryption, repository checks,
restore and failure handling. It does not require a database service or use
any files from another account.

## How a test works

* Each `tests/*.test.sh` defines functions named `test_*` and ends with `run_tests "$@"`.
* Every test runs in its **own sandbox**: a fresh temporary `HOME` and a `bin/` folder first on `PATH`.
* The scripts under test run **for real**. What is pretend is the machine around them: `podman`, `sudo`, `systemctl`, `ssh`, `rsync`,
  `restic`, `lspci` and the like are small stand-ins ("stubs", see `stub` in `lib.sh`) that **log each call** and answer from the test.
  A test can then say "`systemctl --user restart jellyfin.service` was asked for" without a server.
* Tests never touch the real server, the network or `/etc`, and they never contain a password.
* A prompt that needs a person (`setup-secrets.sh`) is driven through a real pseudo-terminal by `pty_run.py`.

## What is covered

| File | What it checks |
|---|---|
| `integration/run.sh` | On a disposable Ubuntu host, the installed Quadlet generator against tracked units, real rootless systemd start/update/remove for a synthetic module, a failed container-unit start, and synthetic Restic backup, full check, byte-for-byte restore and failed-snapshot handling on tmpfs. |
| `network-discovery.test.sh` | Simulated macOS and Windows neighbor tables and SSH responses, menu input with downloaded source on stdin, and per-network files for saved devices. |
| `static.test.sh` | the repository itself: syntax, executable bits, pinned images, unit names/networks/dependencies, `check.sh` counts match the units, secrets and the download stack stay out of git, manifests point at real files, JSON/XML, the Kodi sudoers rule allows nothing but two console switches, markdown links |
| `homepage.test.sh` | Service discovery with loopback HTTP fixtures, installed port and exposure overrides, unavailable apps, port conflicts and scoped removal. Socket activation on a booted host requires a separate VM check. |
| `secrets.test.sh` | `setup-secrets.sh`: files created private, pairs agree, never overwritten, nothing printed without a terminal, every prompt rule |
| `check.test.sh` | `check.sh`: selected and optional service inventory, missing/stopped/unhealthy required containers, unexpected containers, intentionally disabled services, and service-specific HTTP readiness checks |
| `config.test.sh` | the settings loader (`lib/config.sh`) and `scripts/config.sh`: every line form and type, precedence of the four layers, injection attempts that must run nothing, CRLF/BOM/long lines, secret-looking names, Bash 3.2 safety, and that every default equals the value the scripts used before |
| `render.test.sh` | `render-units.sh`: no drop-in with the default settings, reset-then-set for limits, web ports, exposure and the auto-update label (the other published ports kept), timer schedules (and that they sort after the tracked one), the Prometheus retention flag, the two monitoring files filled in from the settings, only generated files touched, refusals, the services a service pulls in, and (when the machine has Podman 5) the real Quadlet generator merging the result into one limit |
| `modules.test.sh`, `module.test.sh` | the module manifests (valid, wired to real units, one module per unit, the default install is exactly what is in `quadlet/`), what is installed in every starting state (clean, built the README way, partial, stopped, package only), MCP through the normal add/remove path, receipts (what they hold, idempotent, never a secret), adoption, and `select` (including the wizard's own settings layer) |
| `lifecycle.test.sh` | `module.sh remove`, `install` and `repair` and `lib/lifecycle.sh`, with a Podman that keeps state: the plan and `--dry-run`, keep-data and delete-data, the typed confirmation, shared images and networks, older layers, links and mount points never crossed, a copy first, dependents refused, removing everything and forgetting the record, an interrupted removal finished by running it again, and asking a person at a terminal |
| `tui.test.sh` | `lib/tui.sh`: colour, Unicode and emoji decisions, widths (an emoji is two columns), wrapping, boxes that are exactly as wide as the window, the number-key list, choose, yes/no, ask, hidden passwords (never echoed), progress; and through a real pseudo-terminal the arrow keys, space, enter, `b`, `q`, `?`, Ctrl-C (exit 130, cursor shown, "Nothing was changed") and colours only on a colour terminal |
| `tailscale.test.sh` | remote access: the installer (package source, install, sign-in with a QR code, never a key or a risky flag, safe to repeat, says so when the phone never approves, refuses root) and the removal in its fixed order (sign out, turn off, remove the package; refuses to cut your own Tailscale connection; hands services back to the home network; never edits your own settings file; leaves a pre-existing package alone; the last step is told to you), with a `tailscale` that keeps state |
| `install.test.sh` | `install.sh` finds the latest GitHub release or uses `--version`, verifies pinned Ed25519 signatures and signed expiry before extraction, and refuses missing, tampered, untrusted, expired or checksum-mismatched assets. Disposable signing keys and `file://` fixtures also cover user checksums, refusal to run as root, install ownership, upgrades that keep settings and data, command linking, and the wizard terminal handoff. |
| `upgrade.test.sh` | `dominara update` and `upgrade`: release refresh and APT index order, app update recommendations, package simulation, Dominara-pinned image comparisons (including Immich 3.4.2 to 3.4.3 despite upstream v4), SSH deferral for host packages, forward image eligibility, decline and dry-run no-write behavior, image pre-pulls, unit backups, scoped restarts and health verification. |
| `nextsteps.test.sh` | the "Your turn" list: each live check done, not done and not answering, nothing guessed for what cannot be checked, the address and ports filled in, only installed modules listed, the saved plain-text file (no colour codes), the QR code and its hint, the list at the end of an install, and static checks on every `next-steps.txt` (title, a step, real placeholders, no password or address) |
| `wizard.test.sh` | `brand.conf`; the `dominara` command and its link; the screens on a pretend machine and a saved one (status, the wizard stopping when the hardware refuses, a dry run, saying no, choosing nothing, installing, hardware decisions written to the wizard's own layer, add, remove keeping or deleting data, repair); and the way into the databases (shell, dump, reset-password for Immich and Nextcloud, keeping credentials out of output, process arguments and SQL statement logs, private staged credentials, atomic env promotion, retry after database/configuration/promotion/restart/health failures, serialized concurrent rotations, and Nextcloud's `config.php`) |
| `probe.test.sh` | the hardware probe and rules against saved machines (`tests/fixtures/machines/*`: the owner's build before and after the low-power encoder, a port clash, a small VM, AMD, NVIDIA, two graphics chips, a Wi-Fi laptop, a Raspberry Pi, an old PC, an unsupported processor): every fact, every decision with its level and effect, the exit code on `refuse`, our own ports not counted as a clash, nothing changed and no sudo |
| `mcp-observe.test.sh` | optional stdio adapter, shared diagnostics contract, MCP authorization, audit and resource boundaries, plus the offline agent-readiness evaluator: manifest allowlisting, source JSON contracts, hardware acceleration visibility, GPU textfile freshness, monitoring states, backup freshness, evidence references, redaction, operation-bound approvals, expiry, replay, principal/session binding, precondition checks, bounded tool arguments and child deadlines, concurrency, launcher resource limits, bound PLAN fingerprints, private rotated hash-chained audit records, audit-failure refusal, verified execution policy, benchmark scoring, and hard failure on synthetic secret leaks or forbidden actions; no MCP dependency required |
| `ai.test.sh` | whether a computer suits AI (`lib/ai.sh`, `probe.sh --ai`), on saved machines (the `ai-*` ones are simulated): the new facts (total and currently available RAM, NVIDIA total/free VRAM from the same card, case kind and upgrade slots, `unknown` when facts cannot be read), every verdict, what to buy first and in what order, and above all that it never refuses, never drops a module and always says you may still install |
| `ai-platform.test.sh` | Local AI: the multi-model pinned catalog (integrity, listing, selection, unknown IDs), live Ollama and Hugging Face listing parsers, live Ollama/Hugging Face install resolution and approval with command stubs (including a file whose name is unsafe for a URL), model approval, `use` switching, active-model recording, checksum failure and import flow; the NVIDIA drop-in refusing file and directory symlinks; the `ai-config` endpoint serving the active model's OpenCode config (named from the catalog, selected as the default, 32k context, thinking disabled), rejecting invalid `Host` headers and answering health checks. |
| `exec.test.sh` | `scripts/exec.sh` and `scripts/ai-server.sh`: a module runs its own command, an unknown module or command is refused, a module without commands says so, and the help names them including live list and install |
| `system.test.sh` | the system modules (shared folders, web console, TV box, backups) through `module.sh remove` and `install`, with a pretend root for `/etc` and `/usr/local` and a `sudo`, `apt-get`, `userdel` and `systemctl` that log what they are asked: only added packages go, a package another module needs stays, settings and accounts kept unless the data is deleted, the backup password and drive never touched, installers recorded and never run for real |
| `module.test.sh` | module discovery and receipts, plus lifecycle lock contention, recovery after signals and simulated process death, retrying a partially completed multi-module removal with its original target set, journaling system-module installation before the installer runs, and refusal of a different operation while recovery is pending |
| `bootstrap.test.sh` | `bootstrap.sh`: folders, units, configs, address detection, idempotence; the storage check runs first and a failure stops everything; the weekly auto-update timer is installed and switched on |
| `preflight.test.sh` | `preflight.sh` against pretend disks: unassigned LVM space, an unpartitioned tail, a filesystem smaller than its volume, read-only, low space, unmounted fstab drives, dangling links |
| `deploy.test.sh` | `deploy.sh`: dry run, staged previous and intended deployment manifests, per-step failure reporting, guarded rollback, refusal of unmanaged edits, interrupted rollback retry, preservation of overrides and application data, optional units and server-side secrets |
| `drift.test.sh` | `drift.sh`: what counts as drift, optional files, secret masking |
| `backup.test.sh` | `backup.sh`: dumps, failure statuses, heat guard, upgrade wait, metrics |
| `restore.test.sh` | `restore.sh`: never overwrites live data, dump checks, the confirmation and the order of a database load |
| `verify.test.sh` | `verify.sh`: restore sampling and byte-for-byte comparison |
| `snapshot.test.sh` | `host-snapshot.sh`: archives, permissions, stamp |
| `restore-server.test.sh` | `restore-server.sh`: plan changes nothing; disaster vs clone identity; `--apply` under a sandbox root |
| `setup-backup.test.sh`, `setup-kodi.test.sh` | the one-time setup scripts: refusals, what gets installed where |
| `kodi-host.test.sh` | the three `/bin/sh` boot scripts of the TV box |
| `gpu-metrics.test.sh` | `gpu-metrics.sh` against a pretend `/sys` |

## Known gaps (honest list)

* Anything that needs a real disk or root cannot run in CI: partitioning in `setup-backup.sh`, `mkfs`, the real `sudo`, and a live
  `systemd`. Those paths are tested up to the point where the script asks the system to act.
* `bootstrap.sh --start` (pulling images and starting services) and the live-mode linger check only run on a real server.
* The Kodi X server, audio and remote behaviour are hardware checks: see `docs/KODI_HARDWARE_CHECKS.md`.
* Line coverage is approximate. `bash tests/run.sh --coverage` (or `--coverage-lines` to list the lines that never ran) traces executed lines using Bash's `set -x` and `tests/cov-init.sh`. `tests/coverage.sh` reports per-script coverage. The counts are estimates; operations that need a real disk or installed services still need a disposable VM.

## Adding a test

Add a `test_<what_it_promises>` function to the right file. Prefer asserting an outcome (a file, an exit code, a logged call) over
matching exact wording. When a bug is found, add the test that would have caught it first.
