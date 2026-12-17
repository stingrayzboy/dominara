# Container and network definitions

Podman's Quadlet generator turns the `.container` and `.network` definitions here into user systemd units. Each [module manifest](../modules/README.md) names its service units; the [settings renderer](../lib/render.sh) supplies machine-specific overrides.

For app ports and ownership, start with the relevant module guide. For changing image versions or rolling back a deployment, use the [runbook](../docs/RUNBOOK.md#updating-an-image).
