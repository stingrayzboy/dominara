---
name: module-development
description: Use to implement or fix module behavior, settings, wizard choices, service units or receipts.
---

# Develop a module

Read the owning module's guide. Pick the relevant steps below; examples
are in [Contributing](../../CONTRIBUTING.md). For a bug, reproduce it with
the owner's command first. Find all callers of the failing helper, including
the CLI, before deciding whether to fix the screen or the shared engine.

Prefer an existing manifest key, renderer or lifecycle helper when it
already expresses the requirement. For example, a label for the six media
companions can use `hs_media_companion` in `lib/render.sh` without a second
list of IDs. Preserve validation and error handling when consolidating code.

1. Start with a failing test for the selected behavior and a negative case
   when unselected. Trace the command from `scripts/` through `lib/wizard.sh`
   (display only) to `scripts/module.sh` and `scripts/bootstrap.sh`.
2. For a new capability create `modules/<id>/module.conf` with its
   `next-steps.txt`, `README.md` and `AGENTS.md`. Link the owner guide in the
   [module index](../../modules/README.md) and the agent instructions from
   [root AGENTS.md](../../AGENTS.md). In `AGENTS.md`, use `# <id>: <purpose>` and three sections:
   `## Scope` (source paths and dependencies), `## Safety` (ownership and
   pitfalls), `## Verification` (a targeted `bash tests/local-ci.sh <area>`
   command and an observable outcome). Run `bash tests/local-ci.sh safety`.
   Use the parser in `lib/modules.sh`, never `source`.
   Each unit has one owner. Keep `REQUIRES` minimal. Name packages, accounts,
   timers, files and detection markers for system installers. Record existing
   state before changing it. Never take ownership of pre-existing packages.
3. Separate private `DATA_PATHS`, replaceable `CONFIG_PATHS` and borrowed
   `SHARED_PATHS`. `FOLDERS` does not confer ownership. Check receipts,
   removal in both orders and interrupted recovery with the
   [safety review](../safety-review/SKILL.md).
4. For a container, pin its image, configure the network, minimum mounts,
   health command, interval, timeout, retries, start period, `Restart=always`,
   `RestartSec` and startup timeout. Add only `env/*.env.example` templates.
   For new images follow [image validation](../release-validation/SKILL.md).
5. For settings add a typed default to `config/<group>.example.conf`.
   `lib/config.sh` parses defaults → wizard → machine → checkout → environment.
   Render through `lib/render.sh`. Generated drop-ins carry a marker;
   never edit them by hand. Quadlet lists append: reset the list before
   replacement, and avoid duplicate mounts, groups or devices.
6. Show actual addresses, permissions, storage and remaining owner steps.
   Use `TITLE`, `WHY`, `URL` and `STEP` with `{ADDRESS}` and `{PORT_NAME}`.
   Keep selection, Back and Cancel free of side effects. Pass mutations
   through the engine, never implement a second installer in a screen.

## Verify the changed path

Run `bash tests/local-ci.sh` with the module's test areas and the relevant
groups below. Check observable results, including the negative case.

| Change | Areas | Evidence |
| --- | --- | --- |
| Manifest or lifecycle | `modules module lifecycle` | Reinstall preserves data; removal leaves unrelated modules usable. |
| Settings or drop-ins | `config render` | `scripts/config.sh check` passes; defaults and overrides render once. |
| Wizard | `wizard tui nextsteps` | Both keyboard modes work; Back keeps choices and Cancel leaves no writes. |

Update [the test index](../../tests/README.md) for new suites. When preparing
a PR, capture the changed behavior using [PR evidence](../pr-evidence/SKILL.md).
