# Find your server from macOS or Windows

Run this on your **Mac or Windows PC** with Python 3.10 or newer. The command downloads and runs one script from the project; you don't need to clone the repository, use administrator rights, or install anything on the server.

## Start the tool

**macOS Terminal**

```bash
wget -qO- https://raw.githubusercontent.com/stingrayzboy/dominara/main/scripts/network-discovery.py | python3 -
```

If you don't have `wget`, use the `curl` included with macOS:

```bash
curl -fsSL https://raw.githubusercontent.com/stingrayzboy/dominara/main/scripts/network-discovery.py | python3 -
```

**Windows PowerShell**

```powershell
(Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/stingrayzboy/dominara/main/scripts/network-discovery.py').Content | py -3 -
```

Enter a name for the network, such as `Home` or `Friends Wi-Fi`. Use the same name next time. Press Enter to skip naming a network if you only want to list devices or check SSH.

## First visit: find a headless Ubuntu machine

Connect your laptop to the same network as the server. If you're helping a friend, get their permission to check the candidate addresses. The Ubuntu installer offers **Install OpenSSH server**; enable it before going headless if you plan to sign in remotely.

1. Start the tool to see the IPs your laptop already knows. If the server is missing, ask the network owner to open the router's **DHCP leases**, **connected devices**, or equivalent page in its web interface or app. You don't need physical access to the router. Look for the Ubuntu hostname or a newly connected wired device, and take down the candidate IPs.
2. Choose **C**, move with **Up/Down**, toggle devices with **Space**, and press **Enter** to check the selected addresses. Press **M** to enter an address from the router that isn't listed, or **Esc** to cancel. In terminals without arrow-key support, enter row numbers or private IPs separated by spaces. You can also pass candidate IPs directly to `ssh-check` as shown below. The check reads the SSH greeting on TCP port 22 and quits without attempting to sign in.
3. **SSH is reachable** means the device is a candidate, not that it is your server. Verify its SSH host key against a trusted copy before accepting a first-time prompt, then sign in with the Ubuntu account you created. Once you know it's the right machine, run the tool again and save its MAC if it appears in the neighbor table. You can also save the MAC shown in the DHCP lease.

## Save and find a device

1. The list shows cached IPv4 addresses, MAC addresses, and interfaces. Saved matches for your chosen network appear first. A local hostname such as `homeserver` can flag a possible server.
2. Choose **S**, use **Up/Down** to move, then **Space** and **Enter** to select one device. Give it a name. If you already know the MAC address, use `--network "Friends Wi-Fi" save "My server" 02:12:34:56:78:9a` after `python3 -` or `py -3 -` instead.
3. Next time, choose the same network, press **F**, and select one saved device using the same keys. To skip the menu, use `--network "Friends Wi-Fi" find "My server"`.

Press **Esc** to cancel either picker. Terminals without arrow-key support ask for a row number instead.

Names and MAC addresses stay on your workstation in `~/.dominara/<network_name>/devices.json` (`$HOME\.dominara\<network_name>\devices.json` in PowerShell). The tool looks up the current IP from the neighbor table instead of saving the old one. If a MAC has multiple cached addresses, it shows them all.

For example, to check two candidates without the menu on macOS:

```bash
curl -fsSL https://raw.githubusercontent.com/stingrayzboy/dominara/main/scripts/network-discovery.py |
  python3 - ssh-check 192.168.1.20 192.168.1.21
```

## If the server is missing

Listing and MAC lookup only read the existing neighbor table. A device may be missing if the cache has not seen it, its entry expired, or the Wi-Fi separates clients. MAC addresses also do not cross routers. Use the router's lease list for cold discovery; the tool checks SSH only on addresses you select or enter and will not scan the subnet.

If none of the candidates answers on SSH, the server may be disconnected, SSH may not be installed, or the network may block client-to-client access. Use a local console if available, or the server's private [Tailscale address](../modules/remote/README.md) if remote access is already set up.
