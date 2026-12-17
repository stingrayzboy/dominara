# Settings changes

Declare typed defaults in the appropriate `*.example.conf`. Keep local overrides untracked and secret values out of settings. `lib/config.sh` parses the files as data; never source them. Check both the default value and a non-default override through the actual consumer.

Use the [module development skill](../skills/module-development/SKILL.md) and `bash tests/local-ci.sh config render`.
