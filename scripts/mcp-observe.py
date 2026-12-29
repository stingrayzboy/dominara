#!/usr/bin/env python3
"""Optional, read-only MCP adapter for a local Dominara checkout."""

from __future__ import annotations

import hashlib
import inspect
import json
import math
import os
import re
import secrets
import selectors
import signal
import stat
import subprocess
import sys
import threading
import time
from datetime import datetime, timezone
from functools import wraps
from pathlib import Path
from typing import Annotated, Any, Literal, NotRequired, TypedDict, cast

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "lib"))
import diagnostics as shared_diagnostics
import mcp_audit
import mcp_authorization

SCRIPTS = ROOT / "scripts"
MAX_RESPONSE_BYTES = 16 * 1024
MAX_REQUEST_BYTES = 16 * 1024
MAX_CONCURRENT_REQUESTS = 4
REQUEST_TIMEOUT_SECONDS = 10
MAX_TOOL_SECONDS = 120
_REQUEST_SEMAPHORE = threading.BoundedSemaphore(MAX_CONCURRENT_REQUESTS)
_TOOL_CONTEXT = threading.local()
MODULE_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
UNIT_RE = re.compile(r"^[a-z0-9][a-z0-9@_.-]{0,127}$")
# These commands route restart through lib/operations.sh before any module
# handler runs, so the fixed --dry-run path exits before all mutations.
PLAN_SERVICE_RESTART_MODULES = frozenset({"ai-client", "ai-server", "files", "media", "monitoring", "photos"})
MANIFEST_RE = re.compile(
    r'^(TITLE|SUMMARY|KIND|UNITS|REQUIRES)=(?:"([^"\\$`]*)"|([A-Za-z0-9._/:@%+,=~-]*))[ \t]*(?:#.*)?$'
)
_UNSET_TIMESTAMP = object()


class ObserveError(Exception):
    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


ErrorCode = Literal[
    "INVALID_MODULE_ID", "UNKNOWN_MODULE", "INVALID_MANIFEST", "MODULE_UNAVAILABLE",
    "STATUS_UNAVAILABLE", "CHECK_FAILED", "CHECK_INCOMPLETE", "TIMEOUT",
    "COMMAND_UNAVAILABLE", "PROBE_FAILED", "OUTPUT_TOO_LARGE", "RESPONSE_TOO_LARGE",
    "SERVICE_UNAVAILABLE", "INVALID_SERVICE_ID", "INVALID_LINE_LIMIT", "BACKUP_UNAVAILABLE", "CONFIG_INVALID",
    "CONFIG_CHECK_UNAVAILABLE", "DRIFT_CHECK_UNAVAILABLE",
    "AUTH_IDENTITY_UNAVAILABLE", "AUTH_UNKNOWN_OPERATION", "AUTH_INVALID_OPERATION",
    "EXECUTE_DISABLED", "APPROVAL_REQUIRED", "APPROVAL_INVALID", "APPROVAL_EXPIRED",
    "APPROVAL_REPLAYED", "APPROVAL_WRONG_PRINCIPAL", "APPROVAL_SCOPE_MISMATCH",
    "APPROVAL_REVOKED", "PRECONDITION_UNAVAILABLE", "PRECONDITION_FAILED",
    "APPROVAL_UNAVAILABLE", "AUTH_STATE_UNAVAILABLE", "EXECUTION_FAILED", "VERIFICATION_FAILED",
    "AUDIT_UNAVAILABLE",
    "PLAN_UNSUPPORTED_OPERATION", "PLAN_PRECONDITION_UNAVAILABLE", "PLAN_INVALID_REQUEST",
    "CONCURRENCY_LIMIT", "REQUEST_TOO_LARGE",
]

_MCP_SESSION_ID = "session-" + secrets.token_urlsafe(24)
_AUDIT = mcp_audit.AuditWriter()
_AUTHORIZATION = mcp_authorization.AuthorizationPolicy(
    execute_enabled=False, audit_sink=_AUDIT.append,
)


class StrictTypedDict(TypedDict):
    __pydantic_config__ = {"extra": "forbid"}


class ErrorDetail(StrictTypedDict):
    code: ErrorCode


class ErrorResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[False]
    error: ErrorDetail
    diagnostic: shared_diagnostics.DiagnosticResult


class ModuleItem(StrictTypedDict):
    id: str
    title: str
    summary: str
    kind: str
    requires: list[str]


class CatalogResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    modules: list[ModuleItem]
    diagnostic: shared_diagnostics.DiagnosticResult


class StatusItem(StrictTypedDict):
    id: str
    title: str
    kind: str
    state: str
    receipt: str


class StatusResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    modules: list[StatusItem]
    diagnostic: shared_diagnostics.DiagnosticResult


class TargetItem(StrictTypedDict):
    job: str
    health: Literal["up", "down", "unknown", "missing"]
    observed_at: str | None
    age_seconds: int | None
    freshness: Literal["fresh", "stale", "unknown"]


class MonitoringResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    result: Literal["healthy", "degraded", "partial", "unavailable"]
    readiness: "MonitoringReadiness"
    targets: list[TargetItem]
    truncated: bool
    diagnostic: shared_diagnostics.DiagnosticResult


class GpuReading(StrictTypedDict):
    name: Literal["homeserver_nvidia_utilization_percent", "homeserver_gpu_frequency_mhz"]
    value: float
    source: Literal["nvidia.prom", "gpu.prom"]
    observed_at: str | None
    age_seconds: int | None
    freshness: Literal["fresh", "stale", "unknown"]


class GpuMetricsResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    result: Literal["degraded", "partial"]
    readings: list[GpuReading]
    unknown: list[str]
    truncated: bool
    diagnostic: shared_diagnostics.DiagnosticResult


class MonitoringReadiness(StrictTypedDict):
    prometheus: str
    loki: str
    alloy: str
    grafana: str


class DeviceResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    facts: "DeviceFacts"
    diagnostic: shared_diagnostics.DiagnosticResult


class DeviceFacts(StrictTypedDict, total=False):
    arch: NotRequired[str]
    cpu_model: NotRequired[str]
    cpu_cores: NotRequired[str]
    intel_gen: NotRequired[str]
    mem_mb: NotRequired[str]
    mem_available_mb: NotRequired[str]
    disk_free_gb: NotRequired[str]
    virt: NotRequired[str]
    gpu_vendors: NotRequired[str]
    gpu_render_node: NotRequired[str]
    nvidia_ready: NotRequired[str]
    huc: NotRequired[str]
    thermal_max_c: NotRequired[str]
    chassis: NotRequired[str]
    gpu_vram_mb: NotRequired[str]
    nvidia_vram_mb: NotRequired[str]
    nvidia_vram_free_mb: NotRequired[str]
    ram_slots_free: NotRequired[str]
    ram_max_gb: NotRequired[str]
    pcie_x16_free: NotRequired[str]


class ServiceItem(StrictTypedDict):
    module_id: str
    service_id: str
    state: Literal["active", "inactive", "failed", "activating", "deactivating", "unknown"]


class ServiceResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    services: list[ServiceItem]
    diagnostic: shared_diagnostics.DiagnosticResult


class LogCategories(StrictTypedDict):
    permission_denied: int
    storage_full: int
    port_conflict: int
    error: int
    lifecycle: int
    other: int


class LogResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    module_id: str
    service_id: str
    lines_examined: int
    truncated: bool
    events: list[Literal["permission_denied", "storage_full", "port_conflict", "error", "lifecycle", "other"]]
    categories: LogCategories
    diagnostic: shared_diagnostics.DiagnosticResult


class DriftResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    result: Literal["healthy", "drifted"]
    diagnostic: shared_diagnostics.DiagnosticResult


class BackupResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    result: Literal["healthy", "degraded"]
    drive: Literal["available", "missing", "unknown"]
    last_backup_status: str
    last_successful_backup: str
    last_restore_test: str
    last_successful_restore_test: str
    restore_test: str
    diagnostic: shared_diagnostics.DiagnosticResult


class ConfigResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    valid: Literal[True]
    setting_count: int
    diagnostic: shared_diagnostics.DiagnosticResult


class PlanPrecondition(StrictTypedDict):
    id: str
    status: Literal["met", "blocked", "unknown"]
    detail: str


class PlanOperation(StrictTypedDict):
    name: str
    target: str
    parameters: dict[str, str]
    fingerprint: str


class PlanStep(StrictTypedDict):
    order: int
    action: Literal["resolve_dependencies", "restart"]
    resources: list[str]


class Plan(StrictTypedDict):
    plan_schema_version: Literal[1]
    plan_id: str
    generated_at: str
    valid_until: str
    status: Literal["ready", "blocked"]
    summary: str
    requested_intent: str
    affected_scope: list[str]
    operation: PlanOperation
    steps: list[PlanStep]
    target_resources: list[str]
    proposed_effects: list[str]
    alternatives: list[str]
    dependencies: list[str]
    dependency_states: dict[str, str]
    service_dependencies: list[str]
    service_dependency_states: dict[str, str]
    preconditions: list[PlanPrecondition]
    risks: list[str]
    required_permissions: list[str]
    approval_requirements: list[str]
    verification_steps: list[str]
    recovery_path: list[str]
    unknowns: list[str]
    evidence_sources: list[str]


class PlanResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    plan: Plan
    diagnostic: shared_diagnostics.DiagnosticResult


