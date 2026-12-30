# Install on Ubuntu Server

Use a spare **x86 machine with 8 GB RAM or more, an SSD (256 GB or more recommended), and wired Ethernet**. Install **Ubuntu Server 26.04 LTS**. See the [hardware compatibility table](HARDWARE_PROFILES.md#hardware-compatibility) for systems that have been tried.

## Prepare the machine

1. Write the [Ubuntu Server ISO](https://ubuntu.com/download/server) to a spare USB stick and boot from it. Choose the minimal installation and create your normal user.
2. If Ubuntu sets up guided LVM, give `ubuntu-lv` the space you intend to use. The default can leave about half the drive unused.
3. If you plan to manage the server from another computer, select **Install OpenSSH server** during setup. Find the server's address and connect from your home network with `ssh <user>@<server-ip>`. A DHCP reservation is optional if you want a stable address.

## Choose an installation method

### Install a release

Use the [one-line installer](../README.md#-install), or download it and read it before running it:

```bash
wget -O install.sh https://raw.githubusercontent.com/stingrayzboy/dominara/main/install.sh
less install.sh
bash install.sh
```

The installer selects the latest [release](https://github.com/stingrayzboy/dominara/releases) and verifies the pinned Ed25519 signature on both the archive and `SHA256SUMS`, checks the signed expiry and archive checksum, then unpacks it. OpenSSL and `sha256sum` are required. Missing, expired or untrusted signatures stop installation before extraction; `--sha256` adds a check and cannot bypass signature verification. To pin a release, pass `--version TAG` after `bash install.sh`. To set up the command without opening the wizard, pass `--no-wizard`. See [release signing](RELEASE_SIGNING.md) for trust rotation and recovery.

### Install from a checkout

On the Ubuntu server as your normal user:

```bash
sudo apt update
sudo apt install -y git
git clone https://github.com/stingrayzboy/dominara.git ~/homeserver-config
cd ~/homeserver-config
scripts/install-command.sh
```

Run `dominara` (or `~/.local/bin/dominara` if that folder isn't on your PATH yet).

## Finish guided setup

The wizard checks memory, disk, graphics, network and ports, then asks what you want to run. Review the selected modules, storage, memory and steps that require administrator access before confirming. On supported Intel systems it can offer to prepare GuC/HuC for Jellyfin's low-power H.264 encoder; this updates `linux-firmware`, configures the kernel, and asks you to reboot when the server is idle. This is optional, and setup never reboots the server automatically. A typical install took about 15 minutes after Ubuntu was ready, with up to roughly 7 GB of initial image downloads in the original setup; the selection and connection speed affect both.

![Guided setup reports memory, disk space, graphics and network on an existing server](images/installer-hardware-check.webp)

*Hardware check on an existing server. Local install paths are redacted.*

For a checkout, you can also run `scripts/preflight.sh` on the server before installation. It reports unallocated disk space, an undersized filesystem, missing mounts, a read-only filesystem and insufficient free space. Follow the reported fixes and rerun the check before installing.

After installation, **Your turn** lists the app URLs and remaining steps, such as creating an administrator in the browser or setting up a phone app. In an interactive setup, Dominara also offers the optional non-mutating MCP OBSERVE and PLAN adapter for compatible AI assistants; PLAN can preview manifest-owned service restarts but cannot approve or execute them. It downloads a pinned Python package only if you accept. Run `dominara next` to see the current list again. From an existing install, run `dominara mcp setup` whenever you want to set up the optional adapter. For everyday use, see [Manage your server](MANAGE.md).

## Manual setup and recovery

The underlying scripts are available in the checkout. The [runbook](RUNBOOK.md#rebuild-from-a-bare-ubuntu-lts-install) covers packages, lingering, the storage gate, `scripts/bootstrap.sh`, and restoring from a backup. For a fresh install where you want to choose individual modules, use guided setup.
