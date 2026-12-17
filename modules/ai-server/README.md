# Run local AI models with Ollama

Choose **Local AI server** during setup or run `dominara add ai-server`. The module runs Ollama and a small client config endpoint. You can use it from an [Open WebUI chat page](../ai-client/README.md) or from another device on your private network.

## Install and check a model

```bash
dominara add ai-server
dominara exec ai-server list --offline
dominara exec ai-server install qwen3.5-9b-q4km
dominara exec ai-server check
```

`dominara exec ai-server list --offline` displays the reviewed catalog without making network requests. Leave off `--offline` to also look up Ollama and Hugging Face models, or run `dominara exec ai-server list qwen3.5` to narrow the results. `dominara exec ai-server install MODEL` accepts a reviewed catalog ID, an Ollama tag such as `qwen3.5:9b`, or a Hugging Face GGUF reference such as `owner/repo`. Review the source, licence and size before confirming a download. The `check` command runs a real completion without printing the prompt.

Use `dominara exec ai-server use MODEL` to select a model already installed. If you have a supported NVIDIA GPU, `dominara exec ai-server gpu enable` reviews and requests access; run `dominara exec ai-server check` again afterwards. The [model command reference](../../docs/MODULE_COMMANDS.md#ai-server) covers inspecting, loading, benchmarking and previewing removal.

## Connect OpenCode from another device

The repository and tools stay on your workstation. On a trusted network, download the server's OpenCode provider config into your project. Replace `<server-address>` with the server's private address before running the command. Choose a different output filename and merge the provider settings if you already have an `opencode.json` you want to keep.

```bash
curl -fsSL http://<server-address>:11435/opencode.json -o opencode.json
opencode
```

The API base URL is `http://<server-address>:11434/v1`. For manual setup, use any non-empty API key value, the model marked `[active]` by `dominara exec ai-server list`, and `"body": {"reasoning_effort": "none"}` in the model settings for Qwen3 with reasoning marked unsupported. The generated config already sets the model, context limit and reasoning option. The key field doesn't authenticate the request.

## Network and resource settings

- `EXPOSE_AI_SERVER` in `network.conf` controls both ports: `lan` (default), `localhost` for clients on the host itself, or `tailscale`. Containerized Open WebUI needs `lan` or `tailscale`, even on the same machine.
- The model API is plain HTTP with no login. Any client that can reach it can run or delete models. Keep it on the trusted LAN or Tailscale and don't forward the port on your router.
- `SVC_AI_RUNTIME_MEMORY_MAX`, `SVC_AI_RUNTIME_CPUS`, `SVC_AI_CONFIG_MEMORY_MAX` and `SVC_AI_CONFIG_CPUS` are optional limits in `services.conf`. See [how to apply settings](../../config/README.md).
- The [runtime unit](../../quadlet/ai-runtime.container) uses a 32,768-token context, one request slot, a 30-minute keep-alive and quantized KV cache. Clients share the request slot. Try a smaller model or context if the machine swaps; extra slots each need memory for their own KV cache.

See the [AI platform notes](../../docs/AI_PLATFORM.md#using-the-ai-modules) for how downloads are verified, legacy model names, and measured GPU and inference results.
