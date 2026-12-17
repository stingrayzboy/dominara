# Pre-commit hook changes

Validate the staged index, including partial commits, before starting the test container. Keep missing inputs, incorrect build arguments and failing or unavailable CI as commit blockers. Keep the hook compatible with macOS Bash 3.2.

Run `bash tests/local-ci.sh safety` for hook regression checks. See [CI setup](../tests/README.md#pre-commit-hook) for reproducing the full hook.
