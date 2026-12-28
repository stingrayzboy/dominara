#!/usr/bin/env python3
"""Optional, read-only MCP adapter for a local Dominara checkout."""

from __future__ import annotations

import json
import os
import re
import selectors
import signal
import stat
import subprocess
import time
from pathlib import Path
from typing import Annotated, Any, Literal, NotRequired, TypedDict, cast

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "scripts"
MAX_RESPONSE_BYTES = 16 * 1024
REQUEST_TIMEOUT_SECONDS = 10
MODULE_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
UNIT_RE = re.compile(r"^[a-z0-9][a-z0-9@_.-]{0,127}$")
MANIFEST_RE = re.compile(
    r'^(TITLE|SUMMARY|KIND|UNITS|REQUIRES)=(?:"([^"\\$`]*)"|([A-Za-z0-9._/:@%+,=~-]*))[ \t]*(?:#.*)?$'
)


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
]


class StrictTypedDict(TypedDict):
    __pydantic_config__ = {"extra": "forbid"}


class ErrorDetail(StrictTypedDict):
    code: ErrorCode


class ErrorResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[False]
    error: ErrorDetail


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


class TargetItem(StrictTypedDict):
    job: str
    health: Literal["up", "down", "unknown", "missing"]


class MonitoringResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    result: Literal["healthy"]
    targets: list[TargetItem]


class DeviceResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    facts: "DeviceFacts"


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


class DriftResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    result: Literal["healthy", "drifted"]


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


class ConfigResult(StrictTypedDict):
    schema: Literal[1]
    ok: Literal[True]
    valid: Literal[True]
    setting_count: int


ModuleCatalogOutput = CatalogResult | ErrorResult
DeviceSummaryOutput = DeviceResult | ErrorResult
ModuleStatusOutput = StatusResult | ErrorResult
ServiceStatusOutput = ServiceResult | ErrorResult
ServiceLogOutput = LogResult | ErrorResult
DriftStatusOutput = DriftResult | ErrorResult
MonitoringHealthOutput = MonitoringResult | ErrorResult
BackupStatusOutput = BackupResult | ErrorResult
ConfigurationCheckOutput = ConfigResult | ErrorResult


def _error(code: str) -> ErrorResult:
    return {"schema": 1, "ok": False, "error": {"code": cast(ErrorCode, code)}}


def _bounded(value: dict[str, Any]) -> dict[str, Any]:
    """Keep the full JSON result below the transport-independent response cap."""
    import json

    if len(json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode("utf-8")) <= MAX_RESPONSE_BYTES:
        return value
    return _error("RESPONSE_TOO_LARGE")


def _run(args: list[str], timeout: int = REQUEST_TIMEOUT_SECONDS) -> tuple[int, str]:
    """Run a fixed argv with a hard stdout cap and deadline; never invoke a shell."""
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
    rc, output = _run([str(SCRIPTS / "module.sh"), "status"])
    if rc != 0:
        raise ObserveError("STATUS_UNAVAILABLE")
    known = _module_rows()
    rows: dict[str, dict[str, str]] = {}
    for line in output.splitlines():
        fields = line.split(None, 3)
        if len(fields) < 3 or fields[0] not in known:
            continue
        if fields[1] not in {"running", "stopped", "partial", "installed", "found", "absent"}:
            continue
        if fields[2] not in {"-", "installer", "adopted", "inferred"}:
            fields[2] = "unknown"
        rows[fields[0]] = {"state": fields[1], "receipt": fields[2]}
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
        return _bounded({"schema": 1, "ok": True, "modules": modules})
    except ObserveError as exc:
        return _error(exc.code)


