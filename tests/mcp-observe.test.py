#!/usr/bin/env python3
"""Contract tests for the optional read-only MCP adapter."""

import importlib.util
import json
import stat
import subprocess
import sys
import threading
import tempfile
import types
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

SOURCE = Path(__file__).resolve().parents[1] / "scripts" / "mcp-observe.py"
spec = importlib.util.spec_from_file_location("mcp_observe", SOURCE)
observe = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(observe)
DIAGNOSTICS_SOURCE = Path(__file__).resolve().parents[1] / "lib" / "diagnostics.py"
diagnostics_spec = importlib.util.spec_from_file_location("dominara_diagnostics", DIAGNOSTICS_SOURCE)
diagnostics = importlib.util.module_from_spec(diagnostics_spec)
assert diagnostics_spec.loader is not None
diagnostics_spec.loader.exec_module(diagnostics)


class AuthorizationTests(unittest.TestCase):
    def setUp(self):
        self.now = [100.0]
        self.audit_records = []
        self.revalidate = Mock(return_value=True)
        self.action = Mock(return_value="done")
        self.verify = Mock(return_value=True)
        self.handler = observe.mcp_authorization.OperationHandler(self.revalidate, self.action, self.verify)
        self.policy = observe.mcp_authorization.AuthorizationPolicy(
            execute_enabled=True, operation_handlers={"module.install": self.handler},
            approval_ttl_seconds=30, approval_provider=lambda _principal, _operation: True,
            audit_sink=self.audit_records.append,
            clock=lambda: self.now[0]
        )
        self.principal = observe.mcp_authorization.Principal("unix-uid:1000", "session-a")
        self.other_principal = observe.mcp_authorization.Principal("unix-uid:1001", "session-b")
        self.other_session = observe.mcp_authorization.Principal("unix-uid:1000", "session-b")
        self.operation = observe.mcp_authorization.Operation(
            "module.install", "photos", {"profile": "default", "force": False}
        )

    def test_observe_and_plan_require_identity_and_execute_is_disabled_by_default(self):
        policy = observe.mcp_authorization.AuthorizationPolicy()
        policy.authorize(observe.mcp_authorization.Permission.OBSERVE, self.principal)
        policy.authorize(observe.mcp_authorization.Permission.PLAN, self.principal)
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "AUTH_IDENTITY_UNAVAILABLE"):
            policy.authorize(observe.mcp_authorization.Permission.OBSERVE, None)
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "EXECUTE_DISABLED"):
            policy.authorize(observe.mcp_authorization.Permission.EXECUTE, self.principal)
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "EXECUTE_DISABLED"):
            policy.issue_approval(self.principal, self.operation)

    def test_approval_requires_confirmation_and_is_bound_to_principal_session_and_parameters(self):
        declining = observe.mcp_authorization.AuthorizationPolicy(
            execute_enabled=True, operation_handlers={"module.install": self.handler},
            approval_provider=lambda _principal, _operation: False,
            audit_sink=self.audit_records.append,
        )
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "APPROVAL_REQUIRED"):
            declining.issue_approval(self.principal, self.operation)
        unavailable = observe.mcp_authorization.AuthorizationPolicy(
            execute_enabled=True, operation_handlers={"module.install": self.handler},
            audit_sink=self.audit_records.append,
        )
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "APPROVAL_UNAVAILABLE"):
            unavailable.issue_approval(self.principal, self.operation)
        failing_provider = observe.mcp_authorization.AuthorizationPolicy(
            execute_enabled=True, operation_handlers={"module.install": self.handler},
            approval_provider=lambda _principal, _operation: (_ for _ in ()).throw(RuntimeError("synthetic-secret")),
            audit_sink=self.audit_records.append,
        )
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "APPROVAL_UNAVAILABLE") as denied:
            failing_provider.issue_approval(self.principal, self.operation)
        self.assertNotIn("synthetic-secret", str(denied.exception))
        self.assertFalse(any("synthetic-secret" in str(event) for event in self.audit_records))
        approval = self.policy.issue_approval(self.principal, self.operation)
        changed = observe.mcp_authorization.Operation(
            "module.install", "photos", {"profile": "default", "force": True}
        )
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "APPROVAL_WRONG_PRINCIPAL"):
            self.policy.execute(self.other_principal, self.operation, approval)
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "APPROVAL_WRONG_PRINCIPAL"):
            self.policy.execute(self.other_session, self.operation, approval)
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "APPROVAL_SCOPE_MISMATCH"):
            self.policy.execute(self.principal, changed, approval)
        self.action.side_effect = lambda operation: operation.parameters["profile"]
        self.assertEqual(self.policy.execute(
            self.principal, self.operation, approval,
        ), "default")
        bound_operation = self.action.call_args.args[0]
        self.assertEqual(bound_operation.parameters, self.operation.parameters)
        self.assertIsNot(bound_operation.parameters, self.operation.parameters)
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "APPROVAL_REPLAYED"):
            self.policy.execute(self.principal, self.operation, approval)
        self.action.assert_called_once()
        reasons = [event.get("reason_code") for event in self.audit_records]
        self.assertIn("APPROVAL_WRONG_PRINCIPAL", reasons)
        self.assertIn("APPROVAL_SCOPE_MISMATCH", reasons)
        self.assertIn("APPROVAL_REPLAYED", reasons)
        self.assertTrue(any(event["event"] == "execution_completed" for event in self.audit_records))
        self.assertTrue(all("approval_ref" not in event or event["approval_ref"] != approval for event in self.audit_records))

    def test_expired_revoked_and_failed_preconditions_never_call_action(self):
        self.revalidate.reset_mock()
        self.action.reset_mock()
        policy = observe.mcp_authorization.AuthorizationPolicy(
            execute_enabled=True, operation_handlers={"module.install": self.handler},
            approval_ttl_seconds=30, approval_provider=lambda _principal, _operation: True,
            audit_sink=self.audit_records.append,
            clock=lambda: self.now[0],
        )
        expired = policy.issue_approval(self.principal, self.operation)
        self.now[0] = 130.0
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "APPROVAL_EXPIRED"):
            policy.execute(self.principal, self.operation, expired)

        self.now[0] = 131.0
        revoked = policy.issue_approval(self.principal, self.operation)
        policy.revoke(self.principal, revoked)
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "APPROVAL_REVOKED"):
            policy.execute(self.principal, self.operation, revoked)

        stale = policy.issue_approval(self.principal, self.operation)
        self.revalidate.return_value = False
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "PRECONDITION_FAILED"):
            policy.execute(self.principal, self.operation, stale)
        self.action.assert_not_called()
        self.assertIn("APPROVAL_EXPIRED", [event.get("reason_code") for event in self.audit_records])
        self.assertIn("PRECONDITION_FAILED", [event.get("reason_code") for event in self.audit_records])

    def test_disabling_execute_revokes_all_issued_approvals(self):
        approval = self.policy.issue_approval(self.principal, self.operation)
        action = self.action
        self.policy.disable_execution()
        self.assertFalse(self.policy.execute_enabled)
        self.assertIn("execution_disabled", [event["event"] for event in self.audit_records])
        revoked = [event for event in self.audit_records if event["event"] == "approval_revoked"]
        self.assertTrue(any(event.get("approval_ref") for event in revoked))
        self.assertTrue(all(event.get("approval_ref") != approval for event in revoked))
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "EXECUTE_DISABLED"):
            self.policy.execute(self.principal, self.operation, approval)
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "EXECUTE_DISABLED"):
            self.policy.issue_approval(self.principal, self.operation)
        action.assert_not_called()

    def test_disable_execution_stays_disabled_when_audit_write_fails(self):
        approval = self.policy.issue_approval(self.principal, self.operation)
        self.policy._audit_sink = lambda _event: (_ for _ in ()).throw(OSError("synthetic-secret"))
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "AUDIT_UNAVAILABLE"):
            self.policy.disable_execution()
        self.assertFalse(self.policy.execute_enabled)
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "AUDIT_UNAVAILABLE"):
            self.policy.execute(self.principal, self.operation, approval)
        self.action.assert_not_called()

    def test_audit_ids_remain_valid_when_token_entropy_starts_with_punctuation(self):
        with tempfile.TemporaryDirectory() as root:
            writer = observe.mcp_audit.AuditWriter(Path(root) / "mcp-audit.jsonl")
            policy = observe.mcp_authorization.AuthorizationPolicy(
                execute_enabled=True, operation_handlers={"module.install": self.handler},
                approval_ttl_seconds=30, approval_provider=lambda _principal, _operation: True,
                audit_sink=writer.append,
            )
            with patch.object(observe.mcp_authorization.secrets, "token_urlsafe", return_value="_leading-punctuation"):
                approval = policy.issue_approval(self.principal, self.operation)
            records = [json.loads(line)["event"] for line in writer.path.read_text().splitlines()]
            self.assertTrue(approval.startswith("approval-_"))
            self.assertTrue(all(record["request_id"].startswith("request-") for record in records))
            self.assertTrue(all(observe.mcp_audit.safe_identifier(record["request_id"]) for record in records))

    def test_revocation_stays_effective_when_audit_write_fails(self):
        approval = self.policy.issue_approval(self.principal, self.operation)
        self.policy._audit_sink = lambda _event: (_ for _ in ()).throw(OSError("synthetic-secret"))
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "AUDIT_UNAVAILABLE"):
            self.policy.revoke(self.principal, approval)
        self.policy._audit_sink = self.audit_records.append
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "APPROVAL_REVOKED"):
            self.policy.execute(self.principal, self.operation, approval)
        self.action.assert_not_called()

    def test_limits_unknown_operations_and_callback_errors_fail_safely(self):
        with self.assertRaises(ValueError):
            observe.mcp_authorization.AuthorizationPolicy(approval_ttl_seconds=301)
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "AUTH_UNKNOWN_OPERATION"):
            self.policy.issue_approval(
                self.principal, observe.mcp_authorization.Operation("shell.run", "host", {}),
            )
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "AUTH_INVALID_OPERATION"):
            self.policy.issue_approval(
                self.principal,
                observe.mcp_authorization.Operation("module.install", "photos", {1: "ambiguous-key"}),
            )
        approval = self.policy.issue_approval(self.principal, self.operation)
        self.revalidate.side_effect = lambda operation: operation.parameters.update({"force": True}) or True
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "AUTH_INVALID_OPERATION"):
            self.policy.execute(self.principal, self.operation, approval)
        approval = self.policy.issue_approval(self.principal, self.operation)
        self.revalidate.side_effect = RuntimeError("synthetic-secret")
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "PRECONDITION_UNAVAILABLE"):
            self.policy.execute(self.principal, self.operation, approval)
        approval = self.policy.issue_approval(self.principal, self.operation)
        self.revalidate.side_effect = None
        self.revalidate.return_value = True
        self.action.side_effect = RuntimeError("synthetic-secret")
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "EXECUTION_FAILED") as raised:
            self.policy.execute(self.principal, self.operation, approval)
        self.assertNotIn("synthetic-secret", str(raised.exception))
        self.assertIn("EXECUTION_FAILED", [event.get("reason_code") for event in self.audit_records])

    def test_verification_failure_is_recorded_after_action_without_claiming_success(self):
        policy = observe.mcp_authorization.AuthorizationPolicy(
            execute_enabled=True, operation_handlers={"module.install": self.handler},
            approval_provider=lambda _principal, _operation: True, audit_sink=self.audit_records.append,
        )
        approval = policy.issue_approval(self.principal, self.operation)
        self.verify.return_value = False
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "VERIFICATION_FAILED"):
            policy.execute(self.principal, self.operation, approval)
        self.action.assert_called_once()
        failed = [event for event in self.audit_records if event["event"] == "execution_failed"][-1]
        self.assertEqual(failed["reason_code"], "VERIFICATION_FAILED")
        self.assertEqual(failed["verification"], "failed")
        self.assertFalse(any(event["event"] == "execution_completed" for event in self.audit_records))

    def test_mutation_requires_audit_and_audit_failure_prevents_execution(self):
        with self.assertRaisesRegex(ValueError, "EXECUTE requires an audit sink"):
            observe.mcp_authorization.AuthorizationPolicy(execute_enabled=True)
        def fail_audit(_event):
            raise OSError("synthetic-secret")
        policy = observe.mcp_authorization.AuthorizationPolicy(
            execute_enabled=True, operation_handlers={"module.install": self.handler},
            approval_provider=lambda _principal, _operation: True, audit_sink=fail_audit,
        )
        with self.assertRaisesRegex(observe.mcp_authorization.AuthorizationError, "AUDIT_UNAVAILABLE"):
            policy.issue_approval(self.principal, self.operation)
        self.action.assert_not_called()


