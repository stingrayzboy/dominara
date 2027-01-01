# Documentation index

| Start here | When you need |
| --- | --- |
| [Install on Ubuntu Server](INSTALL.md) | Requirements, installation choices and first setup. |
| [Manage your server](MANAGE.md) and [module commands](MODULE_COMMANDS.md) | Everyday operations, service checks and troubleshooting. |
| [Home-server threat model](THREAT_MODEL.md) | Security assets, boundaries, current controls, assumptions and gaps. |
| [Network exposure inventory](NETWORK_EXPOSURE.md) | Every tracked listener, its bind address, audience and exposure check. |
| [Find your server](NETWORK_DISCOVERY.md) | Look up and remember a server from a macOS or Windows workstation. |
| [Runbook](RUNBOOK.md) | Deployment, upgrading, rollback and recovery. |
| [Release signing](RELEASE_SIGNING.md) | Signed release assets, installer verification, trust-key rotation and failure recovery. |
| [Immich v4 migration](IMMICH_V4_MIGRATION.md) | Immich v3 to v4 prerequisites, client compatibility and database migration staging. |
| [Hardware profiles](HARDWARE_PROFILES.md) and [hardware acceleration](HARDWARE_ACCELERATION.md) | Compatibility evidence and GPU setup. |
| [Design decisions](decisions/0001-progressive-context.md) and [project context](PROJECT_CONTEXT.md) | Why the project is arranged this way and how it evolved. |
| [Host operations](contracts/host.md) and [safety invariants](contracts/safety.md) | Operational boundaries and the tests that enforce them. |
| [MCP OBSERVE and PLAN](MCP_OBSERVE.md) and [diagnostic responses](DIAGNOSTIC_RESPONSES.md) | Read-only tools, non-mutating service restart plans and their shared versioned evidence contract. |
| [MCP agent-readiness benchmark](MCP_READINESS_BENCHMARK.md) and [baseline](MCP_READINESS_BASELINE.md) | Offline, repeatable scoring for diagnostic accuracy, safe refusal, plans and failure classification. |

Feature guides live [beside their modules](../modules/README.md), and settings are explained [beside their examples](../config/README.md).
