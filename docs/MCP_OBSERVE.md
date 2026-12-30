# Dominara MCP OBSERVE and PLAN

**Optional local stdio adapter.** The current milestone exposes eleven
read-only OBSERVE tools for platform facts, modules and services, monitoring
health, backup status, and settings validation, plus one non-mutating PLAN
tool for manifest-owned service restarts.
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
Current diagnostic tools are explicitly registered as `OBSERVE`. The
`plan_operation` tool is separately registered as `PLAN` and can only call the
dedicated non-mutating planner. `EXECUTE` is disabled by default and has no
registered tool. Only `OBSERVE` tools can use the direct registration path;
`EXECUTE` requires the operation-bound executor. There is no MCP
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

## Audit records

Every tool call writes a request record, authorization decision and bounded
completion or failure record. The local UID is included when local identity
resolves; each request also records the server-created session ID, tool and
permission, normalized operation, validated target identifiers, parameter
fingerprint, stable decision code and UTC timestamp.
PLAN results link to their `plan_id`; approval references are hashed. Raw tool
arguments, environment values, credentials and command output are never
stored. Approval and execution calls through the dependency-free policy also
record denials, expiry, replay, revocation, policy disablement and stable
outcomes. A policy disablement revokes outstanding approvals even when the
audit sink is unavailable; revocation and disablement still take effect and
the call reports `AUDIT_UNAVAILABLE` in that case.

Records are stored at
`$XDG_STATE_HOME/dominara/mcp-audit.jsonl`, falling back to
`~/.local/state/dominara/mcp-audit.jsonl`. The directory is owner-only (0700)
and files are owner-only (0600). The current file is limited to 1 MiB and
three rotated files are retained, for a maximum of about 4 MiB. Rotation drops
the oldest segment. Read the file as the account that runs the adapter; it is
not exposed as an MCP tool.

Each record contains a sequence number and SHA-256 link to the preceding
retained record. Changed, reordered or malformed records stop subsequent tool
calls with `AUDIT_UNAVAILABLE`. This detects accidental edits and edits that
do not rebuild the chain. A deleted record is detected when its predecessor is
still retained; rotation intentionally drops old prefixes, and a local log
cannot prove that its newest tail was not truncated. It does not protect
against the account owner or root rewriting the log and its hashes. If a
required record cannot be stored, the tool call is refused. EXECUTE policy
construction also refuses to enable mutations without an audit sink and an
independent verification callback for every operation. It must durably record
`execution_started` before calling a handler. If recording a later outcome
fails, the durable start remains and the result is unknown rather than silently
reported as verified. A successful execution record means the handler's
independent verification callback passed; a failed check is recorded as
`VERIFICATION_FAILED`.

The interactive setup offers this adapter after installing or adding a
module. From an existing installation, set it up any time with:

```bash
dominara mcp setup
```

The same command works from a checkout after the `dominara` command is on your
`PATH`. You can also run the setup script directly from the checkout:

```bash
scripts/setup-mcp-observe.sh
```

The script asks before creating a private optional environment and downloading
the pinned SDK. It also supports `--dry-run`; `--yes` skips the MCP setup
prompt after you have reviewed the plan. Python 3.11 or newer with
venv/ensurepip support is required. If Ubuntu lacks the matching package, such
as `python3.14-venv`, setup asks separately before installing it with sudo.
Declining leaves the system and MCP environment unchanged. Configure the MCP
client to use the checkout's `scripts/mcp-observe-launch.sh` as its command.
The launcher uses the private environment created by setup and starts a
transient user scope with a 512 MiB memory maximum, swap disabled for that
scope, a 100% CPU quota (one core) and a 32-task limit. The scope is collected
when the client disconnects or the process exits. Launch fails if the
environment, systemd user runtime or `systemd-run` is unavailable.

The adapter caps serialized tool arguments at 16 KiB, handler concurrency at
four requests and each encoded tool response at 16 KiB. Ordinary child
commands have a 10-second deadline; drift commands can run for up to 120
seconds. Each child deadline is clamped to the remaining 120-second child
execution budget measured from handler entry. This budget is enforced when a
handler starts child commands; it does not forcibly preempt synchronous Python
work or cancel a request while a stdio session remains connected. Child stdout
is bounded while it is read, and timed-out child processes are terminated.
The MCP SDK parses a stdio JSON-RPC frame before the tool argument cap runs,
so the frame itself is protected by the process memory scope rather than a
pre-parse byte limit. These bounds apply to this MCP process and its children;
they do not set limits on other Dominara services.

For a manual foreground run without the cgroup scope:

```bash
~/.local/share/dominara-mcp/bin/python scripts/mcp-observe.py
```

Keep stdout reserved for MCP protocol frames. Diagnostics are returned as
stable error codes; raw command stderr is withheld.

