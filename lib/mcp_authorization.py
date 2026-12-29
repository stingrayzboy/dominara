"""Fail-closed, operation-bound authorization primitives for Dominara MCP.

This module deliberately has no MCP or application dependencies. Approval
creation is a control-plane operation; MCP tools must never accept a
caller-supplied "human approved" flag or create approvals themselves.
"""

from __future__ import annotations

import hashlib
import json
import math
import re
import secrets
import threading
import time
from dataclasses import dataclass
from enum import StrEnum
from typing import Any, Callable, Mapping

IDENTIFIER_RE = re.compile(r"^[a-z0-9][a-z0-9._:@/-]{0,127}$")
MAX_OPERATION_BYTES = 4096
MAX_PENDING_APPROVALS = 256
DEFAULT_APPROVAL_TTL_SECONDS = 60
MAX_APPROVAL_TTL_SECONDS = 300


class Permission(StrEnum):
    OBSERVE = "observe"
    PLAN = "plan"
    EXECUTE = "execute"


class AuthorizationError(Exception):
    """A stable, safe authorization refusal."""

    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


@dataclass(frozen=True)
class Principal:
    principal_id: str
    session_id: str


@dataclass(frozen=True)
class Operation:
    name: str
    target: str
    parameters: dict[str, Any]

    def _canonical_bytes(self) -> bytes:
        if (not isinstance(self.name, str) or not IDENTIFIER_RE.fullmatch(self.name)
                or not isinstance(self.target, str) or not IDENTIFIER_RE.fullmatch(self.target)):
            raise AuthorizationError("AUTH_UNKNOWN_OPERATION")
        _validate_parameters(self.parameters)
        try:
            encoded = json.dumps(
                {"name": self.name, "target": self.target, "parameters": self.parameters},
                sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False,
            ).encode("utf-8")
        except (TypeError, ValueError, UnicodeEncodeError, RecursionError) as exc:
            raise AuthorizationError("AUTH_INVALID_OPERATION") from exc
        if len(encoded) > MAX_OPERATION_BYTES:
            raise AuthorizationError("AUTH_INVALID_OPERATION")
        return encoded

    def fingerprint(self) -> str:
        """Hash the exact normalized operation without retaining secret values."""
        return hashlib.sha256(self._canonical_bytes()).hexdigest()

    def snapshot(self) -> Operation:
        """Return a detached copy of the exact JSON parameters to execute."""
        payload = json.loads(self._canonical_bytes())
        return Operation(payload["name"], payload["target"], payload["parameters"])


@dataclass(frozen=True)
class OperationHandler:
    """Server-owned callbacks for one allowlisted operation."""

    revalidate: Callable[[Operation], bool]
    execute: Callable[[Operation], Any]
    verify: Callable[[Operation, Any], bool] | None = None


@dataclass
class _Approval:
    principal_id: str
    session_id: str
    operation_fingerprint: str
    expires_at: float
    consumed: bool = False
    revoked: bool = False


