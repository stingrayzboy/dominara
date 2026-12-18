# GitHub workflow changes

Keep checkout credentials out of the test container. Preserve full checkout history, the explicit `tests/ci/Containerfile` and build context, and the offline, unprivileged run. The [pre-commit hook](../.githooks/pre-commit) checks the staged Docker build line before starting Podman.

Use the [release validation skill](../skills/release-validation/SKILL.md) and the [test guide](../tests/AGENTS.md) for changes that affect the runner.

Put human workflow documentation in [WORKFLOWS.md](WORKFLOWS.md). GitHub gives a README in `.github/` precedence over the repository's root README.