class AccelerationService(StrictTypedDict):
    service_id: str
    unit_state: Literal["active", "inactive", "failed", "activating", "deactivating", "unknown"]
    render_device_access: Literal["visible", "not_visible", "not_applicable", "unknown"]
    nvidia_device_access: Literal["visible", "not_visible", "not_applicable", "unknown"]
    ffmpeg_hwaccels: list[str]


class AccelerationResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    module_id: Literal["media", "photos"]
    host_gpu_vendors: list[str]
    intel_huc: Literal["running", "not_running", "unknown"]
    nvidia_ready: Literal["yes", "no", "unknown"]
    services: list[AccelerationService]
    ml_execution_providers: list[str]
    diagnostic: shared_diagnostics.DiagnosticResult


ModuleCatalogOutput = CatalogResult | ErrorResult
DeviceSummaryOutput = DeviceResult | ErrorResult
ModuleStatusOutput = StatusResult | ErrorResult
ServiceStatusOutput = ServiceResult | ErrorResult
ServiceLogOutput = LogResult | ErrorResult
DriftStatusOutput = DriftResult | ErrorResult
MonitoringHealthOutput = MonitoringResult | ErrorResult
GpuMetricsOutput = GpuMetricsResult | ErrorResult
BackupStatusOutput = BackupResult | ErrorResult
ConfigurationCheckOutput = ConfigResult | ErrorResult
HardwareAccelerationOutput = AccelerationResult | ErrorResult
PlanOutput = PlanResult | ErrorResult


def _scope(
    module_id: str | None = None,
    service_id: str | None = None,
    resource_ids: list[str] | None = None,
    dependencies: list[str] | None = None,
) -> shared_diagnostics.DiagnosticScope:
    return {
        "module_id": module_id,
        "service_id": service_id,
        "resource_ids": (resource_ids or [])[:shared_diagnostics.MAX_ITEMS],
        "dependencies": (dependencies or [])[:shared_diagnostics.MAX_ITEMS],
    }


def _fact(
    fact_id: str,
    source: str,
    name: str,
    value: str | int | float | bool | None,
    *,
    observed_at: str | None | object = _UNSET_TIMESTAMP,
    age_seconds: int | None = 0,
    freshness: Literal["fresh", "stale", "unknown"] = "fresh",
) -> shared_diagnostics.DiagnosticFact:
    options = {"age_seconds": age_seconds, "freshness": freshness}
    if observed_at is _UNSET_TIMESTAMP:
        return shared_diagnostics.make_fact(fact_id, source, name, value, **options)
    return shared_diagnostics.make_fact(fact_id, source, name, value, observed_at=cast(str | None, observed_at), **options)


def _diagnostic(
    result: Literal["healthy", "degraded", "partial", "unavailable"],
    code: str,
    *,
    module_id: str | None = None,
    service_id: str | None = None,
    resource_ids: list[str] | None = None,
    dependencies: list[str] | None = None,
    facts: list[shared_diagnostics.DiagnosticFact] | None = None,
    hypotheses: list[shared_diagnostics.DiagnosticHypothesis] | None = None,
    recommendations: list[shared_diagnostics.DiagnosticRecommendation] | None = None,
    unknown: list[str] | None = None,
    redacted: bool = False,
    truncated: bool = False,
) -> shared_diagnostics.DiagnosticResult:
    scope_overflow = (
        len(resource_ids or []) > shared_diagnostics.MAX_ITEMS
        or len(dependencies or []) > shared_diagnostics.MAX_ITEMS
    )
    unknown_items = list(unknown or [])
    if scope_overflow:
        unknown_items.append("Scope identifiers were capped at the diagnostic response limit.")
    return shared_diagnostics.build_diagnostic(
        result, code, scope=_scope(module_id, service_id, resource_ids, dependencies),
        facts=facts, hypotheses=hypotheses, recommendations=recommendations,
        unknown=unknown_items, redacted=redacted, truncated=truncated or scope_overflow,
    )


def _error(
    code: str,
    *,
    module_id: str | None = None,
    service_id: str | None = None,
    result: Literal["degraded", "unavailable"] = "unavailable",
) -> ErrorResult:
    safe_code = cast(ErrorCode, code)
    return {
        "schema": 1,
        "ok": False,
        "error": {"code": safe_code},
        "diagnostic": _diagnostic(
            result, code, module_id=module_id, service_id=service_id,
            unknown=["The requested check did not produce enough evidence for a conclusion."],
            redacted=True,
        ),
    }


def _bounded(value: dict[str, Any]) -> dict[str, Any]:
    """Keep the full JSON result below the transport-independent response cap."""
    import json

    if len(json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode("utf-8")) <= MAX_RESPONSE_BYTES:
        return value
    return _error("RESPONSE_TOO_LARGE")


def _finish(value: dict[str, Any], diagnostic: shared_diagnostics.DiagnosticResult) -> dict[str, Any]:
    value["diagnostic"] = diagnostic
    return _bounded(value)


def _run(args: list[str], timeout: int = REQUEST_TIMEOUT_SECONDS) -> tuple[int, str]:
    """Run a fixed argv with a hard stdout cap and deadline; never invoke a shell."""
    tool_deadline = getattr(_TOOL_CONTEXT, "deadline", None)
    if tool_deadline is not None:
        remaining = tool_deadline - time.monotonic()
        if remaining <= 0:
            raise ObserveError("TIMEOUT")
        timeout = min(timeout, remaining)
    env = {
        "HOME": os.environ.get("HOME", ""),
        "PATH": os.defpath,
        "LANG": "C.UTF-8",
        "LC_ALL": "C.UTF-8",
    }
    runtime_dir = Path(f"/run/user/{os.getuid()}")
    try:
        runtime_stat = runtime_dir.stat()
        if (stat.S_ISDIR(runtime_stat.st_mode) and runtime_stat.st_uid == os.getuid()
                and stat.S_IMODE(runtime_stat.st_mode) & 0o077 == 0):
            env["XDG_RUNTIME_DIR"] = str(runtime_dir)
    except OSError:
        pass
    try:
        process = subprocess.Popen(
            args,
            cwd=ROOT,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            start_new_session=(os.name == "posix"),
        )
    except OSError as exc:
        raise ObserveError("COMMAND_UNAVAILABLE") from exc

    def stop_process() -> None:
        try:
            if os.name == "posix":
                os.killpg(process.pid, signal.SIGKILL)
            elif process.poll() is None:
                process.kill()
        except ProcessLookupError:
            pass
        try:
            process.wait(timeout=1)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()

    output = bytearray()
    deadline = time.monotonic() + timeout
    try:
        if process.stdout is None:
            raise ObserveError("COMMAND_UNAVAILABLE")
        with selectors.DefaultSelector() as selector:
            selector.register(process.stdout, selectors.EVENT_READ)
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise ObserveError("TIMEOUT")
                if not selector.select(remaining):
                    raise ObserveError("TIMEOUT")
                chunk = os.read(process.stdout.fileno(), min(4096, MAX_RESPONSE_BYTES + 1 - len(output)))
                if not chunk:
                    break
                output.extend(chunk)
                if len(output) > MAX_RESPONSE_BYTES:
                    raise ObserveError("OUTPUT_TOO_LARGE")
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise ObserveError("TIMEOUT")
        returncode = process.wait(timeout=remaining)
    except subprocess.TimeoutExpired as exc:
        stop_process()
        raise ObserveError("TIMEOUT") from exc
    except ObserveError:
        stop_process()
        raise
    except OSError as exc:
        stop_process()
        raise ObserveError("COMMAND_UNAVAILABLE") from exc
    finally:
        if process.stdout is not None:
            process.stdout.close()
        if process.poll() is None:
            stop_process()
    return returncode, output.decode("utf-8", errors="replace")


def _manifest(module_id: str) -> dict[str, str]:
    if not isinstance(module_id, str) or not MODULE_RE.fullmatch(module_id):
        raise ObserveError("INVALID_MODULE_ID")
    path = ROOT / "modules" / module_id / "module.conf"
    if not path.is_file():
        raise ObserveError("UNKNOWN_MODULE")
    values: dict[str, str] = {}
    try:
        for line in path.read_text(encoding="utf-8").splitlines():
            if not line or line.lstrip().startswith("#"):
                continue
            match = MANIFEST_RE.fullmatch(line)
            if match:
                values[match.group(1)] = match.group(2) if match.group(2) is not None else match.group(3)
            elif "=" in line:
                key = line.split("=", 1)[0]
                if key in {"TITLE", "SUMMARY", "KIND", "UNITS", "REQUIRES"}:
                    raise ObserveError("INVALID_MANIFEST")
    except OSError as exc:
        raise ObserveError("MODULE_UNAVAILABLE") from exc
    if not values.get("TITLE") or not values.get("KIND"):
        raise ObserveError("INVALID_MANIFEST")
    return values


def _module_rows() -> dict[str, dict[str, str]]:
    rows: dict[str, dict[str, str]] = {}
    for path in sorted((ROOT / "modules").glob("*/module.conf")):
        module_id = path.parent.name
        values = _manifest(module_id)
        rows[module_id] = values
    return rows


