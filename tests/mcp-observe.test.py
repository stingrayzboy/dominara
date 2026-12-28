#!/usr/bin/env python3
"""Contract tests for the optional read-only MCP adapter."""

import importlib.util
import json
import stat
import subprocess
import sys
import types
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[1] / "scripts" / "mcp-observe.py"
spec = importlib.util.spec_from_file_location("mcp_observe", SOURCE)
observe = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(observe)


class ObserveTests(unittest.TestCase):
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

    def test_checked_in_manifests_produce_a_catalog(self):
        result = observe.module_catalog()
        self.assertTrue(result["ok"])
        self.assertIn("media", {module["id"] for module in result["modules"]})

    def test_device_summary_filters_probe_facts(self):
        output = 'ARCH="x86_64"\nMEM_MB=16384\nSERIAL="synthetic-secret"\nGPU_RENDER_NODE=/dev/dri/renderD128\n'
        with patch.object(observe, "_run", return_value=(0, output)) as run:
            result = observe.device_summary()
        self.assertEqual(result["facts"], {"arch": "x86_64", "mem_mb": "16384"})
        self.assertNotIn("synthetic-secret", str(result))
        self.assertEqual(run.call_args.args[0][-1:], ["--facts"])

    def test_probe_failure_returns_stable_error_without_output(self):
        with patch.object(observe, "_run", return_value=(1, "synthetic-secret")):
            result = observe.device_summary()
        self.assertEqual(result["error"]["code"], "PROBE_FAILED")
        self.assertNotIn("synthetic-secret", str(result))

    def test_status_uses_only_fixed_read_only_command_and_normalizes_rows(self):
        known = {"media": {"TITLE": "Media", "KIND": "container"}}
        output = "Modules on this server\n  module      state      receipt    what it is\n  media       running    installer  Media\n"
        with patch.object(observe, "_module_rows", return_value=known), patch.object(observe, "_run", return_value=(0, output)) as run:
            result = observe.module_status("media")
        self.assertEqual(result["modules"][0]["state"], "running")
        self.assertEqual(run.call_args.args[0][-1:], ["status"])
        self.assertEqual(run.call_args.args[0][0], str(observe.SCRIPTS / "module.sh"))

    def test_incomplete_status_is_stable_error_without_cli_text(self):
        known = {"media": {"TITLE": "Media", "KIND": "container"}}
        with patch.object(observe, "_module_rows", return_value=known), patch.object(observe, "_run", return_value=(1, "secret diagnostic")):
            result = observe.module_status("media")
        self.assertEqual(result, {"schema": 1, "ok": False, "error": {"code": "STATUS_UNAVAILABLE"}})
        self.assertNotIn("secret", str(result))

    def test_monitoring_health_only_returns_allowlisted_target_fields(self):
        output = "Prometheus, Loki and Alloy ready; Grafana database healthy.\nnode 192.0.2.1:9100 up\n"
        with patch.object(observe, "_run", return_value=(0, output)) as run:
            result = observe.monitoring_health()
        self.assertEqual(result["result"], "healthy")
        self.assertEqual(result["targets"], [{"job": "node", "health": "up"}])
        self.assertNotIn("192.0.2.1", str(result))
        self.assertEqual(run.call_args.args[0][-1:], ["check"])

    def test_monitoring_failure_does_not_return_raw_output(self):
        with patch.object(observe, "_run", return_value=(1, "token=synthetic-secret")):
            result = observe.monitoring_health()
        self.assertEqual(result["error"]["code"], "CHECK_FAILED")
        self.assertNotIn("synthetic-secret", str(result))

    def test_service_status_only_queries_manifest_units(self):
        known = {"media": {"TITLE": "Media", "KIND": "container", "UNITS": "jellyfin"}}
        with patch.object(observe, "_module_rows", return_value=known), patch.object(
            observe, "_run", return_value=(0, "LoadState=loaded\nActiveState=active\n")
        ) as run:
            result = observe.service_status("media")
        self.assertEqual(result["services"], [{"module_id": "media", "service_id": "jellyfin", "state": "active"}])
        self.assertEqual(run.call_args.args[0][-1], "jellyfin.service")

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
        self.assertEqual(extra["lines_examined"], 3)
        self.assertEqual(run.call_args_list[0].args[0][-4:], ["-n", "4", "-o", "json"])

    def test_drift_status_uses_existing_read_only_check_and_returns_only_overall_state(self):
        with patch.object(observe, "_run", return_value=(0, "No drift: the server matches git.\n")) as run:
            result = observe.drift_status()
        self.assertEqual(result, {"schema": 1, "ok": True, "result": "healthy"})
        self.assertEqual(run.call_args.args[0], [str(observe.SCRIPTS / "drift.sh")])
        self.assertEqual(run.call_args.kwargs["timeout"], 120)

        with patch.object(observe, "_run", return_value=(1, "Drift found (✘ above). Secret values are masked.\n")):
            result = observe.drift_status()
        self.assertEqual(result["result"], "drifted")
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
        output = """Filesystem Size Used Avail Use% Mounted on
/dev/synthetic 10G 1G 9G 10% /mnt/backup
Last backup status (0 OK, 1 failed, 2 warning): 0
Last successful backup: 2026-12-28T10:00:00+00:00
Last restore test: 2026-12-27T10:00:00+00:00
Last successful restore test: 2026-12-27T10:00:00+00:00
Restore test: passed
"""
        with patch.object(observe, "_run", return_value=(0, output)) as run:
            result = observe.backup_status()
        self.assertEqual(result["result"], "healthy")
        self.assertEqual(result["drive"], "available")
        self.assertNotIn("/mnt/backup", str(result))
        self.assertEqual(run.call_args.args[0][-1:], ["status"])

    def test_backup_failure_and_config_failure_do_not_return_raw_text(self):
        with patch.object(observe, "_run", return_value=(1, "password=synthetic-secret")):
            backup = observe.backup_status()
            config = observe.configuration_check()
        self.assertEqual(backup["error"]["code"], "BACKUP_UNAVAILABLE")
        self.assertEqual(config["error"]["code"], "CONFIG_INVALID")
        self.assertNotIn("synthetic-secret", str(backup) + str(config))

    def test_config_check_returns_only_validation_and_count(self):
        output = "config: 47 settings, all valid\n  in use: /private/path\n  from the environment: API_TOKEN\n"
        with patch.object(observe, "_run", return_value=(0, output)) as run:
            result = observe.configuration_check()
        self.assertEqual(result, {"schema": 1, "ok": True, "valid": True, "setting_count": 47})
        self.assertNotIn("/private/path", str(result))
        self.assertNotIn("API_TOKEN", str(result))
        self.assertEqual(run.call_args.args[0][-1:], ["check"])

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

    def test_server_registers_only_the_read_only_catalogue(self):
        registered = []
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
            "module_catalog", "device_summary", "module_status", "service_status",
            "service_log_summary", "drift_status", "monitoring_health", "backup_status", "configuration_check",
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

    def test_missing_mcp_sdk_fails_without_calling_dominara_commands(self):
        with patch.dict(sys.modules, {"mcp": None}), patch.object(observe, "_run") as run:
            with self.assertRaisesRegex(SystemExit, "optional pinned MCP dependency"):
                observe.serve()
        run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