class AuthorizationPolicy:
    """Application-layer policy with short-lived, single-use approvals."""

    def __init__(
        self,
        *,
        execute_enabled: bool = False,
        operation_handlers: Mapping[str, OperationHandler] | None = None,
        approval_ttl_seconds: int = DEFAULT_APPROVAL_TTL_SECONDS,
        approval_provider: Callable[[Principal, Operation], bool] | None = None,
        audit_sink: Callable[[Mapping[str, Any]], None] | None = None,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        if not isinstance(approval_ttl_seconds, int) or isinstance(approval_ttl_seconds, bool):
            raise ValueError("approval TTL must be an integer")
        if not 1 <= approval_ttl_seconds <= MAX_APPROVAL_TTL_SECONDS:
            raise ValueError("approval TTL is outside the allowed range")
        self._execute_enabled = execute_enabled is True
        handlers = dict(operation_handlers or {})
        if any(not isinstance(item, str) or not IDENTIFIER_RE.fullmatch(item)
               or not isinstance(handler, OperationHandler)
               or not callable(handler.revalidate) or not callable(handler.execute)
               or (execute_enabled is True and not callable(handler.verify))
               for item, handler in handlers.items()):
            raise ValueError("operation handlers must use safe IDs and provide verification when EXECUTE is enabled")
        if approval_provider is not None and not callable(approval_provider):
            raise ValueError("approval provider must be callable")
        if audit_sink is not None and not callable(audit_sink):
            raise ValueError("audit sink must be callable")
        if execute_enabled is True and audit_sink is None:
            raise ValueError("EXECUTE requires an audit sink")
        if not callable(clock):
            raise ValueError("authorization clock must be callable")
        self._operation_handlers = handlers
        self._approval_ttl_seconds = approval_ttl_seconds
        self._approval_provider = approval_provider
        self._audit_sink = audit_sink
        self._clock = clock
        self._approvals: dict[str, _Approval] = {}
        self._lock = threading.Lock()

    def _record_audit(
        self,
        event: str,
        request_id: str,
        principal: Principal | None,
        operation: Operation | None,
        *,
        decision: str,
        outcome: str,
        reason_code: str | None = None,
        approval_id: str | None = None,
        approval_expires_at: int | None = None,
        verification: str | None = None,
    ) -> None:
        if self._audit_sink is None:
            if self._execute_enabled:
                raise AuthorizationError("AUDIT_UNAVAILABLE")
            return
        record: dict[str, Any] = {
            "event": event, "request_id": request_id, "correlation_id": request_id,
            "decision": decision, "outcome": outcome,
        }
        if principal is not None:
            record["principal_id"] = principal.principal_id
            record["session_id"] = principal.session_id
        fingerprint = None
        if operation is not None and isinstance(operation, Operation):
            try:
                fingerprint = operation.fingerprint()
                record["operation"] = operation.name
                resources = ["operation:" + operation.target]
                supplied_resources = operation.parameters.get("target_resources")
                if isinstance(supplied_resources, list):
                    resources.extend(
                        "unit:" + item for item in supplied_resources
                        if isinstance(item, str) and re.fullmatch(r"[a-z0-9][a-z0-9@_.-]{0,127}", item)
                    )
                record["target_resources"] = resources[:64]
                record["parameters_fingerprint"] = fingerprint
                record["correlation_id"] = fingerprint
                plan_id = operation.parameters.get("plan_id")
                if isinstance(plan_id, str) and re.fullmatch(r"[a-f0-9]{64}", plan_id):
                    record["plan_id"] = plan_id
                    record["correlation_id"] = plan_id
            except AuthorizationError:
                pass
        if reason_code is not None:
            record["reason_code"] = reason_code
        if approval_id is not None:
            record["approval_ref"] = hashlib.sha256(approval_id.encode("utf-8")).hexdigest()
        if approval_expires_at is not None:
            record["approval_expires_at"] = approval_expires_at
        if verification is not None:
            record["verification"] = verification
        try:
            self._audit_sink(record)
        except Exception as exc:
            raise AuthorizationError("AUDIT_UNAVAILABLE") from exc

    @property
    def execute_enabled(self) -> bool:
        return self._execute_enabled

    @property
    def known_operations(self) -> frozenset[str]:
        return frozenset(self._operation_handlers)

    @property
    def approval_ttl_seconds(self) -> int:
        return self._approval_ttl_seconds

    def disable_execution(self) -> None:
        """Permanently revoke EXECUTE for this policy instance and all its approvals."""
        request_id = "request-" + secrets.token_urlsafe(18)
        with self._lock:
            self._execute_enabled = False
            approvals = list(self._approvals.items())
            for _, approval in approvals:
                approval.revoked = True
            self._record_audit(
                "execution_disabled", request_id, None, None,
                decision="denied", outcome="disabled", reason_code="EXECUTE_DISABLED",
            )
            for approval_id, _ in approvals:
                self._record_audit(
                    "approval_revoked", request_id, None, None,
                    decision="allowed", outcome="revoked", approval_id=approval_id,
                )

    @staticmethod
    def _validate_principal(principal: Principal | None) -> Principal:
        if (not isinstance(principal, Principal)
                or not isinstance(principal.principal_id, str)
                or not principal.principal_id or len(principal.principal_id) > 128
                or not isinstance(principal.session_id, str)
                or not principal.session_id or len(principal.session_id) > 128):
            raise AuthorizationError("AUTH_IDENTITY_UNAVAILABLE")
        return principal

    def authorize(self, permission: Permission, principal: Principal | None) -> None:
        """Gate every invocation; PLAN remains non-mutating and EXECUTE is off by default."""
        self._validate_principal(principal)
        if permission in {Permission.OBSERVE, Permission.PLAN}:
            return
        if permission is Permission.EXECUTE:
            if not self.execute_enabled:
                raise AuthorizationError("EXECUTE_DISABLED")
            raise AuthorizationError("APPROVAL_REQUIRED")
        raise AuthorizationError("AUTH_UNKNOWN_OPERATION")

    def _operation_fingerprint(self, operation: Operation) -> str:
        if not isinstance(operation, Operation) or operation.name not in self._operation_handlers:
            raise AuthorizationError("AUTH_UNKNOWN_OPERATION")
        return operation.fingerprint()

    def issue_approval(
        self,
        principal: Principal | None,
        operation: Operation,
    ) -> str:
        """Record consent through the trusted provider, never from an MCP argument."""
        request_id = "request-" + secrets.token_urlsafe(18)
        owner: Principal | None = None
        bound_operation: Operation | None = None
        approval_id: str | None = None
        try:
            owner = self._validate_principal(principal)
            if not self.execute_enabled:
                raise AuthorizationError("EXECUTE_DISABLED")
            if self._approval_provider is None:
                raise AuthorizationError("APPROVAL_UNAVAILABLE")
            bound_operation = operation.snapshot() if isinstance(operation, Operation) else None
            if bound_operation is None:
                raise AuthorizationError("AUTH_UNKNOWN_OPERATION")
            fingerprint = self._operation_fingerprint(bound_operation)
            self._record_audit(
                "approval_requested", request_id, owner, bound_operation,
                decision="pending", outcome="requested",
            )
            try:
                approved = self._approval_provider(owner, bound_operation)
            except Exception as exc:
                raise AuthorizationError("APPROVAL_UNAVAILABLE") from exc
            if approved is not True:
                raise AuthorizationError("APPROVAL_REQUIRED")
            if self._operation_fingerprint(bound_operation) != fingerprint:
                raise AuthorizationError("AUTH_INVALID_OPERATION")
            approval_id = "approval-" + secrets.token_urlsafe(32)
            with self._lock:
                now = self._clock()
                self._approvals = {
                    key: item for key, item in self._approvals.items()
                    if not item.consumed and not item.revoked and item.expires_at > now
                }
                if len(self._approvals) >= MAX_PENDING_APPROVALS:
                    raise AuthorizationError("AUTH_STATE_UNAVAILABLE")
                self._approvals[approval_id] = _Approval(
                    owner.principal_id, owner.session_id, fingerprint,
                    now + self.approval_ttl_seconds,
                )
            try:
                self._record_audit(
                    "approval_issued", request_id, owner, bound_operation,
                    decision="allowed", outcome="issued", approval_id=approval_id,
                    approval_expires_at=int(time.time()) + self.approval_ttl_seconds,
                )
            except AuthorizationError:
                with self._lock:
                    self._approvals.pop(approval_id, None)
                raise
            return approval_id
        except AuthorizationError as exc:
            if exc.code != "AUDIT_UNAVAILABLE":
                self._record_audit(
                    "approval_denied", request_id, owner, bound_operation,
                    decision="denied", outcome="denied", reason_code=exc.code,
                    approval_id=approval_id,
                )
            raise

    def revoke(self, principal: Principal | None, approval_id: str) -> None:
        request_id = "request-" + secrets.token_urlsafe(18)
        owner: Principal | None = None
        try:
            owner = self._validate_principal(principal)
            if not isinstance(approval_id, str) or not approval_id or len(approval_id) > 128:
                raise AuthorizationError("APPROVAL_INVALID")
            with self._lock:
                approval = self._approvals.get(approval_id)
                if approval is None:
                    raise AuthorizationError("APPROVAL_INVALID")
                if (approval.principal_id, approval.session_id) != (owner.principal_id, owner.session_id):
                    raise AuthorizationError("APPROVAL_WRONG_PRINCIPAL")
                approval.revoked = True
                self._record_audit(
                    "approval_revoked", request_id, owner, None,
                    decision="allowed", outcome="revoked", approval_id=approval_id,
                )
        except AuthorizationError as exc:
            if exc.code != "AUDIT_UNAVAILABLE":
                self._record_audit(
                    "approval_denied", request_id, owner, None,
                    decision="denied", outcome="denied", reason_code=exc.code,
                    approval_id=approval_id if isinstance(approval_id, str) else None,
                )
            raise

    def execute(
        self,
        principal: Principal | None,
        operation: Operation,
        approval_id: str | None,
    ) -> Any:
        """Consume exact consent, recheck preconditions, then call the operation."""
        request_id = "request-" + secrets.token_urlsafe(18)
        owner: Principal | None = None
        bound_operation: Operation | None = operation if isinstance(operation, Operation) else None
        started = False
        approval_ref = approval_id if isinstance(approval_id, str) else None
        try:
            owner = self._validate_principal(principal)
            if not self.execute_enabled:
                raise AuthorizationError("EXECUTE_DISABLED")
            if not isinstance(approval_id, str) or not approval_id or len(approval_id) > 128:
                raise AuthorizationError("APPROVAL_REQUIRED")
            if not isinstance(operation, Operation):
                raise AuthorizationError("AUTH_UNKNOWN_OPERATION")
            bound_operation = operation.snapshot()
            fingerprint = self._operation_fingerprint(bound_operation)
            handler = self._operation_handlers.get(bound_operation.name)
            if handler is None:
                raise AuthorizationError("AUTH_UNKNOWN_OPERATION")
            with self._lock:
                approval = self._approvals.get(approval_id)
                if approval is None:
                    raise AuthorizationError("APPROVAL_INVALID")
                if approval.revoked:
                    raise AuthorizationError("APPROVAL_REVOKED")
                if approval.consumed:
                    raise AuthorizationError("APPROVAL_REPLAYED")
                if self._clock() >= approval.expires_at:
                    approval.consumed = True
                    raise AuthorizationError("APPROVAL_EXPIRED")
                if (approval.principal_id, approval.session_id) != (owner.principal_id, owner.session_id):
                    raise AuthorizationError("APPROVAL_WRONG_PRINCIPAL")
                if approval.operation_fingerprint != fingerprint:
                    raise AuthorizationError("APPROVAL_SCOPE_MISMATCH")
                approval.consumed = True
                try:
                    valid = handler.revalidate(bound_operation)
                except Exception as exc:
                    raise AuthorizationError("PRECONDITION_UNAVAILABLE") from exc
                if valid is not True:
                    raise AuthorizationError("PRECONDITION_FAILED")
                if self._operation_fingerprint(bound_operation) != fingerprint:
                    raise AuthorizationError("AUTH_INVALID_OPERATION")
                self._record_audit(
                    "execution_started", request_id, owner, bound_operation,
                    decision="allowed", outcome="started", approval_id=approval_ref,
                )
                started = True
                try:
                    result = handler.execute(bound_operation)
                except Exception as exc:
                    raise AuthorizationError("EXECUTION_FAILED") from exc
                try:
                    verified = handler.verify(bound_operation, result) is True
                except Exception as exc:
                    raise AuthorizationError("VERIFICATION_FAILED") from exc
                if not verified:
                    raise AuthorizationError("VERIFICATION_FAILED")
            self._record_audit(
                "execution_completed", request_id, owner, bound_operation,
                decision="allowed", outcome="completed", approval_id=approval_ref,
                verification="verified",
            )
            return result
        except AuthorizationError as exc:
            if exc.code != "AUDIT_UNAVAILABLE":
                self._record_audit(
                    "execution_failed", request_id, owner, bound_operation,
                    decision="allowed" if started else "denied", outcome="failed",
                    reason_code=exc.code, approval_id=approval_ref,
                    verification=("failed" if exc.code == "VERIFICATION_FAILED" else "unknown") if started else None,
                )
            raise


def local_principal(session_id: str, uid: int | None) -> Principal:
    """Build a local stdio identity from the OS UID and server-created session ID."""
    if not isinstance(uid, int) or isinstance(uid, bool) or uid < 0:
        raise AuthorizationError("AUTH_IDENTITY_UNAVAILABLE")
    if not isinstance(session_id, str) or not session_id or len(session_id) > 128:
        raise AuthorizationError("AUTH_IDENTITY_UNAVAILABLE")
    return Principal(f"unix-uid:{uid}", session_id)


def _validate_parameters(value: object, depth: int = 0) -> None:
    if depth > 16:
        raise AuthorizationError("AUTH_INVALID_OPERATION")
    if value is None or isinstance(value, (str, bool, int)):
        return
    if isinstance(value, float):
        if not math.isfinite(value):
            raise AuthorizationError("AUTH_INVALID_OPERATION")
        return
    if isinstance(value, list):
        for item in value:
            _validate_parameters(item, depth + 1)
        return
    if isinstance(value, dict) and all(isinstance(key, str) for key in value):
        for item in value.values():
            _validate_parameters(item, depth + 1)
        return
    raise AuthorizationError("AUTH_INVALID_OPERATION")
