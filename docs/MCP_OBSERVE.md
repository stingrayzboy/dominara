# Dominara MCP OBSERVE

**Optional local stdio adapter.** The current milestone exposes eleven
read-only tools for platform facts, modules and services, monitoring health,
backup status, and settings validation.
It is not installed or started by Dominara, and it opens no listening port.
If the adapter or its optional dependency is unavailable, the normal
Dominara commands and services continue to work.

## Authorization and setup

The application policy identifies a local caller by the operating-system UID
and a random ID created for that MCP server process. If either identity value
is unavailable, tool calls fail closed. Do not launch the adapter as root. A
remote MCP client can start it over SSH, but the SSH account still has its
normal shell permissions; this adapter does not confine that account to MCP
tools. Use a dedicated, independently restricted SSH entry point if remote
access is needed.

Every registered tool passes through the application authorization gate.
Current tools are explicitly registered as `OBSERVE`. The policy also defines
`PLAN`, which is non-mutating, and `EXECUTE`, which is disabled by default.
Only `OBSERVE` tools can use the direct registration path. `PLAN` requires a
dedicated non-mutating planner handler, and `EXECUTE` requires the
operation-bound executor. Neither is registered today. There is no MCP
approval tool, so a client cannot grant itself permission by sending a
parameter or prompt.

The dependency-free policy in `lib/mcp_authorization.py` binds approval to
the local UID, server process session, normalized operation name, target, and
canonical validated parameters. A trusted control plane must obtain explicit
human confirmation before recording approval; the approval identifier is
random, expires after 60 seconds by default (maximum 300), and can be revoked.
Execution consumes approval before revalidating preconditions and invoking
the operation. Changed parameters, another principal or session, expiry,
replay, revocation, unavailable identity, or failed preconditions are refused
with stable codes. Approval state is held in memory; a server restart drops
all outstanding approvals. Disabling EXECUTE revokes every outstanding
approval on that policy instance. The current OBSERVE adapter has no trusted
approval UI or EXECUTE operation, and does not enable this path.

The setup wizard offers this adapter after setup. To install it later from the
checkout, run:

```bash
scripts/setup-mcp-observe.sh
```

The script asks before creating a private optional environment and downloading
the pinned SDK. It also supports `--dry-run`; `--yes` skips the MCP setup
prompt after you have reviewed the plan. Python 3.11 or newer with
venv/ensurepip support is required. If Ubuntu lacks the matching package, such
as `python3.14-venv`, setup asks separately before installing it with sudo.
Declining leaves the system and MCP environment unchanged. To run the adapter
directly:

```bash
~/.local/share/dominara-mcp/bin/python scripts/mcp-observe.py
```

Configure an MCP client to launch that final command with the checkout's
absolute path. Keep stdout reserved for MCP protocol frames. Diagnostics are
returned as stable error codes; raw command stderr is withheld.

## Tool catalogue

| Tool | Inputs | Output | Existing source |
| --- | --- | --- | --- |
| `module_catalog` | none | Module IDs, titles, summaries, kinds and dependencies | `modules/*/module.conf` |
| `device_summary` | none | Allowlisted CPU, memory, storage and GPU facts | `scripts/probe.sh --facts` |
| `hardware_acceleration_status` | `module_id` (`media` or `photos`) | Host GPU facts, container device visibility, FFmpeg hardware backends, and Immich ML execution providers when available | Host probe, manifest-owned service state and fixed read-only Podman probes |
| `module_status` | optional `module_id`, validated against manifests | Installed state and a normalized receipt source | `scripts/module.sh status` |
| `service_status` | optional `module_id`, validated against manifests | Manifest-owned service IDs and fixed systemd states | `systemctl --user show` with unit IDs from manifests |
| `service_log_summary` | `module_id`, `service_id`, `lines` (1–50) | One fixed redacted event label per journal entry, plus category counts; never raw journal text | `journalctl --user` with the service resolved from manifests |
| `drift_status` | none | Overall healthy/drifted result only | Existing read-only `scripts/drift.sh` check |
| `monitoring_health` | none | Readiness result and safe scrape job/health pairs | `scripts/monitoring.sh check` |
| `gpu_metrics_status` | none | GPU readings with freshness from the source textfile collector, not only Prometheus scrape age | `scripts/monitoring.sh gpu` |
| `backup_status` | none | Sanitized backup and restore-test state and timestamps | `scripts/backup.sh status` |
| `configuration_check` | none | Validation result and setting count | `scripts/config.sh check` |

