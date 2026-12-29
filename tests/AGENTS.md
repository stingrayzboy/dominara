# Test changes

Follow [tests/README.md](README.md). Run the suite in local Ubuntu Podman CI or on a disposable Linux VM. Stage intended new files first, use only synthetic data and preserve the isolation enforced by `tests/ci/run.sh`. Keep developer-side scripts compatible with macOS Bash 3.2.

For behavior changes, exercise real entry points against sandbox stubs and assert observable results and refusal paths. Keep required test IDs in sync with the [safety contract](../docs/contracts/safety.md). Use a booted disposable VM to verify actual services, privileges and recovery.

The MCP readiness benchmark uses only synthetic, offline tool results. Keep
its fixture oracle and evaluator tests in sync with MCP schemas and
authorization rules. A harness self-test is not model-performance evidence;
report actual agent runs and untested limits separately in
[the baseline](../docs/MCP_READINESS_BASELINE.md).
