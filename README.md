<p align="center">
  <img src="docs/banner.svg" alt="Dominara. Your domain. Your rules. Self-hosted, self-governed, self-reliant." width="100%">
</p>

<p align="center">
  <img alt="Ubuntu" src="https://img.shields.io/badge/Ubuntu-Server%20LTS-E95420?logo=ubuntu&logoColor=white&style=for-the-badge">
  <img alt="Podman" src="https://img.shields.io/badge/Podman-rootless-892CA0?logo=podman&logoColor=white&style=for-the-badge">
  <img alt="Tailscale" src="https://img.shields.io/badge/Tailscale-remote%20access-242424?logo=tailscale&logoColor=white&style=for-the-badge">
  <br>
  <img alt="Jellyfin" src="https://img.shields.io/badge/Jellyfin-media-00A4DC?logo=jellyfin&logoColor=white&style=for-the-badge">
  <img alt="Immich" src="https://img.shields.io/badge/Immich-photos-4250AF?logo=immich&logoColor=white&style=for-the-badge">
  <img alt="Nextcloud" src="https://img.shields.io/badge/Nextcloud-files-0082C9?logo=nextcloud&logoColor=white&style=for-the-badge">
  <img alt="Grafana" src="https://img.shields.io/badge/Grafana-dashboards-F46800?logo=grafana&logoColor=white&style=for-the-badge">
  <img alt="Prometheus" src="https://img.shields.io/badge/Prometheus-metrics-E6522C?logo=prometheus&logoColor=white&style=for-the-badge">
  <img alt="Cockpit" src="https://img.shields.io/badge/Cockpit-web%20console-0066CC?logo=cockpit&logoColor=white&style=for-the-badge">
  <img alt="AI Server" src="https://img.shields.io/badge/Ollama-AI%20Server-1F2937?logo=ollama&logoColor=white&style=for-the-badge">
  <!-- Open WebUI has no simple-icons logo: the mark is a small chat bubble, inline so the badge stays one URL. -->
  <img alt="AI Client" src="https://img.shields.io/badge/Open%20WebUI-AI%20Client-4F46E5?logo=data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI+PHBhdGggZmlsbD0iI2ZmZiIgZD0iTTQgM2gxNmEyIDIgMCAwIDEgMiAydjEwYTIgMiAwIDAgMS0yIDJIOWwtNSA0di00SDRhMiAyIDAgMCAxLTItMlY1YTIgMiAwIDAgMSAyLTJ6Ii8+PC9zdmc+&style=for-the-badge">
  <img alt="License: Apache-2.0" src="https://img.shields.io/badge/License-Apache%202.0-D22128?logo=apache&logoColor=white&style=for-the-badge">
  <img alt="Kodi" src="https://img.shields.io/badge/Kodi-TV%20box%20and%20travel%20mode-17B2E7?logo=kodi&logoColor=white&style=for-the-badge">
</p>