def _status_rows() -> dict[str, dict[str, str]]:
    rc, output = _run([str(SCRIPTS / "module.sh"), "status", "--json"])
    if rc != 0:
        raise ObserveError("STATUS_UNAVAILABLE")
    known = _module_rows()
    rows: dict[str, dict[str, str]] = {}
    try:
        payload = json.loads(output)
        if payload.get("schema") != 1 or payload.get("ok") is not True or not isinstance(payload.get("modules"), list):
            raise ValueError
        for item in payload["modules"]:
            if not isinstance(item, dict) or item.get("id") not in known:
                raise ValueError
            state, receipt = item.get("state"), item.get("receipt")
            if state not in {"running", "stopped", "partial", "installed", "found", "absent"}:
                raise ValueError
            if receipt not in {"-", "installer", "adopted", "inferred"}:
                receipt = "unknown"
            rows[item["id"]] = {"state": state, "receipt": receipt}
    except (ValueError, TypeError, json.JSONDecodeError) as exc:
        raise ObserveError("STATUS_UNAVAILABLE") from exc
    if set(rows) != set(known):
        raise ObserveError("STATUS_UNAVAILABLE")
    return rows


def module_catalog() -> ModuleCatalogOutput:
    """List the supported module IDs and their non-sensitive manifest metadata."""
    try:
        modules = []
        for module_id, values in _module_rows().items():
            modules.append({
                "id": module_id,
                "title": values["TITLE"],
                "summary": values.get("SUMMARY", ""),
                "kind": values["KIND"],
                "requires": values.get("REQUIRES", "").split(),
            })
        return _finish(
            {"schema": 1, "ok": True, "modules": modules},
            _diagnostic(
                "partial", "CATALOG_ONLY",
                facts=[_fact("modules.count", "module.manifests", "module_count", len(modules))],
                unknown=["The supported-module catalogue does not establish installed state or service health."],
            ),
        )
    except ObserveError as exc:
        return _error(exc.code)


def device_summary() -> DeviceSummaryOutput:
    """Return allowlisted CPU, memory, storage and GPU facts from the host probe."""
    allowed = {
        "ARCH", "CPU_MODEL", "CPU_CORES", "INTEL_GEN", "MEM_MB", "MEM_AVAILABLE_MB",
        "DISK_FREE_GB", "VIRT", "GPU_VENDORS", "GPU_RENDER_NODE", "NVIDIA_READY", "HUC", "THERMAL_MAX_C",
        "CHASSIS", "GPU_VRAM_MB", "NVIDIA_VRAM_MB", "NVIDIA_VRAM_FREE_MB", "RAM_SLOTS_FREE",
        "RAM_MAX_GB", "PCIE_X16_FREE",
    }
    try:
        rc, output = _run([str(SCRIPTS / "probe.sh"), "--facts"])
        if rc != 0:
            raise ObserveError("PROBE_FAILED")
        facts: dict[str, str] = {}
        for line in output.splitlines():
            match = re.fullmatch(r'([A-Z][A-Z0-9_]*)=(?:"([^"\n]{0,160})"|([^\s]{0,160}))', line)
            if match and match.group(1) in allowed:
                facts[match.group(1).lower()] = match.group(2) if match.group(2) is not None else match.group(3)
        if not facts:
            raise ObserveError("PROBE_FAILED")
        diagnostic_facts = [
            _fact(f"host.{name}", "host.probe", name, value)
            for name, value in sorted(facts.items())
        ]
        return _finish(
            {"schema": 1, "ok": True, "facts": facts},
            _diagnostic(
                "partial", "HOST_FACTS_COLLECTED", resource_ids=["host"], facts=diagnostic_facts,
                unknown=["Hardware facts do not establish application or service readiness."],
                redacted=True,
            ),
        )
    except ObserveError as exc:
        return _error(exc.code)


def hardware_acceleration_status(module_id: Literal["media", "photos"]) -> HardwareAccelerationOutput:
    """Check host GPU facts, container device visibility and available runtime backends."""
    if module_id not in {"media", "photos"}:
        return _error("INVALID_MODULE_ID")
    host = device_summary()
    if not host.get("ok"):
        return cast(ErrorResult, host)
    raw_vendors = host["facts"].get("gpu_vendors", "none")
    vendors = [item for item in raw_vendors.split() if item in {"intel", "amd", "nvidia", "other"}]
    render_value = host["facts"].get("gpu_render_node", "no")
    render_host = render_value == "yes" or bool(re.fullmatch(r"/dev/dri/renderD[0-9]{3}", render_value))
    intel_huc_value = host["facts"].get("huc", "unknown")
    intel_huc: Literal["running", "not_running", "unknown"] = intel_huc_value if intel_huc_value in {"running", "not_running"} else "unknown"
    nvidia_ready_value = host["facts"].get("nvidia_ready", "no")
    nvidia_ready: Literal["yes", "no", "unknown"] = nvidia_ready_value if nvidia_ready_value in {"yes", "no"} else "unknown"
    states_payload = service_status(module_id)
    if not states_payload.get("ok"):
        return cast(ErrorResult, states_payload)
    state_by_service = {item["service_id"]: item["state"] for item in states_payload["services"]}
    service_ids = ["jellyfin"] if module_id == "media" else ["immich-server", "immich-machine-learning"]
    services: list[AccelerationService] = []
    diagnostic_facts: list[shared_diagnostics.DiagnosticFact] = [
        _fact("host.gpu.vendors", "host.probe", "gpu_vendors", ",".join(vendors) or "none"),
        _fact("host.gpu.render_node", "host.probe", "render_node", render_host),
        _fact("host.intel.huc", "host.probe", "huc_state", intel_huc),
        _fact("host.nvidia.ready", "host.probe", "nvidia_container_ready", nvidia_ready),
    ]
    inaccessible: list[str] = []
    backend_missing: list[str] = []
    incomplete: list[str] = []
    for service_id in service_ids:
        raw_state = state_by_service.get(service_id, "unknown")
        state: Literal["active", "inactive", "failed", "activating", "deactivating", "unknown"] = (
            raw_state if raw_state in {"active", "inactive", "failed", "activating", "deactivating"} else "unknown"
        )
        render_access = "not_applicable" if not render_host else "unknown"
        nvidia_access = "not_applicable" if "nvidia" not in vendors else "unknown"
        backends: list[str] = []
        if state == "active":
            if render_host:
                try:
                    rc, _ = _run(["podman", "exec", service_id, "test", "-r", "/dev/dri/renderD128", "-a", "-w", "/dev/dri/renderD128"])
                    render_access = "visible" if rc == 0 else "not_visible" if rc == 1 else "unknown"
                except ObserveError:
                    render_access = "unknown"
            if "nvidia" in vendors:
                try:
                    rc, _ = _run(["podman", "exec", service_id, "test", "-r", "/dev/nvidia0", "-a", "-w", "/dev/nvidia0"])
                    nvidia_access = "visible" if rc == 0 else "not_visible" if rc == 1 else "unknown"
                except ObserveError:
                    nvidia_access = "unknown"
            ffmpeg = "/usr/lib/jellyfin-ffmpeg/ffmpeg" if service_id == "jellyfin" else "ffmpeg"
            ffmpeg_output_valid = False
            try:
                rc, output = _run(["podman", "exec", service_id, ffmpeg, "-hide_banner", "-hwaccels"])
            except ObserveError:
                rc, output = 1, ""
            if rc == 0:
                allowlisted = {"vaapi", "qsv", "cuda", "nvenc", "nvdec", "opencl", "vulkan", "drm"}
                after_header = False
                for line in output.splitlines():
                    if "Hardware acceleration methods:" in line:
                        after_header = True
                    elif after_header and line.strip() in allowlisted:
                        backends.append(line.strip())
                if not after_header:
                    incomplete.append(service_id)
                ffmpeg_output_valid = after_header
            else:
                incomplete.append(service_id)
            if render_access == "not_visible" or nvidia_access == "not_visible":
                inaccessible.append(service_id)
            expected_backends = {"vaapi", "qsv"} if "intel" in vendors else {"vaapi"} if "amd" in vendors else set()
            if "nvidia" in vendors:
                expected_backends |= {"cuda", "nvenc"}
            if expected_backends and ffmpeg_output_valid and not expected_backends.intersection(backends):
                backend_missing.append(service_id)
        else:
            incomplete.append(service_id)
        services.append({
            "service_id": service_id, "unit_state": state,
            "render_device_access": render_access, "nvidia_device_access": nvidia_access,
            "ffmpeg_hwaccels": sorted(set(backends)),
        })
        diagnostic_facts.extend([
            _fact(f"service.{service_id}.render_device", "podman.container", "render_device_access", render_access),
            _fact(f"service.{service_id}.nvidia_device", "podman.container", "nvidia_device_access", nvidia_access),
            _fact(f"service.{service_id}.ffmpeg_hwaccels", "container.ffmpeg", "available_hwaccels", ",".join(sorted(set(backends))) or "unknown"),
        ])
    providers: list[str] = []
    providers_valid = False
    if module_id == "photos" and state_by_service.get("immich-machine-learning") == "active":
        try:
            rc, output = _run([
                "podman", "exec", "immich-machine-learning", "python3", "-c",
                "import onnxruntime; print(','.join(sorted(onnxruntime.get_available_providers())))",
            ])
        except ObserveError:
            rc, output = 1, ""
        allowed_providers = {"CPUExecutionProvider", "OpenVINOExecutionProvider", "CUDAExecutionProvider",
                             "ROCMExecutionProvider", "TensorrtExecutionProvider", "CoreMLExecutionProvider",
                             "AzureExecutionProvider", "DmlExecutionProvider"}
        if rc == 0:
            raw_providers = output.strip().split(",") if output.strip() else []
            providers = [item for item in raw_providers if item in allowed_providers]
            if not raw_providers or len(providers) != len(raw_providers):
                incomplete.append("immich-machine-learning")
            else:
                providers_valid = True
        else:
            incomplete.append("immich-machine-learning")
        diagnostic_facts.append(_fact(
            "service.immich-machine-learning.onnx_providers", "immich.onnxruntime", "available_execution_providers",
            ",".join(providers) or "unknown",
        ))
        hardware_providers = {"OpenVINOExecutionProvider", "CUDAExecutionProvider", "ROCMExecutionProvider", "TensorrtExecutionProvider"}
        if vendors and providers_valid and not hardware_providers.intersection(providers):
            backend_missing.append("immich-machine-learning")
    issues = sorted(set(inaccessible + backend_missing))
    result = "degraded" if issues else "partial"
    unknown = ["Available devices and runtime backends do not prove that an active job uses hardware acceleration."]
    if incomplete:
        unknown.append("Some service or runtime checks could not be collected: " + ", ".join(sorted(set(incomplete))[:shared_diagnostics.MAX_ITEMS]) + ".")
    recommendations = []
    if issues:
        recommendations.append({
            "kind": "next_check",
            "statement": "Review the module's hardware acceleration guide, device drop-in and runtime backend before restarting the service.",
            "evidence_fact_ids": [
                fact_id
                for service_id in issues
                for fact_id in (f"service.{service_id}.render_device", f"service.{service_id}.nvidia_device",
                                f"service.{service_id}.ffmpeg_hwaccels", "service.immich-machine-learning.onnx_providers")
                if any(fact["id"] == fact_id for fact in diagnostic_facts)
            ],
        })
    return _finish(
        {"schema": 1, "ok": True, "module_id": module_id, "host_gpu_vendors": vendors,
         "intel_huc": intel_huc, "nvidia_ready": nvidia_ready, "services": services,
         "ml_execution_providers": providers},
        _diagnostic(
            result, "GPU_ACCELERATOR_UNAVAILABLE" if issues else "GPU_RUNTIME_EVIDENCE_COLLECTED",
            module_id=module_id, resource_ids=[item["service_id"] for item in services],
            facts=diagnostic_facts, recommendations=recommendations, unknown=unknown, redacted=True,
        ),
    )