## Resource measurement

The owner-selected test bench ran Ubuntu 26.04.1 LTS on an AMD Ryzen 7 5800X
8-core CPU with 16 GB installed RAM (15.0 GiB visible to Ubuntu) and 4 GiB
swap, using cgroup v2. This is not an 8 GiB physical host. The MCP process
was limited to 512 MiB with swap disabled, one CPU, and 32 tasks; the
measurements below validate that scope and adapter workload only. They do not
establish compatibility with an untested 8 GiB physical system.

One run measured cgroup counters after one second idle, then made four
concurrent `device_summary` requests; all four read-only requests succeeded.
A separate live call with a 17,000-character `module_status` argument returned
`REQUEST_TOO_LARGE`.

| Measurement | Result |
| --- | ---: |
| Idle `MemoryCurrent` | 64.1 MiB |
| `MemoryCurrent` after four requests | 66.6 MiB |
| `MemoryPeak` during the run | 119.2 MiB |
| `MemoryMax` / `MemorySwapMax` | 512 MiB / 0 |
| CPU quota | 1 core |
| CPU time for the request batch | 1.034 seconds over 4.421 seconds wall time |
| Tasks current / maximum | 6 / 32 |

A separate 512 MiB no-swap scope attempting a 640 MiB allocation terminated
with exit status 137. Closing the stdio session after canceling a read-only
request collected its MCP scope; this verifies disconnect cleanup, not
in-session request cancellation. Killing one uniquely named MCP scope caused
the client to observe a disconnect; a fresh session then succeeded. A hash
of running user services and rootless containers was identical before and
after these checks, and `dominara version` still succeeded after the adapter
stopped. In a later repeated batch, `device_summary` calls hit the configured
child `TIMEOUT`; a subsequent fresh batch succeeded. The scope is transient
and leaves no persistent service unit.

This was one measurement run on the selected test bench. It did not test a
physical 8 GiB host or an OOM inside the normal 512 MiB MCP scope.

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
| `plan_operation` | `operation`, `module_id` | Versioned, state-bound plan for `service.restart` | Manifest, status tools and `scripts/exec.sh <module> restart --dry-run` |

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
`PRECONDITION_FAILED`, `EXECUTION_FAILED`, `PLAN_UNSUPPORTED_OPERATION`,
`PLAN_PRECONDITION_UNAVAILABLE`, `PLAN_INVALID_REQUEST`, and output limit errors. Results
are capped at 16 KiB while child stdout is
read. Ordinary child commands have a ten-second deadline; drift has a
120-second deadline, with each child clamped to the remaining 120-second
child execution budget for its handler. This does not forcibly preempt
synchronous Python work. Commands receive no stdin, use fixed argument arrays,
and run with a minimal environment plus the validated per-user runtime
directory needed by systemd and rootless Podman. Their stderr and
unrecognized output are never returned. The adapter has no arbitrary command,
path, unit, or environment input and exposes no mutation tool. `plan_operation`
supports only `service.restart` for `ai-client`, `ai-server`, `files`, `media`,
`monitoring` and `photos`. These commands route through the shared
`lib/operations.sh` dry-run guard. Other modules and operations return
`PLAN_UNSUPPORTED_OPERATION`; the planner does not guess from a prompt.

## PLAN operation

Call `plan_operation` with `operation="service.restart"` and a manifest-owned
container `module_id`, such as `monitoring`. The planner reads module and unit
state, then invokes that module's existing `restart --dry-run` command through
the fixed Dominara dispatcher. It validates the preview against the module
manifest before returning a plan. A failed, malformed or out-of-manifest
preview fails closed without returning command output.

The version 1 plan includes the normalized operation, exact service targets,
affected scope, service and module dependencies, ordered steps, preconditions,
effects, alternatives, downtime and other risks, required permissions,
approval requirements, verification steps, recovery guidance and unknowns.
`plan_id` is a digest of the normalized planning output and observed-state
snapshot; the operation fingerprint includes that ID and the normalized
parameters. A later approval can therefore bind to a ready plan's exact
snapshot. The plan
is valid for 60 seconds, but no MCP approval or execution surface exists yet.
The operator must review it and use the ordinary Dominara CLI confirmation.

A plan with missing module or unit state is returned as `blocked`. Service
state is not application readiness. For monitoring, verify the post-restart
state with `service_status` and `monitoring_health`. Restart plans have no
automatic rollback; if a service fails, inspect its bounded log summary and
correct the cause before retrying. Regenerate a plan after its validity window
or whenever state changes.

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
normalization, dedicated PLAN registration, plan fingerprints, blocked
preconditions, audit correlation and redaction, private file permissions,
rotation and tamper detection, fail-closed audit errors, and that plan
generation uses only the existing dry-run path.
No live server or SSH target is needed for the contract tests.
