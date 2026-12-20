# CLI enhancements: delivery plan

**Status:** proposal, with `dominara update` refreshing release files and APT
indexes and `dominara upgrade` applying simulated APT upgrades plus eligible
running app image patch updates. Database migrations still need a reviewed workflow.
[Phase 0](CLI_PHASE_0.md) records the existing commands,
the user problems and the full candidate inventory. Each phase below can be
split into independently tested pull requests. Start with discovery and model
management; use their conventions for the other modules.

## Command boundaries

| Family | Responsibility |
| --- | --- |
| `add`, `remove`, `repair`, `module` | Existing installation and removal lifecycle |
| `start`, `stop`, `restart` | Service state, without installing or removing anything |
| `status`, `check`, `doctor` | Inventory, functional checks and read-only diagnosis respectively |
| `logs`, `stats`, `storage` | Observation across modules |
| `config`, `apply` | Settings and explicit convergence |
| `db` | Existing database administration |
| `exec MODULE VERB` | Supported application operations |
| `update` | Refresh Dominara release files and APT indexes; preview package and container image changes |
| `upgrade` | Apply APT package upgrades and eligible container image patch updates |

Keep [`scripts/dominara`](../scripts/dominara) thin. Extend
[`scripts/exec.sh`](../scripts/exec.sh) and the existing `scripts/MODULE.sh`
convention. Delegate to existing engines rather than duplicating their logic.
Use the manifest and dependency resolver for unit ownership. Extract shared
`lib/services.sh`, `lib/operations.sh` or `lib/output.sh` helpers when multiple
commands need the same behavior. Keep application API details in their handlers.

### Conventions to agree in phase 1

- Render the command name from `brand.conf`. Help and completion must work
  without Podman, an installed module, credentials or external requests.
- Preserve existing command behavior and flags. For new verbs use 0 for
  success, 1 for operational failure and 2 for usage errors. Diagnostics go to
  stderr. `--plain` suppresses decoration; `--json` produces a single documented
  result on stdout for supported queries. Document units and unknown values.
- Offer `--dry-run` for changes. Show the exact target, dependencies and
  consequences. Declining makes no change. Keep existing typed confirmations;
  a generic `--yes` must not override data deletion or remote-session safeguards.
- Keep secrets out of arguments, logs, snapshots of output and JSON. Use
  supported application interfaces, with explicit local credential setup
  when required. Never install an optional dependency as a side effect.

## Delivery sequence

### 1. Make operations discoverable — small

Extend top-level and nested help, including bare `exec`, `exec MODULE` and
verb-level help. Derive available handlers from known modules. Add Bash and
Zsh completion from the same command inventory once the interface stabilizes.

**Done when:** `tests/exec.test.sh` covers discovery, help without a server,
unknown names, unsupported modules, bad arguments, forwarded arguments and
exit codes. A newly supported module appears without editing a second list.

### 2. Complete model management — medium

**2a. Inventory.** Extend `scripts/ai-model.sh` and `scripts/ai-server.sh`
with `show MODEL`, `storage`, `verify MODEL` and `ps`. Join the catalog,
local sources, runtime tags, active selection and loaded models. Record
source-to-runtime mappings for new live imports. For older imports, only
associate files when identity is proven. Label missing checksums as unknown.

**2b. Removal.** Add `exec ai-server remove MODEL` with `--dry-run`,
`--keep-download` and `--download-only`. Reject conflicting flags. Resolve
the exact local identity without downloading or contacting a catalog.