def module_status(module_id: str | None = None) -> ModuleStatusOutput:
    """Return module state from the existing read-only module status command."""
    try:
        if module_id is not None and (not isinstance(module_id, str) or not MODULE_RE.fullmatch(module_id)):
            raise ObserveError("INVALID_MODULE_ID")
        known = _module_rows()
        if module_id is not None and module_id not in known:
            raise ObserveError("UNKNOWN_MODULE")
        states = _status_rows()
        ids = [module_id] if module_id else sorted(known)
        modules = [{"id": item, "title": known[item]["TITLE"], "kind": known[item]["KIND"], **states[item]} for item in ids]
        diagnostic_facts = [
            _fact(f"module.{item['id']}.state", "module.lifecycle", "state", item["state"])
            for item in modules
        ]
        diagnostic_facts.extend(
            _fact(f"module.{item['id']}.receipt", "module.receipt", "receipt_source", item["receipt"])
            for item in modules
        )
        dependencies = sorted({dep for item in ids for dep in known[item].get("REQUIRES", "").split()})
        attention = [item for item in modules if item["state"] in {"stopped", "partial"}]
        code = "MODULE_STATE_NOT_RUNNING" if attention else "MODULE_STATE_ONLY"
        return _finish(
            {"schema": 1, "ok": True, "modules": modules},
            _diagnostic(
                "degraded" if attention else "partial", code,
                module_id=module_id, resource_ids=[item["id"] for item in modules[:shared_diagnostics.MAX_ITEMS]],
                dependencies=dependencies,
                facts=diagnostic_facts,
                recommendations=([{
                    "kind": "next_check",
                    "statement": "Check manifest-owned service states for the affected module.",
                    "evidence_fact_ids": [f"module.{item['id']}.state" for item in attention],
                }] if attention else []),
                unknown=["Lifecycle state does not establish application-level readiness."],
            ),
        )
    except ObserveError as exc:
        return _error(exc.code)


def _service_units(known: dict[str, dict[str, str]], module_id: str | None = None) -> list[tuple[str, str]]:
    if module_id is not None and (not isinstance(module_id, str) or not MODULE_RE.fullmatch(module_id)):
        raise ObserveError("INVALID_MODULE_ID")
    if module_id is not None and module_id not in known:
        raise ObserveError("UNKNOWN_MODULE")
    units: list[tuple[str, str]] = []
    for owner, values in known.items():
        if module_id is not None and owner != module_id:
            continue
        if values.get("KIND") != "container":
            continue
        for service_id in values.get("UNITS", "").split():
            if not UNIT_RE.fullmatch(service_id):
                raise ObserveError("INVALID_MANIFEST")
            units.append((owner, service_id))
    return units


def service_status(module_id: str | None = None) -> ServiceStatusOutput:
    """List manifest-owned services and return their fixed systemd active states."""
    try:
        known = _module_rows()
        services = []
        for owner, service_id in _service_units(known, module_id):
            rc, output = _run([
                "systemctl", "--user", "show", "--no-pager",
                "--property=LoadState", "--property=ActiveState", f"{service_id}.service",
            ])
            if rc != 0:
                raise ObserveError("SERVICE_UNAVAILABLE")
            properties = dict(line.split("=", 1) for line in output.splitlines() if "=" in line)
            if properties.get("LoadState") == "not-found":
                state = "unknown"
            else:
                state = properties.get("ActiveState", "unknown")
                if state not in {"active", "inactive", "failed", "activating", "deactivating"}:
                    state = "unknown"
            services.append({"module_id": owner, "service_id": service_id, "state": state})
        diagnostic_facts = [
            _fact(f"service.{row['module_id']}.{row['service_id']}.state", "systemd.user", "active_state", row["state"])
            for row in services
        ]
        failed = [row for row in services if row["state"] == "failed"]
        dependencies = sorted({dep for owner, _service in _service_units(known, module_id)
                               for dep in known[owner].get("REQUIRES", "").split()})
        return _finish(
            {"schema": 1, "ok": True, "services": services},
            _diagnostic(
                "degraded" if failed else "partial",
                "SERVICE_UNIT_FAILED" if failed else "SERVICE_STATE_ONLY",
                module_id=module_id, resource_ids=[row["service_id"] for row in services[:shared_diagnostics.MAX_ITEMS]],
                dependencies=dependencies, facts=diagnostic_facts,
                recommendations=([{
                    "kind": "next_check",
                    "statement": "Inspect the bounded service log summary for the failed unit.",
                    "evidence_fact_ids": [f"service.{row['module_id']}.{row['service_id']}.state" for row in failed],
                }] if failed else []),
                unknown=["A systemd unit state does not establish application-level readiness."],
                redacted=True,
            ),
        )
    except ObserveError as exc:
        return _error(exc.code)


def service_log_summary(module_id: str, service_id: str, lines: int = 20) -> ServiceLogOutput:
    """Return bounded fixed event labels without exposing journal text."""
    try:
        if not isinstance(lines, int) or isinstance(lines, bool) or not 1 <= lines <= 50:
            raise ObserveError("INVALID_LINE_LIMIT")
        known = _module_rows()
        allowed = _service_units(known, module_id)
        if not isinstance(service_id, str) or not UNIT_RE.fullmatch(service_id):
            raise ObserveError("INVALID_SERVICE_ID")
        if (module_id, service_id) not in allowed:
            raise ObserveError("INVALID_SERVICE_ID")
        rc, output = _run([
            "journalctl", "--user", "--no-pager", "-u", f"{service_id}.service",
            "-n", str(lines + 1), "-o", "json",
        ])
        if rc != 0:
            raise ObserveError("SERVICE_UNAVAILABLE")
        try:
            entries = [json.loads(row) for row in output.splitlines()]
        except json.JSONDecodeError as exc:
            raise ObserveError("SERVICE_UNAVAILABLE") from exc
        truncated = len(entries) > lines
        rows = entries[:lines]
        events: list[str] = []
        categories = {"permission_denied": 0, "storage_full": 0, "port_conflict": 0,
                      "error": 0, "lifecycle": 0, "other": 0}
        for entry in rows:
            message = entry.get("MESSAGE", "") if isinstance(entry, dict) else ""
            lower = message.lower() if isinstance(message, str) else ""
            if "permission denied" in lower:
                category = "permission_denied"
            elif "no space left" in lower:
                category = "storage_full"
            elif "address already in use" in lower:
                category = "port_conflict"
            elif re.search(r"\berror\b|\bfail(?:ed|ure)?\b", lower):
                category = "error"
            elif re.search(r"\b(started|starting|stopped|stopping)\b", lower):
                category = "lifecycle"
            else:
                category = "other"
            categories[category] += 1
            events.append(category)
        log_facts = [
            _fact(f"journal.category.{category}", "journal.user", category, count,
                  age_seconds=None, freshness="unknown")
            for category, count in categories.items()
        ]
        issues = [key for key in ("permission_denied", "storage_full", "port_conflict", "error") if categories[key]]
        return _finish({
            "schema": 1, "ok": True, "module_id": module_id, "service_id": service_id,
            "lines_examined": len(rows), "truncated": truncated,
            "events": events, "categories": categories,
        }, _diagnostic(
            "degraded" if issues else "partial",
            "SERVICE_LOG_ISSUES_OBSERVED" if issues else "SERVICE_LOG_SUMMARY_ONLY",
            module_id=module_id, service_id=service_id,
            facts=log_facts,
            recommendations=([{
                "kind": "next_check",
                "statement": "Compare the redacted log categories with the current service state before choosing a repair.",
                "evidence_fact_ids": [f"journal.category.{category}" for category in issues],
            }] if issues else []),
            unknown=["Raw journal text is withheld, so these categories do not establish a root cause.",
                     "Log-entry age is not included in the source response."],
            redacted=True, truncated=truncated,
        ))
    except ObserveError as exc:
        return _error(exc.code)