def device_summary() -> DeviceSummaryOutput:
    """Return allowlisted CPU, memory, storage and GPU facts from the host probe."""
    allowed = {
        "ARCH", "CPU_MODEL", "CPU_CORES", "INTEL_GEN", "MEM_MB", "MEM_AVAILABLE_MB",
        "DISK_FREE_GB", "VIRT", "GPU_VENDORS", "NVIDIA_READY", "HUC", "THERMAL_MAX_C",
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
        return _bounded({"schema": 1, "ok": True, "facts": facts})
    except ObserveError as exc:
        return _error(exc.code)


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
        return _bounded({"schema": 1, "ok": True, "modules": modules})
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
        return _bounded({"schema": 1, "ok": True, "services": services})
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
        return _bounded({
            "schema": 1, "ok": True, "module_id": module_id, "service_id": service_id,
            "lines_examined": len(rows), "truncated": truncated,
            "events": events, "categories": categories,
        })
    except ObserveError as exc:
        return _error(exc.code)


def drift_status() -> DriftStatusOutput:
    """Run the existing read-only drift check and return only its overall state."""
    try:
        rc, output = _run([str(SCRIPTS / "drift.sh")], timeout=120)
        if rc == 0 and "No drift: the server matches git." in output:
            return {"schema": 1, "ok": True, "result": "healthy"}
        if rc == 1 and "Drift found (✘ above)." in output:
            return {"schema": 1, "ok": True, "result": "drifted"}
        return _error("DRIFT_CHECK_UNAVAILABLE")
    except ObserveError as exc:
        return _error("DRIFT_CHECK_UNAVAILABLE" if exc.code == "OUTPUT_TOO_LARGE" else exc.code)


def backup_status() -> BackupStatusOutput:
    """Parse safe backup and restore facts from Dominara's read-only status command."""
    try:
        rc, output = _run([str(SCRIPTS / "backup.sh"), "status"])
        data: dict[str, str] = {}
        for line in output.splitlines():
            if line.startswith("Filesystem"):
                data["drive"] = "available"
            elif line == "Backup drive missing or unrecognized.":
                data["drive"] = "missing"
            elif line.startswith("Last backup status (0 OK, 1 failed, 2 warning): "):
                data["last_backup_status"] = line.rsplit(" ", 1)[-1]
            elif line.startswith("Last successful backup: "):
                data["last_successful_backup"] = line.removeprefix("Last successful backup: ")
            elif line.startswith("Last restore test: "):
                data["last_restore_test"] = line.removeprefix("Last restore test: ")
            elif line.startswith("Last successful restore test: "):
                data["last_successful_restore_test"] = line.removeprefix("Last successful restore test: ")
            elif line.startswith("Restore test: "):
                data["restore_test"] = line.removeprefix("Restore test: ")
        data.setdefault("drive", "unknown")
        if not {"last_backup_status", "last_successful_backup", "last_restore_test",
                "last_successful_restore_test", "restore_test"}.issubset(data):
            raise ObserveError("BACKUP_UNAVAILABLE")
        if data["last_backup_status"] not in {"0", "1", "2", "unknown"}:
            raise ObserveError("BACKUP_UNAVAILABLE")
        for key in ("last_successful_backup", "last_restore_test", "last_successful_restore_test"):
            if not re.fullmatch(r"unknown|\d{4}-\d{2}-\d{2}T[0-9:+.\-]+", data[key]):
                raise ObserveError("BACKUP_UNAVAILABLE")
        if data["restore_test"] not in {"passed", "failed", "unverified or stale"}:
            raise ObserveError("BACKUP_UNAVAILABLE")
        healthy = data["drive"] == "available" and data["last_backup_status"] == "0" and data["restore_test"] == "passed"
        result = {
            "schema": 1, "ok": True, "result": "healthy" if healthy else "degraded",
            "drive": data["drive"], "last_backup_status": data["last_backup_status"],
            "last_successful_backup": data["last_successful_backup"],
            "last_restore_test": data["last_restore_test"],
            "last_successful_restore_test": data["last_successful_restore_test"],
            "restore_test": data["restore_test"],
        }
        return _bounded(result)
    except ObserveError as exc:
        return _error(exc.code)


def configuration_check() -> ConfigurationCheckOutput:
    """Validate Dominara settings without returning values, paths or environment names."""
    try:
        rc, output = _run([str(SCRIPTS / "config.sh"), "check"])
        if rc != 0:
            return _error("CONFIG_INVALID")
        match = re.search(r"^config: ([0-9]+) settings, all valid$", output, re.MULTILINE)
        if not match:
            return _error("CONFIG_CHECK_UNAVAILABLE")
        return _bounded({"schema": 1, "ok": True, "valid": True, "setting_count": int(match.group(1))})
    except ObserveError as exc:
        return _error(exc.code)


def monitoring_health() -> MonitoringHealthOutput:
    """Run Dominara's read-only monitoring readiness and scrape-target check."""
    try:
        rc, output = _run([str(SCRIPTS / "monitoring.sh"), "check"])
        # Preserve only safe fixed lines. Job and instance labels are from the
        # installed monitoring configuration and may contain operator data.
        if rc == 0 and "Prometheus, Loki and Alloy ready; Grafana database healthy." in output:
            targets = []
            for line in output.splitlines():
                fields = line.split()
                if len(fields) == 3 and re.fullmatch(r"[a-zA-Z0-9_-]{1,64}", fields[0]) and fields[2] in {"up", "down", "unknown", "missing"}:
                    targets.append({"job": fields[0], "health": fields[2]})
            return _bounded({"schema": 1, "ok": True, "result": "healthy", "targets": targets})
        # Do not return CLI text: it can contain paths, labels or config details.
        return _error("CHECK_FAILED" if rc else "CHECK_INCOMPLETE")
    except ObserveError as exc:
        return _error(exc.code)


def _register_tool(server: Any, function: Any) -> None:
    """Register a strict, structured tool with the pinned MCP SDK."""
    server.tool(structured_output=True)(function)
    try:
        tool = server._tool_manager._tools[function.__name__]
    except (AttributeError, KeyError) as exc:
        raise RuntimeError("The pinned MCP SDK tool registry is unavailable.") from exc
    tool.fn_metadata.arg_model.model_config["extra"] = "forbid"
    tool.fn_metadata.arg_model.model_rebuild(force=True)
    tool.parameters["additionalProperties"] = False
    output_model = tool.fn_metadata.output_model
    if output_model is None:
        raise RuntimeError(f"The MCP SDK could not build an output schema for {function.__name__}.")
    output_model.model_config["extra"] = "forbid"
    tool.output_schema["additionalProperties"] = False


def serve() -> None:
    try:
        from mcp.server import MCPServer
    except ImportError as exc:
        raise SystemExit("Install the optional pinned MCP dependency; see docs/MCP_OBSERVE.md.") from exc
    from pydantic import Field

    server = MCPServer("Dominara read-only OBSERVE")
    for function, success_type in (
        (module_catalog, CatalogResult), (device_summary, DeviceResult),
        (module_status, StatusResult), (service_status, ServiceResult),
        (service_log_summary, LogResult), (drift_status, DriftResult),
        (monitoring_health, MonitoringResult), (backup_status, BackupResult),
        (configuration_check, ConfigResult),
    ):
        function.__annotations__["return"] = Annotated[
            success_type | ErrorResult, Field(discriminator="ok")
        ]
        _register_tool(server, function)
    server.run(transport="stdio")


if __name__ == "__main__":
    serve()