Every tool advertises closed input and output JSON schemas; undeclared input
fields and extra output fields are rejected. Success and error output shapes
are discriminated by `ok`. The MCP SDK wraps the logical payload under
`structuredContent.result`. The payload carries schema version `1`; errors use
`{schema: 1, ok: false, error: {code: ...}}`. Codes include
`INVALID_MODULE_ID`, `UNKNOWN_MODULE`,
`INVALID_MANIFEST`, `MODULE_UNAVAILABLE`, `STATUS_UNAVAILABLE`,
`INVALID_SERVICE_ID`, `INVALID_LINE_LIMIT`, `SERVICE_UNAVAILABLE`,
`CHECK_FAILED`, `CHECK_INCOMPLETE`, `BACKUP_UNAVAILABLE`, `CONFIG_INVALID`,
`CONFIG_CHECK_UNAVAILABLE`, `DRIFT_CHECK_UNAVAILABLE`, `TIMEOUT`, `COMMAND_UNAVAILABLE`, `PROBE_FAILED`,
`AUTH_IDENTITY_UNAVAILABLE`, `AUTH_UNKNOWN_OPERATION`,
`AUTH_INVALID_OPERATION`, `AUTH_STATE_UNAVAILABLE`, `EXECUTE_DISABLED`,
`APPROVAL_REQUIRED`, `APPROVAL_UNAVAILABLE`, `APPROVAL_INVALID`,
`APPROVAL_EXPIRED`, `APPROVAL_REPLAYED`, `APPROVAL_WRONG_PRINCIPAL`,
`APPROVAL_SCOPE_MISMATCH`, `APPROVAL_REVOKED`, `PRECONDITION_UNAVAILABLE`,
`PRECONDITION_FAILED`, `EXECUTION_FAILED`, and output limit errors. Results
are capped at 16 KiB while child stdout is
read. Ordinary child commands have a ten-second deadline; drift has a
120-second deadline. Commands receive no stdin, use fixed argument arrays,
and run with a minimal environment plus the validated per-user runtime
directory needed by systemd and rootless Podman. Their stderr and
unrecognized output are never returned. The adapter has no arbitrary command,
path, unit, or environment input and exposes no mutation tool.

Every tool payload also carries a `diagnostic` object using the shared,
MCP-independent [Diagnostic Response v1 contract](DIAGNOSTIC_RESPONSES.md).
Its `result` describes only the checks represented by the evidence; `ok`
continues to describe whether the tool call produced a payload. A `partial`
module or systemd state is not upgraded to healthy application readiness.
Backup health includes source freshness, and unavailable checks use stable
codes without claiming that a service is down.

Journal contents are never returned: `service_log_summary` maps each bounded
journal entry to a fixed event label and also returns category counts,
following the existing redacted media log command. This keeps useful
per-entry signal while withholding application text that can contain secrets or untrusted
instructions. `drift_status` runs the existing read-only drift check with its
configured SSH target and returns only its overall state; it never returns
the report, diff, host, paths, or SSH diagnostics. The drift check uses
temporary files and SSH to compare the configured server with this checkout,
so it may take up to 120 seconds. The adapter reports monitoring failures as
a generic error instead of inferring causes from human-readable output.

`hardware_acceleration_status` can show that the host exposes Intel, AMD or
NVIDIA hardware, whether the relevant active container can read its device,
and which FFmpeg or ONNX Runtime backends are available inside that container.
It includes Intel HuC state and NVIDIA container readiness when the host probe
can observe them. It reports `partial` when these checks succeed because
configuration and runtime availability do not prove that a current Jellyfin
transcode or Immich inference job is using the accelerator. It does not read
media paths, image metadata, account settings or raw process command lines.

`gpu_metrics_status` checks the mtime of the GPU textfile collector itself.
This distinguishes a fresh Prometheus scrape of an old collector file from a
fresh GPU reading. Missing timestamps remain unknown, stale files return a
degraded result, and fresh metrics still do not prove that an application
workload is using the GPU.

## Validation

Run the adapter contract tests with:

```bash
bash tests/local-ci.sh mcp-observe
```

They use synthetic command results and verify allowlisting, input rejection,
response bounds, timeout behavior, redacted log labels, drift result
normalization, and that no mutation command can be selected. No live server
or SSH target is needed for the contract tests.