def drift_status() -> DriftStatusOutput:
    """Run the existing read-only drift check and return only its overall state."""
    try:
        rc, output = _run([str(SCRIPTS / "drift.sh"), "--json"], timeout=120)
        try:
            source = json.loads(output)
            if source.get("schema") != 1 or source.get("ok") is not True or source.get("result") not in {"healthy", "drifted"}:
                raise ValueError
        except (ValueError, TypeError, json.JSONDecodeError) as exc:
            raise ObserveError("DRIFT_CHECK_UNAVAILABLE") from exc
        if rc == 0 and source["result"] == "healthy":
            return _finish(
                {"schema": 1, "ok": True, "result": "healthy"},
                _diagnostic("healthy", "NO_DRIFT", facts=[_fact("git.drift", "dominara.drift", "state", "healthy")]),
            )
        if rc == 1 and source["result"] == "drifted":
            return _finish(
                {"schema": 1, "ok": True, "result": "drifted"},
                _diagnostic(
                    "degraded", "CONFIG_DRIFT_DETECTED", facts=[_fact("git.drift", "dominara.drift", "state", "drifted")],
                    recommendations=[{"kind": "next_check", "statement": "Review the read-only drift report before choosing any change.",
                                      "evidence_fact_ids": ["git.drift"]}],
                    unknown=["The report details, target identity, and changed paths are withheld."],
                    redacted=True,
                ),
            )
        return _error("DRIFT_CHECK_UNAVAILABLE")
    except ObserveError as exc:
        return _error("DRIFT_CHECK_UNAVAILABLE" if exc.code == "OUTPUT_TOO_LARGE" else exc.code)


def backup_status() -> BackupStatusOutput:
    """Parse safe backup and restore facts from Dominara's read-only status command."""
    try:
        rc, output = _run([str(SCRIPTS / "backup.sh"), "status", "--json"])
        try:
            data = json.loads(output)
            required = {"drive", "last_backup_status", "last_successful_backup", "last_restore_test",
                        "last_successful_restore_test", "restore_test", "backup_age_seconds",
                        "restore_age_seconds", "restore_success_age_seconds"}
            if data.get("schema") != 1 or data.get("ok") is not True or not required.issubset(data):
                raise ValueError
        except (ValueError, TypeError, json.JSONDecodeError) as exc:
            raise ObserveError("BACKUP_UNAVAILABLE") from exc
        if not {"last_backup_status", "last_successful_backup", "last_restore_test",
                "last_successful_restore_test", "restore_test"}.issubset(data):
            raise ObserveError("BACKUP_UNAVAILABLE")
        if data["last_backup_status"] not in {"0", "1", "2", "unknown"}:
            raise ObserveError("BACKUP_UNAVAILABLE")
        for key in ("last_successful_backup", "last_restore_test", "last_successful_restore_test"):
            if not re.fullmatch(r"unknown|\d{4}-\d{2}-\d{2}T[0-9:+.\-]+(?:Z|[+-]\d{2}:\d{2})", data[key]):
                raise ObserveError("BACKUP_UNAVAILABLE")
        if data["restore_test"] not in {"passed", "failed", "unknown"}:
            raise ObserveError("BACKUP_UNAVAILABLE")
        backup_age = data["backup_age_seconds"]
        restore_age = data["restore_age_seconds"]
        restore_success_age = data["restore_success_age_seconds"]
        backup_freshness = "unknown" if backup_age is None else ("fresh" if backup_age <= 2 * 86400 else "stale")
        restore_freshness = "unknown" if restore_age is None else ("fresh" if restore_age <= 8 * 86400 else "stale")
        restore_success_freshness = "unknown" if restore_success_age is None else ("fresh" if restore_success_age <= 8 * 86400 else "stale")
        healthy = (
            data["drive"] == "available" and data["last_backup_status"] == "0"
            and data["restore_test"] == "passed" and backup_freshness == "fresh"
            and restore_freshness == "fresh" and restore_success_freshness == "fresh"
        )
        result = {
            "schema": 1, "ok": True, "result": "healthy" if healthy else "degraded",
            "drive": data["drive"], "last_backup_status": data["last_backup_status"],
            "last_successful_backup": data["last_successful_backup"],
            "last_restore_test": data["last_restore_test"],
            "last_successful_restore_test": data["last_successful_restore_test"],
            "restore_test": data["restore_test"],
        }
        diagnostic_facts = [
            _fact("backup.drive", "backup.mount", "state", data["drive"]),
            _fact("backup.last_status", "backup.metrics", "status", data["last_backup_status"],
                  observed_at=None, age_seconds=None, freshness="unknown"),
            _fact("backup.last_success", "backup.metrics", "last_successful_backup", data["last_successful_backup"],
                  observed_at=data["last_successful_backup"] if data["last_successful_backup"] != "unknown" else None,
                  age_seconds=backup_age, freshness=backup_freshness),
            _fact("backup.restore_state", "backup.verify", "state", data["restore_test"],
                  observed_at=data["last_restore_test"] if data["last_restore_test"] != "unknown" else None,
                  age_seconds=restore_age, freshness=restore_freshness),
            _fact("backup.restore_success", "backup.verify", "last_successful_restore_test", data["last_successful_restore_test"],
                  observed_at=data["last_successful_restore_test"] if data["last_successful_restore_test"] != "unknown" else None,
                  age_seconds=restore_success_age, freshness=restore_success_freshness),
        ]
        unknown = []
        if backup_age is None:
            unknown.append("Age of the last successful backup is unknown.")
        if restore_age is None:
            unknown.append("Age of the last restore test is unknown.")
        if restore_success_age is None:
            unknown.append("Age of the last successful restore test is unknown.")
        recommendations = []
        if not healthy:
            recommendations.append({
                "kind": "next_check",
                "statement": "Review backup history and the mounted backup drive before queueing another job.",
                "evidence_fact_ids": ["backup.drive", "backup.last_status", "backup.last_success", "backup.restore_state"],
            })
        return _finish(
            result,
            _diagnostic(
                "healthy" if healthy else "degraded", "BACKUP_READY" if healthy else "BACKUP_DEGRADED",
                module_id="backup", resource_ids=["backup-drive"], facts=diagnostic_facts,
                recommendations=recommendations, unknown=unknown,
                redacted=True,
            ),
        )
    except ObserveError as exc:
        return _error(exc.code)


def configuration_check() -> ConfigurationCheckOutput:
    """Validate Dominara settings without returning values, paths or environment names."""
    try:
        rc, output = _run([str(SCRIPTS / "config.sh"), "check", "--json"])
        if rc != 0:
            return _error("CONFIG_INVALID", module_id="config", result="degraded")
        try:
            source = json.loads(output)
            count = source["setting_count"]
            if source.get("schema") != 1 or source.get("ok") is not True or source.get("valid") is not True or not isinstance(count, int) or isinstance(count, bool) or count < 0:
                raise ValueError
        except (KeyError, TypeError, ValueError, json.JSONDecodeError):
            return _error("CONFIG_CHECK_UNAVAILABLE")
        return _finish(
            {"schema": 1, "ok": True, "valid": True, "setting_count": count},
            _diagnostic(
                "healthy", "CONFIG_VALID", module_id="config",
                facts=[_fact("config.validation", "dominara.config", "valid_setting_count", count)],
                redacted=True,
            ),
        )
    except ObserveError as exc:
        return _error(exc.code)


