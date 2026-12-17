# Hardware profiles: what each kind of machine needs

Dominara is built and verified one kind of hardware at a time. A **profile** is a whole set of choices for one kind of machine (today: the Grafana
dashboards). Adding support for new hardware means adding a profile, **not** editing what is verified on another machine. The default profile is the
one built on an Intel mini PC and is never changed by a new one.

| Profile | For | Chosen when | Built and verified on |
| --- | --- | --- | --- |
| `default` | Intel mini PCs and virtual machines | everything else | HP EliteDesk 800 G4 Mini, a Hyper-V VM |
| `nvidia` | a PC with an NVIDIA card (any CPU) | NVIDIA driver loaded **and** its container toolkit has described the card (`lib/profile.sh`; force with `HOST_PROFILE`) | Ryzen 7 5800X, RTX 3060 Ti, NVMe + two SATA SSDs, Ubuntu 26.04 (13 December 2026) |

A profile today means: dashboards in `monitoring/grafana/profiles/<name>/dashboards/` (generated: `python3 monitoring/grafana/make_performance_dashboard.py <name>`
from `monitoring/grafana/profile_<name>.py`), and the Jellyfin GPU setting that goes with the hardware. The log gatherer (Alloy) ships the whole systemd
journal on every machine, so it needs no per-profile copy: what differs is which messages the Logs dashboard looks for.

## What was learned, by hardware

**AMD processor (Ryzen 7 5800X).** No integrated graphics, so the card is the only GPU. The temperature is only in `hwmon` as chip `k10temp`
(Intel: `coretemp`): the probe reads it (a processor with no thermal zone used to read 0 degrees). There are no Intel thermal-throttle counters, so the
profile shows cooling instead. 16 threads, 16 GB of RAM.

**NVIDIA card (RTX 3060 Ti).** Ubuntu offers `nvidia-driver-620-open`; Secure Boot was off. Podman cannot see the card until NVIDIA's container
toolkit is installed (it is not in Ubuntu's own archive) and a CDI spec exists: `scripts/setup-nvidia.sh` does all of it. The Jellyfin drop-in is
`AddDevice=nvidia.com/gpu=all`. Jellyfin ships with hardware acceleration **off**, so `scripts/jellyfin-hwaccel.sh` switches it to NVENC. NVENC: no session
limit at 12 encodes; about 7 real-time 1080p60 streams in total. The metrics come from `nvidia-smi` (busy, NVENC/NVDEC, memory, power and its limit,
temperature, fan, PCIe link). Kodi works unchanged (NVIDIA OpenGL + VDPAU decoder).

**NVMe disk.** SMART is read with an admin command: the exporter container needs `SYS_ADMIN` as well as `SYS_RAWIO`, or it starts and reports nothing.
The health fields differ from SATA (percentage used, available spare, media errors, critical warning). `scripts/setup-smart.sh` finds the disks (NVMe
and SATA, by permanent name) and installs the exporter. Without SMART the drive's own temperature sensor (`hwmon` chip `nvme`) still shows.

**Liquid cooler.** A cooler's pump shows as a hwmon fan (`x53` here); the profile graphs every fan and pump RPM.

**Network.** The 2.5 GbE port linked at 1000 Mb/s (a 1 GbE switch or cable): worth a warning in the wizard (not built yet).

## Hardware compatibility

| Hardware | What was verified |
| --- | --- |
| HP EliteDesk 800 G4 Mini (Core i5-8500T, Intel UHD 630) | Core services, Intel VA-API, Grafana dashboards and [Kodi at 1080p](KODI_HARDWARE_CHECKS.md). |
| Hyper-V VM (no GPU) | Guided setup and module checks across multiple installs. See the [test setup](../tests/README.md). |
| Ryzen 7 5800X with RTX 3060 Ti (8 GiB), 16 GB RAM, NVMe and SATA | Media, photos, files, monitoring, Samba, Cockpit and Kodi install; NVENC test encodes, Kodi NVIDIA rendering and decoder initialization, NVMe and SATA SMART, and the NVIDIA dashboard profile. [Local inference measurements](AI_PLATFORM.md#qwen35-9b-check-on-gamingrig-2026-12-15) were recorded separately. |
| AMD graphics (discrete or integrated) | Unverified. The VA-API path uses `mesa-va-drivers`. |
| Intel Arc, ARM boards and very old PCs | Unverified on real hardware; some have probe fixtures. |

Still open: hardware transcoding to a real phone or TV app, two different GPUs working together, 4K/HEVC/HDR playback through Kodi on a TV, a physical USB remote and HDMI-CEC. A reboot check of an entire wizard-built server and a first-time-user walkthrough also remain open.

If you try different hardware, run `probe` with the installed command and [share the result](https://github.com/stingrayzboy/dominara/issues) without private host details.

## Adding a profile
1. Get the machine, install the same way a user would, and run `dominara probe`.
2. List what is empty or wrong in Grafana: every query can be run against Prometheus (see how in this file's git history).
3. Add `monitoring/grafana/profile_<name>.py` (`apply_performance`, `apply_logs`), the name to `lib/profile.sh`, and a test in `tests/profile.test.sh`.
4. Write down what you learned in this file.
