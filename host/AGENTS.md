# Host configuration changes

Trace each file to its installer and module manifest. Preserve existing configuration and access; confirm the target and action before changing host packages, mounts, permissions or listeners. See the [host contract](../docs/contracts/host.md) and the owning [module guide](../AGENTS.md#find-the-smallest-relevant-context).

Validate rendered files in the matching sandbox tests. Use a booted disposable Ubuntu VM for permissions, socket activation, device access or reboot checks.