def gpu_metrics_status() -> GpuMetricsOutput:
    """Report GPU metric freshness at the textfile collector, not just Prometheus scrape time."""
    try:
        rc, output = _run([str(SCRIPTS / "monitoring.sh"), "gpu", "--json"], timeout=15)
        if rc != 0:
            raise ObserveError("CHECK_INCOMPLETE")
        try:
            source = json.loads(output)
            if (source.get("schema") != 1 or source.get("ok") is not True
                    or source.get("result") not in {"partial", "degraded"}
                    or not isinstance(source.get("readings"), list)
                    or not isinstance(source.get("unknown"), list)
                    or any(not isinstance(item, str) or not 1 <= len(item) <= 512 for item in source["unknown"])
                    or not isinstance(source.get("truncated"), bool)):
                raise ValueError
            readings: list[GpuReading] = []
            for item in source["readings"]:
                if not isinstance(item, dict):
                    raise ValueError
                name, metric_source = item.get("name"), item.get("source")
                if name not in {"homeserver_nvidia_utilization_percent", "homeserver_gpu_frequency_mhz"}:
                    raise ValueError
                expected_source = "nvidia.prom" if name.startswith("homeserver_nvidia_") else "gpu.prom"
                if metric_source != expected_source:
                    raise ValueError
                value, age, observed_at, freshness = (item.get(key) for key in ("value", "age_seconds", "observed_at", "freshness"))
                if (not isinstance(value, (int, float)) or isinstance(value, bool) or not math.isfinite(value)
                        or age is not None and (not isinstance(age, int) or isinstance(age, bool) or age < 0)
                        or observed_at is not None and not isinstance(observed_at, str)
                        or freshness not in {"fresh", "stale", "unknown"}
                        or (age is None or observed_at is None) and freshness != "unknown"
                        or age is not None and freshness != ("stale" if age > 60 else "fresh")
                        or observed_at is None and age is not None):
                    raise ValueError
                if observed_at is not None:
                    parsed = datetime.fromisoformat(observed_at.replace("Z", "+00:00"))
                    if parsed.tzinfo is None:
                        raise ValueError
                readings.append({"name": name, "value": value, "source": metric_source,
                                 "observed_at": observed_at, "age_seconds": age, "freshness": freshness})
        except (ValueError, TypeError, KeyError, json.JSONDecodeError) as exc:
            raise ObserveError("CHECK_INCOMPLETE") from exc
        stale = any(item["freshness"] == "stale" for item in readings)
        unknown_time = any(item["freshness"] == "unknown" for item in readings)
        result = "degraded" if stale else "partial"
        unknown = list(source["unknown"])
        if unknown_time:
            unknown.append("At least one GPU collector file timestamp is missing or in the future.")
        facts = []
        for index, item in enumerate(readings):
            name = item["name"].removeprefix("homeserver_")
            facts.append(_fact(
                f"gpu.metric.{index}.{name}", "gpu.textfile", name, item["value"],
                observed_at=item["observed_at"], age_seconds=item["age_seconds"], freshness=item["freshness"],
            ))
        recommendations = []
        if stale or unknown_time:
            recommendations.append({
                "kind": "next_check",
                "statement": "Check the GPU metrics collector timer and its latest run before trusting the current reading.",
                "evidence_fact_ids": [fact["id"] for fact in facts if fact["freshness"] in {"stale", "unknown"}],
            })
        return _finish(
            {"schema": 1, "ok": True, "result": result, "readings": readings,
             "unknown": unknown, "truncated": source["truncated"]},
            _diagnostic(
                result, "GPU_COLLECTOR_STALE" if stale else "GPU_COLLECTOR_TIMESTAMP_UNKNOWN" if unknown_time else "GPU_COLLECTOR_STATUS_ONLY",
                module_id="monitoring", resource_ids=["gpu-metrics"], facts=facts,
                recommendations=recommendations, unknown=unknown, redacted=True, truncated=source["truncated"],
            ),
        )
    except ObserveError as exc:
        return _error(exc.code, module_id="monitoring")


def monitoring_health() -> MonitoringHealthOutput:
    """Run Dominara's read-only monitoring readiness and scrape-target check."""
    try:
        rc, output = _run([str(SCRIPTS / "monitoring.sh"), "check", "--json"])
        try:
            source = json.loads(output)
            if (source.get("schema") != 1 or source.get("ok") is not True
                    or source.get("result") not in {"healthy", "degraded", "partial", "unavailable"}
                    or not isinstance(source.get("targets"), list) or not isinstance(source.get("readiness"), dict)
                    or not isinstance(source.get("truncated"), bool)):
                raise ValueError
            readiness = source["readiness"]
            if (set(readiness) != {"prometheus", "loki", "alloy", "grafana"}
                    or readiness["prometheus"] not in {"ready", "unhealthy", "unavailable"}
                    or readiness["loki"] not in {"000", "200", "204", "503"} and not re.fullmatch(r"[1-5][0-9]{2}", readiness["loki"])
                    or readiness["alloy"] not in {"000", "200", "204", "503"} and not re.fullmatch(r"[1-5][0-9]{2}", readiness["alloy"])
                    or readiness["grafana"] not in {"ok", "unhealthy", "unknown"}):
                raise ValueError
            targets = source["targets"]
            for target in targets:
                if (not isinstance(target, dict) or not re.fullmatch(r"[a-zA-Z0-9_-]{1,64}", target.get("job", ""))
                        or target.get("health") not in {"up", "down", "unknown", "missing"}
                        or (target.get("observed_at") is not None and not isinstance(target.get("observed_at"), str))
                        or target.get("freshness") not in {"fresh", "stale", "unknown"}
                        or (target.get("age_seconds") is not None and (not isinstance(target["age_seconds"], int) or isinstance(target["age_seconds"], bool) or target["age_seconds"] < 0))):
                    raise ValueError
        except (ValueError, TypeError, json.JSONDecodeError) as exc:
            raise ObserveError("CHECK_INCOMPLETE") from exc
        result = source["result"]
        target_degraded = any(item["health"] in {"down", "missing"} or item["freshness"] == "stale" for item in targets)
        target_unknown = any(item["health"] == "unknown" or item["freshness"] == "unknown" for item in targets)
        readiness = source["readiness"]
        readiness_degraded = (
            readiness["prometheus"] == "unhealthy" or readiness["grafana"] == "unhealthy"
            or any(value.isdigit() and value not in {"200", "204"} for value in (readiness["loki"], readiness["alloy"]))
        )
        readiness_unknown = (
            readiness["prometheus"] == "unavailable" or readiness["grafana"] == "unknown"
            or any(value == "000" for value in (readiness["loki"], readiness["alloy"]))
        )
        if target_degraded or readiness_degraded:
            result = "degraded"
        elif (target_unknown or readiness_unknown) and result == "healthy":
            result = "partial"
        diagnostic_facts = [
            _fact(f"monitoring.readiness.{name}", "monitoring.readiness", "state", value,
                  age_seconds=0, freshness="fresh")
            for name, value in source["readiness"].items()
            if name in {"prometheus", "loki", "alloy", "grafana"} and isinstance(value, str)
        ]
        for index, target in enumerate(targets):
            fact = _fact(
                f"prometheus.target.{target['job']}.{index}.health", "prometheus.targets", "health", target["health"],
                observed_at=target["observed_at"], age_seconds=target["age_seconds"], freshness=target["freshness"],
            )
            fact["observed_at"] = target["observed_at"]
            diagnostic_facts.append(fact)
        unhealthy = [target for target in targets if target["health"] in {"down", "missing"} or target["freshness"] == "stale"]
        diagnostic_result = result
        unknown = ["Readiness and scrape state do not establish end-to-end log delivery or collector-file freshness."]
        if target_unknown or readiness_unknown:
            unknown.append("At least one readiness or scrape timestamp is unknown; healthy status is not established.")
        recommendations = []
        if unhealthy:
            recommendations.append({
                "kind": "next_check",
                "statement": "Inspect the unhealthy or stale monitoring targets and their service readiness before changing configuration.",
                "evidence_fact_ids": [
                    f"prometheus.target.{item['job']}.{index}.health"
                    for index, item in enumerate(targets) if item in unhealthy
                ],
            })
        return _finish(
            {"schema": 1, "ok": True, "result": result, "readiness": source["readiness"], "targets": targets,
             "truncated": source["truncated"]},
            _diagnostic(
                diagnostic_result,
                "MONITORING_HEALTHY" if result == "healthy" else "MONITORING_DEGRADED" if result == "degraded" else "MONITORING_UNAVAILABLE" if result == "unavailable" else "MONITORING_INCOMPLETE",
                module_id="monitoring",
                resource_ids=[target["job"] for target in targets[:shared_diagnostics.MAX_ITEMS]],
                facts=diagnostic_facts, recommendations=recommendations, unknown=unknown, redacted=True,
                truncated=source["truncated"],
            ),
        )
    except ObserveError as exc:
        return _error(exc.code)


def _restart_preview(output: str, manifest_units: set[str], known_units: set[str]) -> tuple[list[str], list[str]]:
    """Accept only the known service/dependency lines from `exec ... restart --dry-run`."""
    targets: list[str] = []
    dependencies: list[str] = []
    for line in output.splitlines():
        if line.startswith("restart "):
            if targets:
                raise ObserveError("PLAN_PRECONDITION_UNAVAILABLE")
            candidates = line.removeprefix("restart ").split()
            if not candidates:
                raise ObserveError("PLAN_PRECONDITION_UNAVAILABLE")
            for unit in candidates:
                if not UNIT_RE.fullmatch(unit) or not unit.endswith(".service"):
                    raise ObserveError("PLAN_PRECONDITION_UNAVAILABLE")
                service_id = unit[:-len(".service")]
                if service_id not in manifest_units:
                    raise ObserveError("PLAN_PRECONDITION_UNAVAILABLE")
                targets.append(service_id)
        elif line.startswith("  Required (start if inactive): "):
            unit = line.removeprefix("  Required (start if inactive): ")
            if not UNIT_RE.fullmatch(unit) or not unit.endswith(".service"):
                raise ObserveError("PLAN_PRECONDITION_UNAVAILABLE")
            service_id = unit[:-len(".service")]
            if service_id not in known_units:
                raise ObserveError("PLAN_PRECONDITION_UNAVAILABLE")
            dependencies.append(service_id)
        elif line and not line.startswith("  Related modules (unchanged): "):
            raise ObserveError("PLAN_PRECONDITION_UNAVAILABLE")
    if not targets or len(targets) != len(set(targets)) or len(dependencies) != len(set(dependencies)):
        raise ObserveError("PLAN_PRECONDITION_UNAVAILABLE")
    if set(targets) & set(dependencies):
        raise ObserveError("PLAN_PRECONDITION_UNAVAILABLE")
    return targets, dependencies


