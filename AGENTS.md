# AGENTS.md

Instructions for AI coding agents (Claude Code, Cursor, Codex, Copilot, OpenCode and others) helping a
person **build, change or troubleshoot this home server**. Humans: start with [`README.md`](README.md).

## What this repo is

Config, scripts and a guide for a home server on a used mini PC: Jellyfin, Immich, Nextcloud, Samba,
Prometheus, Grafana, an optional local AI server and more, run as **rootless Podman containers described
by Quadlet files** on Ubuntu Server. The repo is the source of truth for the containers. The person's
data is **not** in it.

**Be honest about its limits.** The backup is one copy on a USB drive in the same room (no offsite copy),
and it only counts once the weekly restore test has passed. The steps have been run on clean VMs (the
second time by a fresh agent following only this file and the README), not on every kind of hardware:
AMD graphics, Intel Arc and ARM are untested. Don't tell the user something is tested when it isn't.

## The non-negotiables

These come before speed, elegance or "it would be nicer if".

0. **Do only what the person chose.** The modules a person selects are the whole of what dominara may
   do: it installs, enables, starts, changes or leaves running nothing that a selected module does not
   need, and it never makes a change to the machine (a package, a service, a timer, an account, a
   permission, a setting) that the person has not asked for. A convenience (a QR-code tool, Jellyfin
   updating itself) is **offered**, with the safe answer as the default, never done silently. The
   review screen shows what will be added before the person says yes.
1. **Read first, then change.** Start with read-only commands. Say what you intend to do, and wait for
   a yes before anything that changes the system.
2. **Know which machine you are on.** The Mac, the test VM and the real server are different machines.
   Run `hostname` before acting; never run a server command on the Mac or the reverse.
