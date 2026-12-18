# GitHub Actions workflows

The [test workflow](workflows/tests.yml) runs on pull requests and pushes to `main`. It builds the [Ubuntu 26.04 test image](../tests/ci/Containerfile) and runs the suite in a fresh container with no network or host mounts. The GitHub-hosted runner itself is Ubuntu 24.04.

See [local CI](../tests/README.md#local-ci-on-macos-podman) to reproduce the test suite before pushing.
