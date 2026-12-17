# Secret template changes

Track example environments only. Keep live values out of output, arguments, commits and fixtures. Verify the template, the private mode-600 file created by setup, and each consumer agree on names. Use the database helper for rotations that affect more than one consumer.

Read the [safety review skill](../skills/safety-review/SKILL.md) and run `bash tests/local-ci.sh secrets safety`.