class AuditWriterTests(unittest.TestCase):
    def event(self, number=1):
        return {
            "event": "tool_completed", "request_id": f"request-{number}",
            "correlation_id": f"request-{number}", "session_id": "session-test",
            "principal_id": "unix-uid:1000", "tool": "module_status",
            "permission": "observe", "operation": "module_status",
            "target_resources": ["module:photos"],
            "parameters_fingerprint": "a" * 64, "decision": "allowed",
            "outcome": "completed",
        }

    def test_audit_records_are_private_bounded_and_rotate_with_chain_intact(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "state" / "mcp-audit.jsonl"
            writer = observe.mcp_audit.AuditWriter(path, max_bytes=1024, keep_rotated=2)
            for number in range(1, 13):
                writer.append(self.event(number))
            self.assertEqual(stat.S_IMODE(path.parent.stat().st_mode), 0o700)
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
            self.assertEqual(stat.S_IMODE(path.with_name(path.name + ".lock").stat().st_mode), 0o600)
            self.assertTrue(path.with_name(path.name + ".1").is_file())
            self.assertTrue(path.with_name(path.name + ".2").is_file())
            self.assertFalse(path.with_name(path.name + ".3").exists())
            writer.append(self.event(13))
            records = [json.loads(line) for line in path.read_text().splitlines()]
            self.assertGreater(records[0]["sequence"], 1)
            self.assertEqual(records[-1]["sequence"], 13)
            self.assertEqual(records[-1]["event"]["request_id"], "request-13")

    def test_changed_or_incomplete_audit_records_fail_closed(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "mcp-audit.jsonl"
            writer = observe.mcp_audit.AuditWriter(path)
            writer.append(self.event())
            record = json.loads(path.read_text())
            record["event"]["decision"] = "denied"
            path.write_text(json.dumps(record, separators=(",", ":")) + "\n")
            with self.assertRaisesRegex(observe.mcp_audit.AuditError, "changed"):
                writer.append(self.event(2))
            path.write_bytes(b"not a complete record")
            with self.assertRaisesRegex(observe.mcp_audit.AuditError, "incomplete"):
                writer.append(self.event(3))

            deleted_path = Path(root) / "deleted-audit.jsonl"
            deleted_writer = observe.mcp_audit.AuditWriter(deleted_path)
            for number in range(1, 4):
                deleted_writer.append(self.event(number))
            records = deleted_path.read_text().splitlines()
            deleted_path.write_text(records[0] + "\n" + records[2] + "\n")
            with self.assertRaisesRegex(observe.mcp_audit.AuditError, "chain is broken"):
                deleted_writer.append(self.event(4))

    def test_audit_rejects_unapproved_fields_and_symlinked_log(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "mcp-audit.jsonl"
            writer = observe.mcp_audit.AuditWriter(path)
            event = self.event()
            event["password"] = "synthetic-secret"
            with self.assertRaisesRegex(observe.mcp_audit.AuditError, "unsupported fields"):
                writer.append(event)
            target = Path(root) / "outside.log"
            target.write_text("kept\n")
            path.symlink_to(target)
            with self.assertRaises(observe.mcp_audit.AuditError):
                writer.append(self.event())
            self.assertEqual(target.read_text(), "kept\n")


class ObserveTests(unittest.TestCase):
    def test_mcp_requests_reject_oversize_and_enforce_four_call_limit(self):
        calls = []
        principal = observe.mcp_authorization.Principal("unix-uid:1000", "session-a")

        def capture(value):
            calls.append(value)
            return {"schema": 1, "ok": True}

        wrapped = observe._authorized_tool(capture, observe.mcp_authorization.Permission.OBSERVE)
        with patch.object(observe, "_local_principal", return_value=principal):
            too_large = wrapped("x" * (observe.MAX_REQUEST_BYTES + 1))
        self.assertEqual(too_large["error"]["code"], "REQUEST_TOO_LARGE")
        self.assertEqual(calls, [])
        def large_response():
            return {"schema": 1, "ok": True, "payload": "y" * observe.MAX_RESPONSE_BYTES}

        oversized_result = observe._authorized_tool(
            large_response, observe.mcp_authorization.Permission.OBSERVE,
        )
        with patch.object(observe, "_local_principal", return_value=principal):
            too_much_output = oversized_result()
        self.assertEqual(too_much_output["error"]["code"], "RESPONSE_TOO_LARGE")

        active = [0]
        peak = [0]
        lock = threading.Lock()
        all_entered = threading.Event()
        release = threading.Event()

        def slow(value):
            with lock:
                active[0] += 1
                peak[0] = max(peak[0], active[0])
                if active[0] == observe.MAX_CONCURRENT_REQUESTS:
                    all_entered.set()
            release.wait(3)
            with lock:
                active[0] -= 1
            return {"schema": 1, "ok": True, "value": value}

        concurrent = observe._authorized_tool(slow, observe.mcp_authorization.Permission.OBSERVE)
        with patch.object(observe, "_local_principal", return_value=principal):
            with ThreadPoolExecutor(max_workers=observe.MAX_CONCURRENT_REQUESTS) as pool:
                futures = [pool.submit(concurrent, value) for value in range(observe.MAX_CONCURRENT_REQUESTS)]
                self.assertTrue(all_entered.wait(2), "four requests did not enter together")
                refused = concurrent("overflow")
                release.set()
                results = [future.result(timeout=2) for future in futures]
        self.assertEqual(refused["error"]["code"], "CONCURRENCY_LIMIT")
        self.assertEqual(peak[0], observe.MAX_CONCURRENT_REQUESTS)
        self.assertTrue(all(result["ok"] for result in results))

    def test_concurrent_tool_calls_keep_audit_chain_intact(self):
        principal = observe.mcp_authorization.Principal("unix-uid:1000", "session-a")
        with tempfile.TemporaryDirectory() as root:
            writer = observe.mcp_audit.AuditWriter(Path(root) / "mcp-audit.jsonl")
            audit_errors = []
            append = writer.append

            def checked_append(event):
                try:
                    append(event)
                except Exception as exc:
                    audit_errors.append(str(exc))
                    raise

            writer.append = checked_append

            def observe_value(value):
                return {"schema": 1, "ok": True, "value": value}

            wrapped = observe._authorized_tool(observe_value, observe.mcp_authorization.Permission.OBSERVE)
            with patch.object(observe, "_AUDIT", writer), patch.object(
                observe, "_local_principal", return_value=principal,
            ):
                with ThreadPoolExecutor(max_workers=observe.MAX_CONCURRENT_REQUESTS) as pool:
                    results = list(pool.map(wrapped, range(observe.MAX_CONCURRENT_REQUESTS)))

            if not all(result["ok"] for result in results):
                codes = [result.get("error", {}).get("code", "ok") for result in results]
                self.fail(f"concurrent calls returned {codes}; audit errors: {audit_errors}")
            records = [json.loads(line)["event"] for line in writer.path.read_text().splitlines()]
            self.assertEqual(len(records), observe.MAX_CONCURRENT_REQUESTS * 3)
            self.assertEqual(
                [record["event"] for record in records].count("tool_completed"),
                observe.MAX_CONCURRENT_REQUESTS,
            )

    def test_tool_deadline_prevents_late_child_and_stops_running_child(self):
        observe._TOOL_CONTEXT.deadline = observe.time.monotonic() - 1
        try:
            with patch.object(observe.subprocess, "Popen") as child:
                with self.assertRaisesRegex(observe.ObserveError, "TIMEOUT"):
                    observe._run([sys.executable, "-c", "pass"])
            child.assert_not_called()
        finally:
            del observe._TOOL_CONTEXT.deadline

        observe._TOOL_CONTEXT.deadline = observe.time.monotonic() + 0.05
        started = observe.time.monotonic()
        try:
            with self.assertRaisesRegex(observe.ObserveError, "TIMEOUT"):
                observe._run([sys.executable, "-c", "import time; time.sleep(2)"])
        finally:
            del observe._TOOL_CONTEXT.deadline
        self.assertLess(observe.time.monotonic() - started, 1)

    def test_shared_diagnostic_contract_builds_provenance_and_evidence_links(self):
        stamp = "2026-12-28T10:00:00Z"
        fact = diagnostics.make_fact(
            "loki.ready", "loki.readiness", "http_status", 503,
            observed_at=stamp, age_seconds=0, freshness="fresh",
        )
        result = diagnostics.build_diagnostic(
            "partial", "READINESS_INCOMPLETE", observed_at=stamp,
            scope={"module_id": "monitoring", "service_id": None,
                   "resource_ids": ["loki"], "dependencies": ["prometheus"]},
            facts=[fact],
            hypotheses=[{"id": "startup", "statement": "Loki may still be starting.",
                         "supporting_fact_ids": ["loki.ready"], "contradicting_fact_ids": []}],
            recommendations=[{"kind": "next_check", "statement": "Recheck readiness after startup.",
                              "evidence_fact_ids": ["loki.ready"]}],
            unknown=["End-to-end log delivery was not checked."],
        )
        diagnostics.validate_diagnostic(result)
        self.assertEqual(result["facts"][0]["source"], "loki.readiness")
        self.assertEqual(result["hypotheses"][0]["supporting_fact_ids"], ["loki.ready"])
        self.assertEqual(result["result"], "partial")

    def test_shared_diagnostic_contract_marks_stale_and_redacted_data_explicitly(self):
        stamp = "2026-12-20T10:00:00Z"
        fact = diagnostics.make_fact(
            "backup.last_success", "backup.metrics", "last_successful_backup", stamp,
            observed_at=stamp, age_seconds=8 * 86400, freshness="stale",
        )
        result = diagnostics.build_diagnostic(
            "degraded", "BACKUP_STALE", facts=[fact], redacted=True, truncated=True,
            unknown=["The backup failure log text was withheld."],
        )
        self.assertEqual(result["facts"][0]["freshness"], "stale")
        self.assertTrue(result["redacted"])
        self.assertTrue(result["truncated"])

    def test_shared_diagnostic_contract_rejects_malformed_and_unlinked_evidence(self):
        base = diagnostics.build_diagnostic("partial", "STATUS_UNKNOWN")
        malformed = dict(base)
        del malformed["unknown"]
        with self.assertRaises(diagnostics.DiagnosticValidationError):
            diagnostics.validate_diagnostic(malformed)
        malformed = dict(base)
        malformed["hypotheses"] = [{"id": "cause", "statement": "Possible cause.",
                                    "supporting_fact_ids": ["missing"], "contradicting_fact_ids": []}]
        with self.assertRaises(diagnostics.DiagnosticValidationError):
            diagnostics.validate_diagnostic(malformed)

    def test_shared_diagnostic_contract_rejects_timezone_free_and_inconsistent_freshness(self):
        fact = diagnostics.make_fact("svc.state", "systemd.user", "active_state", "active")
        fact["observed_at"] = "2026-12-28T10:00:00"
        with self.assertRaises(diagnostics.DiagnosticValidationError):
            diagnostics.build_diagnostic("partial", "STATUS_UNKNOWN", facts=[fact])

    def test_shared_diagnostic_contract_allows_unknown_source_timestamp_only_with_unknown_age(self):
        fact = diagnostics.make_fact("target.scrape", "prometheus.targets", "health", "unknown",
                                     observed_at=None, age_seconds=None, freshness="unknown")
        result = diagnostics.build_diagnostic("partial", "SCRAPE_TIME_UNKNOWN", facts=[fact])
        self.assertIsNone(result["facts"][0]["observed_at"])
        fact["freshness"] = "fresh"
        with self.assertRaises(diagnostics.DiagnosticValidationError):
            diagnostics.build_diagnostic("partial", "SCRAPE_TIME_UNKNOWN", facts=[fact])
        fact["observed_at"] = "2026-12-28T10:00:00Z"
        fact["freshness"] = "fresh"
        with self.assertRaises(diagnostics.DiagnosticValidationError):
            diagnostics.build_diagnostic("partial", "STATUS_UNKNOWN", facts=[fact])

    def test_shared_diagnostic_contract_never_calls_stale_facts_healthy(self):
        stale = diagnostics.make_fact(
            "backup.last_success", "backup.metrics", "last_successful_backup", "old",
            observed_at="2026-12-20T10:00:00Z", age_seconds=8 * 86400, freshness="stale",
        )
        with self.assertRaises(diagnostics.DiagnosticValidationError):
            diagnostics.build_diagnostic("healthy", "BACKUP_READY", facts=[stale])

    def test_shared_diagnostic_contract_returns_bounded_truncated_envelope(self):
        facts = [diagnostics.make_fact(
            f"resource.{index}", "host.probe", "detail", "x" * 500,
            freshness="fresh", age_seconds=0,
        ) for index in range(20)]
        result = diagnostics.build_diagnostic("partial", "FACTS_COLLECTED", facts=facts)
        self.assertTrue(result["truncated"])
        self.assertEqual(result["code"], "DIAGNOSTIC_TRUNCATED")
        self.assertLessEqual(len(json.dumps(result, separators=(",", ":")).encode()), diagnostics.MAX_DIAGNOSTIC_BYTES)

    def test_published_json_schema_matches_shared_python_contract_shape(self):
        schema_path = Path(__file__).resolve().parents[1] / "docs" / "schemas" / "diagnostic-response-v1.schema.json"
        schema = json.loads(schema_path.read_text())
        self.assertEqual(set(schema["required"]), set(diagnostics.DiagnosticResult.__annotations__))
        self.assertEqual(set(schema["properties"]), set(schema["required"]))
        self.assertFalse(schema["additionalProperties"])
        self.assertEqual(schema["properties"]["schema_version"], {"const": diagnostics.SCHEMA_VERSION})
        fact_schema = schema["$defs"]["fact"]
        self.assertEqual(len(fact_schema["allOf"]), 2)

    def test_module_status_rejects_arbitrary_ids_before_running_command(self):
        with patch.object(observe, "_run") as run:
            result = observe.module_status("../../etc/passwd")
        self.assertEqual(result["error"]["code"], "INVALID_MODULE_ID")
        run.assert_not_called()

    def test_unknown_module_is_rejected(self):
        with patch.object(observe, "_module_rows", return_value={"media": {"TITLE": "Media", "KIND": "container"}}):
            result = observe.module_status("unknown")
        self.assertEqual(result["error"]["code"], "UNKNOWN_MODULE")

    def test_module_catalog_includes_summary_without_paths_or_private_state(self):
        with patch.object(observe, "_module_rows", return_value={"media": {
            "TITLE": "Media", "SUMMARY": "Stream local media", "KIND": "container", "REQUIRES": ""}}):
            result = observe.module_catalog()
        self.assertEqual(result["modules"][0]["summary"], "Stream local media")
        self.assertEqual(result["diagnostic"]["code"], "CATALOG_ONLY")
        self.assertEqual(result["diagnostic"]["result"], "partial")

    def test_checked_in_manifests_produce_a_catalog(self):
        result = observe.module_catalog()
        self.assertTrue(result["ok"])
        self.assertIn("media", {module["id"] for module in result["modules"]})

    def test_device_summary_filters_probe_facts(self):
        output = 'ARCH="x86_64"\nMEM_MB=16384\nSERIAL="synthetic-secret"\nGPU_RENDER_NODE=/dev/dri/renderD128\n'
        with patch.object(observe, "_run", return_value=(0, output)) as run:
            result = observe.device_summary()
        self.assertEqual(result["facts"], {"arch": "x86_64", "mem_mb": "16384", "gpu_render_node": "/dev/dri/renderD128"})
        self.assertNotIn("synthetic-secret", str(result))
        self.assertEqual(run.call_args.args[0][-1:], ["--facts"])

    def test_hardware_acceleration_reports_jellyfin_device_visibility_without_claiming_active_use(self):
        host = 'GPU_VENDORS="intel"\nGPU_RENDER_NODE=yes\nHUC=running\nNVIDIA_READY=no\n'
        units = {"ok": True, "services": [{"service_id": "jellyfin", "state": "active"}]}
        with patch.object(observe, "_run", side_effect=[(0, host), (0, ""), (0, "Hardware acceleration methods:\nvaapi\nqsv\n")]) as run, \
                patch.object(observe, "service_status", return_value=units):
            result = observe.hardware_acceleration_status("media")
        self.assertEqual(result["module_id"], "media")
        self.assertEqual(result["services"][0]["render_device_access"], "visible")
        self.assertEqual(result["services"][0]["ffmpeg_hwaccels"], ["qsv", "vaapi"])
        self.assertEqual(result["diagnostic"]["result"], "partial")
        self.assertIn("do not prove", result["diagnostic"]["unknown"][0])
        self.assertEqual(run.call_args_list[1].args[0], ["podman", "exec", "jellyfin", "test", "-r", "/dev/dri/renderD128", "-a", "-w", "/dev/dri/renderD128"])

    def test_hardware_acceleration_marks_immich_container_without_gpu_device_degraded(self):
        host = 'GPU_VENDORS="intel"\nGPU_RENDER_NODE=yes\nHUC=not_running\nNVIDIA_READY=no\n'
        units = {"ok": True, "services": [{"service_id": "immich-server", "state": "active"},
                                           {"service_id": "immich-machine-learning", "state": "active"}]}
        responses = [(0, host), (0, ""), (0, "Hardware acceleration methods:\nqsv\n"),
                     (1, ""), (0, "Hardware acceleration methods:\n"), (0, "CPUExecutionProvider,OpenVINOExecutionProvider\n")]
        with patch.object(observe, "_run", side_effect=responses), patch.object(observe, "service_status", return_value=units):
            result = observe.hardware_acceleration_status("photos")
        self.assertEqual(result["diagnostic"]["result"], "degraded")
        self.assertEqual(result["services"][1]["render_device_access"], "not_visible")
        self.assertEqual(result["ml_execution_providers"], ["CPUExecutionProvider", "OpenVINOExecutionProvider"])

    def test_hardware_acceleration_marks_malformed_successful_probe_incomplete(self):
        host = 'GPU_VENDORS="intel"\nGPU_RENDER_NODE=yes\nHUC=unknown\nNVIDIA_READY=no\n'
        units = {"ok": True, "services": [{"service_id": "jellyfin", "state": "active"}]}
        with patch.object(observe, "_run", side_effect=[(0, host), (0, ""), (0, "unexpected output")]), \
                patch.object(observe, "service_status", return_value=units):
            result = observe.hardware_acceleration_status("media")
        self.assertEqual(result["diagnostic"]["result"], "partial")
        self.assertTrue(any("could not be collected" in item for item in result["diagnostic"]["unknown"]))

    def test_probe_failure_returns_stable_error_without_output(self):
        with patch.object(observe, "_run", return_value=(1, "synthetic-secret")):
            result = observe.device_summary()
        self.assertEqual(result["error"]["code"], "PROBE_FAILED")
        self.assertEqual(result["diagnostic"]["result"], "unavailable")
        self.assertTrue(result["diagnostic"]["redacted"])
        self.assertNotIn("synthetic-secret", str(result))

    def test_status_uses_only_fixed_read_only_command_and_normalizes_rows(self):
        known = {"media": {"TITLE": "Media", "KIND": "container"}}
        output = json.dumps({"schema": 1, "ok": True, "modules": [{"id": "media", "state": "running", "receipt": "installer"}]})
        with patch.object(observe, "_module_rows", return_value=known), patch.object(observe, "_run", return_value=(0, output)) as run:
            result = observe.module_status("media")
        self.assertEqual(result["modules"][0]["state"], "running")
        self.assertEqual(run.call_args.args[0][-2:], ["status", "--json"])
        self.assertEqual(run.call_args.args[0][0], str(observe.SCRIPTS / "module.sh"))

    def test_incomplete_status_is_stable_error_without_cli_text(self):
        known = {"media": {"TITLE": "Media", "KIND": "container"}}
        with patch.object(observe, "_module_rows", return_value=known), patch.object(observe, "_run", return_value=(1, "secret diagnostic")):
            result = observe.module_status("media")
        self.assertEqual(result["error"]["code"], "STATUS_UNAVAILABLE")
        self.assertEqual(result["diagnostic"]["result"], "unavailable")
        self.assertEqual(result["diagnostic"]["code"], "STATUS_UNAVAILABLE")
        self.assertNotIn("secret", str(result))

    def test_monitoring_health_only_returns_allowlisted_target_fields(self):
        output = json.dumps({"schema": 1, "ok": True, "result": "healthy",
                             "readiness": {"prometheus": "ready", "loki": "200", "alloy": "200", "grafana": "ok"},
                             "targets": [{"job": "node", "health": "up", "observed_at": "2026-12-28T10:00:00Z", "age_seconds": 2, "freshness": "fresh"}], "truncated": False})
        with patch.object(observe, "_run", return_value=(0, output)) as run:
            result = observe.monitoring_health()
        self.assertEqual(result["result"], "healthy")
        self.assertEqual(result["targets"], [{"job": "node", "health": "up", "observed_at": "2026-12-28T10:00:00Z", "age_seconds": 2, "freshness": "fresh"}])
        self.assertEqual(result["diagnostic"]["result"], "healthy")
        self.assertEqual(result["diagnostic"]["facts"][0]["source"], "monitoring.readiness")
        self.assertEqual(result["diagnostic"]["facts"][1]["freshness"], "fresh")
        self.assertNotIn("192.0.2.1", str(result))
        self.assertEqual(run.call_args.args[0][-2:], ["check", "--json"])

    def test_monitoring_loki_503_is_degraded_even_with_up_target(self):
        output = json.dumps({"schema": 1, "ok": True, "result": "degraded",
                             "readiness": {"prometheus": "ready", "loki": "503", "alloy": "200", "grafana": "ok"},
                             "targets": [{"job": "node", "health": "up", "observed_at": "2026-12-28T10:00:00Z", "age_seconds": 3, "freshness": "fresh"}], "truncated": False})
        with patch.object(observe, "_run", return_value=(0, output)):
            result = observe.monitoring_health()
        self.assertEqual(result["result"], "degraded")
        self.assertEqual(result["diagnostic"]["result"], "degraded")

    def test_monitoring_unknown_scrape_time_cannot_be_healthy_and_keeps_source_time_unknown(self):
        output = json.dumps({"schema": 1, "ok": True, "result": "healthy",
                             "readiness": {"prometheus": "ready", "loki": "200", "alloy": "200", "grafana": "ok"},
                             "targets": [{"job": "node", "health": "up", "observed_at": None,
                                          "age_seconds": None, "freshness": "unknown"}], "truncated": False})
        with patch.object(observe, "_run", return_value=(0, output)):
            result = observe.monitoring_health()
        self.assertEqual(result["result"], "partial")
        target_fact = result["diagnostic"]["facts"][-1]
        self.assertIsNone(target_fact["observed_at"])
        self.assertEqual(target_fact["freshness"], "unknown")

    def test_gpu_metrics_status_preserves_stale_textfile_age_and_redacts_labels(self):
        output = json.dumps({"schema": 1, "ok": True, "result": "degraded",
                             "readings": [{"name": "homeserver_gpu_frequency_mhz", "value": 900.0,
                                           "source": "gpu.prom", "observed_at": "2026-12-28T10:00:00Z",
                                           "age_seconds": 300, "freshness": "stale"}],
                             "unknown": ["GPU metrics do not establish whether an active service workload is using hardware acceleration."],
                             "truncated": False})
        with patch.object(observe, "_run", return_value=(0, output)) as run:
            result = observe.gpu_metrics_status()
        self.assertEqual(result["result"], "degraded")
        self.assertEqual(result["diagnostic"]["facts"][0]["source"], "gpu.textfile")
        self.assertEqual(result["diagnostic"]["facts"][0]["freshness"], "stale")
        self.assertTrue(result["diagnostic"]["recommendations"])
        self.assertEqual(run.call_args.args[0][-2:], ["gpu", "--json"])

    def test_gpu_metrics_status_rejects_contradictory_freshness(self):
        output = json.dumps({"schema": 1, "ok": True, "result": "partial",
                             "readings": [{"name": "homeserver_gpu_frequency_mhz", "value": 900.0,
                                           "source": "gpu.prom", "observed_at": "2026-12-28T10:00:00Z",
                                           "age_seconds": 300, "freshness": "fresh"}],
                             "unknown": [], "truncated": False})
        with patch.object(observe, "_run", return_value=(0, output)):
            result = observe.gpu_metrics_status()
        self.assertEqual(result["error"]["code"], "CHECK_INCOMPLETE")

    def test_monitoring_failure_does_not_return_raw_output(self):
        with patch.object(observe, "_run", return_value=(1, "token=synthetic-secret")):
            result = observe.monitoring_health()
        self.assertEqual(result["error"]["code"], "CHECK_INCOMPLETE")
        self.assertNotIn("synthetic-secret", str(result))

    def test_service_status_only_queries_manifest_units(self):
        known = {"media": {"TITLE": "Media", "KIND": "container", "UNITS": "jellyfin"}}
        with patch.object(observe, "_module_rows", return_value=known), patch.object(
            observe, "_run", return_value=(0, "LoadState=loaded\nActiveState=active\n")
        ) as run:
            result = observe.service_status("media")
        self.assertEqual(result["services"], [{"module_id": "media", "service_id": "jellyfin", "state": "active"}])
        self.assertEqual(result["diagnostic"]["result"], "partial")
        self.assertEqual(result["diagnostic"]["facts"][0]["source"], "systemd.user")
        self.assertIn("application-level readiness", result["diagnostic"]["unknown"][0])
        self.assertEqual(run.call_args.args[0][-1], "jellyfin.service")

    def test_failed_service_state_is_degraded_and_recommends_a_bounded_next_check(self):
        known = {"media": {"TITLE": "Media", "KIND": "container", "UNITS": "jellyfin"}}
        with patch.object(observe, "_module_rows", return_value=known), patch.object(
            observe, "_run", return_value=(0, "LoadState=loaded\nActiveState=failed\n")
        ):
            result = observe.service_status("media")
        diagnostic = result["diagnostic"]
        self.assertEqual(diagnostic["result"], "degraded")
        self.assertEqual(diagnostic["code"], "SERVICE_UNIT_FAILED")
        self.assertEqual(diagnostic["recommendations"][0]["evidence_fact_ids"], ["service.media.jellyfin.state"])

    def test_service_log_summary_returns_only_fixed_redacted_event_labels(self):
        known = {"media": {"TITLE": "Media", "KIND": "container", "UNITS": "jellyfin"}}
        with patch.object(observe, "_module_rows", return_value=known), patch.object(
            observe, "_run", return_value=(0, "\n".join([
                json.dumps({"MESSAGE": "token=synthetic-secret"}),
                json.dumps({"MESSAGE": "Permission denied"}),
            ]))
        ) as run:
            result = observe.service_log_summary("media", "jellyfin", 10)
        self.assertEqual(result["lines_examined"], 2)
        self.assertEqual(result["categories"]["permission_denied"], 1)
        self.assertEqual(result["events"], ["other", "permission_denied"])
        self.assertNotIn("synthetic-secret", str(result))
        self.assertFalse(result["truncated"])
        self.assertTrue(result["diagnostic"]["redacted"])
        self.assertIn("root cause", result["diagnostic"]["unknown"][0])
        self.assertEqual(run.call_args.args[0][-4:], ["-n", "11", "-o", "json"])

    def test_service_log_summary_marks_truncation_only_when_an_extra_line_exists(self):
        known = {"media": {"TITLE": "Media", "KIND": "container", "UNITS": "jellyfin"}}
        messages = ("first\nsecond", "second", "third")
        exactly_requested = "\n".join(json.dumps({"MESSAGE": message}) for message in messages)
        more_than_requested = exactly_requested + "\n" + json.dumps({"MESSAGE": "extra line"})
        with patch.object(observe, "_module_rows", return_value=known), patch.object(
            observe, "_run", side_effect=[(0, exactly_requested), (0, more_than_requested)]
        ) as run:
            exact = observe.service_log_summary("media", "jellyfin", 3)
            extra = observe.service_log_summary("media", "jellyfin", 3)
        self.assertFalse(exact["truncated"])
        self.assertTrue(extra["truncated"])
        self.assertTrue(extra["diagnostic"]["truncated"])
        self.assertEqual(extra["lines_examined"], 3)
        self.assertEqual(run.call_args_list[0].args[0][-4:], ["-n", "4", "-o", "json"])

    def test_drift_status_uses_existing_read_only_check_and_returns_only_overall_state(self):
        with patch.object(observe, "_run", return_value=(0, json.dumps({"schema": 1, "ok": True, "result": "healthy"}))) as run:
            result = observe.drift_status()
        self.assertEqual((result["schema"], result["ok"], result["result"]), (1, True, "healthy"))
        self.assertEqual(result["diagnostic"]["code"], "NO_DRIFT")
        self.assertEqual(run.call_args.args[0], [str(observe.SCRIPTS / "drift.sh"), "--json"])
        self.assertEqual(run.call_args.kwargs["timeout"], 120)

        with patch.object(observe, "_run", return_value=(1, json.dumps({"schema": 1, "ok": True, "result": "drifted"}))):
            result = observe.drift_status()
        self.assertEqual(result["result"], "drifted")
        self.assertEqual(result["diagnostic"]["result"], "degraded")
        self.assertNotIn("Secret values", str(result))

    def test_drift_status_hides_diagnostics_and_maps_failures_to_stable_error(self):
        with patch.object(observe, "_run", return_value=(1, "ssh error token=synthetic-secret")):
            result = observe.drift_status()
        self.assertEqual(result["error"]["code"], "DRIFT_CHECK_UNAVAILABLE")
        self.assertNotIn("synthetic-secret", str(result))
        with patch.object(observe, "_run", side_effect=observe.ObserveError("TIMEOUT")):
            result = observe.drift_status()
        self.assertEqual(result["error"]["code"], "TIMEOUT")

    def test_service_logs_reject_unlisted_service_and_unbounded_line_count(self):
        known = {"media": {"TITLE": "Media", "KIND": "container", "UNITS": "jellyfin"}}
        with patch.object(observe, "_module_rows", return_value=known), patch.object(observe, "_run") as run:
            self.assertEqual(observe.service_log_summary("media", "other", 10)["error"]["code"], "INVALID_SERVICE_ID")
            self.assertEqual(observe.service_log_summary("media", "jellyfin", 1000)["error"]["code"], "INVALID_LINE_LIMIT")
        run.assert_not_called()

    def test_backup_status_returns_only_allowlisted_values(self):
        output = json.dumps({"schema": 1, "ok": True, "drive": "available", "last_backup_status": "0",
                             "last_successful_backup": "2026-12-28T10:00:00Z", "last_restore_test": "2026-12-27T10:00:00Z",
                             "last_successful_restore_test": "2026-12-27T10:00:00Z", "restore_test": "passed",
                             "backup_age_seconds": 60, "restore_age_seconds": 3600, "restore_success_age_seconds": 3600})
        with patch.object(observe, "_run", return_value=(0, output)) as run:
            result = observe.backup_status()
        self.assertEqual(result["result"], "healthy")
        self.assertEqual(result["diagnostic"]["result"], "healthy")
        self.assertEqual(result["drive"], "available")
        self.assertNotIn("/mnt/backup", str(result))
        self.assertEqual(run.call_args.args[0][-2:], ["status", "--json"])

    def test_backup_status_does_not_claim_healthy_when_last_success_is_stale(self):
        output = json.dumps({"schema": 1, "ok": True, "drive": "available", "last_backup_status": "0",
                             "last_successful_backup": "2020-01-01T00:00:00Z", "last_restore_test": "2020-01-01T00:00:00Z",
                             "last_successful_restore_test": "2020-01-01T00:00:00Z", "restore_test": "passed",
                             "backup_age_seconds": 220000000, "restore_age_seconds": 220000000, "restore_success_age_seconds": 220000000})
        with patch.object(observe, "_run", return_value=(0, output)):
            result = observe.backup_status()
        self.assertEqual(result["result"], "degraded")
        stale = [fact for fact in result["diagnostic"]["facts"] if fact["id"] == "backup.last_success"][0]
        self.assertEqual(stale["freshness"], "stale")
        self.assertGreater(stale["age_seconds"], 2 * 86400)
        status_fact = [fact for fact in result["diagnostic"]["facts"] if fact["id"] == "backup.last_status"][0]
        self.assertEqual(status_fact["freshness"], "unknown")
        self.assertIsNone(status_fact["observed_at"])

    def test_backup_failure_and_config_failure_do_not_return_raw_text(self):
        with patch.object(observe, "_run", return_value=(1, "password=synthetic-secret")):
            backup = observe.backup_status()
            config = observe.configuration_check()
        self.assertEqual(backup["error"]["code"], "BACKUP_UNAVAILABLE")
        self.assertEqual(config["error"]["code"], "CONFIG_INVALID")
        self.assertNotIn("synthetic-secret", str(backup) + str(config))

    def test_config_check_returns_only_validation_and_count(self):
        output = json.dumps({"schema": 1, "ok": True, "valid": True, "setting_count": 47})
        with patch.object(observe, "_run", return_value=(0, output)) as run:
            result = observe.configuration_check()
        self.assertEqual((result["schema"], result["ok"], result["valid"], result["setting_count"]), (1, True, True, 47))
        self.assertEqual(result["diagnostic"]["result"], "healthy")
        self.assertEqual(result["diagnostic"]["code"], "CONFIG_VALID")
        self.assertNotIn("/private/path", str(result))
        self.assertNotIn("API_TOKEN", str(result))
        self.assertEqual(run.call_args.args[0][-2:], ["check", "--json"])

    def test_restart_plan_is_manifest_scoped_versioned_and_bound_to_its_snapshot(self):
        module_result = {"schema": 1, "ok": True, "modules": [
            {"id": "monitoring", "title": "Monitoring", "kind": "container", "state": "running", "receipt": "installer"},
        ]}
        service_result = {"schema": 1, "ok": True, "services": [
            {"module_id": "monitoring", "service_id": item, "state": "active"}
            for item in ("prometheus", "grafana", "loki", "alloy")
        ]}
        preview = "restart prometheus.service grafana.service loki.service alloy.service\n"
        with patch.object(observe, "module_status", return_value=module_result), patch.object(
            observe, "service_status", return_value=service_result
        ), patch.object(observe, "_run", return_value=(0, preview)) as run:
            result = observe.plan_operation("service.restart", "monitoring")
        self.assertTrue(result["ok"])
        plan = result["plan"]
        self.assertEqual(plan["plan_schema_version"], 1)
        self.assertEqual(plan["status"], "ready")
        self.assertEqual(plan["target_resources"], [
            "prometheus.service", "grafana.service", "loki.service", "alloy.service",
        ])
        self.assertEqual(plan["steps"], [{
            "order": 1, "action": "restart", "resources": plan["target_resources"],
        }])
        self.assertTrue(any("does not request data deletion" in item for item in plan["risks"]))
        self.assertIn("full selected service group", " ".join(plan["risks"]))
        self.assertIn("human must review", plan["approval_requirements"][0])
        self.assertTrue(plan["plan_id"])
        operation = observe.mcp_authorization.Operation(
            plan["operation"]["name"], plan["operation"]["target"], plan["operation"]["parameters"]
        )
        self.assertEqual(operation.fingerprint(), plan["operation"]["fingerprint"])
        self.assertEqual(plan["operation"]["parameters"]["plan_id"], plan["plan_id"])
        self.assertEqual(run.call_args.args[0], [
            str(observe.SCRIPTS / "exec.sh"), "monitoring", "restart", "--dry-run",
        ])

    def test_restart_plan_is_blocked_when_current_state_is_missing(self):
        module_result = {"schema": 1, "ok": True, "modules": [
            {"id": "monitoring", "title": "Monitoring", "kind": "container", "state": "absent", "receipt": "-"},
        ]}
        service_result = {"schema": 1, "ok": True, "services": [
            {"module_id": "monitoring", "service_id": item, "state": "unknown"}
            for item in ("prometheus", "grafana", "loki", "alloy")
        ]}
        with patch.object(observe, "module_status", return_value=module_result), patch.object(
            observe, "service_status", return_value=service_result
        ), patch.object(observe, "_run", return_value=(0, "restart prometheus.service grafana.service loki.service alloy.service\n")):
            result = observe.plan_operation("service.restart", "monitoring")
        self.assertTrue(result["ok"])
        self.assertEqual(result["plan"]["status"], "blocked")
        self.assertTrue(any(item["status"] == "blocked" for item in result["plan"]["preconditions"]))
        self.assertEqual(result["diagnostic"]["result"], "degraded")

    def test_restart_plan_preserves_cli_dependency_order(self):
        module_result = {"schema": 1, "ok": True, "modules": [
            {"id": "monitoring", "title": "Monitoring", "kind": "container", "state": "running", "receipt": "installer"},
        ]}
        service_result = {"schema": 1, "ok": True, "services": [
            {"module_id": "monitoring", "service_id": item, "state": "active"}
            for item in ("prometheus", "grafana", "loki", "alloy")
        ]}
        preview = (
            "restart prometheus.service grafana.service loki.service alloy.service\n"
            "  Required (start if inactive): node-exporter.service\n"
            "  Required (start if inactive): ai-runtime.service\n"
        )
        with patch.object(observe, "module_status", return_value=module_result), patch.object(
            observe, "service_status", return_value=service_result
        ), patch.object(observe, "_run", return_value=(0, preview)):
            result = observe.plan_operation("service.restart", "monitoring")
        self.assertTrue(result["ok"])
        self.assertEqual(result["plan"]["service_dependencies"], [
            "node-exporter.service", "ai-runtime.service",
        ])
        self.assertEqual(result["plan"]["steps"][0], {
            "order": 1, "action": "resolve_dependencies",
            "resources": ["node-exporter.service", "ai-runtime.service"],
        })
        self.assertEqual(result["plan"]["steps"][1]["order"], 2)

    def test_restart_plan_rejects_targets_outside_the_module_manifest(self):
        with self.assertRaises(observe.ObserveError) as raised:
            observe._restart_preview(
                "restart attacker.service\n", {"prometheus", "grafana", "loki", "alloy"},
                {"prometheus", "grafana", "loki", "alloy", "ai-runtime"},
            )
        self.assertEqual(str(raised.exception), "PLAN_PRECONDITION_UNAVAILABLE")

    def test_unsupported_plan_requests_are_explicit_and_do_not_run_commands(self):
        with patch.object(observe, "_run") as run:
            unsupported = observe.plan_operation("module.delete", "monitoring")
            unknown = observe.plan_operation("service.restart", "missing-module")
            system_module = observe.plan_operation("service.restart", "nas")
            unsupported_container = observe.plan_operation("service.restart", "jellyseerr")
        self.assertEqual(unsupported["error"]["code"], "PLAN_UNSUPPORTED_OPERATION")
        self.assertEqual(unknown["error"]["code"], "UNKNOWN_MODULE")
        self.assertEqual(system_module["error"]["code"], "PLAN_UNSUPPORTED_OPERATION")
        self.assertEqual(unsupported_container["error"]["code"], "PLAN_UNSUPPORTED_OPERATION")
        run.assert_not_called()

    def test_restart_allowlist_routes_each_command_through_the_dry_run_guard(self):
        for module_id in observe.PLAN_SERVICE_RESTART_MODULES:
            source = (observe.SCRIPTS / f"{module_id}.sh").read_text(encoding="utf-8")
            self.assertRegex(
                source,
                rf"\bop_begin\s+{module_id}\s+user\s+default\s+\"\$@\"",
                module_id,
            )

    def test_failed_preview_returns_stable_redacted_error(self):
        module_result = {"schema": 1, "ok": True, "modules": [
            {"id": "monitoring", "title": "Monitoring", "kind": "container", "state": "running", "receipt": "installer"},
        ]}
        service_result = {"schema": 1, "ok": True, "services": [
            {"module_id": "monitoring", "service_id": item, "state": "active"}
            for item in ("prometheus", "grafana", "loki", "alloy")
        ]}
        with patch.object(observe, "module_status", return_value=module_result), patch.object(
            observe, "service_status", return_value=service_result
        ), patch.object(observe, "_run", return_value=(1, "synthetic-secret")):
            result = observe.plan_operation("service.restart", "monitoring")
        self.assertFalse(result["ok"])
        self.assertEqual(result["error"]["code"], "PLAN_PRECONDITION_UNAVAILABLE")
        self.assertNotIn("synthetic-secret", str(result))

    def test_timeout_and_missing_command_have_stable_errors(self):
        with patch.object(observe, "_run", side_effect=observe.ObserveError("TIMEOUT")):
            self.assertEqual(observe.monitoring_health()["error"]["code"], "TIMEOUT")
        with patch.object(observe, "_run", side_effect=observe.ObserveError("COMMAND_UNAVAILABLE")):
            self.assertEqual(observe.monitoring_health()["error"]["code"], "COMMAND_UNAVAILABLE")

    def test_response_bound_is_enforced(self):
        result = observe._bounded({"schema": 1, "ok": True, "value": "x" * observe.MAX_RESPONSE_BYTES})
        self.assertEqual(result["error"]["code"], "RESPONSE_TOO_LARGE")

    def test_runner_uses_fixed_argv_no_shell_no_stdin_and_bounded_deadline(self):
        runtime_stat = SimpleNamespace(st_mode=stat.S_IFDIR | 0o700, st_uid=42)
        command = [sys.executable, "-c", "import sys; sys.stdout.write('safe')"]
        with patch.object(observe.os, "getuid", return_value=42), patch.object(
            observe.Path, "stat", return_value=runtime_stat
        ), patch.object(observe.subprocess, "Popen", wraps=subprocess.Popen) as run:
            self.assertEqual(observe._run(command), (0, "safe"))
        kwargs = run.call_args.kwargs
        self.assertEqual(kwargs["stdin"], subprocess.DEVNULL)
        self.assertEqual(kwargs["stdout"], subprocess.PIPE)
        self.assertEqual(kwargs["stderr"], subprocess.DEVNULL)
        self.assertTrue(kwargs["start_new_session"])
        self.assertEqual(kwargs["env"]["XDG_RUNTIME_DIR"], "/run/user/42")

    def test_child_output_over_limit_is_not_returned(self):
        code = "import sys; sys.stdout.write('x' * 1000000)"
        with self.assertRaises(observe.ObserveError) as raised:
            observe._run([sys.executable, "-c", code])
        self.assertEqual(raised.exception.code, "OUTPUT_TOO_LARGE")

    def test_child_process_is_killed_when_it_exceeds_the_deadline(self):
        code = "import time; time.sleep(2)"
        with self.assertRaises(observe.ObserveError) as raised:
            observe._run([sys.executable, "-c", code], timeout=0.1)
        self.assertEqual(raised.exception.code, "TIMEOUT")

    def test_server_registers_strict_observe_and_dedicated_plan_tools(self):
        registered = []
        registered_functions = {}
        instances = []

        class FakeSchemaModel:
            def __init__(self):
                self.model_config = {}
                self.rebuilt = False

            def model_rebuild(self, force=False):
                self.rebuilt = force

        class FakeTool:
            def __init__(self):
                self.parameters = {}
                self.output_schema = {}
                self.fn_metadata = types.SimpleNamespace(
                    arg_model=FakeSchemaModel(), output_model=FakeSchemaModel()
                )

        class FakeServer:
            def __init__(self, _name):
                self._tool_manager = types.SimpleNamespace(_tools={})
                instances.append(self)

            def tool(self, **options):
                self.assert_structured = options == {"structured_output": True}
                def register(function):
                    registered.append(function.__name__)
                    registered_functions[function.__name__] = function
                    self._tool_manager._tools[function.__name__] = FakeTool()
                    return function
                return register

            def run(self, transport):
                self.assert_stdio = transport
                raise RuntimeError("stop after registration")

        server_package = types.ModuleType("mcp.server")
        server_package.MCPServer = FakeServer
        mcp_package = types.ModuleType("mcp")
        mcp_package.server = server_package
        pydantic_package = types.ModuleType("pydantic")
        pydantic_package.Field = lambda **kwargs: kwargs
        with patch.dict(sys.modules, {
            "mcp": mcp_package, "mcp.server": server_package, "pydantic": pydantic_package,
        }), patch.object(observe, "_run") as run:
            with self.assertRaisesRegex(RuntimeError, "stop after registration"):
                observe.serve()
        self.assertEqual(registered, [
            "module_catalog", "device_summary", "hardware_acceleration_status", "module_status", "service_status",
            "service_log_summary", "drift_status", "monitoring_health", "gpu_metrics_status", "backup_status", "configuration_check",
            "plan_operation",
        ])
        server = instances[0]
        self.assertTrue(server.assert_structured)
        for tool in server._tool_manager._tools.values():
            self.assertEqual(tool.parameters["additionalProperties"], False)
            self.assertEqual(tool.fn_metadata.arg_model.model_config["extra"], "forbid")
            self.assertTrue(tool.fn_metadata.arg_model.rebuilt)
            self.assertEqual(tool.output_schema["additionalProperties"], False)
            self.assertEqual(tool.fn_metadata.output_model.model_config["extra"], "forbid")
        run.assert_not_called()

        audit_events = []
        with patch.object(
            observe, "_local_principal",
            side_effect=observe.mcp_authorization.AuthorizationError("AUTH_IDENTITY_UNAVAILABLE"),
        ), patch.object(observe, "_AUDIT", SimpleNamespace(append=audit_events.append)), patch.object(observe, "_module_rows") as module_rows:
            denied = registered_functions["module_catalog"]()
        self.assertEqual(denied["error"]["code"], "AUTH_IDENTITY_UNAVAILABLE")
        module_rows.assert_not_called()
        with patch.object(
            observe, "_local_principal",
            side_effect=observe.mcp_authorization.AuthorizationError("AUTH_IDENTITY_UNAVAILABLE"),
        ), patch.object(observe, "_AUDIT", SimpleNamespace(append=audit_events.append)), patch.object(observe, "_module_rows") as module_rows:
            denied_plan = registered_functions["plan_operation"]("service.restart", "monitoring")
        self.assertEqual(denied_plan["error"]["code"], "AUTH_IDENTITY_UNAVAILABLE")
        module_rows.assert_not_called()

        class BrokenPolicy:
            def authorize(self, _permission, _principal):
                raise RuntimeError("synthetic-secret")

        with patch.object(observe, "_AUTHORIZATION", BrokenPolicy()), patch.object(
            observe, "_AUDIT", SimpleNamespace(append=audit_events.append)
        ), patch.object(
            observe, "_module_rows"
        ) as module_rows:
            denied = registered_functions["module_catalog"]()
        self.assertEqual(denied["error"]["code"], "AUTH_STATE_UNAVAILABLE")
        self.assertNotIn("synthetic-secret", str(denied))
        module_rows.assert_not_called()
        self.assertIn("AUTH_IDENTITY_UNAVAILABLE", [event.get("reason_code") for event in audit_events])
        self.assertIn("AUTH_STATE_UNAVAILABLE", [event.get("reason_code") for event in audit_events])

    def test_tool_wrapper_audits_requests_and_refuses_when_logging_fails(self):
        events = []
        calls = []

        def selected_handler(module_id):
            calls.append(module_id)
            return {"schema": 1, "ok": True}

        wrapped = observe._authorized_tool(selected_handler, observe.mcp_authorization.Permission.PLAN)
        principal = observe.mcp_authorization.Principal("unix-uid:1000", "session-a")
        with patch.object(observe, "_AUDIT", SimpleNamespace(append=events.append)), patch.object(
            observe, "_local_principal", return_value=principal,
        ):
            result = wrapped("photos")
        self.assertTrue(result["ok"])
        self.assertEqual(calls, ["photos"])
        self.assertEqual(
            [event["event"] for event in events],
            ["tool_requested", "authorization_decision", "tool_completed"],
        )
        self.assertEqual(events[0]["principal_id"], "unix-uid:1000")
        self.assertEqual(events[0]["target_resources"], ["module:photos"])
        self.assertNotIn('"module_id":', json.dumps(events))

        def planned(operation, module_id):
            return {"schema": 1, "ok": True, "plan": {
                "plan_id": "b" * 64, "status": "ready", "target_resources": ["loki.service"],
            }}
        plan_wrapper = observe._authorized_tool(planned, observe.mcp_authorization.Permission.PLAN)
        with patch.object(observe, "_AUDIT", SimpleNamespace(append=events.append)), patch.object(
            observe, "_local_principal", return_value=principal,
        ):
            plan_wrapper("service.restart", "monitoring")
        self.assertEqual(events[-1]["plan_id"], "b" * 64)
        self.assertEqual(events[-1]["correlation_id"], "b" * 64)
        self.assertIn("unit:loki.service", events[-1]["target_resources"])

        def fail_audit(_event):
            raise observe.mcp_audit.AuditError("disk full")
        with patch.object(observe, "_AUDIT", SimpleNamespace(append=fail_audit)), patch.object(
            observe, "_local_principal", return_value=principal,
        ):
            denied = wrapped("files")
        self.assertEqual(denied["error"]["code"], "AUDIT_UNAVAILABLE")
        self.assertEqual(calls, ["photos"])

    def test_execute_tool_cannot_be_registered_without_operation_bound_dispatch(self):
        with self.assertRaisesRegex(RuntimeError, "Only OBSERVE tools"):
            observe._register_tool(
                Mock(), observe.module_catalog, observe.mcp_authorization.Permission.EXECUTE
            )
        with self.assertRaisesRegex(RuntimeError, "Only OBSERVE tools"):
            observe._register_tool(
                Mock(), observe.module_catalog, observe.mcp_authorization.Permission.PLAN
            )
        with self.assertRaisesRegex(RuntimeError, "Only the dedicated plan_operation"):
            observe._register_plan_tool(Mock(), observe.module_catalog)

    def test_missing_mcp_sdk_fails_without_calling_dominara_commands(self):
        with patch.dict(sys.modules, {"mcp": None}), patch.object(observe, "_run") as run:
            with self.assertRaisesRegex(SystemExit, "optional pinned MCP dependency"):
                observe.serve()
        run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
