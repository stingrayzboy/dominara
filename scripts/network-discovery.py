#!/usr/bin/env python3
"""Find local IPv4 neighbors and check SSH on selected devices."""

import argparse
from contextlib import ExitStack, contextmanager
from dataclasses import dataclass
from ipaddress import IPv4Address, IPv4Network
import json
import os
from pathlib import Path
import platform
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time


STATE_ROOT = Path.home() / ".dominara"
NETWORK_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9 _-]{0,79}")
RESERVED_NAME = re.compile(r"(?i:CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])")
ARP_ROW = re.compile(r"^\S+ \(([^)]+)\) at (\S+) on (\S+)")
PRIVATE_NETWORKS = tuple(map(IPv4Network, ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")))
SSH_IDENTIFICATION = re.compile(rb"^SSH-(?:2\.0|1\.99)-[^ \t\r\n]+[^\r\n]*\r?\n", re.MULTILINE)
SSH_TIMEOUT = 2
WINDOWS_QUERY = """
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
Get-NetNeighbor -ErrorAction Stop |
    Where-Object { $_.State -notin @('Incomplete', 'Unreachable') } |
    Select-Object IPAddress, LinkLayerAddress, InterfaceAlias, InterfaceIndex |
    ConvertTo-Json -Compress
"""


@dataclass(frozen=True, order=True)
class Neighbor:
    ip: IPv4Address
    mac: str
    interface: str


def mac_address(value):
    parts = value.replace("-", ":").split(":")
    if len(parts) != 6 or not all(re.fullmatch(r"[0-9a-fA-F]{1,2}", part) for part in parts):
        raise ValueError("Enter a MAC address such as 02:12:34:56:78:9a.")
    octets = [int(part, 16) for part in parts]
    if not any(octets) or octets[0] & 1:
        raise ValueError("Enter a nonzero unicast MAC address.")
    return ":".join(f"{octet:02x}" for octet in octets)


def neighbors(system):
    if system == "Darwin":
        command = ["arp", "-an"]
    elif system == "Windows":
        command = ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", WINDOWS_QUERY]
    else:
        raise ValueError("Reading the neighbor table is supported on macOS and Windows.")

    result = subprocess.run(command, capture_output=True, encoding="utf-8-sig", errors="replace", timeout=10)
    if result.returncode:
        raise ValueError(f"Could not read the neighbor table ({command[0]} exited {result.returncode}).")

    if system == "Darwin":
        rows = (match.groups() for line in result.stdout.splitlines() if (match := ARP_ROW.match(line)))
    else:
        data = json.loads(result.stdout.strip() or "[]")
        if isinstance(data, dict):
            data = [data]
        rows = (
            (row["IPAddress"], row["LinkLayerAddress"], row.get("InterfaceAlias") or str(row["InterfaceIndex"]))
            for row in data
        )

    found = set()
    for address, hardware, interface in rows:
        try:
            ip = IPv4Address(address)
            mac = mac_address(hardware)
        except (ValueError, AttributeError):
            continue  # Incomplete, broadcast and non-IPv4 rows aren't device matches.
        if not (ip.is_loopback or ip.is_multicast or ip.is_unspecified or int(ip) == 0xFFFFFFFF):
            found.add(Neighbor(ip, mac, interface))
    return sorted(found)


def local_server_hints(system):
    if system == "Windows":
        hosts = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32/drivers/etc/hosts"
    else:
        hosts = Path("/etc/hosts")
    try:
        lines = hosts.read_text(encoding="utf-8-sig", errors="replace").splitlines()
    except OSError:
        return {}
    prefixes = ("homeserver", "home-server", STATE_ROOT.name.lstrip("."))
    prefixed = tuple(prefix + "-" for prefix in prefixes)

    hints = {}
    for line in lines:
        fields = line.partition("#")[0].split()
        for name in fields[1:]:
            label = name.split(".")[0].lower()
            if label in prefixes or label.startswith(prefixed):
                hints[fields[0]] = name
                break
    return hints


def terminal_input(stack):
    if sys.stdin.isatty():
        return sys.stdin
    if sys.argv[0] == "-":
        # Python consumed the downloaded source from stdin. Read menu input
        # from the actual terminal, leaving redirected use non-interactive.
        try:
            device = "CONIN$" if platform.system() == "Windows" else "/dev/tty"
            return stack.enter_context(open(device, encoding="utf-8"))
        except OSError:
            pass
    return None


def ask(terminal, prompt):
    print(prompt, end="", flush=True)
    answer = terminal.readline()
    if not answer:
        raise EOFError
    return answer.strip()


def device_registry(name, terminal):
    if name is None and terminal is None:
        return None
    if STATE_ROOT.is_symlink():
        raise ValueError("The discovery folder must not be a symbolic link.")
    if name is None:
        if STATE_ROOT.is_dir():
            profiles = sorted(
                path.name for path in STATE_ROOT.iterdir()
                if not path.is_symlink() and path.is_dir() and (path / "devices.json").is_file()
            )
            if profiles:
                print("Saved networks: " + ", ".join(profiles))
        name = ask(terminal, "Network name (e.g. Home or Friends Wi-Fi; Enter to skip): ")
        if not name:
            return None
    if not NETWORK_NAME.fullmatch(name) or name != name.rstrip() or RESERVED_NAME.fullmatch(name):
        raise ValueError("Use a network name starting with a letter or number, with up to 80 letters, numbers, spaces, hyphens or underscores.")
    registry = STATE_ROOT / name / "devices.json"
    if registry.parent.is_symlink() or registry.is_symlink():
        raise ValueError("The network folder and saved-device file must not be symbolic links.")
    return registry


def load_devices(registry):
    if registry is None:
        return {}
    if registry.is_symlink():
        raise ValueError("The saved-device file must not be a symbolic link.")
    try:
        saved = json.loads(registry.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return {}
    if not isinstance(saved, dict) or any(
        not isinstance(name, str) or not name.strip() or not name.isprintable()
        or mac_address(mac) != mac for mac, name in saved.items()
    ):
        raise ValueError(f"Invalid saved-device file: {registry}")
    return saved


def save_device(registry, saved, name, mac):
    mac = mac_address(mac)
    name = name.strip()
    if not name or not name.isprintable():
        raise ValueError("Enter a nonempty device name on one line.")
    if any(other != mac and label.casefold() == name.casefold() for other, label in saved.items()):
        raise ValueError("That name already belongs to a different saved MAC address.")
    STATE_ROOT.mkdir(mode=0o700, exist_ok=True)
    if platform.system() == "Windows":
        attrib = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32/attrib.exe"
        result = subprocess.run([str(attrib), "+h", str(STATE_ROOT)], capture_output=True, timeout=5)
        if result.returncode:
            raise ValueError("Could not mark the discovery folder as hidden.")
    registry.parent.mkdir(mode=0o700, exist_ok=True)
    output = tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=registry.parent, delete=False
    )
    temporary = Path(output.name)
    try:
        with output:
            json.dump({**saved, mac: name}, output, indent=2, sort_keys=True)
            output.write("\n")
        temporary.replace(registry)
    finally:
        temporary.unlink(missing_ok=True)
    print(f"Saved {name} ({mac}) in ~/{registry.relative_to(STATE_ROOT.parent).as_posix()}.")


def choose_one(labels, terminal, prompt):
    with cursor_keys(terminal) as read_key:
        if read_key is not None:
            print(prompt)
            checked = checkbox_list(labels, read_key)
            return checked[0] if checked else None

    for index, label in enumerate(labels, 1):
        print(f"{index:>3}  {label}")
    answer = ask(terminal, f"{prompt} [Enter to cancel] ")
    if not answer:
        return None
    if not answer.isascii() or not answer.isdecimal() or not 1 <= int(answer) <= len(labels):
        raise ValueError("Choose a number from the list, or press Enter to cancel.")
    return int(answer) - 1


def choose_device(saved, terminal):
    if not saved:
        raise ValueError("No saved devices. Use the menu or `save NAME MAC` first.")
    if terminal is None:
        raise ValueError("For a non-interactive lookup, use `find NAME_OR_MAC`.")
    items = sorted(saved, key=lambda mac: saved[mac].casefold())
    index = choose_one([f"{saved[mac]}  {mac}" for mac in items], terminal, "Find which device?")
    return items[index] if index is not None else None


def find_mac(saved, name):
    for mac, label in saved.items():
        if name.casefold() == label.casefold():
            return mac
    try:
        return mac_address(name)
    except ValueError:
        raise ValueError(f"No saved device named {name!r}.") from None


def show_matches(found, mac, saved):
    matches = [row for row in found if row.mac == mac]
    label = saved.get(mac, mac)
    if not matches:
        print(f"{label} is not in this computer's IPv4 neighbor table.", file=sys.stderr)
        return 1
    for row in matches:
        print(f"{label}: {row.ip}  ({row.interface}; cached)")
    return 0


def list_devices(found, saved, hints):
    if not found:
        print("No IPv4 neighbors with MAC addresses in the local cache.")
        return

    found.sort(key=lambda row: (row.mac not in saved, str(row.ip) not in hints, row))
    print("Cached IPv4 neighbors (entries may be stale; devices may be missing):")
    print(f"{'#':>3}  {'IP':<15}  {'MAC':<17}  {'INTERFACE':<18}  IDENTIFICATION")
    for index, row in enumerate(found, 1):
        label = saved.get(row.mac)
        if label:
            label = f"saved: {label}"
        elif str(row.ip) in hints:
            label = f"possible server: {hints[str(row.ip)]} (local hosts entry)"
        else:
            label = "-"
        print(f"{index:>3}  {str(row.ip):<15}  {row.mac:<17}  {row.interface:<18}  {label}")


def ssh_address(value):
    try:
        address = IPv4Address(value)
    except ValueError:
        raise ValueError(f"{value!r} is not a single IPv4 address.") from None
    if not any(address in network for network in PRIVATE_NETWORKS):
        raise ValueError(f"{address} is not a private LAN IPv4 address.")
    return address


def ssh_status(address):
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as connection:
        connection.settimeout(SSH_TIMEOUT)
        deadline = time.monotonic() + SSH_TIMEOUT
        try:
            connection.connect((str(address), 22))
        except ConnectionRefusedError:
            return False, "port 22 refused the connection"
        except TimeoutError:
            return False, "port 22 did not respond"
        except OSError:
            return False, "could not reach port 22"

        response = b""
        while len(response) < 1024:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            try:
                connection.settimeout(remaining)
                chunk = connection.recv(1024 - len(response))
            except OSError:
                break
            if not chunk:
                break
            response += chunk
            if SSH_IDENTIFICATION.search(response):
                return True, "SSH is reachable (port 22)"
        return False, "port 22 is open, but SSH was not confirmed"


def check_ssh(values):
    # Validate all targets before opening a connection to any of them.
    addresses = dict.fromkeys(ssh_address(value) for value in values)
    reachable = False
    for address in addresses:
        confirmed, status = ssh_status(address)
        print(f"{address}: {status}")
        reachable |= confirmed
    return 0 if reachable else 1


def mac_key(fd):
    from select import select as wait_for_input

    key = os.read(fd, 1)
    if key == b"\x1b":
        if not wait_for_input([fd], [], [], 0.1)[0]:
            return "cancel"
        if os.read(fd, 1) in (b"[", b"O") and wait_for_input([fd], [], [], 0.1)[0]:
            return {b"A": "up", b"B": "down"}.get(os.read(fd, 1), "")
        return ""
    return {b"\r": "enter", b"\n": "enter", b" ": "space", b"m": "manual",
            b"M": "manual", b"": "cancel"}.get(key, "")


def windows_key():
    import msvcrt

    key = msvcrt.getwch()
    if key in ("\x00", "\xe0"):
        return {"H": "up", "P": "down"}.get(msvcrt.getwch(), "")
    return {"\r": "enter", " ": "space", "m": "manual", "M": "manual", "\x1b": "cancel"}.get(key, "")


@contextmanager
def cursor_keys(terminal):
    if not sys.stdout.isatty() or os.environ.get("TERM") == "dumb":
        yield None
        return
    if platform.system() == "Windows":
        import ctypes
        import msvcrt
        from ctypes.wintypes import DWORD, HANDLE

        console = ctypes.windll.kernel32
        handle = HANDLE(msvcrt.get_osfhandle(sys.stdout.fileno()))
        mode = DWORD()
        if not console.GetConsoleMode(handle, ctypes.byref(mode)) or not console.SetConsoleMode(handle, mode.value | 4):
            yield None
            return
        try:
            yield windows_key
        finally:
            console.SetConsoleMode(handle, mode.value)
        return

    import termios
    import tty

    try:
        fd = terminal.fileno()
        mode = termios.tcgetattr(fd)
        tty.setcbreak(fd)
    except (OSError, termios.error):
        yield None
        return
    try:
        yield lambda: mac_key(fd)
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, mode)


def checkbox_list(labels, read_key, *, multiple=False, allow_manual=False):
    manual = "; M: enter IPs" if allow_manual else ""
    print(f"Up/Down: move; Space: select; Enter: confirm; Esc: cancel{manual}.")
    size = shutil.get_terminal_size()
    height = min(len(labels), max(1, min(10, size.lines - 4)))
    cursor = 0
    checked = set()
    move = {"up": -1, "down": 1}
    while True:
        first = max(0, min(cursor - height + 1, len(labels) - height))
        lines = []
        for index in range(first, first + height):
            pointer = ">" if index == cursor else " "
            box = "x" if index in checked else " "
            lines.append(f"{pointer} [{box}] {labels[index]}")
        lines.append(f"Selected: {len(checked)} of {len(labels) if multiple else 1}")
        print("\n".join("\x1b[2K" + line[:max(1, size.columns - 1)] for line in lines), flush=True)
        key = read_key()
        if key == "enter":
            return sorted(checked)
        if key == "cancel":
            return []
        if key == "manual" and allow_manual:
            return None
        if key in move:
            cursor = (cursor + move[key]) % len(labels)
        elif key == "space":
            if not multiple and cursor not in checked:
                checked.clear()
            checked.symmetric_difference_update({cursor})
        print(f"\x1b[{len(lines)}F", end="", flush=True)


def choose_ssh_targets(found, terminal):
    candidates = {}
    for row in found:
        if any(row.ip in network for network in PRIVATE_NETWORKS):
            candidates.setdefault(row.ip, row)
    if candidates:
        with cursor_keys(terminal) as read_key:
            if read_key is not None:
                print("Check only devices you have permission to test.")
                rows = list(candidates.values())
                checked = checkbox_list(
                    [f"{row.ip!s:<15}  {row.mac}" for row in rows],
                    read_key, multiple=True, allow_manual=True,
                )
                if checked is not None:
                    return [str(rows[index].ip) for index in checked]

    answers = ask(terminal, "Enter permitted IPs or row numbers separated by spaces [Enter to cancel]: ").split()
    targets = []
    for answer in answers:
        if answer.isascii() and answer.isdecimal():
            index = int(answer)
            if not 1 <= index <= len(found):
                raise ValueError(f"No device on row {index}.")
            answer = str(found[index - 1].ip)
        targets.append(answer)
    return targets


def run_discovery(args, terminal):
    # An explicit list without --network is a snapshot with no profile prompt.
    registry = device_registry(args.network, None if args.action == "list" else terminal)
    saved = load_devices(registry)
    if args.action == "save":
        if registry is None:
            raise ValueError("Choose a network with --network NAME before saving a device.")
        save_device(registry, saved, args.name, args.mac)
        return 0
    system = platform.system()
    if args.action == "find":
        if registry is None:
            raise ValueError("Choose a network with --network NAME before finding a saved device.")
        mac = find_mac(saved, args.device) if args.device else choose_device(saved, terminal)
        return show_matches(neighbors(system), mac, saved) if mac else 0

    found = neighbors(system)
    list_devices(found, saved, local_server_hints(system))
    if args.action == "list" or terminal is None:
        return 0
    choice = ask(terminal, "[S]ave, [F]ind a saved device, [C]heck SSH, or [Enter] to quit: ").lower()
    if choice == "s":
        if not found:
            raise ValueError("No devices to select. Use `save NAME MAC` if you know the address.")
        if registry is None:
            registry = device_registry(None, terminal)
            if registry is None:
                return 0
            saved = load_devices(registry)
        index = choose_one(
            [f"{row.ip!s:<15}  {row.mac}  {row.interface}" for row in found],
            terminal, "Save which device?",
        )
        if index is not None:
            name = ask(terminal, "Give the device a name [Enter to cancel]: ")
            if name:
                save_device(registry, saved, name, found[index].mac)
    elif choice == "f":
        if registry is None:
            registry = device_registry(None, terminal)
            if registry is None:
                return 0
            saved = load_devices(registry)
        mac = choose_device(saved, terminal)
        if mac:
            return show_matches(found, mac, saved)
    elif choice == "c":
        targets = choose_ssh_targets(found, terminal)
        if targets:
            return check_ssh(targets)
    elif choice:
        raise ValueError("Choose S, F, C or press Enter to quit.")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--network", metavar="NAME", help="network name for saved devices (before the subcommand)")
    actions = parser.add_subparsers(dest="action")
    actions.add_parser("list", help="list cached devices without prompting")
    find = actions.add_parser("find", help="locate a saved device in the cache")
    find.add_argument("device", nargs="?", metavar="NAME_OR_MAC")
    save = actions.add_parser("save", help="save a device by name and MAC address")
    save.add_argument("name")
    save.add_argument("mac")
    ssh = actions.add_parser("ssh-check", help="check port 22 on private addresses you have permission to test")
    ssh.add_argument("addresses", nargs="+", metavar="IP")
    args = parser.parse_args()

    try:
        if args.action == "ssh-check":
            return check_ssh(args.addresses)
        with ExitStack() as stack:
            return run_discovery(args, terminal_input(stack))
    except (EOFError, KeyboardInterrupt):
        print()
        return 1
    except (OSError, ValueError, subprocess.TimeoutExpired) as error:
        print(f"Network discovery: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
