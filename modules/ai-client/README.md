# Chat with your models in Open WebUI

Choose **AI chat interface** during setup, or run `add ai-client` with the installed command from [brand.conf](../../brand.conf). You can connect to the [local AI server](../ai-server/README.md) on the same machine or to an Ollama server elsewhere on your private network.

1. Run `next` for the app URL (default `http://<server-address>:8080`). Open the page and create your account first: Open WebUI makes the first account the administrator.
2. Pick an installed model in the top bar and send a test message. If the list is empty, check that a model is installed on the backend and run `exec ai-client check`.
3. If the backend is on another machine, set `AI_SERVER_URL=http://<ai-server-address>:11434` in `services.conf`, then [apply the change](../../config/README.md#edit-validate-and-apply) and restart the chat service. The default URL uses `host.containers.internal` to reach an AI server on this machine. A model API bound only to host loopback is not reachable from Open WebUI's container.

Change `PORT_AI_CLIENT` and `EXPOSE_AI_CLIENT` in `network.conf`, or `SVC_AI_CLIENT_MEMORY_MAX` in `services.conf` (default `2g`). The chat login protects Open WebUI; the model endpoint has its own network exposure and no login. Conversations and accounts live under `~/homeserver/appdata/ai-client/` and are kept on removal unless you choose to delete the data.

See the [chat commands](../../docs/MODULE_COMMANDS.md#chat-client) for checking the backend from inside the container. A working health check doesn't replace sending a real test message.
