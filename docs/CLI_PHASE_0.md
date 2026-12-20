# CLI enhancements, phase 0: everyday server operations

**Discovery baseline:** `09ade20` on `main`. This is an inventory of user needs,
not a command reference. See the [delivery plan](CLI_PLAN.md) for sequencing
and acceptance criteria. `<command>` means the installed command from
[`brand.conf`](../brand.conf). Examples below omit that prefix.

## Where users leave the CLI today

[`scripts/dominara`](../scripts/dominara) handles setup, status, next steps,
adding and removing modules, repair, hardware, database access, probing,
module administration, `exec`, `apply`, version and help. A user can install
a photo service but must learn its systemd unit names to investigate a failure.
They can add backups but must locate another script to recover a file.

[`scripts/exec.sh`](../scripts/exec.sh) checks the module name and directory,
then dispatches to `scripts/MODULE.sh`. Of the 11 modules, only `ai-server`
has this handler. Keep that boundary: `exec` means a supported application
operation, not arbitrary shell access. Host services such as Samba and
Tailscale fit this model too.

## Server-wide operations

These proposed commands answer questions shared by several modules.

| User question | CLI surface | Existing building blocks and gaps |
| --- | --- | --- |
| What is installed? Is it working? | `status` (existing), `check [MODULE]` | [Health checks](../scripts/check.sh) check counts and endpoints. For a module, check the named units and dependencies so unrelated healthy containers cannot hide a failure. |
| Why is it failing? | `doctor [MODULE] [--json]` | Combine the [probe](../lib/probe.sh), [storage preflight](../scripts/preflight.sh), health and configuration checks. Give evidence and a next step. Keep `repair` a separate action. |
| What happened recently? | `logs MODULE [--unit NAME] [--lines N] [--since 1h] [--errors] [--follow]` | The [README](../README.md) sends users to `journalctl` and `podman logs`. Resolve user versus system journals, label each source and handle missing permissions. |
| Can I restart just this app? | `start MODULE`, `stop MODULE`, `restart MODULE [--dry-run]` | Use [manifests](../modules), [dependency resolution](../lib/render.sh) and systemd. Show affected units, including restart propagation. Respect shared services and active sessions. |
| What is consuming CPU, RAM or disk? | `stats [MODULE] [--watch]`, `storage [MODULE]` | Extend `module status --sizes`; use Podman and local measurements without requiring monitoring. Account for shared paths and container-owned files. Distinguish unavailable from zero. |
| Where did this setting come from? | `config show`, `config get KEY`, `config check` | Expose [existing commands](../scripts/config.sh) directly. |
| What would changing it do? | `config set KEY VALUE`, `config reset KEY`, `config diff` | Use the [schema and precedence rules](../lib/config.sh); identify the target layer and overrides. Preview generated changes before `apply`. Keep secrets out of arguments and diffs. |
| Can I update safely? | `update [--dry-run]` then `upgrade [--dry-run] [--yes]` | Refresh Dominara and APT indexes, preview package and image changes, then apply package and eligible image patch updates with `upgrade`. Database migrations stay on the [manual update path](RUNBOOK.md). |

## First case study: reclaim space from a model

Today `exec ai-server` supports `list [QUERY] [--offline]`, `install [MODEL]`,
`use MODEL`, `check [MODEL]` and `gpu enable|disable|status`. Since the initial
review, [the catalog](../modules/ai-server/models.conf) and live listings have
replaced the single hardcoded model. `list` may contact external providers;
local inspection and removal should work offline.

The missing operation is `exec ai-server remove MODEL`. It is different from
`remove ai-server`, which removes a whole module, and `unload`, which only
releases runtime memory. Four kinds of state matter:

1. **Downloaded source.** [The installer](../scripts/ai-model.sh) saves a
   catalog or Hugging Face GGUF in `~/homeserver/appdata/ai/models`. A verified
   download may exist even when import never ran. Live imports derive a local
   filename and runtime ID separately.
2. **Installed model.** Ollama has its own manifests and potentially shared
   blobs. A library pull need not have a separate GGUF. Ask Ollama to remove
   an exact installed tag; never delete its internal blobs by hand.
3. **Active selection.** [The selection helper](../lib/aimodel.sh) has a
   default. `ai-config` reads the active selection for clients. Deleting the
   selection file alone can reselect a missing model.
4. **Loaded model.** A model occupying RAM or VRAM need not be the active
   selection. Report both states and avoid interrupting inference silently.

Proposed interaction, with illustrative state:

