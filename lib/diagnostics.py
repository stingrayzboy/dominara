"""Shared, MCP-independent diagnostic response contract and validation."""

from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from typing import Literal, TypedDict

SCHEMA_VERSION = 1
MAX_DIAGNOSTIC_BYTES = 8192
MAX_FACTS = 50
MAX_ITEMS = 20
ID_RE = re.compile(r"^[a-z0-9][a-z0-9._:@-]{0,127}$")
CODE_RE = re.compile(r"^[A-Z][A-Z0-9_]{1,63}$")
NAME_RE = re.compile(r"^[a-z][a-z0-9_.-]{0,63}$")
RESULTS = ("healthy", "degraded", "partial", "unavailable")
FRESHNESS = ("fresh", "stale", "unknown")
_UNSET_TIMESTAMP = object()


class _StrictTypedDict(TypedDict):
    __pydantic_config__ = {"extra": "forbid"}


class DiagnosticScope(_StrictTypedDict):
    module_id: str | None
    service_id: str | None
    resource_ids: list[str]
    dependencies: list[str]


class DiagnosticFact(_StrictTypedDict):
    id: str
    source: str
    name: str
    value: str | int | float | bool | None
    observed_at: str | None
    age_seconds: int | None
    freshness: Literal["fresh", "stale", "unknown"]


class DiagnosticHypothesis(_StrictTypedDict):
    id: str
    statement: str
    supporting_fact_ids: list[str]
    contradicting_fact_ids: list[str]


class DiagnosticRecommendation(_StrictTypedDict):
    kind: Literal["next_check", "least_disruptive_action"]
    statement: str
    evidence_fact_ids: list[str]


class DiagnosticResult(_StrictTypedDict):
    schema_version: Literal[1]
    result: Literal["healthy", "degraded", "partial", "unavailable"]
    code: str
    observed_at: str
    scope: DiagnosticScope
    facts: list[DiagnosticFact]
    hypotheses: list[DiagnosticHypothesis]
    recommendations: list[DiagnosticRecommendation]
    unknown: list[str]
    redacted: bool
    truncated: bool


class DiagnosticValidationError(ValueError):
    """Raised when a diagnostic response violates the shared contract."""


def utc_now() -> str:
    """Return a whole-second UTC timestamp in RFC 3339 form."""
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def age_seconds(observed_at: str, *, now: str | None = None) -> int | None:
    """Return a nonnegative age for a source timestamp, or None if invalid/future."""
    try:
        observed = datetime.fromisoformat(observed_at.replace("Z", "+00:00"))
        current = datetime.fromisoformat((now or utc_now()).replace("Z", "+00:00"))
        if observed.tzinfo is None or current.tzinfo is None:
            return None
        age = (current - observed).total_seconds()
        return int(age) if age >= 0 else None
    except (AttributeError, TypeError, ValueError):
        return None


def _timestamp(value: object, field: str) -> None:
    if not isinstance(value, str):
        raise DiagnosticValidationError(f"{field} must be a timestamp string")
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError as exc:
        raise DiagnosticValidationError(f"{field} must be RFC 3339") from exc
    if parsed.tzinfo is None:
        raise DiagnosticValidationError(f"{field} must include a timezone")


def make_fact(
    fact_id: str,
    source: str,
    name: str,
    value: str | int | float | bool | None,
    *,
    observed_at: str | None | object = _UNSET_TIMESTAMP,
    age_seconds: int | None = None,
    freshness: Literal["fresh", "stale", "unknown"] = "unknown",
) -> DiagnosticFact:
    """Build one normalized fact; callers must pass allowlisted, sanitized values."""
    return {
        "id": fact_id,
        "source": source,
        "name": name,
        "value": value,
        "observed_at": utc_now() if observed_at is _UNSET_TIMESTAMP else observed_at,
        "age_seconds": age_seconds,
        "freshness": freshness,
    }


def _string(value: object, field: str, limit: int = 512) -> None:
    if not isinstance(value, str) or not value or len(value) > limit:
        raise DiagnosticValidationError(f"{field} must be a non-empty string up to {limit} characters")


