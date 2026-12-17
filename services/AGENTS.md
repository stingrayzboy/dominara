# Helper service changes

For homepage changes, use the [homepage module guide](../modules/homepage/AGENTS.md); check generated links and actual socket activation. For generated AI configuration, use the [AI server guide](../modules/ai-server/AGENTS.md); check the active model and request address independently of inference.

Keep credentials and untrusted request values out of responses and logs. Verify exposure through the owning module, not just the Python service in isolation.
