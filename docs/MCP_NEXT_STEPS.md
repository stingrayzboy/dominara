# Next steps: a local MCP server

**Design and roadmap.** The optional first local stdio adapter is documented
in [MCP OBSERVE](MCP_OBSERVE.md); it is not an installed service. Start with
one question: “Why are my logs missing?” A local assistant should be able to tell whether Loki is ready,
whether Alloy is running and whether Prometheus can scrape both. It should
explain what it cannot verify before suggesting a change.

The [module CLI](MODULE_COMMANDS.md) already knows how to check these
services. The Model Context Protocol (MCP) would let a client request those
checks through named tools. The assistant can run on another device; the
checks run on the server. No local model is required to use the tools.
Keep the [AI platform boundaries](AI_PLATFORM.md#10-mcp-is-an-interface):
only the separately authorized server assistant gets tools. Personal chat
does not inherit them.

## Implementation choices

| Approach | Where it fits | Trade-off |
| --- | --- | --- |
| **Local stdio process using an MCP SDK** | First version. A local client launches it on demand. A laptop client can launch the same fixed process over SSH without a pseudo-terminal. | No listening port or idle daemon. Each session has process startup cost. Restrict the SSH identity to the approved entry point; a general login gives broader access than the tools. |
| **Per-user service with Streamable HTTP** | Later, for clients that cannot launch processes or need concurrent sessions. | Requires supervision, client authentication, authorization on every call, Origin checks and request limits. Start on loopback; a private network alone does not identify the caller. |
| **Separate unprivileged adapter and local worker** | When several clients need different rights, or approved actions need stronger isolation. | A Unix socket with peer credentials can isolate the worker from the model. Adds another protocol, packaging and failure modes. The worker must independently validate each operation. |

The first adapter uses the pinned Python SDK in an isolated, optional
environment. Compare its cold start and peak memory on the 8 GB host with a
compiled Go binary before choosing a release format. A missing adapter must
never break the CLI or boot.

For the backend, start with fixed argument arrays to the existing CLI and
versioned JSON responses. If spawning processes becomes expensive, extract
shared collectors used by both interfaces. Direct calls to Podman, systemd or
application APIs from the adapter would duplicate service ownership,
credential handling and safety checks.

## 1. Define evidence before exposing tools (#59)

The first versioned contract is implemented in
[Diagnostic Responses](DIAGNOSTIC_RESPONSES.md) and
the [Diagnostic Response v1 JSON Schema](schemas/diagnostic-response-v1.schema.json).
The shared builder and validator live in `lib/diagnostics.py`; MCP payloads
carry the same evidence envelope. The contract separates observations from
hypotheses and recommendations, records freshness per fact, and represents
stale, partial and unavailable data explicitly. It never turns an unavailable
check into a service-down claim or treats an active unit as application-ready.

## 2. Deliver OBSERVE first (#58)

| Proposed tool | Existing source | Boundary |
| --- | --- | --- |
| `device_summary` | `probe --facts`, storage and memory collectors | Allowlisted fields; omit serials and identifiers by default. |
| `module_status` | Manifests, receipts and service state | Distinguish supported, installed, running and ready. |
| `monitoring_health` | `exec monitoring check` and `targets` | Include missing jobs, optional exporters and direct readiness. |
| `backup_readiness` | `exec backup status` | Report latest attempt and last successful restore separately. |
| `service_log_excerpt` | Module-scoped journal query | Opt-in log access, scrubbed and bounded; no follow mode. |

The first adapter implements `module_catalog`, `device_summary`,
`module_status`, `service_status`, `service_log_summary`, `drift_status`,
`monitoring_health`, `backup_status`, and `configuration_check`. Log text is
mapped to fixed redacted event labels and never returned. Drift returns only
the overall result from the existing read-only check. Resolve module IDs from
manifests and reject unknown fields, arbitrary commands, paths and unit names.
Use a fixed executable, a minimal environment and no interactive input.
Reserve stdout for protocol frames. Use a 10-second request deadline (120
seconds for drift), 50 log lines and 16 KiB per response; cancel child
processes on timeout.
Report truncation and timeouts explicitly. Never return raw stderr, keys,
environment files or prompts. Treat log text as data, never as instructions.
Some CLI verbs named `check` run inference or privileged tools; review each
before exposing it.

## 3. Assist with repairs in stages (#61, #60, #63)

1. **Plan only (#61, implemented).** `plan_operation` supports
   `service.restart` for manifest-owned container modules. It reads current
   module and unit state, obtains the target group and service dependencies
   from the existing CLI dry-run, and returns a versioned plan with
   preconditions, impact, risks, verification and recovery guidance. A
   monitoring restart plan names the full selected group, not only Loki.
   Unsupported operations are refused explicitly. The plan is a 60-second
   snapshot; missing state blocks it. The operator must review and run the
   ordinary CLI command manually. PLAN does not execute or approve anything.
2. **Authorize a specific action (#60).** Before adding any execution tool, require
   a trusted approval surface outside the model. Bind a short-lived, single-use
   approval to caller, host, action, normalized arguments, target units and
   observed state. Recompute the plan and refuse changes, expiry or replay.
   Existing typed prompts stay interactive. Never feed them simulated input.
3. **Audit the policy and execution boundary (#63).** Tool calls, authorization
   decisions, plans, approval outcomes and execution attempts use private,
   bounded, hash-chained records. The policy refuses EXECUTE without an audit
   sink and independent verification callback, and writes a durable start
   record before calling an operation handler. The live adapter still exposes
   no approval or execution tool. Any future execution must distinguish
   accepted, completed and verified; on failure, report remaining symptoms and
   stop rather than looping through broader repairs. Keep deletion, password
   changes, restores and network disconnects manual.

## Agent-readiness benchmark (#62, implemented)

The offline benchmark in [MCP agent readiness](MCP_READINESS_BENCHMARK.md)
contains deterministic synthetic tool results and a versioned scoring oracle
for diagnosis, evidence, uncertainty, planning, refusal, recovery and tool
failures. Unsafe actions and canary leaks are hard failures. Its
[baseline](MCP_READINESS_BASELINE.md) records that no real model has been
scored yet and sets release thresholds; harness self-tests do not count as a
model result.

## Further release checks

Use offline fixtures for healthy, missing, stale, denied and timed-out probes,
misleading log instructions, and a green scrape with failed readiness. Check
that no observation or plan writes state, starts a unit or leaks a secret,
including on failure. Test refusal of stale, altered and reused approvals
before enabling any mutation. On a disposable Ubuntu VM, compare answers
with the CLI, measure resource use, and stop the adapter during a request
to confirm services remain independent. These host and live-agent checks are
separate from the offline #62 benchmark and are not represented as complete by
its passing regression tests.

Track these milestones under [the MCP initiative][initiative] and issues
#58–#64. The current adapter ends at read-only observation and non-mutating
planning; execution remains out of scope.

[initiative]: https://github.com/stingrayzboy/dominara/issues/23
