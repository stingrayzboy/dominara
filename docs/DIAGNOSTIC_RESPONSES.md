# Diagnostic response contract

Dominara diagnostic consumers share the language-independent
[Diagnostic Response v1 JSON Schema](schemas/diagnostic-response-v1.schema.json).
The dependency-free builder and validator live in `lib/diagnostics.py`; MCP
tools use that implementation instead of keeping an MCP-only copy of the
contract. Other interfaces can validate against the same schema and use the
same builder.

## Meaning

Every response records `schema_version`, a stable `code`, the collection time
`observed_at`, affected `scope`, evidence `facts`, optional `hypotheses` and
`recommendations`, `unknown` items, and explicit `redacted` and `truncated`
flags. Each fact names its `source`, has a stable `id`, and records its own
source observation time. `age_seconds` and `freshness` are source-specific;
there is no universal freshness window. When age or a safe timestamp is
unavailable, use `age_seconds: null`, `observed_at: null` when the timestamp
itself is unavailable, and `freshness: "unknown"`.

The result states what the evidence supports:

| Result | Meaning |
| --- | --- |
| `healthy` | All checks represented by this response completed and passed. It does not claim untested end-to-end behavior. |
| `degraded` | Collected evidence shows a failed, stale or otherwise unhealthy condition. |
| `partial` | Some useful evidence exists, but the response cannot establish the full requested condition. |
| `unavailable` | The check could not collect enough evidence to conclude. The stable `code` says why. |

An active systemd unit is evidence of unit state, not proof that its
application is ready. A recent Prometheus scrape is not proof that the
underlying collector file is fresh. Facts and hypotheses are separate:
hypotheses must cite supporting and contradicting fact IDs. If evidence does
not support a cause, return no hypothesis. Recommendations identify whether
they are a next check or a least-disruptive action and cite their evidence.

## Examples

A known degraded result with fresh evidence and an explicitly tentative cause:

```json
{
  "schema_version": 1,
  "result": "degraded",
  "code": "LOKI_NOT_READY",
  "observed_at": "2026-12-16T10:00:00Z",
  "scope": {"module_id": "monitoring", "service_id": "loki", "resource_ids": ["loki"], "dependencies": ["prometheus"]},
  "facts": [
    {"id": "loki.target", "source": "prometheus.targets", "name": "health", "value": "up", "observed_at": "2026-12-16T09:59:52Z", "age_seconds": 8, "freshness": "fresh"},
    {"id": "loki.ready", "source": "loki.readiness", "name": "http_status", "value": 503, "observed_at": "2026-12-16T10:00:00Z", "age_seconds": 0, "freshness": "fresh"}
  ],
  "hypotheses": [
    {"id": "startup", "statement": "Loki may still be starting.", "supporting_fact_ids": ["loki.ready", "loki.target"], "contradicting_fact_ids": []}
  ],
  "recommendations": [
    {"kind": "next_check", "statement": "Recheck readiness after the startup interval.", "evidence_fact_ids": ["loki.ready"]}
  ],
  "unknown": ["End-to-end log delivery was not checked."],
  "redacted": false,
  "truncated": false
}
```

Stale evidence stays visible and makes the result degraded:

```json
{
  "schema_version": 1,
  "result": "degraded",
  "code": "BACKUP_STALE",
  "observed_at": "2026-12-28T10:00:00Z",
  "scope": {"module_id": "backup", "service_id": null, "resource_ids": ["backup-drive"], "dependencies": []},
  "facts": [
    {"id": "backup.last_success", "source": "backup.metrics", "name": "last_successful_backup", "value": "2026-12-20T10:00:00Z", "observed_at": "2026-12-20T10:00:00Z", "age_seconds": 691200, "freshness": "stale"}
  ],
  "hypotheses": [],
  "recommendations": [
    {"kind": "next_check", "statement": "Review backup history and the mounted backup drive before queueing another job.", "evidence_fact_ids": ["backup.last_success"]}
  ],
  "unknown": [],
  "redacted": false,
  "truncated": false
}
```

An unavailable check does not claim the service is down:

```json
{
  "schema_version": 1,
  "result": "unavailable",
  "code": "SERVICE_UNAVAILABLE",
  "observed_at": "2026-12-28T10:00:00Z",
  "scope": {"module_id": "media", "service_id": "jellyfin", "resource_ids": ["jellyfin"], "dependencies": []},
  "facts": [],
  "hypotheses": [],
  "recommendations": [],
  "unknown": ["The service state could not be collected."],
  "redacted": false,
  "truncated": false
}
```

## Bounds and privacy

Diagnostic objects are limited to 8 KiB; complete MCP tool responses remain
limited to 16 KiB. Fact and list counts, identifiers, values and prose lengths
are validated by the shared builder. An oversized diagnostic becomes a
minimal `partial` response with code `DIAGNOSTIC_TRUNCATED`; it never drops
details silently. The enclosing tool also preserves its existing bounded
response and stable error behavior.

Callers must pass allowlisted, normalized values to the builder. Never pass
raw command output, environment contents, paths, credentials, or unredacted
journal text. Set `redacted` when sensitive or untrusted source material was
withheld. The MCP log summary contains only fixed event categories and marks
that response redacted; its diagnostic states that categories do not establish
a root cause. Missing source data is named in `unknown`, never filled with an
invented healthy value.

The JSON Schema enforces the payload shape and local field constraints.
Evidence references are cross-field constraints: `lib/diagnostics.py` also
checks every hypothesis and recommendation reference against the fact IDs in
the same response. Other implementations must apply that semantic rule after
schema validation. Contract tests cover invalid shapes, evidence references,
stale and unknown freshness, redaction, truncation, and stable failure
results. See [MCP OBSERVE](MCP_OBSERVE.md) for its tool inventory.