```text
exec ai-server remove qwen3-4b-q4km --dry-run

Runtime tag     qwen3-4b-q4km:latest   remove
Source GGUF     verified, unshared    remove
Active          no
Loaded          no
```

The default confirmed action removes the runtime entry and its proven,
unshared source. `--keep-download` retains the source for reimport;
`--download-only` keeps the installed model. Preserve conversations, other
models and shared files. Report actual space recovered when measurable, not
the sum of advertised sizes. For unknown ownership, explain what was kept.

| Other proposed AI operations | User need |
| --- | --- |
| `catalog`, `show MODEL`, `verify MODEL`, `storage` | Discover reviewed choices, see provenance, check available checksums and distinguish downloads from runtime storage. Consider `list --offline` instead of a redundant catalog command. |
| `ps`, `load MODEL`, `unload MODEL` | See memory residency, warm a model or free memory without uninstalling. |
| `run MODEL`, `benchmark MODEL`, `gpu stats` | Try inference, measure performance and see GPU use. Keep prompts out of diagnostic output. |

## Application operations by module

Each row below follows `exec MODULE`. These are **candidate verbs**, subject
to the installed version's supported APIs and permissions.

| Module | Candidate commands | Why and how |
| --- | --- | --- |
| `backup` | `status`, `run`, `history`, `verify`, `snapshots`, `browse`, `restore`, `schedule` | Check recovery readiness, trigger a backup, find a deleted file and recover it. See mapping below. |
| `media` | `libraries`, `scan`, `sessions`, `activity`, `storage`, `hwaccel status/enable/check`, `transcodes` | Find missing films, avoid restarting during playback and diagnose CPU-heavy transcodes. Reuse [hardware setup](../scripts/jellyfin-hwaccel.sh) and Jellyfin's authenticated API. |
| `photos` | `status`, `storage`, `jobs`, `users`, `statistics`, `scan`, `thumbnails status`, `ml status/check` | Inspect stalled jobs, external library changes, storage and machine learning through the supported Immich API. A ping alone cannot prove uploads work. |
| `files` | `status`, `scan`, `users`, `apps`, `maintenance status/enable/disable`, `repair`, `cron status`, `storage` | Wrap selected Nextcloud `occ` operations as the application user. Distinguish application repair from module repair. |
| `monitoring` | `status`, `targets`, `alerts`, `dashboards`, `retention`, `storage`, `gpu`, `temperature` | Query Prometheus and Grafana. Distinguish an optional exporter that was never configured from one that stopped reporting. |
| `nas` | `shares`, `connections`, `users`, `check`, `storage`, `disks`, `smart`, `permissions` | Diagnose share access and drive health with Samba and SMART tools. Start with inspection, using stable disk identities. |
| `remote` | `status`, `ip`, `devices`, `check`, `connect`, `disconnect` | Show Tailscale reachability. Reuse the [lifecycle safeguards](../lib/lifecycle.sh) against cutting off the current session. |
| `console` | `status`, `url`, `check`, `sessions` | Find the Cockpit address and check socket activation rather than requiring a continuously running process. |
| `settop` | `status`, `display`, `audio`, `check`, `restart` | Diagnose a blank TV or missing sound; distinguish the Kodi appliance from its media dependency. |
| `ai-client` | `status`, `check`, `backend`, `models`, `storage` | Distinguish a working chat UI from a reachable model backend. The configured backend can be on another machine. |

### Backup: reuse the existing recovery workflow

| Proposed operation | Delegate to |
| --- | --- |
| `run`, `history`, `schedule` | Existing user service, journal and timers for [backup.sh](../backup/backup.sh) |
| `verify` | [verify.sh](../backup/verify.sh), including restore sampling |
| `snapshots`, `browse latest [PATH]` | [restore.sh](../backup/restore.sh) `list` and `ls` |
| `restore latest ~/recovered [PATH]` | `restore.sh get` into a new or empty destination |
| `status` | Drive identity and availability, last successful backup, last successful restore test, next run and free space |

A recent backup without a successful restore test is **unverified**. Keep
database replacement and disaster recovery out of ordinary file restore.

## Discovery is itself a feature

`exec` should list modules that have handlers. `exec MODULE` should show
commands, and `exec MODULE VERB --help` should explain arguments, effects
and examples without requiring an installation. Distinguish an unknown
module, a known module without a handler, a missing installation and a
stopped service. Use the same vocabulary in shell completion, human output
and structured results. See [the plan](CLI_PLAN.md) for the proposed contract.
