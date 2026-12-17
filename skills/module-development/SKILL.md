---
name: module-development
description: Use when adding or modifying a module, its settings, wizard choices, service units or receipts.
---

# Develop a module

Work from the repository root. Read the owning module's guide and the
relevant steps below. See [examples](../../CONTRIBUTING.md).

1. Start with a failing test for the selected behavior and a negative case
   when unselected. Trace the command from `scripts/` through `lib/wizard.sh`
   (display only) to `scripts/module.sh` and `scripts/bootstrap.sh`.
2. For a new capability create `modules/<id>/module.conf` and
   its `next-steps.txt` and `AGENTS.md`. Link the guide from the root by
   task or service name. Use `# <id>: <purpose>` and three sections:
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
7. Run `bash tests/local-ci.sh modules module lifecycle` plus the affected
   tests. For settings include `config render`; for screens `wizard tui
   nextsteps`. Verify `scripts/config.sh check`, defaults, overrides,
   reinstall and preservation of unrelated modules. Document evidence in
   [the test index](../../tests/README.md).
