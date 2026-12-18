"""Workstation CLI tests with synthetic neighbor tables; no network access."""

from contextlib import nullcontext, redirect_stderr, redirect_stdout
import importlib.util
import io
import json
from pathlib import Path
from types import SimpleNamespace
import sys
import tempfile
import unittest
from unittest.mock import MagicMock, patch


path = Path(__file__).resolve().parents[1] / "scripts" / "network-discovery.py"
spec = importlib.util.spec_from_file_location("network_discovery", path)
discovery = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = discovery
spec.loader.exec_module(discovery)


class DiscoveryTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.state = self.root / ".dominara"
        self.registry = self.state / "Home" / "devices.json"
        self.addCleanup(patch.stopall)
        patch.object(discovery, "STATE_ROOT", self.state).start()

    def run_cli(self, *args, system="Darwin", cache="", answers=None, piped=False):
        output, errors = io.StringIO(), io.StringIO()
        keyboard = io.StringIO("\n".join([*answers, ""]) if answers is not None else "")
        stdin = io.StringIO() if piped else keyboard
        with (
            patch.object(discovery.sys, "argv", ["-" if piped else "network-discovery.py", *args]),
            patch.object(discovery.sys, "stdin", stdin),
            patch.object(stdin, "isatty", return_value=answers is not None and not piped),
            patch.object(discovery.platform, "system", return_value=system),
            patch.object(discovery.subprocess, "run", return_value=SimpleNamespace(returncode=0, stdout=cache)) as run,
            patch("builtins.open", return_value=keyboard) as open_terminal,
            redirect_stdout(output),
            redirect_stderr(errors),
        ):
            result = discovery.main()
        if piped:
            open_terminal.assert_called_once_with("CONIN$" if system == "Windows" else "/dev/tty", encoding="utf-8")
        return result, output.getvalue(), errors.getvalue(), run

    def test_mac_lists_only_unicast_neighbors_and_does_not_write(self):
        cache = """? (192.0.2.7) at 2:12:34:56:78:9A on en0 ifscope [ethernet]
? (192.0.2.8) at (incomplete) on en0 ifscope [ethernet]
? (192.0.2.255) at ff:ff:ff:ff:ff:ff on en0 ifscope [ethernet]
"""
        result, output, _, run = self.run_cli("list", cache=cache)
        self.assertEqual(result, 0)
        self.assertIn("192.0.2.7", output)
        self.assertIn("02:12:34:56:78:9a", output)
        self.assertNotIn("192.0.2.8", output)
        self.assertNotIn("192.0.2.255", output)
        self.assertFalse(self.registry.exists())
        self.assertEqual(run.call_args.args[0], ["arp", "-an"])

    def test_windows_fixture_and_local_hostname_hint(self):
        hosts = self.root / "System32/drivers/etc/hosts"
        hosts.parent.mkdir(parents=True)
        hosts.write_text("192.0.2.9 homeserver-travel.local\n")
        cache = json.dumps({
            "IPAddress": "192.0.2.9",
            "LinkLayerAddress": "02-12-34-56-78-9A",
            "InterfaceAlias": "Wi-Fi",
        })
        with patch.dict(discovery.os.environ, {"SystemRoot": str(self.root)}):
            result, output, _, run = self.run_cli("list", system="Windows", cache=cache)
        self.assertEqual(result, 0)
        self.assertIn("possible server: homeserver-travel.local (local hosts entry)", output)
        self.assertIn("Wi-Fi", output)
        self.assertIn("02:12:34:56:78:9a", output)
        self.assertEqual(run.call_args.args[0][0], "powershell.exe")
        self.assertIn("Get-NetNeighbor", run.call_args.args[0][-1])

    def test_save_from_menu_then_find_the_same_mac_at_changed_addresses(self):
        result, output, _, _ = self.run_cli(
            cache="? (192.0.2.7) at 02:12:34:56:78:9A on en0\n",
            answers=["Home", "s", "1", "My server"],
            piped=True,
        )
        self.assertEqual(result, 0)
        self.assertIn("Saved My server", output)
        self.assertEqual(json.loads(self.registry.read_text()), {"02:12:34:56:78:9a": "My server"})
        cache = """? (192.0.2.17) at 02:12:34:56:78:9a on en0
? (192.0.2.18) at 02:12:34:56:78:9a on en1
"""
        result, output, _, _ = self.run_cli("--network", "Home", "find", cache=cache, answers=["1"])
        self.assertEqual(result, 0)
        self.assertIn("My server: 192.0.2.17", output)
        self.assertIn("My server: 192.0.2.18", output)
        self.assertNotIn("192.0.2.7", output)
        result, _, errors, _ = self.run_cli("--network", "Home", "find", "my server")
        self.assertEqual(result, 1)
        self.assertIn("not in this computer's IPv4 neighbor table", errors)

    def test_save_refuses_invalid_or_conflicting_records_without_probing(self):
        result, _, _, run = self.run_cli("--network", "Home", "save", "Server", "02-12-34-56-78-9a")
        self.assertEqual(result, 0)
        run.assert_not_called()
        before = self.registry.read_bytes()
        for name, mac in (("server", "02:12:34:56:78:99"), ("Other", "ff:ff:ff:ff:ff:ff")):
            result, _, _, _ = self.run_cli("--network", "Home", "save", name, mac)
            self.assertEqual(result, 1)
            self.assertEqual(self.registry.read_bytes(), before)

    def test_network_profiles_keep_devices_separate_and_cannot_escape_home(self):
        mac = "02:12:34:56:78:9a"
        for profile, label in (("Home", "Mine"), ("Friends Wi-Fi", "Friend")):
            result, _, _, _ = self.run_cli("--network", profile, "save", label, mac)
            self.assertEqual(result, 0)
        self.assertEqual(json.loads(self.registry.read_text()), {mac: "Mine"})
        self.assertEqual(json.loads((self.state / "Friends Wi-Fi/devices.json").read_text()), {mac: "Friend"})
        result, output, _, _ = self.run_cli(system="Windows", answers=["Friends Wi-Fi", "f", "1"], piped=True)
        self.assertEqual(result, 1)  # The named device was selected, but the synthetic cache is empty.
        self.assertIn("Saved networks: Friends Wi-Fi, Home", output)
        self.assertIn(f"Friend  {mac}", output)
        result, _, _, _ = self.run_cli("--network", "../outside", "save", "No", mac)
        self.assertEqual(result, 1)
        self.assertFalse((self.root / "outside").exists())

    def test_windows_save_marks_home_state_hidden_without_reading_network_cache(self):
        with patch.dict(discovery.os.environ, {"SystemRoot": str(self.root)}):
            result, _, _, run = self.run_cli(
                "--network", "Home", "save", "Mine", "02:12:34:56:78:9a", system="Windows"
            )
        self.assertEqual(result, 0)
        self.assertEqual(run.call_args.args[0], [str(self.root / "System32/attrib.exe"), "+h", str(self.state)])
        self.assertEqual(json.loads(self.registry.read_text()), {"02:12:34:56:78:9a": "Mine"})

    def test_checks_only_selected_addresses_and_reports_ssh_separately_from_open_port(self):
        ssh = MagicMock()
        ssh.__enter__.return_value = ssh
        ssh.recv.side_effect = [b"SSH-2.0-", b"TestServer\r\n"]
        other = MagicMock()
        other.__enter__.return_value = other
        other.recv.side_effect = [b"unrelated protocol\r\n", b""]
        refused = MagicMock()
        refused.__enter__.return_value = refused
        refused.connect.side_effect = ConnectionRefusedError
        with patch.object(discovery.socket, "socket", side_effect=[ssh, other, refused]) as connect:
            result, output, _, cache = self.run_cli(
                "ssh-check", "192.168.1.20", "192.168.1.21", "192.168.1.22", "192.168.1.20"
            )
        self.assertEqual(result, 0)
        self.assertEqual(connect.call_count, 3)
        cache.assert_not_called()
        ssh.connect.assert_called_once_with(("192.168.1.20", 22))
        ssh.send.assert_not_called()
        ssh.sendall.assert_not_called()
        self.assertIn("192.168.1.20: SSH is reachable (port 22)", output)
        self.assertIn("192.168.1.21: port 22 is open, but SSH was not confirmed", output)
        self.assertIn("192.168.1.22: port 22 refused the connection", output)
        self.assertNotIn("TestServer", output)

    def test_rejects_subnets_and_public_ips_before_contacting_any_device(self):
        for invalid in ("192.168.1.0/24", "8.8.8.8", "server.local"):
            with patch.object(discovery.socket, "socket") as connect:
                result, _, _, _ = self.run_cli("ssh-check", "192.168.1.20", invalid)
            self.assertEqual(result, 1)
            connect.assert_not_called()

    def test_menu_can_check_a_manual_candidate_with_an_empty_cache(self):
        with patch.object(discovery, "ssh_status", return_value=(True, "SSH is reachable")) as status:
            result, output, _, _ = self.run_cli(answers=["", "c", "192.168.1.20"])
        self.assertEqual(result, 0)
        self.assertIn("192.168.1.20: SSH is reachable", output)
        status.assert_called_once_with(discovery.IPv4Address("192.168.1.20"))

    def test_ssh_checklist_only_checks_ticked_rows(self):
        cache = """? (192.168.1.20) at 02:12:34:56:78:9a on en0
? (192.168.1.21) at 02:12:34:56:78:9b on en0
? (192.168.1.22) at 02:12:34:56:78:9c on en0
"""
        keys = iter(["space", "down", "down", "space", "enter"])
        with (
            patch.object(discovery, "cursor_keys", return_value=nullcontext(keys.__next__)),
            patch.object(discovery, "ssh_status", return_value=(True, "SSH is reachable")) as status,
        ):
            result, output, _, _ = self.run_cli(cache=cache, answers=["", "c"])
        self.assertEqual(result, 0)
        self.assertIn("Selected: 2 of 3", output)
        self.assertEqual([str(call.args[0]) for call in status.call_args_list], ["192.168.1.20", "192.168.1.22"])

    def test_ssh_checklist_cancel_and_empty_confirmation_do_not_connect(self):
        cache = "? (192.168.1.20) at 02:12:34:56:78:9a on en0\n"
        for events in (["space", "cancel"], ["enter"]):
            keys = iter(events)
            with (
                patch.object(discovery, "cursor_keys", return_value=nullcontext(keys.__next__)),
                patch.object(discovery, "ssh_status") as status,
            ):
                result, _, _, _ = self.run_cli(cache=cache, answers=["", "c"])
            self.assertEqual(result, 0)
            status.assert_not_called()

    def test_ssh_number_input_supports_cached_and_manual_addresses(self):
        cache = "? (192.168.1.20) at 02:12:34:56:78:9a on en0\n"
        with patch.object(discovery, "ssh_status", return_value=(True, "SSH is reachable")) as status:
            result, _, _, _ = self.run_cli(cache=cache, answers=["", "c", "1 192.168.1.21"])
        self.assertEqual(result, 0)
        self.assertEqual([str(call.args[0]) for call in status.call_args_list], ["192.168.1.20", "192.168.1.21"])

    def test_windows_console_keys_decode_extended_arrows(self):
        keys = iter(["\xe0", "P", "\x00", "H", " ", "\r", "\x1b"])
        with patch.dict(sys.modules, {"msvcrt": SimpleNamespace(getwch=keys.__next__)}):
            self.assertEqual(
                [discovery.windows_key() for _ in range(5)],
                ["down", "up", "space", "enter", "cancel"],
            )

    def test_save_and_find_use_single_selection_checklists(self):
        cache = """? (192.168.1.20) at 02:12:34:56:78:9a on en0
? (192.168.1.21) at 02:12:34:56:78:9b on en0
"""
        keys = iter(["space", "down", "space", "enter"])
        with patch.object(discovery, "cursor_keys", return_value=nullcontext(keys.__next__)):
            result, output, _, _ = self.run_cli(cache=cache, answers=["Home", "s", "My server"])
        self.assertEqual(result, 0)
        self.assertIn("Selected: 1 of 1", output)
        self.assertEqual(json.loads(self.registry.read_text()), {"02:12:34:56:78:9b": "My server"})

        keys = iter(["space", "enter"])
        with patch.object(discovery, "cursor_keys", return_value=nullcontext(keys.__next__)):
            result, output, _, _ = self.run_cli("--network", "Home", "find", cache=cache, answers=[])
        self.assertEqual(result, 0)
        self.assertIn("My server: 192.168.1.21", output)

    def test_canceling_save_checklist_does_not_write_a_registry(self):
        keys = iter(["space", "cancel"])
        with patch.object(discovery, "cursor_keys", return_value=nullcontext(keys.__next__)):
            result, _, _, _ = self.run_cli(
                cache="? (192.168.1.20) at 02:12:34:56:78:9a on en0\n", answers=["Home", "s"]
            )
        self.assertEqual(result, 0)
        self.assertFalse(self.registry.exists())


if __name__ == "__main__":
    unittest.main()