def _plan_service_restart(module_id: str, known: dict[str, dict[str, str]]) -> PlanOutput:
    """Build an advisory plan from the module manifest and the CLI's dry-run path."""
    manifest = known[module_id]
    if (module_id not in PLAN_SERVICE_RESTART_MODULES or manifest.get("KIND") != "container"
            or not manifest.get("UNITS") or not (SCRIPTS / f"{module_id}.sh").is_file()):
        return _error("PLAN_UNSUPPORTED_OPERATION", module_id=module_id)

    module_result = module_status()
    service_result = service_status(module_id)
    if module_result.get("ok") is not True or service_result.get("ok") is not True:
        return _error("PLAN_PRECONDITION_UNAVAILABLE", module_id=module_id)
    module_rows = cast(StatusResult, module_result)["modules"]
    module_states = {item["id"]: item["state"] for item in module_rows}
    if module_id not in module_states:
        return _error("PLAN_PRECONDITION_UNAVAILABLE", module_id=module_id)
    module_state = module_states[module_id]
    service_states = {item["service_id"]: item["state"] for item in cast(ServiceResult, service_result)["services"]}
    manifest_units = set(manifest.get("UNITS", "").split())
    known_units = {
        unit
        for values in known.values() if values.get("KIND") == "container"
        for unit in values.get("UNITS", "").split()
    }
    known_units.update(path.stem for path in (ROOT / "quadlet").glob("*.container"))

    try:
        rc, preview = _run([str(SCRIPTS / "exec.sh"), module_id, "restart", "--dry-run"])
    except ObserveError:
        return _error("PLAN_PRECONDITION_UNAVAILABLE", module_id=module_id)
    if rc == 2:
        return _error("PLAN_UNSUPPORTED_OPERATION", module_id=module_id)
    if rc != 0:
        return _error("PLAN_PRECONDITION_UNAVAILABLE", module_id=module_id)
    try:
        target_services, service_dependencies = _restart_preview(preview, manifest_units, known_units)
    except ObserveError as exc:
        return _error(exc.code, module_id=module_id)

    missing_states = [service_id for service_id in target_services if service_id not in service_states]
    unknown_states = [service_id for service_id in target_services if service_states.get(service_id) == "unknown"]
    module_installed = module_state != "absent"
    dependencies = manifest.get("REQUIRES", "").split()
    missing_dependencies = [dep for dep in dependencies if module_states.get(dep) in {None, "absent"}]
    dependency_state = not missing_dependencies
    targets_known = not missing_states and not unknown_states
    status: Literal["ready", "blocked"] = "ready" if module_installed and targets_known and dependency_state else "blocked"
    preconditions: list[PlanPrecondition] = [
        {"id": "module-present", "status": "met" if module_installed else "blocked",
         "detail": f"Manifest-owned module state is {module_state}."},
        {"id": "managed-targets-known", "status": "met" if targets_known else "blocked",
         "detail": ("Every restart target has a known systemd user state." if targets_known
                    else "At least one target is missing from the status result or has unknown state.")},
        {"id": "module-dependencies-present", "status": "met" if dependency_state else "blocked",
         "detail": ("Every declared module dependency is present." if dependency_state
                    else "At least one declared module dependency is absent or has unknown state.")},
        {"id": "cli-preview-validated", "status": "met",
         "detail": "Dominara's existing restart --dry-run resolved the targets and service dependencies."},
    ]
    generated = datetime.now(timezone.utc).replace(microsecond=0)
    valid_until = generated.timestamp() + 60
    valid_until_text = datetime.fromtimestamp(valid_until, timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")
    generated_text = generated.isoformat(timespec="seconds").replace("+00:00", "Z")
    dependency_states = {dep: module_states.get(dep, "unknown") for dep in dependencies}
    affected_states = {service_id: service_states.get(service_id, "unknown") for service_id in target_services}
    state_snapshot = {
        "module_state": module_state,
        "target_states": affected_states,
        "target_services": target_services,
        "service_dependencies": service_dependencies,
        "module_dependencies": dependencies,
        "module_dependency_states": dependency_states,
    }
    state_digest = hashlib.sha256(
        json.dumps(state_snapshot, sort_keys=True, separators=(",", ":")).encode("utf-8")
    ).hexdigest()
    risks = ["The listed services may be briefly unavailable while they restart."]
    if len(target_services) > 1:
        risks.append("This restarts the module's full selected service group, not only one failing service.")
    if service_dependencies:
        risks.append("Listed dependent services may be started if inactive; their configuration is not changed.")
    risks.extend([
        "The planned command does not request data deletion or changes to module configuration.",
        "The planned command does not change network exposure or resource limits.",
        "Service startup may briefly increase CPU, memory and storage I/O use.",
    ])
    unknowns = [
        "Systemd state does not prove application readiness or whether a person is actively using the service.",
        "The current unit state of service dependencies is not separately sampled; systemd resolves their required ordering.",
        "This plan is a snapshot and must be regenerated if its 60-second validity window expires or state changes.",
    ]
    plan_core: dict[str, Any] = {
        "plan_schema_version": 1,
        "generated_at": generated_text,
        "valid_until": valid_until_text,
        "status": status,
        "summary": (f"Restart the selected services for {module_id}." if status == "ready"
                    else f"Restart plan for {module_id} is blocked by missing preconditions."),
        "requested_intent": f"Restart the selected service group for {module_id}.",
        "affected_scope": [f"Users and clients that depend on {module_id} services."],
        "steps": ([{"order": 1, "action": "resolve_dependencies",
                    "resources": [f"{service_id}.service" for service_id in service_dependencies]}]
                  if service_dependencies else []) + [{
                      "order": 2 if service_dependencies else 1,
                      "action": "restart", "resources": [f"{service_id}.service" for service_id in target_services],
                  }],
        "target_resources": [f"{service_id}.service" for service_id in target_services],
        "proposed_effects": [
            f"Restart {service_id}.service; expected post-restart state is active."
            for service_id in target_services
        ],
        "alternatives": [
            ("Recheck monitoring_health and inspect bounded service logs before restarting the full group."
             if module_id == "monitoring" else
             "Recheck service status and inspect bounded service logs before restarting the group."),
        ],
        "dependencies": dependencies,
        "dependency_states": dependency_states,
        "service_dependencies": [f"{service_id}.service" for service_id in service_dependencies],
        "service_dependency_states": {service_id: "not_sampled" for service_id in service_dependencies},
        "preconditions": preconditions,
        "risks": risks,
        "required_permissions": [
            "Control of the manifest-owned services in the local systemd user session; no administrator privilege is needed.",
        ],
        "approval_requirements": [
            "A human must review this plan before acting. MCP approval and execution are not available.",
            "The matching Dominara CLI restart command retains its normal confirmation step.",
        ],
        "verification_steps": [
            f"Recheck service_status for {module_id} and confirm every planned unit is active.",
            ("Run monitoring_health to verify readiness and scrape targets after the restart."
             if module_id == "monitoring" else
             "Run the module's documented application-level readiness check after the restart."),
        ],
        "recovery_path": [
            "There is no automatic rollback for a service restart.",
            "If a unit fails, inspect its bounded service_log_summary and service_status; stop and correct the cause before retrying.",
        ],
        "unknowns": unknowns,
        "evidence_sources": [
            f"modules/{module_id}/module.conf", "scripts/module.sh status --json",
            "manifest-owned systemd user unit state", "quadlet/*.container",
            "scripts/exec.sh <module> restart --dry-run",
        ],
        "operation_name": "service.restart",
        "operation_target": module_id,
        "state_digest": state_digest,
    }
    plan_id = hashlib.sha256(
        json.dumps(plan_core, sort_keys=True, separators=(",", ":")).encode("utf-8")
    ).hexdigest()
    normalized_parameters = {
        "module_id": module_id, "plan_id": plan_id,
        "target_resources": [f"{service_id}.service" for service_id in target_services],
    }
    try:
        operation_fingerprint = mcp_authorization.Operation(
            "service.restart", module_id, normalized_parameters
        ).fingerprint()
    except mcp_authorization.AuthorizationError:
        return _error("PLAN_PRECONDITION_UNAVAILABLE", module_id=module_id)
    plan: Plan = {
        "plan_schema_version": 1,
        "plan_id": plan_id,
        "generated_at": generated_text,
        "valid_until": valid_until_text,
        "status": status,
        "summary": plan_core["summary"],
        "requested_intent": plan_core["requested_intent"],
        "affected_scope": plan_core["affected_scope"],
        "operation": {
            "name": "service.restart", "target": module_id,
            "parameters": normalized_parameters, "fingerprint": operation_fingerprint,
        },
        "steps": plan_core["steps"],
        "target_resources": plan_core["target_resources"],
        "proposed_effects": plan_core["proposed_effects"],
        "alternatives": plan_core["alternatives"],
        "dependencies": dependencies,
        "dependency_states": plan_core["dependency_states"],
        "service_dependencies": plan_core["service_dependencies"],
        "service_dependency_states": plan_core["service_dependency_states"],
        "preconditions": preconditions,
        "risks": risks,
        "required_permissions": plan_core["required_permissions"],
        "approval_requirements": plan_core["approval_requirements"],
        "verification_steps": plan_core["verification_steps"],
        "recovery_path": plan_core["recovery_path"],
        "unknowns": unknowns,
        "evidence_sources": plan_core["evidence_sources"],
    }
    facts = [_fact(f"module.{module_id}.state", "module.lifecycle", "state", module_state)]
    facts.extend(
        _fact(f"service.{module_id}.{service_id}.state", "systemd.user", "active_state", affected_states[service_id])
        for service_id in target_services
    )
    return _finish(
        {"schema": 1, "ok": True, "plan": plan},
        _diagnostic(
            "partial" if status == "ready" else "degraded",
            "PLAN_READY" if status == "ready" else "PLAN_BLOCKED",
            module_id=module_id,
            resource_ids=target_services,
            dependencies=dependencies,
            facts=facts,
            unknown=unknowns,
            redacted=True,
        ),
    )


def plan_operation(operation: str, module_id: str) -> PlanOutput:
    """Return a versioned, non-mutating plan.

    Currently supports operation ``service.restart`` for ``ai-client``,
    ``ai-server``, ``files``, ``media``, ``monitoring`` and ``photos``.
    Unsupported operations return a stable refusal code.
    """
    if not isinstance(operation, str) or not isinstance(module_id, str):
        return _error("PLAN_INVALID_REQUEST")
    if operation != "service.restart":
        return _error("PLAN_UNSUPPORTED_OPERATION")
    if not MODULE_RE.fullmatch(module_id):
        return _error("INVALID_MODULE_ID")
    try:
        known = _module_rows()
        if module_id not in known:
            return _error("UNKNOWN_MODULE")
        return _plan_service_restart(module_id, known)
    except ObserveError as exc:
        return _error(exc.code)


def _local_principal() -> mcp_authorization.Principal:
    try:
        uid = os.getuid()
    except (AttributeError, OSError) as exc:
        raise mcp_authorization.AuthorizationError("AUTH_IDENTITY_UNAVAILABLE") from exc
    return mcp_authorization.local_principal(_MCP_SESSION_ID, uid)


def _authorized_tool(function: Any, permission: mcp_authorization.Permission) -> Any:
    """Apply resource bounds and the audit policy before every MCP handler."""
    @wraps(function)
    def invoke(*args: Any, **kwargs: Any) -> Any:
        try:
            request_bytes = json.dumps(
                {"args": args, "kwargs": kwargs}, sort_keys=True, separators=(",", ":"),
                ensure_ascii=False, allow_nan=False,
            ).encode("utf-8")
        except (TypeError, ValueError, UnicodeEncodeError):
            return _error("REQUEST_TOO_LARGE")
        if len(request_bytes) > MAX_REQUEST_BYTES:
            return _error("REQUEST_TOO_LARGE")
        if not _REQUEST_SEMAPHORE.acquire(blocking=False):
            return _error("CONCURRENCY_LIMIT")

        previous_deadline = getattr(_TOOL_CONTEXT, "deadline", None)
        _TOOL_CONTEXT.deadline = time.monotonic() + MAX_TOOL_SECONDS
        try:
            return _audited_invoke(*args, **kwargs)
        finally:
            if previous_deadline is None:
                del _TOOL_CONTEXT.deadline
            else:
                _TOOL_CONTEXT.deadline = previous_deadline
            _REQUEST_SEMAPHORE.release()

    def _audited_invoke(*args: Any, **kwargs: Any) -> Any:
        request_id = "request-" + secrets.token_urlsafe(18)
        principal: mcp_authorization.Principal | None = None
        try:
            parameters = dict(inspect.signature(function).bind(*args, **kwargs).arguments)
            fingerprint = mcp_audit.parameter_fingerprint(parameters)
        except Exception:
            return _error("AUDIT_UNAVAILABLE")
        operation = parameters.get("operation")
        operation_name = operation if isinstance(operation, str) and mcp_audit.safe_identifier(operation) else function.__name__
        targets: list[str] = []
        for key, prefix in (("module_id", "module:"), ("service_id", "service:")):
            value = parameters.get(key)
            if isinstance(value, str) and mcp_audit.safe_identifier(value):
                targets.append(prefix + value)

        def record(event: str, **extra: Any) -> None:
            item: dict[str, Any] = {
                "event": event, "request_id": request_id, "correlation_id": request_id,
                "session_id": _MCP_SESSION_ID, "tool": function.__name__,
                "permission": permission.value, "operation": operation_name,
                "target_resources": targets, "parameters_fingerprint": fingerprint,
            }
            if principal is not None:
                item["principal_id"] = principal.principal_id
                item["session_id"] = principal.session_id
            item.update(extra)
            _AUDIT.append(item)

        try:
            principal = _local_principal()
            code = ""
        except mcp_authorization.AuthorizationError as exc:
            code = exc.code
        except Exception:
            code = "AUTH_STATE_UNAVAILABLE"
        try:
            record("tool_requested", decision="pending", outcome="started")
        except mcp_audit.AuditError:
            return _error("AUDIT_UNAVAILABLE")
        if not code:
            try:
                _AUTHORIZATION.authorize(permission, principal)
            except mcp_authorization.AuthorizationError as exc:
                code = exc.code
            except Exception:
                code = "AUTH_STATE_UNAVAILABLE"
        if code:
            try:
                record("authorization_decision", decision="denied", reason_code=code, outcome="denied")
                record("tool_failed", decision="denied", reason_code=code, outcome="failed")
            except mcp_audit.AuditError:
                return _error("AUDIT_UNAVAILABLE")
            return _error(code)
        try:
            record("authorization_decision", decision="allowed", outcome="authorized")
        except mcp_audit.AuditError:
            return _error("AUDIT_UNAVAILABLE")
        try:
            result = function(*args, **kwargs)
        except Exception:
            try:
                record("tool_failed", decision="allowed", reason_code="CHECK_FAILED", outcome="failed")
            except mcp_audit.AuditError:
                return _error("AUDIT_UNAVAILABLE")
            return _error("CHECK_FAILED")
        if isinstance(result, dict):
            result = _bounded(result)
        extra: dict[str, Any] = {}
        plan = result.get("plan") if isinstance(result, dict) else None
        plan_id = plan.get("plan_id") if isinstance(plan, dict) else None
        if isinstance(plan_id, str) and mcp_audit.safe_hash(plan_id):
            extra = {"plan_id": plan_id, "correlation_id": plan_id}
            plan_targets = plan.get("target_resources") if isinstance(plan, dict) else None
            if isinstance(plan_targets, list):
                extra["target_resources"] = targets + [
                    "unit:" + item for item in plan_targets
                    if isinstance(item, str) and mcp_audit.safe_identifier(item)
                ]
        if isinstance(result, dict) and result.get("ok") is False:
            code = result.get("error", {}).get("code", "CHECK_FAILED")
            if not isinstance(code, str) or not mcp_audit.safe_reason_code(code):
                code = "CHECK_FAILED"
            event, outcome = "tool_failed", "failed"
        elif isinstance(plan, dict) and plan.get("status") == "blocked":
            code, event, outcome = "PLAN_BLOCKED", "tool_completed", "blocked"
        else:
            code, event, outcome = "", "tool_completed", "completed"
        try:
            record(
                event, decision="allowed", **({"reason_code": code} if code else {}),
                outcome=outcome, **extra,
            )
        except mcp_audit.AuditError:
            return _error("AUDIT_UNAVAILABLE")
        return result

    return invoke

def _register_tool(server: Any, function: Any, permission: mcp_authorization.Permission) -> None:
    """Register a strict, structured tool with the pinned MCP SDK."""
    if permission is not mcp_authorization.Permission.OBSERVE:
        raise RuntimeError("Only OBSERVE tools can use direct registration; PLAN and EXECUTE need dedicated handlers.")
    registered = _authorized_tool(function, permission)
    server.tool(structured_output=True)(registered)
    _harden_registered_tool(server, registered)


def _harden_registered_tool(server: Any, registered: Any) -> None:
    """Reject undeclared MCP input and output fields for every registered tool."""
    try:
        tool = server._tool_manager._tools[registered.__name__]
    except (AttributeError, KeyError) as exc:
        raise RuntimeError("The pinned MCP SDK tool registry is unavailable.") from exc
    tool.fn_metadata.arg_model.model_config["extra"] = "forbid"
    tool.fn_metadata.arg_model.model_rebuild(force=True)
    tool.parameters["additionalProperties"] = False
    output_model = tool.fn_metadata.output_model
    if output_model is None:
        raise RuntimeError(f"The MCP SDK could not build an output schema for {registered.__name__}.")
    output_model.model_config["extra"] = "forbid"
    tool.output_schema["additionalProperties"] = False


def _register_plan_tool(server: Any, function: Any) -> None:
    """Expose only the dedicated non-mutating planner through PLAN permission."""
    if function is not plan_operation:
        raise RuntimeError("Only the dedicated plan_operation handler can use PLAN registration.")
    registered = _authorized_tool(function, mcp_authorization.Permission.PLAN)
    server.tool(structured_output=True)(registered)
    _harden_registered_tool(server, registered)


def serve() -> None:
    try:
        from mcp.server import MCPServer
    except ImportError as exc:
        raise SystemExit("Install the optional pinned MCP dependency; see docs/MCP_OBSERVE.md.") from exc
    from pydantic import Field

    server = MCPServer("Dominara OBSERVE and PLAN")
    for function, success_type in (
        (module_catalog, CatalogResult), (device_summary, DeviceResult),
        (hardware_acceleration_status, AccelerationResult),
        (module_status, StatusResult), (service_status, ServiceResult),
        (service_log_summary, LogResult), (drift_status, DriftResult),
        (monitoring_health, MonitoringResult), (gpu_metrics_status, GpuMetricsResult),
        (backup_status, BackupResult),
        (configuration_check, ConfigResult),
    ):
        function.__annotations__["return"] = Annotated[
            success_type | ErrorResult, Field(discriminator="ok")
        ]
        _register_tool(server, function, mcp_authorization.Permission.OBSERVE)
    plan_operation.__annotations__["return"] = Annotated[
        PlanResult | ErrorResult, Field(discriminator="ok")
    ]
    _register_plan_tool(server, plan_operation)
    server.run(transport="stdio")


if __name__ == "__main__":
    serve()
