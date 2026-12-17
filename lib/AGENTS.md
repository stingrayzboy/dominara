# Shared helper changes

Trace both wizard and direct CLI callers before changing shared behavior. Keep display logic separate from writers. Parse manifests and settings as data; keep consent and ownership checks at the actual mutating operation.

Use the relevant [module development](../skills/module-development/SKILL.md) or [safety review](../skills/safety-review/SKILL.md) procedure. Test the intended caller and the refusal or no-selection case when it shares a writer.
