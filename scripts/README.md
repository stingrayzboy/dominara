# Server commands

Start with [Manage your server](../docs/MANAGE.md) for the installed command. This directory contains the command's implementation and helpers:

| Task | Entry point |
| --- | --- |
| Guided setup and module installation | [`wizard.sh`](wizard.sh), [`module.sh`](module.sh), [`bootstrap.sh`](bootstrap.sh) |
| Read-only health and settings checks | [`preflight.sh`](preflight.sh), [`check.sh`](check.sh), [`config.sh`](config.sh) |
| App operations | [`exec.sh`](exec.sh) dispatches to the [module handlers](../docs/MODULE_COMMANDS.md). |
| Preview deployment and inspect drift | [`deploy.sh`](deploy.sh), [`drift.sh`](drift.sh); see the [runbook](../docs/RUNBOOK.md). |
| Read bounded local operation history | [`history.sh`](history.sh), [`event-history.py`](event-history.py), and [`../lib/event-log.sh`](../lib/event-log.sh). |

On a Mac or Windows PC, [run the standalone network lookup](../docs/NETWORK_DISCOVERY.md) without cloning the repository.