1. Show the [four states](CLI_PHASE_0.md#first-case-study-reclaim-space-from-a-model)
   and planned changes. Distinguish runtime unavailable from model absent.
2. For runtime removal, require switching an active model with `use` and
   unloading a resident model with `unload` first. Before enabling removal
   of the last active model, define an explicit no-model state for the
   selection helper, config service and `check`. Until then refuse that case
   with an explanation. Source-only cleanup can leave the selection intact.
3. Require explicit confirmation, recheck state, then use Ollama's removal
   interface. Preserve the source on runtime failure. Never derive deletion
   paths directly from user input or traverse links outside managed storage.
4. Remove only a proven, unshared source when requested by the plan. Report
   completed and outstanding work so a partial operation can be retried safely.

**2c. Runtime controls.** Deliver `unload` with removal. Evaluate `load`,
`run`, `benchmark` and `gpu stats` separately after the core workflow works.
Keep `list --offline`, `install`, `use`, `check` and GPU controls compatible.

**Done when:** extend `tests/ai-platform.test.sh` and dispatcher tests for
catalog, live GGUF, library tags, shared sources, download-only and runtime-only
states, unavailable runtime, active/loaded models, ambiguous names, links,
decline, dry run, failure and retry. On a disposable server, verify a second
model still answers and the served selection remains valid after removal.

### 3. Common diagnostics and service controls — medium

Expose `check` and `config show/get/check` first. Add `logs` with bounded
output, source labels, filtering and follow mode. Implement service plans
before `start/stop/restart`. Use systemd and resolve user and system units
separately. Add configuration edits only after choosing a writable layer and
showing how higher-precedence settings affect the result.

**Done when:** tests cover a single service, a multi-unit application, a
host service, shared dependencies, missing permissions and no-op plans.
Unrelated containers cannot satisfy a module check. Validate a restart and
the resulting application response on a booted VM.

### 4. Backup and recovery — small to medium

Implement the [backup mapping](CLI_PHASE_0.md#backup-reuse-the-existing-recovery-workflow)
in `scripts/backup.sh`. Start with status and browsing, then run, verify and
file restore. Distinguish a queued job from a successful backup.

**Done when:** cover an absent or wrong drive, a warning exit, stale or absent
verification, failed jobs and unsafe destinations. Verify a sample restore
byte for byte on disposable storage. Preserve existing restore safeguards.

### 5. Resource reporting and diagnosis — medium

Add `stats`, `storage` and `doctor`. Use local measurements first. Show
unknown readings and causes; avoid double counting shared data. Make expensive
measurements explicit. Suggest a next step without running it automatically.

**Done when:** fixtures cover inaccessible container-owned paths, shared
folders, missing monitoring, stale readings and a service that runs but fails
its endpoint check. Human and JSON results agree.

### 6. Local application and host administration — medium

Add `files`, `nas`, `remote`, `console` and `settop` handlers in separate
changes. Start with inspection. Add selected Nextcloud `occ` actions, share
checks, connection controls and appliance operations only where supported.

**Done when:** each handler reports missing prerequisites clearly and has
tests for permissions and failures. Verify that remote changes refuse to
disconnect the current session and a Kodi restart leaves media running.

### 7. Authenticated application APIs — large

Implement `media`, `photos` and `ai-client` queries before scans or other
mutations. Document supported API versions, credential requirements, timeouts
and how to revoke access. Reuse hardware helpers where applicable.

**Done when:** test success, denied access, unavailable backends, malformed
responses and redaction with fixtures. Verify representative operations on
disposable applications with sample data.

### 8. Monitoring and automation — medium

Add `monitoring` targets, alerts, dashboards and resource queries. Enrich
`stats` only when monitoring is installed. Document stable JSON examples
for automation and finish completion coverage across handlers.

**Done when:** tests distinguish an unconfigured exporter, a failed scrape,
stale data and a real zero. Check displayed values against raw samples.

### 9. Reviewed updates — large

Deliver read-only `updates check`, `plan` and `history` before `apply`.
Resolve where reviewed pins are maintained so a later `apply` cannot undo
an upgrade. Show release notes, supported version steps, migration effects,
backup readiness and recovery actions before confirmation.

**Done when:** tests reject unsupported upgrade paths and missing recovery
evidence. Rehearse both a successful update and failed migration on a
disposable VM. A database migration may require restoring a backup rather
than reverting an image tag.

## Verification for every phase

Run targeted tests and the full suite on a throwaway Linux VM. When one is
unavailable, use Ubuntu 26.04 Podman CI (`bash tests/local-ci.sh`, introduced
in PR #105). Stage new test files before using that runner. Use stubs and
fixtures for unit tests. Reserve real systemd, installer, service, storage
and migration checks for a booted disposable Ubuntu Server VM. Record what
was actually verified, including skipped checks, in each pull request.
