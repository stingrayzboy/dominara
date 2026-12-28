# Shared implementation

The [command scripts](../scripts/README.md) call the helpers here. Start at the command the user ran, then follow it into these files.

| Files | Responsibility |
| --- | --- |
| [`modules.sh`](modules.sh), [`lifecycle.sh`](lifecycle.sh), [`operations.sh`](operations.sh) | Manifest loading, lifecycle plans and service operations. |
| [`config.sh`](config.sh), [`render.sh`](render.sh) | Typed settings, selected units and generated configuration. |
| [`wizard.sh`](wizard.sh), [`tui.sh`](tui.sh), [`nextsteps.sh`](nextsteps.sh) | Setup screens, terminal interaction and the owner checklist. |
| [`probe.sh`](probe.sh), [`profile.sh`](profile.sh), [`ai.sh`](ai.sh) | Hardware facts, profiles and AI planning. |
| [`diagnostics.py`](diagnostics.py) | Shared versioned diagnostic response builder and validator for non-MCP consumers and adapters. |
