# ai-client: Open WebUI

## Scope

`quadlet/ai-client.container` serves chat. `scripts/ai-client.sh` checks
the backend from inside the container. `AI_SERVER_URL` can point to another
machine, so installing the client must not require a local inference server.

## Safety

The first signup becomes administrator. Restrict initial access to the
owner. Keep accounts and chat history in `~/homeserver/appdata/ai-client/data`
independent of model storage. Never log prompts or session cookies.

## Verification

Run `bash tests/local-ci.sh ai-client render`. Check the configured backend,
list models and send a synthetic message. A healthy UI can still have an
unreachable backend; an empty catalog can also mean no model is installed.
