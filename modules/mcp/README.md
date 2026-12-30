# AI assistant tools with MCP

Choose **AI assistant tools (MCP)** during guided setup, or add it later:

```bash
dominara add mcp
```

The module gives a compatible AI assistant read-only OBSERVE tools for
hardware, installed modules, services and health. Its PLAN tool can preview
supported service restarts. It cannot approve or execute changes. The adapter
runs locally over stdio, opens no port, and installs no AI model.

Add the MCP launch command to your assistant's MCP configuration:

```text
/home/your-user/homelab/mcp/launch
```

Use the actual absolute path for your account. The launcher follows the
installed `dominara` command, so it uses the active release after upgrades.
Keep the adapter running as your normal server user. See the [MCP guide](../../docs/MCP_OBSERVE.md)
for the tool list, authorization design, limits and client examples.

To remove the optional integration:

```bash
dominara remove mcp
```

This removes its environment and launcher. It does not remove any other
module, service or user data.