3. **Ask before anything destructive or hard to reverse:** partitioning or formatting disks, editing
   `/etc/fstab`, `rm -rf` under `~/homeserver` or `~/homelab` (that is the person's data), Podman prune or
   `rm -f` on a database container, `apt full-upgrade`, reboots, taking services down, or changing Samba,
   SSH or firewall settings in a way that could lock the person out.
4. **Secrets never leave the server or enter git.**
   - Real `*.env` files are git-ignored; only `env/*.env.example` is tracked, with `CHANGE_ME` values.
   - Never print, echo or paste a generated password into the chat, a commit or a log. Never put a
     secret on a command line (it shows in `ps` and history).
   - `scripts/setup-secrets.sh --generate` is safe: with no terminal it keeps generated passwords out of its output.
   - If the person pastes a password into the chat, don't repeat or save it; suggest changing it.
   - Prefer SSH keys. Ask the person to run `ssh-copy-id` themselves.
5. **One change at a time, then verify.** "The container started" is not success; check the feature.
6. **Stay on the user's own network.** Don't scan or probe machines that aren't theirs. Don't open
   router ports; remote access goes through Tailscale.
7. **Commits:** short imperative subject, a body explaining *why*, the human as the only author. This
   repo's convention is no AI co-author or "generated with" trailers. Don't bypass hooks.
8. **Storage first.** Before any install step `scripts/preflight.sh` must pass: all of the disk usable,
   every drive in `/etc/fstab` mounted, enough free space.

The long versions are in [`CONTRIBUTING.md`](CONTRIBUTING.md) and
[`docs/PROJECT_CONTEXT.md`](docs/PROJECT_CONTEXT.md) (section 12). If this file and the code disagree,
the code wins; fix this file.

## How the code fits together

```text
scripts/dominara          the one command (status, add, remove, repair, exec, apply, db, probe, module)
  lib/wizard.sh           the screens: ask and show, never act
scripts/module.sh        the engine: select, install, repair, remove, status, adopt, receipts
  lib/modules.sh         read manifests; what is installed
  lib/lifecycle.sh       removal (the riskiest code in the repo)
scripts/bootstrap.sh     apply: folders, owners, configs, units, secrets, start
  lib/config.sh          read the settings, never source them
  lib/render.sh          settings -> generated drop-ins
quadlet/*.container      the units systemd runs through Podman
modules/<id>/            one folder per capability
```

- **A module is a folder.** `modules/<id>/module.conf` says what it owns: units, folders, secrets,
  ports, data paths (kept on removal), config paths (always removed), shared data, how to detect it, and
  for system modules the installer, packages, root-owned files, accounts and what must never be deleted.
  `next-steps.txt` is what only a person can do afterwards. Adding a service means adding a folder.
- **A unit belongs to exactly one module.** `REQUIRES=` pulls another module in (the TV box needs media).
  `bootstrap.sh` installs only the chosen modules' units. `ai-server` owns the `ai-runtime` unit; a
  legacy name is kept on purpose where renaming would orphan an installed container.
- **Receipts are the boundary of removal.** `~/.config/homeserver/receipts/<id>.receipt` records what was
  installed. Removal touches only what a manifest or receipt names, keeps data by default, and refuses a
  module another installed module needs. An interrupted removal is finished by running it again.
- **Settings are data, never code.** `config/<group>.example.conf` is both the defaults and the schema;
  files are parsed, never sourced. Layers, later winning: defaults < wizard < machine
  (`~/.config/homeserver`) < checkout (`config/local`, not committed) < environment.
  `scripts/render-units.sh` writes a marked drop-in next to a unit only when a setting differs from git.
- **The screens never act.** Every action goes through the tested engine (`module.sh`, `probe.sh`,
  `db.sh`), so a new screen is thin and the risky code is tested once.
- **The product and command are named in `brand.conf` only.** Scripts and screens read
  `HS_BRAND_NAME` and `HS_BRAND_COMMAND`; don't hard-code the name in new code.
- **Databases are entered through `dominara db`** (`shell`, `dump`, `reset-password`), never by editing a
  password file. A reset changes the database and every file that holds a copy (Nextcloud's own
  `config.php` and admin login too) and passes the password on standard input only.
- **Two environments.** This checkout may be on the Mac; the server is Ubuntu. Scripts that run on the
  Mac (`install.sh`, `deploy.sh`, `drift.sh`, `lib/config.sh`, `lib/render.sh` and friends) must stay
  compatible with the Bash 3.2 that macOS ships.

## Where things live

| Area | Start at | What matters |
| --- | --- | --- |
| The command and screens | `scripts/dominara`, `scripts/wizard.sh`, `lib/wizard.sh`, `lib/tui.sh` | The dispatcher, the screens, and the terminal library (boxes, colours, prompts, with fallbacks for `NO_COLOR`, pipes and non-UTF-8 terminals) |
| Module engine | `scripts/module.sh`, `lib/modules.sh`, `lib/lifecycle.sh` | Selection (`select`), install/repair/remove, receipts, adoption. Removal is the code that deletes things: change it with great care |
| Settings | `config/*.example.conf`, `lib/config.sh`, `lib/render.sh`, `scripts/render-units.sh`, `scripts/config.sh` | Defaults and schema in `config/`; `config.sh show\|check\|get` to inspect; `dominara apply` to make changes reach the units |
| Units and services | `quadlet/*.container`, `quadlet/*.network`, `modules/`, `optional/` | One unit per container. Edit the tracked units; never edit a generated drop-in (it carries a marker). Optional services deploy only if named in the local `optional/enabled` |
| Hardware probe | `lib/probe.sh`, `scripts/probe.sh`, `tests/fixtures/machines/` | Read-only, no root, never guesses ("unknown" instead). `--facts`, `--decide`, `--report`, `--ai`. A new rule always needs a new fixture |
| Remote access | `scripts/setup-tailscale.sh`, `lib/lifecycle.sh` (`_lc_remote_before`, `_lc_remote_after`) | Sign-in is with the person's phone; no key is stored. Removal refuses to cut your own connection, signs out, turns off, hands services back to the home network, removes the package, and tells the person to delete the machine from their Tailscale admin page |
| AI | `modules/ai-server/`, `modules/ai-client/`, `quadlet/ai-*.container`, `scripts/ai-*.sh`, `docs/AI_PLATFORM.md` | See "AI" below |
| Apply, checks, drift | `scripts/bootstrap.sh`, `scripts/check.sh`, `scripts/preflight.sh`, `scripts/deploy.sh`, `scripts/drift.sh` | Bootstrap is the converge step; preflight is the storage gate; deploy pushes to `HOMESERVER`; drift compares the server with git |
| Backups and monitoring | `backup/`, `monitoring/`, `host/`, `systemd-user/` | restic to a USB drive with a weekly restore test; Prometheus/Grafana/Loki configs and dashboards; Samba, SMART and Kodi examples; timers |
| Distribution | `install.sh`, `scripts/make-release.sh`, `VERSION` | `install.sh` installs the latest GitHub release, verifies its checksum when one is published, and starts the wizard. `make-release.sh` builds but never publishes |
| Docs | `docs/` | `PROJECT_CONTEXT.md` (the long why), `WIZARD_PLAN.md` (wizard design), `PLATFORM_PLAN.md` (settings design), `RUNBOOK.md` (rebuild/update/rollback), `HARDWARE_ACCELERATION.md`, `KODI_*.md`, `AI_PLATFORM.md` |
| Tests | `tests/` | `tests/README.md` says what each file covers |

## Common tasks

### Add a container service (a new module)

1. `modules/<name>/module.conf`: `KIND="container"`, `UNITS="<unit>"`, `REQUIRES=""`, `RAM_MB`,
   `DISK_MB`, `DISK_NOTE`, `GPU`, `PORTS` (setting names, not numbers), `FOLDERS`, `SECRETS`,
   `DATA_PATHS`, `CONFIG_PATHS`, `SHARED_WITH`.
2. `quadlet/<unit>.container`, copied from an existing one. Keep: a pinned `Image=` tag (never `:latest`
   for anything with a database), `ContainerName=`, the right `Network=`, bind mounts ending in `:Z`,
   `EnvironmentFile=` for secrets, a `HealthCmd=` with interval/timeout/retries/start period, and
   `Restart=always` with `RestartSec=` and a generous `TimeoutStartSec=`.
3. `quadlet/<unit>.network` if it needs one; add the port/exposure settings to `config/network.example.conf`
   and wire them in `lib/render.sh`.
4. `env/<name>.env.example` if it has secrets, and a group in `scripts/setup-secrets.sh`.
5. `modules/<name>/next-steps.txt` (TITLE, URL, WHY, STEP; `{ADDRESS}` and `{PORT_NAME}` are filled in).
6. Tests: a manifest test, a lifecycle case if it differs, and `tests/README.md` row. A new hardware rule
   needs a new fixture in `tests/fixtures/machines/`.

**Before pinning an image or adding a health check:**
- Registry order: `quay.io`, then the project's own `ghcr.io`, then `docker.io` only when nothing else
  publishes it. Before switching registries confirm it is the same image (the `linux/amd64` digest matches).
- Confirm the tag exists.
- Test the health command in the running container first (`podman exec <name> <command>`). Not every
  image has `curl` or `wget`.

### Validate Quadlet files before installing them (read-only)

```bash
D=$(mktemp -d); cp quadlet/* "$D"/
QUADLET_UNIT_DIRS="$D" /usr/lib/systemd/system-generators/podman-system-generator -dryrun -user 2>&1 \
  | grep -a -i -E 'warn|error|invalid|unsupported' || echo "no problems found"
rm -rf "$D"
```

Use `grep -a`: the output contains bytes grep treats as binary. Limits: it reads only top-level files, so
it ignores `*.d` drop-ins, and it does not flag a bad key in `[Install]`. Nothing is installed or restarted.

### Update an image

1. Read the release notes (Immich and Nextcloud migrate their databases; Nextcloud goes one major version at a time).
2. Make sure there is a backup you can restore. If not, say so and stop.
3. Change the tag in `quadlet/`, validate (above), commit, deploy, watch `podman ps` until healthy.
4. Roll back by reverting the commit and redeploying. A database that already migrated cannot go back: restore the backup.

### Diagnose an unhealthy or crashing container

```bash
podman ps -a --format '{{.Names}}\t{{.Status}}'
podman inspect <name> --format '{{.State.Health.Status}}'
journalctl --user -u <name> -n 100 --no-pager
podman logs --tail 100 <name>
loginctl show-user $USER | grep Linger        # must be yes, or nothing starts after a reboot
```

`podman inspect` shows `RestartPolicy: no` for Quadlet containers. That is expected: systemd restarts them.

### Check for hand edits

`export HOMESERVER=<user>@<ip>; scripts/drift.sh` exits 1 when the server no longer matches git. It is
read-only and checks the units, hand-copied files, running images and pending restarts, secret files
(existence, mode 600, no `CHANGE_ME`; contents never read), the root-level SMART unit, Grafana dashboards
and data sources, and the backup. Diffs are masked. A pending restart after a deploy is real drift:
restart that unit. For a Grafana dashboard, edit `monitoring/grafana/make_performance_dashboard.py` and run
`scripts/install-grafana-provisioning.sh`; never fix it only in the browser (provisioned dashboards
cannot be saved there).

### Add or change a setting

Put it in the right `config/*.example.conf` with its type comment, read it in the script (never
`${SETTING:-default}` outside `lib/`), wire it into `lib/render.sh` if it must reach a unit, add it to
`tests/config.test.sh`'s defaults table and update the settings count there, then `dominara apply`.
`scripts/config.sh check` validates every file and names the file and line of a mistake.

### Run the tests

Use a throwaway Linux VM when available. **If there is no throwaway VM, run all
unit tests through the local Podman CI runner** (including targeted tests and
coverage). See [local CI setup](tests/README.md#local-ci-on-macos-podman).

```bash
bash tests/local-ci.sh                 # full suite, four workers
bash tests/local-ci.sh wizard          # same arguments as tests/run.sh
```

The runner includes tracked edits. Stage new files intended for the check-in
before testing. If the runner is unavailable, report the blocker. Never run
the suite directly on the Mac or a real server. Real installation, removal and
service checks still require a booted throwaway Ubuntu Server VM.

On the throwaway Linux VM:

```bash
tests/run.sh                 # everything (a few minutes)
tests/run.sh wizard          # one area: tests/wizard.test.sh
tests/run.sh -j 4            # four files at once
tests/run.sh --coverage      # approximate line coverage
```

Each test gets its own sandbox HOME and stand-ins for `podman`, `sudo`,
`systemctl`, `ssh`, `restic` and so on, so it never touches the real machine, network or `/etc`. Tests
point `HS_INSTALLERS` and `HS_LC_SYSROOT` at harmless copies, so they never run a real installer or read
the real `/etc`. After the suite passes, also run the change for real on the VM: every phase so far had a
bug the pretend machine could not see. When a bug is found, add the test that would have caught it first.
`bash -n` is safe anywhere.

## AI

Two opt-in modules, neither in the default service list:

| Module | Unit | What it is |
| --- | --- | --- |
| `ai-server` | `ai-runtime`, `ai-config` | Ollama, pinned by digest, serving the OpenAI-compatible API on **port 11434**. 32,768-token context, one request slot (two 32k slots spilled layers to CPU on an 8 GiB GPU; a second client waits), 30-minute keep-alive, `q8_0` KV cache with flash attention, and **no memory or CPU limit** on purpose. Its Podman network is `Internal=true` (no outbound access). `ai-config` serves the OpenCode config on port 11435 (no secret): the active model, named from `models.conf`, selected as the default, with `reasoning_effort: none` so Qwen3 does not hide short replies in thinking. |
| `ai-client` | `ai-client` | Open WebUI (pinned by digest), the chat page on port 8080. It talks to `AI_SERVER_URL` (default `http://host.containers.internal:11434`), so the server may be on this machine or another. Its data and conversations are under `~/homeserver/appdata/ai-client`; it has its own login. |

- The model API has **no login of its own**: anything that can reach 11434 can use or delete models. The
  network boundary (home LAN, or Tailscale) is the trust boundary, the API is HTTP and unencrypted, and
  the port must never be forwarded. `EXPOSE_AI_SERVER` and `EXPOSE_AI_CLIENT` decide who can reach them.
- Models come from the reviewed, pinned catalog in `modules/ai-server/models.conf`
  (`qwen3-4b-q4km`, `qwen3.5-9b-q4km`, `qwen3-8b-q4km`, `qwen2.5-coder-7b-instruct-q4km`) or from live
  public listings of Ollama library tags and Hugging Face GGUF repositories. `dominara exec ai-server list
  [QUERY] [--offline]` shows the catalog and, unless `--offline`, fetches live listings with `curl` and
  parses them with `scripts/ai-live.py`; failures are skipped without hiding the catalog. `install <model>`
  accepts a catalog ID, an Ollama tag (`name:tag`), or a Hugging Face `owner/repo[/FILE.gguf]`: it asks for
  confirmation at the terminal, downloads or pulls on the host (never from the runtime's internal network),
  verifies checksums where available, imports, and records the active model. `use <model-id>` switches among
  installed models. Ollama library pulls use a temporary host-side container running the pinned Ollama image
  with a local server; the runtime's own outbound network stays internal. `check` tests the active model, and
  `gpu enable|disable|status` manages NVIDIA CDI access. `dominara exec MODULE COMMAND` dispatches to
  `scripts/MODULE.sh`; `dominara apply` is `bootstrap.sh`. The active ID is in
  `~/homeserver/appdata/ai-config/code/active-model`, which `ai-config` reads per request so OpenCode's
  served config follows the active model.
- The GPU is opt-in and only after terminal confirmation: `scripts/ai-gpu.sh enable` writes an NVIDIA CDI
  drop-in. Never attach a GPU device automatically.
- Design, honest limits and hardware notes: [`docs/AI_PLATFORM.md`](docs/AI_PLATFORM.md).

## Things that are different on the owner's machines (never assume)

- **Disk name:** use the permanent name from `ls -l /dev/disk/by-id/`, never `sda` (letters swap when a USB
  drive is attached). NVMe drives are `/dev/nvme0n1` and `smartctl` then needs `-d nvme`, not `-d sat`.
  Check with `lsblk`.
- **Disk size:** Ubuntu's guided LVM layout leaves **about half the disk unallocated**. Run `sudo vgs`; if
  `VFree` is more than a few MB, `sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv` (online, no
  downtime). This is a mandatory gate, not advice: `scripts/preflight.sh` before anything else, and
  `bootstrap.sh` refuses to continue. Never pass `--skip-storage-check` unless the person says to.
- **GPU:** detect before acting (`lspci -nn | grep -i -E 'vga|3d|display'`, `ls -l /dev/dri`, `vainfo`,
  `nvidia-smi`). `bootstrap.sh` adds the Intel/AMD Jellyfin drop-in only when `/dev/dri/renderD128` exists;
  NVIDIA is never automatic. A GPU file on a machine without the device stops Jellyfin from starting.
  If it is unclear which GPU to use, ask.
- **Network:** the units use `10.89.0.0/24` and `10.89.1.0/24`. Change them if they clash with the LAN.
  Jellyfin's public address lives in the `10-local.conf` drop-in, not the unit.
- **User and paths:** units use `%h`, so they follow the user. Samba and the runbook use `<user>` and
  `YOUR_USER` placeholders.
- **Two machines:** a used HP EliteDesk mini PC (i5-8500T, 8 GB RAM, Intel graphics) and the gaming rig
  (Ryzen 7 5800X, 15 GB RAM, RTX 3060 Ti 8 GB VRAM). The AI hardware checks ran on the gaming rig; never
  infer the mini PC's AI results from that machine.

## Building or rebuilding the server

Follow [`README.md`](README.md), and do not start a phase until its check passes:

1. Ubuntu Server install: `lsb_release -d` shows an LTS, SSH works, `sudo vgs` shows almost no `VFree`.
2. Base packages and `enable-linger`: `scripts/preflight.sh` ends with "Storage is fully available"
   (mandatory before anything installs).
3. `dominara` (or `scripts/bootstrap.sh`): ends with `scripts/check.sh` printing "All good" (at the
   default settings 13 containers, 11 healthy; Loki and Alloy have no health check by design).
4. Optional hardware and features (GPU acceleration, Samba, disk health, backups, AI): each has its own
   check in the README or in the document named above.

## Mistakes already made (don't repeat them)

**Podman and Quadlet**

- **`podman exec` is not a test of a `HealthCmd`.** `exec` skips the shell step Quadlet adds, so nested
  quoting can pass there and fail as a real health check. Deploy to a test machine and read
  `podman inspect <name> --format '{{.State.Health.Status}}'`. Prefer commands with no quoting.
- **A bind-mounted folder you create is owned by "container root".** An image running as another user
  (Prometheus 65534, Grafana 472) cannot write to it: `podman unshare chown -R <uid>:<gid> <dir>`.
- **Files the containers own are invisible to your user.** `du`, `ls` and plain `restic` get "permission
  denied", and `du` reports **4 KB** for a folder it could not open. Measure and back up through `podman unshare`.
- **Quadlet drop-ins add to list settings.** Repeating `GroupAdd=`, `AddDevice=` or `Volume=` in a drop-in
  and the base unit makes Podman refuse to start. Keep machine-specific lines out of the tracked unit.
- **`Requires=` propagates restarts.** Restarting a database restarts its app: restart a group in one
  `systemctl` command.
- **`Restart=always` needs `RestartSec=`**, or a crash loop trips systemd's start limit and the unit stays dead.
- **`Network=host` needs a reason.** It shares the machine's whole network. Use it only to see the host's
  interfaces (node-exporter). Keep Prometheus on `monitoring.network`. Write the reason in the
  unit. A container on its own network reaches host services via `host.containers.internal`, but **not**
  ones bound to `127.0.0.1`. After moving a container off host networking, test `localhost` **and**
  `127.0.0.1`: with Podman 5.7's pasta the port is on IPv4 and IPv6 regardless of a `0.0.0.0:` prefix, and
  an IPv6-off app gets a reset on `::1` with no fallback.

**Secrets and data**

- **Never print an unmasked diff of unit files.** A password once appeared in a drift diff: mask any name
  containing `PASSWORD`, `PASSWD`, `PASS`, `PW`, `SECRET`, `TOKEN`, `KEY` or `CREDENTIAL`.
- **Cockpit lives on port 9091, not 9090** (reserved for legacy installs). Install
  `host/system/cockpit.socket.d/listen.conf` before the package, open it only for the LAN and Tailscale,
  and never expose it to the internet: it is a root-capable console.
- **Redacting by pattern can hide a secret you then commit.** Before every push, search for known secret
  values across the repo and history (`git log -p --all | grep`).
- **Never name a disk by letter.** `sda`/`sdb` swap when a USB drive is attached or the boot order changes
  (it broke `smartd` and the exporter once). Use `/dev/disk/by-id/...`, `UUID=` or `LABEL=`; `drift.sh` flags letters.
- **Rebuild a server with `backup/restore-server.sh`.** Plan first; say which mode (`disaster` = same
  machine, `clone` = an additional one with its own identity); never run it over a server with data. It
  needs the backup password from the person's manager: never read or print it.
- **Restore through `restore.sh`, into a new folder.** `get` refuses a non-empty folder or anything under
  `~/homeserver`; `db <name> --load` replaces a live database and needs the typed confirmation.
- **A restic warning is not success.** `backup.sh` treats it as a failed run (status 2); don't "fix" that.
  Never test a destructive script against a disk that holds the system: use a loop device
  (`truncate -s 6G f; losetup -fP f`) on the VM.

**Testing and verification**

- **Test the failure path of a checking tool.** Plant a difference and confirm it is reported with a
  non-zero exit code. `drift.sh` once said "no drift" when there was drift.
- **Don't trust a metric from a tool that returned no error.** A Python poller silently got "No route to
  host" while `curl` worked, and every "outage" was bogus. Look at raw samples before the summary.
- **A green `podman ps` is not a working feature.** Say "the service is up", not "photo backup works",
  unless you tested the feature.
- **Don't claim monitoring is missing without checking.** Look at running services, systemd units
  (including root-level ones in `/etc/containers/systemd/`) and Prometheus targets first.
- **A LAN broadcast reaches every machine that answers it.** Verify discovery by sending to the intended
  server's address; a test VM once answered instead.
- **Changing a scrape target's address renames its `instance` label and splits every metric's history.**
  The dashboards now drop `instance`; test dashboard queries as range queries over the whole window, not
  only as instant queries.
- **Do not show the same measurement in two widgets.** They read at slightly different moments and look
  like two metrics.
- **Never claim a fix works without testing it.** One untested claim cost two redeploys.

**Heat**

- **A machine that stops with no log may have been cut off by heat.** The OS reads sensors every few
  seconds; hardware protection acts in between, so a last reading of 80 °C does not clear the CPU. On the
  mini PC the firmware allows bursts far above what the case can cool. Check power limits and the
  front-panel LED code before blaming software. `host/system/homeserver-cpu-cap.service` is the optional
  fix: **offer it once**; if the owner declines (`~/.config/homeserver/declined-cpu-cap`), never suggest
  it again. Load Intel HuC (`options i915 enable_guc=2`, then reboot) and turn on Jellyfin low-power
  encoding and "Throttle transcodes": the same stream went from 96-100 °C to about 86 °C. A hardware
  transcode heats the chip without showing in CPU%, so judge heat by temperature. Never stop a service
  the owner is using without asking, even when hot: report it and let them choose.

**Shell**

- **In zsh, never name a variable `path`.** It is tied to `PATH`, and `read n p path` wipes your command path.
- **zsh doesn't split `$VAR` into words.** Putting `ssh -o A -o B host` in a variable and running `$VAR`
  fails: use a function, or run the script under `bash`.
- **A script piped to `bash -s` shares stdin with its commands.** A `podman` call inside can swallow the
  rest of the script. Copy it to the machine and run `bash file </dev/null`.
- **Run multi-line remote scripts as `ssh host 'bash -s' < script.sh`**, not as a long quoted string.

## Prompts a human can paste

- *"Read AGENTS.md and README.md. Check whether my server is ready for step 5. Only run read-only commands, and tell me what you would change."*
- *"My `<service>` container is unhealthy. Diagnose it with read-only commands and show me the likely cause before changing anything."*
- *"Add `<service>` to this repo following AGENTS.md: pinned tag, healthcheck tested with podman exec, validated with the Quadlet dry run. Show me the diff."*
- *"Design a backup for `~/homeserver/data` and `appdata` to a USB drive plus an offsite copy. Don't install anything yet; propose it and the restore test."*

## For agent tools

Most current agent tools read `AGENTS.md` from the repo root. Claude Code reads `CLAUDE.md`, which here
simply imports this file. If your tool does neither, tell it to read this file first.