> ⭐ **If this saves you an afternoon, please [star the repo](https://github.com/stingrayzboy/dominara)**: it is how other people find it. 🤝 **It is community-run and open source only, and it gets better when more people try it.** Hardware we have not tried, a bug, a clearer sentence, a new module: see [**Contributing**](#-help-make-it-better) below.

## 🧭 What is Dominara?

**Dominara turns a spare computer at home into your own private server**: your movies, your photos, your files and your backups, on a machine you own, instead of in somebody else's cloud. You do not need to be an expert. You run **one command, `dominara`**, answer a few plain questions, and it sets everything up. Later, the same command adds things, fixes things and **cleanly takes things off again**.

The name comes from *domain*: a space that is yours, and that you govern. That idea is the whole project, and it is what the three words under the name mean:

| | What it means here |
| --- | --- |
| **SELF-HOSTED** | Everything runs **on hardware in your home**, a used mini PC is plenty. Your photos and files are not on anyone else's servers, and nobody can change the price or the rules on you. |
| **SELF-GOVERNED** | **You decide, and Dominara obeys.** You tick the parts you want (we call them *modules*). Dominara does **only what those modules need, and nothing you did not ask for**: no extra programs, no hidden updates, no surprises. It shows you the plan first and **does nothing until you say yes**. Your data is kept unless you say otherwise. |
| **SELF-RELIANT** | You are never locked in. It is **open source**, built on ordinary tools (Ubuntu, Podman, systemd, plain text files you can read), and everything it does is written down. If Dominara vanished tomorrow your server would carry on running, because it is just Linux and containers. And it can remove what it installed, completely, whenever you like. |

### What can it run?

Pick any combination. Each is a module you can add or remove on its own:

| You want... | Module | Software | In plain words |
| --- | --- | --- | --- |
| Your own Netflix | `media` | Jellyfin | Stream your movies, shows and music to phones, TVs and browsers |
| Your own Google Photos | `photos` | Immich | Your phone backs up its photos to *your* server as you take them |
| Your own Google Drive | `files` | Nextcloud | Files, calendar and contacts that sync across your devices |
| To watch how it is doing | `monitoring` | Grafana, Prometheus | Charts of heat, disk and memory, and a log viewer |
| Your TV to play it all | `settop` | Kodi | Plug the computer into a TV and use it as a media box |
| Folders on your network | `nas` | Samba | Windows and Mac see the server as a drive |
| A web page to manage it | `console` | Cockpit | Updates, disks and a terminal, in your browser |
| One address for my apps | `homepage` | [Service homepage](docs/MODULE_COMMANDS.md#service-homepage) | Open `http://<server-ip>/` and choose a running app by its logo |
| To reach it away from home | `remote` | Tailscale | A private link to your own devices, with nothing opened on your router |
| Safety copies | `backup` | restic | Nightly, encrypted, restore-tested backups to a USB drive |
| Your own private AI | `ai-server` | Ollama | Runs local AI models on your server; your other devices use them over your network |
| A chat page for it | `ai-client` | Open WebUI | A ChatGPT-style page in your browser, pointed at your AI server |

**Optional media apps (Preview)** appear at the end of setup and Add.
qBittorrent, Radarr, Sonarr, Prowlarr, Bazarr and Seerr start unchecked.
Some installation and recovery scenarios are still being tested. See the
[media setup guide](docs/MEDIA_AUTOMATION_SETUP.md) before choosing apps.

### The promises

1. **Only what you choose.** Tick Jellyfin and shared folders, and that is all that is installed. Conveniences (a QR-code tool, Jellyfin updating itself) are *offered*, with the safe answer as the default, never done quietly.
2. **The plan first.** Before anything changes you see what will be installed, where, how much memory it needs and which steps need your administrator password. `--dry-run` shows the plan and stops.
3. **Your data is kept.** Removing something keeps your photos, files and settings unless you ask for them to go, type the module's name, and (if you like) copy them somewhere first.
4. **No secrets on show.** Database passwords are generated and never shown or typed; the ones you do choose are never printed or stored anywhere but private files on your server.
5. **Open and honest.** Open source only, the images come from open registries, and this README says plainly [what has and has not been tested](#-honest-limits).

### Is it for me?

**Yes, if** you want your own photos, movies and files under your own roof and you can follow a short list of questions (you will type a few commands once). **It is not** a way to publish websites to the world, and it is not a backup strategy on its own: one copy on a USB drive in the same room is not enough. You need a used mini PC (x86, 8 GB of RAM or more, an SSD, wired Ethernet) and a spare USB stick to install Ubuntu from.

## 🚀 Install

On a fresh **Ubuntu Server 26.04 LTS** (x86 mini PC, 8 GB of RAM or more, wired Ethernet), as your normal user:

```bash
wget -O- https://raw.githubusercontent.com/stingrayzboy/dominara/main/install.sh | bash
```

It downloads the **latest release** from the [Releases page](https://github.com/stingrayzboy/dominara/releases), prints its checksum (and checks it against the release's `SHA256SUMS` when the release has one), never touches a folder it did not make, puts the `dominara` command on your PATH and starts the guided setup, which **changes nothing until you say yes at the end**. Prefer to read it first? `wget -O install.sh https://raw.githubusercontent.com/stingrayzboy/dominara/main/install.sh`, `less install.sh`, then `bash install.sh`. To pin a release: `bash install.sh --version v2.0`.

**Time:** about 15 minutes after Ubuntu is installed, plus about 7 GB of downloads. **Status:** running on my own mini PC; installed from a blank Ubuntu on fresh VMs many times. **Honest limits:** [read them](#-honest-limits) before you trust it with anything you care about.

<p align="center"><img src="docs/images/wizard-screen.png" alt="The Dominara guided setup in a terminal: the logo, a look at this computer, and a list of things your server can do, ticked with the space bar" width="100%"></p>
<p align="center"><sub>The guided setup: it looks at your computer, then asks what you want. Nothing is installed until you say so.</sub></p>

### Or do it step by step

**1. Install Ubuntu Server 26.04 LTS** on a used mini PC (x86, 8 GB of RAM or more, an SSD of 256 GB or more, wired Ethernet). Write the ISO to a USB stick (balenaEtcher), boot from it, choose the minimal install, tick **Install OpenSSH server**, and **on the storage screen set `ubuntu-lv` to the maximum size** (the default leaves half the disk unused; `dominara` checks this and tells you how to fix it). Give the server a **DHCP reservation** on your router, then `ssh <user>@<server-ip>`.

**2. Get the tools and start the wizard** (on the server). If you did not use the one-line install above:

```bash
sudo apt update && sudo apt install -y git
git clone https://github.com/stingrayzboy/dominara.git ~/homeserver-config && cd ~/homeserver-config
scripts/install-command.sh && ~/.local/bin/dominara
```

**3. Answer the questions.** The wizard looks at your computer (memory, disk, graphics, network, ports) and says what that means in plain words, asks what you want the server to do (movies, photos, files, shared folders, TV box, charts, web console, backups, remote access, AI), shows **the plan** (what will be installed, where, how much memory, and the administrator steps), and **does nothing until you say yes**. Then it installs, and ends with **"Your turn"**: the few things only you can do in a browser or on a phone, with a tick that turns green when the server sees you did them.

<details>
<summary>Prefer to do it all by hand? The original step-by-step.</summary>

Everything the wizard does is a script you can run yourself. The packages, the storage check, `bootstrap.sh`, the shared folders and the addresses:

### Install packages and get this repo (on the server)

```bash
sudo apt update && sudo NEEDRESTART_MODE=a apt full-upgrade -y     # NEEDRESTART_MODE=a stops a "restart services?" screen from waiting for a key
sudo apt install -y podman git curl pciutils rsync samba smbclient smartmontools unattended-upgrades
sudo apt install -y intel-media-va-driver vainfo ffmpeg && sudo usermod -aG render,video $USER   # Intel graphics. AMD: mesa-va-drivers instead. NVIDIA: scripts/setup-nvidia.sh instead. No GPU, or a VM: skip this line
sudo loginctl enable-linger $USER             # lets your services start at boot
git clone https://github.com/stingrayzboy/dominara.git ~/homeserver-config && cd ~/homeserver-config
```

**Before anything else, check that all of your storage is available** (read-only, takes a second; the next step runs it too and stops if it fails):

```bash
scripts/preflight.sh        # expect "Storage is fully available"; if not, every line starting ✘ says what to run
```

It catches the installer's half-empty disk (the `lvextend` line above), a disk with unpartitioned space, a filesystem smaller than its volume, a read-only disk, a drive in `/etc/fstab` that is not mounted, and less than 20 GB free.

Three folders, once: `~/homeserver-config` is this repo, `~/homeserver` holds your data, `~/homelab` holds monitoring data.

### Run the setup script

```bash
scripts/bootstrap.sh
```

It first runs the storage check and stops, having changed nothing, if it fails. Then it creates the folders and owners, copies the configs, dashboards and service files, **asks for your passwords** (type your own, or press **Enter** to generate a strong one that is shown **once**: save it in a password manager), downloads the images (it lists each one) and starts everything. About 5 to 15 minutes. It prints the address it chose for your server; if that is wrong, press Ctrl-C and run `scripts/bootstrap.sh --address <the-right-one>`. Safe to run again: it never overwrites passwords. **If you ran the GPU line above, reboot once when it finishes** (`sudo reboot`) so Jellyfin can use the GPU. Then:

```bash
scripts/check.sh        # expect "All good": 13 containers, every web page answers
```

If something is not up yet, wait a minute and run it again. If one stays down: `journalctl --user -u <name> -n 50` ([Troubleshooting](https://github.com/stingrayzboy/dominara/wiki/Troubleshooting)). Prometheus's Targets page shows one red `smartctl` entry until you add disk-health monitoring from Extras: that is expected.

### Open it

| What | Address | First time |
| --- | --- | --- |
| Jellyfin (media) | `http://<server-ip>:8096` | Setup wizard; add your media folders (they are under `/media`) |
| Immich (photos) | `http://<server-ip>:2283` | Create the admin, then add the Immich phone app and turn on backup |
| Nextcloud (files) | `http://<server-ip>:8081` | User `admin`; password: `grep ADMIN_PASSWORD ~/homeserver/appdata/nextcloud/server.env` |
| Cockpit (admin console, optional) | `https://<server-ip>:9091` | [Extras](https://github.com/stingrayzboy/dominara/wiki/Extras): one copy-paste block, then sign in with your server user |
| Grafana (health) | `http://<server-ip>:3000` | User `admin`; password: `grep PASSWORD ~/homeserver/appdata/grafana/grafana.env`. The data sources and the Performance and Logs dashboards are already loaded |

That is a working server. **Shared folders are how you get your movies and photos onto it** from a Mac or PC; everything after that is optional.

### Shared folders for your Mac or PC

```bash
cd ~/homeserver-config
sudo cp host/smb.conf.example /etc/samba/smb.conf && sudo sed -i "s/YOUR_USER/$USER/g" /etc/samba/smb.conf
sudo smbpasswd -a $USER          # a Samba password, separate from your login password
sudo systemctl restart smbd
```

Mac: Finder, Go, Connect to Server, `smb://<server-ip>`. Windows: `\\<server-ip>`.

</details>

## 🛠️ Managing your server

### One bookmark for your apps

Choose **One homepage for my apps** in setup, or run `<command> add homepage`
later. Open `http://<server-ip>/` on your home network. The page shows only
available web apps for that address. For example, if you installed Immich
but not the AI client, you get a Photos shortcut and no chat shortcut.
Each service keeps its own login. [Setup and visibility rules](docs/MODULE_COMMANDS.md#service-homepage).

![Example homepage with six available apps](docs/images/homepage.webp)

### Service commands

Run `<command> exec` to list supported modules. Use the command on your PATH
in place of `<command>`. Help works before installation. For example, if
photos are missing, check the server before requesting a library scan:

```text
<command> exec photos check
<command> exec photos libraries
<command> exec photos scan --help
<command> exec photos scan LIBRARY_UUID --dry-run
```

Replace `LIBRARY_UUID` with the ID from `libraries`. The last command previews
one external library scan. Remove `--dry-run` and confirm to queue it.
See the [service manuals on the wiki][manuals] or the
[local guide](docs/MODULE_COMMANDS.md) for API key setup and examples.

| Service | Try after `exec` | Manual |
| --- | --- | --- |
| Ollama | `ai-server list --offline` | [Models and inference](docs/MODULE_COMMANDS.md#ai-server) |
| Open WebUI | `ai-client check` | [Chat and backend](docs/MODULE_COMMANDS.md#chat-client) |
| Jellyfin | `media sessions` | [Playback and libraries](docs/MODULE_COMMANDS.md#media) |
| Immich | `photos jobs` | [Photos and queues](docs/MODULE_COMMANDS.md#photos) |
| Samba | `nas shares` | [Shares and disks](docs/MODULE_COMMANDS.md#network-shares) |
| Nextcloud | `files cron status` | [Indexing and maintenance](docs/MODULE_COMMANDS.md#files) |
| Prometheus, Grafana, Loki and Alloy | `monitoring check` | [Health and metrics](docs/MODULE_COMMANDS.md#monitoring) |
| Restic | `backup status` | [Verification and recovery](docs/MODULE_COMMANDS.md#backup) |
| Tailscale | `remote check` | [Remote access](docs/MODULE_COMMANDS.md#remote-access) |
| Cockpit | `console url` | [Administration](docs/MODULE_COMMANDS.md#administration-console) |
| Service homepage | `homepage check` | [App links](docs/MODULE_COMMANDS.md#service-homepage) |
| Kodi | `settop display` | [TV and audio](docs/MODULE_COMMANDS.md#tv-appliance) |

[manuals]: https://github.com/stingrayzboy/dominara/wiki/Features

For developers: [next steps for a local MCP server](docs/MCP_NEXT_STEPS.md)
describes how an assistant could use these checks. This is a proposal.

### Server commands

After the first run the command is on your PATH. **Everything you do later is one of these:**

| Command | What it does |
| --- | --- |
| `dominara` | the guided setup on a new server; **your server today** on one that is already set up |
| `dominara status` | what is installed and running, where it came from, and the address of each service |
| `dominara next` | **what is left for you to do**, with live ticks; also saved as `~/SERVER-NEXT-STEPS.txt`, with a QR code for your phone if `qrencode` is installed |
| `dominara add [module]` | add something later (a list to tick when you name none) |
| `dominara remove [module]` | take something off: **keeps your data by default**; deleting it needs you to type the module's name, and can copy it somewhere first |
| `dominara repair` | start what is installed but not running |
| `dominara hardware` | set up what this computer's hardware can do for what you installed: the NVIDIA card for Jellyfin (driver, container toolkit, hardware video) and disk health in Grafana. The wizard offers it by itself; it asks first and says when a restart is needed |
| `dominara apply` | apply your settings and module choice to the server (folders, units, configs, passwords, then start). Options: `--no-start`, `--no-secrets`, `--address IP` |
| `dominara exec <module> <command>` | manage an installed service; use `--help` after the module or command to see supported options |
| `dominara db immich\|nextcloud shell\|dump\|reset-password` | the way into the databases (their passwords are generated; **you never type them**) |
| `dominara probe [--ai]` | what this computer is, and with `--ai` whether it suits AI, with upgrade advice when it does not (read-only advice, never a block) |
| `dominara module ...` | the engine underneath, with every option (`--dry-run`, `--yes`, `--all` ...) |
| `dominara help` | the same list, on the server |

Every screen takes `--plain` (no colour or boxes: for screen readers and slow connections), `--dry-run` (show the plan and change nothing) and `--yes` (do not ask to confirm). The modules are `media` (Jellyfin), `photos` (Immich), `files` (Nextcloud), `monitoring`, `settop` (the Kodi TV box), `nas` (shared folders), `console` (Cockpit), `homepage` (app links), `remote` (Tailscale), `backup`, `ai-server` (local AI models) and `ai-client` (Open WebUI).

**What removal promises:** it shows every step first (`--dry-run` stops there); stops and removes the containers, their unit files, images and old image layers (an image another module uses is kept) and networks; **keeps your data unless you ask for it to go**; **never follows a link or crosses a mounted drive**; refuses to remove something another installed module needs; removes **only packages this project installed** (a server built before receipts asks for `--remove-packages`); and **never touches the backup drive, its repository or the encryption password file**. If it is interrupted, run it again and it finishes.

**Remote access** (`dominara add remote`) explains itself on a screen of its own and defaults to no. It signs in **with your phone** (a link and a QR code): no key or password is ever typed or stored, and public sharing (Funnel), exit nodes and subnet routing stay off. Removing it signs the computer out first, hands services back to your home network, and tells you the one step that is yours: delete the machine from your Tailscale admin page. *The sign-in has been run end to end with a real phone and account; signing out again against a real account has not yet: see the honest limits.*

**The databases.** Immich's and Nextcloud's database passwords are generated, kept in private files (mode 600) and never shown, because nobody should invent or remember them. If you ever need in, `dominara db <name> shell` opens a database prompt, `dump` writes a private copy, and `reset-password` changes the password everywhere it lives (for Nextcloud that includes the copy in its own `config.php`) and proves it works. Never change one by editing a file.

## ⚙️ Settings

The numbers the scripts use (where the backup drive is mounted, how many snapshots to keep, how much free space the install needs, the server's address) are **settings**, each with a default equal to what the scripts always did, so you change nothing unless you want to.

```bash
scripts/config.sh show      # every setting, its value, and where the value came from
scripts/config.sh check     # find a typo or a wrong value: names the file and the line
```

To change one, put a line in `~/.config/homeserver/<file>.conf` (this machine) or `config/local/<file>.conf` (this checkout, not committed), for example `RETAIN_DAILY=14` in `backup.conf`, `SVC_IMMICH_SERVER_MEMORY_MAX=3g` (a memory limit) or `SERVICES_ENABLED="jellyfin nextcloud"` (which services run) in `services.conf`; then run `dominara apply`, which writes the small drop-in files (`PORT_GRAFANA=3300` in `network.conf` moves a web page to another port and every place that used the number follows it; `EXPOSE_GRAFANA=localhost` keeps a page off your network; `BACKUP_SCHEDULE="*-*-* 02:00:00"` in `backup.conf` moves the backup; `PROM_RETENTION=90d` in `monitoring.conf` keeps metrics longer) and tells you which service to restart (it never restarts or stops anything itself); or set the variable for one run (`RETAIN_DAILY=14 backup/backup.sh`). The allowed settings and their defaults are in `config/*.example.conf`. A file is read, never run, and a mistake stops the script before it changes anything. **Passwords never go in these files**: names that look like secrets are refused. Design and roadmap: [`docs/PLATFORM_PLAN.md`](docs/PLATFORM_PLAN.md).

## 🧠 Use it for AI (AI Server and AI Client)

Two modules make the server a private AI machine, and neither runs unless you choose it:

- **`ai-server`** runs the models (Ollama) on this server. This is the module that wants memory, and optionally an NVIDIA card.
- **`ai-client`** runs [Open WebUI](https://openwebui.com), the chat page you open in a browser. It can use the AI server on this machine or one on another machine.

### Set it up

```bash
dominara add ai-server
dominara exec ai-server list                      # reviewed catalog + live Ollama and Hugging Face models available now
dominara exec ai-server list qwen3.5              # narrow the live listings to a search term
dominara exec ai-server install qwen3.5-9b-q4km   # review; download, checksum-check, import and activate
dominara exec ai-server install qwen3.5:9b        # or install a live Ollama library tag
dominara exec ai-server use qwen3-4b-q4km         # switch to another model already installed
dominara exec ai-server check                     # one real completion: proves it works without printing the prompt

dominara add ai-client                   # Open WebUI, on port 8080
```

Then open `http://<server-address>:8080`: the first account you create is the administrator, and the chat page is already pointed at this machine's AI server. If you have an NVIDIA card, `dominara exec ai-server gpu enable` gives the runtime access to it (it explains and asks first); run `dominara exec ai-server check` afterwards.

Nothing else is required. Both modules are opt-in; the AI runtime is not part of the default service list.

### Use it from OpenCode on another device

OpenCode stays on your workstation and keeps your repository there; only the prompts go to the server. Configure an OpenAI-compatible provider with:

- **Base URL:** `http://<server-address>:11434/v1`
- **API key:** any non-empty string (the server does not check one)
- **Model:** the active model (`dominara exec ai-server list` marks it `[active]`, for example `qwen3.5-9b-q4km` or `qwen3-4b-q4km`)

If you configure it by hand, add `"body": {"reasoning_effort": "none"}` to the model and mark reasoning unsupported; Ollama's OpenAI endpoint otherwise leaves Qwen3 thinking on, and short replies spend their output budget on hidden reasoning instead of answering. The ready-made config below does this for you.

`EXPOSE_AI_SERVER=lan` (the default) is what lets another device connect. For access away from home, set it to `tailscale` instead and use the server's Tailscale address - never forward the port on your router.

### Get this config from the server

You do not have to write the OpenCode config by hand. The AI server answers a small config endpoint, so from the project directory on the machine where you run OpenCode:

```bash
curl -fsSL http://<server-address>:11435/opencode.json -o opencode.json
opencode
```

`wget -qO opencode.json http://<server-address>:11435/opencode.json` works too. The file it returns sets the `ollama` provider to the address you asked, with `/v1`, declares the active model with its 32k context limit, selects that model as OpenCode's default so `opencode` opens ready to use, and sends `reasoning_effort: none` so Qwen3 answers instead of thinking silently. It holds no secret (the model API has no key), so it is safe to keep with the project.

### Settings you may change

| Setting (in `config/*.example.conf`) | Default | What it does |
| --- | --- | --- |
| `EXPOSE_AI_SERVER` (`network`) | `lan` | Who can reach the model API and the OpenCode config endpoint, both on this setting: `lan`, `localhost` or `tailscale`. `localhost` is for host-side clients only; containerized Open WebUI needs `lan` or `tailscale` |
| `EXPOSE_AI_CLIENT` (`network`) | `lan` | Who can reach the chat page |
| `PORT_AI_CLIENT` (`network`) | `8080` | The chat page's port |
| `AI_SERVER_URL` (`services`) | `http://host.containers.internal:11434` | Which AI server the chat page uses |
| `SVC_AI_RUNTIME_MEMORY_MAX`, `SVC_AI_RUNTIME_CPUS` (`services`) | empty | An optional cap for the model server; empty means no limit |
| `SVC_AI_CONFIG_MEMORY_MAX`, `SVC_AI_CONFIG_CPUS` (`services`) | empty | An optional cap for the config endpoint; empty means no limit |
| `SVC_AI_CLIENT_MEMORY_MAX` (`services`) | `2g` | The chat page's memory limit |

Put a changed value in `~/.config/homeserver/<file>.conf`, then run `dominara apply` and restart the service it names. If the AI server is on another machine, set `AI_SERVER_URL=http://<server-address>:11434` in `services.conf` (and keep `EXPOSE_AI_SERVER=lan` on that server). The model server's context and concurrency are in `quadlet/ai-runtime.container`: a 32,768-token context, one request at a time (Open WebUI and OpenCode share the slot and a second request waits), a 30-minute keep-alive, a quantized KV cache, and **no memory or CPU limit**. Two 32k slots overflowed an 8 GiB GPU and pushed 6 of 37 layers onto the CPU, so the default is one slot; raise `OLLAMA_NUM_PARALLEL` only on a card with enough memory for another KV cache. Lower `OLLAMA_CONTEXT_LENGTH` there if the machine starts swapping, then run `dominara apply`.

### Change the model

- **In the chat page (`ai-client`):** the model selector in the top bar lists what the AI server has. Its admin settings can also add another Ollama or OpenAI-compatible server. It cannot download a new model for you while the runtime has no internet access.
- **On the server (`ai-server`):** `dominara exec ai-server list` shows the reviewed catalog in `modules/ai-server/models.conf` and marks each entry downloaded, installed and `[active]`. The catalog holds four pinned Apache-2.0 GGUF models: `qwen3-4b-q4km` (the small default), `qwen3.5-9b-q4km` (newer 9B model, measured on the 8 GiB RTX 3060 Ti at 100% GPU with the full 32k context), `qwen3-8b-q4km` and `qwen2.5-coder-7b-instruct-q4km`. Below it, `list` also queries two public sources live at that moment: the Ollama library (`ollama.com`, with tags/capabilities) and Hugging Face GGUF models sorted by downloads. Pass a word to search (`list qwen3.5`), or `list --offline` to show only the reviewed catalog without contacting anything.
  `dominara exec ai-server install <model>` installs and activates one of three kinds of reference: a catalog ID such as `qwen3.5-9b-q4km` (pinned source, SHA-256 verified), a live Ollama library tag such as `qwen3.5:9b` (pulled into the local store by a temporary host-side Ollama container, because the runtime itself has no outbound network), or a Hugging Face GGUF such as `owner/repo` or `owner/repo/FILE.gguf` (`Q4_K_M` is chosen automatically when the repo has one; the current commit and LFS SHA-256 are pinned at install time and the download is checksum-checked). Every install shows what it will fetch and asks for confirmation at the terminal; only the chosen model is downloaded, then imported and made active. `dominara exec ai-server use <model-id>` switches the active model to one already installed. The scripts under `scripts/` (`ai-model.sh`, `ai-live.py`, `ai-check.sh`, `ai-gpu.sh`) are the engine underneath; the `exec` command runs them for you. The chat page lists every installed model, while the OpenCode config endpoint advertises the active one.
- **Measured on gamingrig (2026-12-15):** `qwen3.5-9b-q4km` is a 5.7 GB file; with 32,768 context and one slot Ollama reported 6.0 GB, 100% GPU and nvidia-smi showed about 5.9 GiB in use. A warm 127-token reply took 1.89 s including prompt evaluation. The 9B model's hybrid attention keeps the KV cache small enough for the 8 GiB card.
- **Before removing a model:** inspect `exec ai-server show MODEL`, then preview `exec ai-server remove MODEL --dry-run`. Use `--keep-download` to retain the GGUF. See [model removal](docs/MODULE_COMMANDS.md#ai-server) before confirming.
- **A model outside the catalog (manual):** the `list` live views and `install owner/repo` cover most cases with verification. To import a file by hand anyway, download its `.gguf` into `~/homeserver/appdata/ai/models/`, write a `Modelfile` there whose only line is `FROM /root/.ollama/<file>.gguf`, then run `podman exec ai-runtime ollama create <name> -f /root/.ollama/Modelfile`. The catalog is the reviewed path; live sources are not pre-reviewed, so check the licence and size before confirming.
- **Upgrading from an earlier test install:** if the runtime still lists a model under an old product-prefixed name such as `dominara-qwen3-4b-q4km`, run `dominara exec ai-server install <model-id>` once; an existing verified GGUF file is reused and the neutral ID is registered as the active model.
- A bigger model or longer context needs more memory. If it does not fit, lower the context in `quadlet/ai-runtime.container` or use a smaller model; extra parallel slots each need their own KV cache.

### Keep it safe

The model API on port 11434 has **no password**: any device that can reach it can use the models or delete them. Leave it on your home LAN or Tailscale, and never forward the port through your router. The connection is plain HTTP, so a device on the same network could read prompts in transit; the chat page has its own login, the model API does not. Open WebUI's conversations stay in `~/homeserver/appdata/ai-client` and are kept when you remove the module unless you delete the data.

## 📺 Use it as a TV box (Kodi)

<p align="center">
  <img src="docs/images/kodi/10-library-on-home.png" alt="Kodi home screen showing the Jellyfin library with posters" width="49%">
  <img src="docs/images/kodi/12-playing-sintel.png" alt="Kodi playing a film from Jellyfin" width="49%">
</p>

Plug the mini PC into a TV or monitor and it comes up in **[Kodi](https://kodi.tv)**, full screen, as a launcher for your Jellyfin library. It needs no network once set up, and works with a **USB remote**, keyboard and mouse. Jellyfin keeps running as it is; Kodi runs next to it as its own locked-down user.

```bash
scripts/setup-kodi.sh            # installs Kodi; it starts now and at every boot
scripts/setup-kodi.sh --undo     # take it away again
```

**Two jobs, no switch:** what is plugged in decides. **Server mode**: Ethernet and no screen is the home server as before (Kodi waits quietly). **Server and TV together**: Ethernet and a screen. **Travel mode**: a TV by HDMI and no Ethernet makes it a set-top box that plays your whole library offline. Plug a screen in at any time and Kodi appears within seconds.

**Debug mode, no other device needed:** plug in a keyboard, press **Ctrl+Alt+T** for a login prompt and a terminal, **Ctrl+Alt+F7** to go back to Kodi.

**What it costs** (measured on the real mini PC): about **340 MB of RAM** while playing, Kodi at about **12% of one CPU core** for 1080p because the **Intel graphics decode the video** (confirmed: VAAPI), package temperature **66 to 69 °C** over 8 minutes, about 290 MB of disk, and no new network ports. Kodi is on screen about 20 seconds after boot, or about 30 with no network cable (the boot's wait for the network is capped at 15 seconds).

**Status: works on the real mini PC** (an HP EliteDesk 800 G4 Mini with a 1080p monitor, keyboard and mouse). **Not tested yet:** 4K, HEVC and HDR on a TV, the sound level on a TV, and a real USB remote. The measured timings, the nuances and the screenshots are in [`docs/KODI_APPLIANCE.md`](docs/KODI_APPLIANCE.md), the evidence in [`docs/KODI_HARDWARE_CHECKS.md`](docs/KODI_HARDWARE_CHECKS.md) and the [wiki page](https://github.com/stingrayzboy/dominara/wiki/Kodi-TV-Box).

## ➕ Extras

On the wiki's **[Extras page](https://github.com/stingrayzboy/dominara/wiki/Extras)**: hardware transcoding, **disk health (SMART)**, **GPU and heat graphs**. **Backups** have their own [page](https://github.com/stingrayzboy/dominara/wiki/Backups): `dominara add backup` (or `scripts/setup-backup.sh`) makes a nightly, encrypted, restore-tested backup to a USB drive. It stopped my own small server twice from heat, so do the first run in a cool room.

## 🔄 Keeping it running

- **Health:** `scripts/check.sh`. Security updates install themselves. Image versions are **pinned on purpose**: Immich and Nextcloud change their databases when they upgrade, so read the release notes first, then change the tag in `quadlet/`.
- **Push changes from your own computer:** set `HOMESERVER` to the intended `user@address`, then run `scripts/deploy.sh` for a preview. Check the target and changes before typing `scripts/deploy.sh --apply --confirm-host user@address` with the actual target. It keeps the last 5 rollback copies.
- **Has the server drifted from this repo?** `scripts/drift.sh` (read-only) checks the units, configs, running images, password files, SMART, Grafana and the backup. Rebuild, update and rollback steps: [`docs/RUNBOOK.md`](docs/RUNBOOK.md).

## 🩺 Troubleshooting

- **A container is `unhealthy` or restarts:** `journalctl --user -u <name> -n 100`, then `podman logs <name>`.
- **Nothing starts after a reboot:** `loginctl show-user $USER | grep Linger` must say `yes`.
- **Immich or Nextcloud can't reach their database:** the two env files must hold the same database password.
- **A share refuses your password:** `sudo smbpasswd -a $USER` (it is separate from your login).
- More: the [Troubleshooting page](https://github.com/stingrayzboy/dominara/wiki/Troubleshooting).

## 🖥️ Does it work on my hardware?

Dominara learns one kind of hardware at a time. Each kind it has been run on has its own verified settings (for Grafana, a separate set of dashboards per kind), and what has **not** been run is listed as not tested.

| Hardware | Status | What was checked |
| --- | --- | --- |
| **Intel mini PC** (HP EliteDesk 800 G4 Mini, i5-8500T, UHD 630) | ✅ Verified | Everything: all modules, Intel hardware transcoding (VAAPI), Kodi on a screen, Grafana |
| **Virtual machine** (Hyper-V, no GPU) | ✅ Verified | The guided setup and every module, many times (this is where the tests run) |
| **AMD processor** (Ryzen 7 5800X, 16 threads, 16 GB) with **NVIDIA graphics** (RTX 3060 Ti), NVMe + SATA disks, Ubuntu 26.04 dual-booted with Windows | ✅ Verified up to the items below | Install of media, photos, files, monitoring, shared folders, web console and the TV box; the NVIDIA driver and container toolkit by one command (`scripts/setup-nvidia.sh`); Jellyfin sees the card and its NVENC encoder ran (12 encodes at once, about 7 live 1080p60 streams in all); Kodi draws on the card and starts NVIDIA's hardware decoder; NVMe and SATA health in Grafana; its own dashboard set (see [Hardware Compatibility](https://github.com/stingrayzboy/dominara/wiki/Hardware-Compatibility)) |
| **AMD graphics** (Radeon, or a Ryzen with graphics) | ⚠️ Not tested | The code path exists (VAAPI through `mesa-va-drivers`) but no such machine has been available |
| **Intel Arc**, **ARM boards** (Raspberry Pi), very old PCs | ⚠️ Not tested | Fixtures for the hardware probe only |

Not verified on **any** hardware yet: a film played from a real phone or TV app while the GPU transcodes it, 4K, HDR and HEVC through Kodi, a USB remote and HDMI-CEC. Remote access sign-out, a reboot test of a wizard-built server and a first-time user are also still open (see the Roadmap in the wiki).

Got something not in this table? Run `dominara probe`, and [tell us what happened](https://github.com/stingrayzboy/dominara/issues).

## ⚠️ Honest limits

- **One copy of your data on a USB drive in the same room is not a backup strategy.** The backup tooling is tested on VMs and **paused on my own server** (the first run overheated it). It only counts once the weekly restore test has passed.
- **Hardware:** verified on an Intel mini PC, a VM, and an AMD Ryzen + NVIDIA RTX PC; AMD graphics, Intel Arc and ARM are untested. The table is in [Does it work on my hardware?](#-does-it-work-on-my-hardware).
- **Remote access:** the install, including the sign-in with a real phone and account, has been run end to end on a real (virtual) machine. **Signing out again** (`dominara remove remote`) against a real account, and deleting the machine from the admin page, has not yet been verified: treat sign-out as unproven until someone has done it.
- The Kodi TV box is verified at 1080p H.264; 4K, HEVC, HDR, a real USB remote and HDMI-CEC are not.
- **AI:** local inference at 32k context with one slot was measured on the gaming rig, but a full OpenCode tool round trip and a full Open WebUI conversation have not been validated on this release, and the model API has no password (see [Use it for AI](#-use-it-for-ai-ai-server-and-ai-client)).
- It is a hobby project written down as I learned it, **with no warranty.** Back up before you trust it with anything you care about.

## 🤝 Help make it better

This is a **community-run, open-source** project, and it is only as good as the number of different machines and people it has met. **You do not need to write code to help:**

- ⭐ **Star the repo** so others can find it, and tell one person who wants their own server.
- 🧪 **Try it on your hardware** and tell us what happened, good or bad: an AMD graphics card, Intel Arc, a Raspberry Pi or other ARM board, an old PC, a Wi-Fi-only laptop. The hardware step has fixtures for twenty-one saved machines; **one more is a very welcome contribution** (see [`tests/fixtures/machines`](tests/fixtures/machines)).
- 🐛 **Report a bug** or a confusing sentence: [open an issue](https://github.com/stingrayzboy/dominara/issues). Say what you ran, what you expected and what happened; never paste a password.
- 📝 **Improve the words.** The wizard speaks to people who have never used a terminal. If anything is unclear to you, it is unclear to them.
- 🧩 **Add a module.** A module is a folder (`modules/<name>/module.conf` and `next-steps.txt`) and a test: no wizard code to edit. See [`CONTRIBUTING.md`](CONTRIBUTING.md).
- 🔒 **Review the safety rules** (removal, passwords, the installer). The ones that matter most are written down in [`docs/PROJECT_CONTEXT.md`](docs/PROJECT_CONTEXT.md).

[`CONTRIBUTING.md`](CONTRIBUTING.md) explains how to test on a throwaway Linux VM and submit a change.

**Before your first commit on macOS:** If you don't have a throwaway VM, [set up local Podman CI](tests/README.md#local-ci-on-macos-podman). Git doesn't enable the [pre-commit hook](tests/README.md#pre-commit-hook) automatically. Run this once per clone from the repository root:

```bash
git config --local core.hooksPath .githooks
```

The hook runs the full Ubuntu 26.04 unit suite against staged changes before every commit. If tests fail or the runner is unavailable, Git blocks the commit. If the machine is stopped, run `podman machine start local-ci` and retry. GitHub Actions still checks pull requests and pushes to `main`.

## 📄 Licence

Dominara is free and open-source software under the **[Apache License 2.0](LICENSE)**: you may use it, change it and share it, for any purpose, as long as you keep the copyright and licence notice ([`NOTICE`](NOTICE)). It comes with **no warranty**. Dominara installs other open-source programs (Jellyfin, Immich, Nextcloud, Grafana and the rest); each is its own project under its own licence, which applies to that software on your computer.

## 📚 More

[Wiki](https://github.com/stingrayzboy/dominara/wiki): [Why Podman and Quadlet](https://github.com/stingrayzboy/dominara/wiki/Why-Podman-and-Quadlet) · [Hardware and buying guide](https://github.com/stingrayzboy/dominara/wiki/Hardware-and-Buying-Guide) · [Monitoring](https://github.com/stingrayzboy/dominara/wiki/Monitoring) · [Settings](https://github.com/stingrayzboy/dominara/wiki/Settings) · [Troubleshooting](https://github.com/stingrayzboy/dominara/wiki/Troubleshooting) · [Roadmap](https://github.com/stingrayzboy/dominara/wiki/Roadmap)

| Path | What |
| --- | --- |
| `scripts/dominara`, `scripts/wizard.sh`, `lib/wizard.sh` | the command and the wizard's screens (`brand.conf` names the product and command) |
| `scripts/module.sh`, `lib/lifecycle.sh`, `modules/` | the engine: what each module is, and install, repair and remove |
| `scripts/probe.sh`, `lib/probe.sh`, `lib/ai.sh` | the hardware step and its rules; whether the computer suits AI |
| `scripts/db.sh` | the way into the databases |
| `scripts/exec.sh`, `scripts/ai-server.sh` | `dominara exec`: a module's own commands (the AI server's today) |
| `lib/tui.sh` | the terminal library (boxes, lists, prompts) with fallbacks for any terminal |
| `install.sh`, `scripts/make-release.sh` | the one-line installer and release tooling |
| `quadlet/` | One `.container` per service (plus the networks) |
| `scripts/` | also `bootstrap.sh` (installs the chosen containers), `check.sh`, `setup-*.sh`, `deploy.sh`, `drift.sh` |
| `monitoring/`, `host/`, `env/`, `systemd-user/`, `backup/` | Configs, dashboards, examples to adapt (placeholders, never real identifiers), secret templates, timers, backup scripts |
| `docs/` | `PROJECT_CONTEXT.md` (everything we know and why), `WIZARD_PLAN.md`, `PLATFORM_PLAN.md`, `RUNBOOK.md`, `HARDWARE_ACCELERATION.md`, `AI_PLATFORM.md` (the plan for local AI, and the hardware advice), `KODI_APPLIANCE.md` |
| `AGENTS.md` | Rules for an AI agent that helps build or run the server |

**Build it with an AI agent.** Open this repo in Claude Code, Cursor or Codex and point it at [`AGENTS.md`](AGENTS.md); try *"Read AGENTS.md and README.md. Check whether my server is ready. Only run read-only commands."* Keep your hands on the human parts (the installer, your router, passwords) and on anything that deletes.

*Thank you for trying it. If it works for you, a ⭐ helps the next person find it.*