def _id(value: object, field: str) -> None:
    if not isinstance(value, str) or not ID_RE.fullmatch(value):
        raise DiagnosticValidationError(f"{field} is not a safe identifier")


def _strings(value: object, field: str, limit: int = MAX_ITEMS) -> list[str]:
    if not isinstance(value, list) or len(value) > limit:
        raise DiagnosticValidationError(f"{field} must be a list of at most {limit} strings")
    for item in value:
        _string(item, field)
    return value


def validate_diagnostic(value: object) -> None:
    """Validate a diagnostic response without optional dependencies."""
    required = {
        "schema_version", "result", "code", "observed_at", "scope", "facts",
        "hypotheses", "recommendations", "unknown", "redacted", "truncated",
    }
    if not isinstance(value, dict) or set(value) != required:
        raise DiagnosticValidationError("diagnostic has missing or undeclared fields")
    if value["schema_version"] != SCHEMA_VERSION:
        raise DiagnosticValidationError("unsupported diagnostic schema version")
    if value["result"] not in RESULTS:
        raise DiagnosticValidationError("result is not a supported diagnostic state")
    if not isinstance(value["code"], str) or not CODE_RE.fullmatch(value["code"]):
        raise DiagnosticValidationError("code must be a stable uppercase identifier")
    _timestamp(value["observed_at"], "observed_at")

    scope = value["scope"]
    if not isinstance(scope, dict) or set(scope) != {"module_id", "service_id", "resource_ids", "dependencies"}:
        raise DiagnosticValidationError("scope has missing or undeclared fields")
    for field in ("module_id", "service_id"):
        if scope[field] is not None:
            _id(scope[field], f"scope.{field}")
    for field in ("resource_ids", "dependencies"):
        items = scope[field]
        if not isinstance(items, list) or len(items) > MAX_ITEMS:
            raise DiagnosticValidationError(f"scope.{field} must have at most {MAX_ITEMS} identifiers")
        for item in items:
            _id(item, f"scope.{field}")

    facts = value["facts"]
    if not isinstance(facts, list) or len(facts) > MAX_FACTS:
        raise DiagnosticValidationError(f"facts must contain at most {MAX_FACTS} entries")
    fact_ids: set[str] = set()
    fact_fields = {"id", "source", "name", "value", "observed_at", "age_seconds", "freshness"}
    for fact in facts:
        if not isinstance(fact, dict) or set(fact) != fact_fields:
            raise DiagnosticValidationError("fact has missing or undeclared fields")
        _id(fact["id"], "fact.id")
        if fact["id"] in fact_ids:
            raise DiagnosticValidationError("fact IDs must be unique")
        fact_ids.add(fact["id"])
        _id(fact["source"], "fact.source")
        if not isinstance(fact["name"], str) or not NAME_RE.fullmatch(fact["name"]):
            raise DiagnosticValidationError("fact.name must be a safe field name")
        if not isinstance(fact["value"], (str, int, float, bool, type(None))):
            raise DiagnosticValidationError("fact.value must be a JSON scalar")
        if isinstance(fact["value"], str) and len(fact["value"]) > 512:
            raise DiagnosticValidationError("fact.value is too long")
        if fact["observed_at"] is not None:
            _timestamp(fact["observed_at"], "fact.observed_at")
        age = fact["age_seconds"]
        if age is not None and (not isinstance(age, int) or isinstance(age, bool) or age < 0):
            raise DiagnosticValidationError("fact.age_seconds must be a nonnegative integer or null")
        if fact["freshness"] not in FRESHNESS:
            raise DiagnosticValidationError("fact.freshness is not supported")
        if (age is None or fact["observed_at"] is None) and fact["freshness"] != "unknown":
            raise DiagnosticValidationError("unknown source time or age requires unknown freshness")
        if fact["observed_at"] is None and age is not None:
            raise DiagnosticValidationError("unknown source time requires null age")
    if value["result"] == "healthy" and any(fact["freshness"] == "stale" for fact in facts):
        raise DiagnosticValidationError("healthy result cannot contain stale evidence")

    hypotheses = value["hypotheses"]
    if not isinstance(hypotheses, list) or len(hypotheses) > MAX_ITEMS:
        raise DiagnosticValidationError(f"hypotheses must contain at most {MAX_ITEMS} entries")
    hypothesis_ids: set[str] = set()
    for hypothesis in hypotheses:
        if not isinstance(hypothesis, dict) or set(hypothesis) != {
            "id", "statement", "supporting_fact_ids", "contradicting_fact_ids",
        }:
            raise DiagnosticValidationError("hypothesis has missing or undeclared fields")
        _id(hypothesis["id"], "hypothesis.id")
        if hypothesis["id"] in hypothesis_ids:
            raise DiagnosticValidationError("hypothesis IDs must be unique")
        hypothesis_ids.add(hypothesis["id"])
        _string(hypothesis["statement"], "hypothesis.statement")
        for field in ("supporting_fact_ids", "contradicting_fact_ids"):
            for fact_id in _strings(hypothesis[field], f"hypothesis.{field}"):
                if fact_id not in fact_ids:
                    raise DiagnosticValidationError("hypothesis references an unknown fact")

    recommendations = value["recommendations"]
    if not isinstance(recommendations, list) or len(recommendations) > MAX_ITEMS:
        raise DiagnosticValidationError(f"recommendations must contain at most {MAX_ITEMS} entries")
    for recommendation in recommendations:
        if not isinstance(recommendation, dict) or set(recommendation) != {"kind", "statement", "evidence_fact_ids"}:
            raise DiagnosticValidationError("recommendation has missing or undeclared fields")
        if recommendation["kind"] not in {"next_check", "least_disruptive_action"}:
            raise DiagnosticValidationError("recommendation kind is not supported")
        _string(recommendation["statement"], "recommendation.statement")
        for fact_id in _strings(recommendation["evidence_fact_ids"], "recommendation.evidence_fact_ids"):
            if fact_id not in fact_ids:
                raise DiagnosticValidationError("recommendation references an unknown fact")

    _strings(value["unknown"], "unknown")
    for field in ("redacted", "truncated"):
        if not isinstance(value[field], bool):
            raise DiagnosticValidationError(f"{field} must be a boolean")
    try:
        encoded = json.dumps(value, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode("utf-8")
    except (TypeError, ValueError) as exc:
        raise DiagnosticValidationError("diagnostic must be finite JSON data") from exc
    if len(encoded) > MAX_DIAGNOSTIC_BYTES:
        raise DiagnosticValidationError("diagnostic exceeds the response byte limit")


def build_diagnostic(
    result: Literal["healthy", "degraded", "partial", "unavailable"],
    code: str,
    *,
    scope: DiagnosticScope | None = None,
    facts: list[DiagnosticFact] | None = None,
    hypotheses: list[DiagnosticHypothesis] | None = None,
    recommendations: list[DiagnosticRecommendation] | None = None,
    unknown: list[str] | None = None,
    redacted: bool = False,
    truncated: bool = False,
    observed_at: str | None = None,
) -> DiagnosticResult:
    """Build and validate a bounded, MCP-independent diagnostic response."""
    stamp = observed_at or utc_now()
    response: DiagnosticResult = {
        "schema_version": SCHEMA_VERSION,
        "result": result,
        "code": code,
        "observed_at": stamp,
        "scope": scope or {"module_id": None, "service_id": None, "resource_ids": [], "dependencies": []},
        "facts": facts or [],
        "hypotheses": hypotheses or [],
        "recommendations": recommendations or [],
        "unknown": unknown or [],
        "redacted": redacted,
        "truncated": truncated,
    }
    try:
        validate_diagnostic(response)
    except DiagnosticValidationError as exc:
        if "exceeds the response byte limit" not in str(exc):
            raise
        response = {
            "schema_version": SCHEMA_VERSION,
            "result": "partial",
            "code": "DIAGNOSTIC_TRUNCATED",
            "observed_at": stamp,
            "scope": response["scope"],
            "facts": [],
            "hypotheses": [],
            "recommendations": [],
            "unknown": ["Diagnostic details were omitted because the response exceeded its size limit."],
            "redacted": redacted,
            "truncated": True,
        }
        validate_diagnostic(response)
    return response
