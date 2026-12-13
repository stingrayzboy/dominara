"""The dashboard profile for a PC with an NVIDIA card (a gaming PC or workstation: AMD or Intel processor, NVMe disks, a discrete GPU).

It is applied on top of the default dashboards by make_performance_dashboard.py when run as:  python3 make_performance_dashboard.py nvidia
The default profile (the one built and verified on an Intel mini PC) is not touched by anything in this file.

What differs, and why:
  - temperatures read the chips by name (coretemp for Intel, k10temp or zenpower for AMD) instead of one Intel chip
  - the GPU section shows the NVIDIA card (busy, video encoder/decoder, memory, power against its limit, temperature, fan, PCIe link)
    instead of Intel's render-standby counter
  - Intel's thermal-throttle counters do not exist on AMD, so that row shows cooling (fans and pump) and the card's fan and power
  - disk health reads NVMe's own health log (percentage used, spare, media errors) as well as SATA attributes, and falls back to the drive's temperature sensor
  - the Logs dashboard gets a row for what this hardware reports: NVIDIA driver errors (Xid), PCIe/machine-check, the network port, NVMe, the GPU services
Every query here was run against a Ryzen 7 5800X with an RTX 3060 Ti and an NVMe disk (13 December 2026).
"""

CPU_TEMP = 'node_hwmon_temp_celsius * on(chip) group_left(chip_name) node_hwmon_chip_names{chip_name=~"coretemp|k10temp|zenpower"}'
NVME_TEMP = 'node_hwmon_temp_celsius * on(chip) group_left() node_hwmon_chip_names{chip_name="nvme"}'
OLD_HOT = 'max(node_hwmon_temp_celsius{chip="platform_coretemp_0"})'
NOVALUE = {"SSD health": "SMART not set up (scripts/setup-smart.sh)", "SSD life left": "SMART not set up (scripts/setup-smart.sh)",
           "Wear and error counters": "SMART not set up (scripts/setup-smart.sh)", "Tailscale": "Not set up (the remote module)"}


def _find(P, title):
    return [p for p in P if p.get("title") == title]


def _setq(P, title, idx, expr, legend=None):
    for p in _find(P, title):
        p["targets"][idx]["expr"] = expr
        if legend is not None: p["targets"][idx]["legendFormat"] = legend


def apply_performance(P, g):
    ts, stat, tgt, thr, nid = g["ts"], g["stat"], g["tgt"], g["thr"], g["nid"]
    # ---- temperatures: by chip name, so Intel and AMD both work ----
    for p in _find(P, "Hottest core"):
        for t in p["targets"]: t["expr"] = t["expr"].replace(OLD_HOT, "max(%s)" % CPU_TEMP)
    _setq(P, "CPU cores", 0, CPU_TEMP, "{{chip_name}} {{sensor}}")
    for p in _find(P, "CPU cores"):
        p["description"] = "The processor's temperature sensors (Intel: one per core; AMD: the package, Tctl). The chip slows itself down at about 90 to 100 °C."
    _setq(P, "Case, board and SSD", 0, 'node_hwmon_temp_celsius * on(chip) group_left(chip_name) node_hwmon_chip_names{chip_name!~"coretemp|k10temp|zenpower|r8169.*|hidpp.*|ucsi.*"}', "{{chip_name}} {{sensor}}")
    # ---- disks: SATA and NVMe ----
    _setq(P, "SSD temperature", 0, 'max(smartctl_device_temperature{temperature_type="current"}) or max(%s)' % NVME_TEMP)
    for p in _find(P, "SSD temperature"):
        p["description"] = "From the drive (SMART), or from the drive's own temperature sensor when SMART is not set up."
    for p in _find(P, "SSD life left"):
        old = p["targets"][0]["expr"]
        p["targets"][0]["expr"] = "max(%s) or max(100 - smartctl_device_percentage_used)" % old
        p["description"] = "The drive's wear gauge (SATA: lifetime remaining; NVMe: 100 minus percentage used). It counts down as the flash is written."
    for p in _find(P, "Wear and error counters"):
        for expr, name in (("smartctl_device_media_errors", "media errors (NVMe)"), ("smartctl_device_critical_warning", "critical warning (NVMe)"),
                           ("smartctl_device_num_err_log_entries", "error log entries (NVMe)")):
            p["targets"].append(tgt(expr, name))
    # ---- the GPU section: the NVIDIA card ----
    for p in P:
        if p.get("type") == "row" and "GPU" in p.get("title", ""): p["title"] = "🎞️ GPU (NVIDIA)"
    gpu_y = [p["gridPos"]["y"] for p in P if p.get("type") == "row" and p["title"] == "🎞️ GPU (NVIDIA)"][0]
    P[:] = [p for p in P if p.get("title") not in ("Who is doing the work?", "GPU clock")]
    busy = 'homeserver_nvidia_utilization_percent{kind="gpu"}'
    for p in _find(P, "GPU"):
        p["targets"][0]["expr"] = busy
        p["description"] = "The NVIDIA card's busy time. Hardware transcoding shows here (and in NVENC below)."
    for p in P:
        if p.get("title") == "GPU" and p.get("type") == "stat": pass
    P += [
        ts("Who is doing the work?", 0, gpu_y + 1, 10, 8, [
            tgt(busy, "GPU busy"), tgt("homeserver_nvidia_utilization_percent{kind=\"encoder\"}", "NVENC (video encode)"),
            tgt("homeserver_nvidia_utilization_percent{kind=\"decoder\"}", "NVDEC (video decode)"),
            tgt(g["CPU"], "CPU busy")], "percent",
           "During a hardware transcode NVENC and NVDEC rise and the CPU stays low. If a stream plays and only the CPU climbs, hardware transcoding is off.", mx=100),
        ts("GPU temperature and fan", 10, gpu_y + 1, 6, 8, [tgt("homeserver_nvidia_temperature_celsius", "temperature °C"), tgt("homeserver_nvidia_fan_percent", "fan %")],
           "none", "The card's temperature (°C) and fan speed (percent of its maximum).", fill=0),
        ts("GPU power and clock", 16, gpu_y + 1, 8, 8, [tgt("homeserver_nvidia_power_watts", "power W"), tgt("homeserver_nvidia_power_limit_watts", "limit W"),
                                                        tgt('homeserver_nvidia_clock_mhz{kind="graphics"} / 10', "clock (MHz / 10)")],
           "none", "Power draw against the card's limit, and its graphics clock (divided by 10 to share the axis).", fill=0),
    ]
    # ---- Intel's throttle counters do not exist on AMD: cooling and the card's fan and power instead ----
    thr_titles = ("CPU thermal throttling", "Slowed by heat in this period", "Throttle events in this period")
    ty = [p["gridPos"]["y"] for p in P if p.get("title") in thr_titles][0]
    P[:] = [p for p in P if p.get("title") not in thr_titles]
    P += [
        ts("Fans and pump", 0, ty, 12, 6, [tgt("node_hwmon_fan_rpm * on(chip) group_left(chip_name) node_hwmon_chip_names", "{{chip_name}} fan{{sensor}}")], "none",
           "Revolutions per minute of every fan or pump the machine reports (a liquid cooler's pump shows here). A line at 0 means a stopped fan or pump.", fill=0),
        stat("GPU PCIe link", 12, ty, 6, 6, [tgt('homeserver_nvidia_pcie_link{kind="generation"}', "generation", True), tgt('homeserver_nvidia_pcie_link{kind="width"}', "lanes", True)],
             "none", "The link the card is using. A card in a slower slot than it supports shows a lower generation or fewer lanes.", None, spark=False, text="value_and_name"),
        stat("GPU power vs limit", 18, ty, 6, 6, [tgt("100 * homeserver_nvidia_power_watts / homeserver_nvidia_power_limit_watts", "of the limit", True)], "percent",
             "How close the card is to its power limit. Sitting at the limit under load can cap its speed.", None, thr((None, "green"), (80, "yellow"), (95, "red")), spark=False, decimals=0),
    ]
    P.sort(key=lambda p: (p["gridPos"]["y"], p["gridPos"]["x"]))
    for p in P:
        if p.get("title") in NOVALUE and p["type"] != "row": p["fieldConfig"]["defaults"]["noValue"] = NOVALUE[p["title"]]


def apply_logs(L, g):
    row, logs_panel = g["row"], g["logs_panel"]
    y = max(p["gridPos"]["y"] + p["gridPos"]["h"] for p in L)
    L.append(row("🖥️ This hardware (NVIDIA PC)", y))
    L += [
        logs_panel("NVIDIA driver (Xid errors are serious)", 0, y + 1, 12, 9, '{unit="kernel"} |~ "NVRM|Xid|(?i)nvidia"', "Messages from the NVIDIA kernel driver. An 'Xid' line means the card reported a fault."),
        logs_panel("PCIe, machine check and memory errors", 12, y + 1, 12, 9, '{unit="kernel"} |~ "(?i)AER|PCIe Bus Error|mce:|Hardware Error|EDAC|corrected error"', "Faults on the bus between the card, the disk and the processor, or in memory."),
        logs_panel("Network port (link up and down)", 0, y + 10, 12, 8, '{unit="kernel"} |~ "(?i)r8169|r8125|igc|e1000|link is (up|down)|NIC Link"', "The wired port: a link that flaps up and down points at a cable or switch."),
        logs_panel("NVMe and disk errors", 12, y + 10, 12, 8, '{unit="kernel"} |~ "(?i)nvme|ata[0-9]|blk_update_request|I/O error|medium error"', "Errors from the disks, as the kernel sees them."),
        logs_panel("GPU services, Kodi and the SMART exporter", 0, y + 18, 24, 8, '{unit=~"nvidia-.*|kodi-appliance.service|smartctl-exporter.service|nvidia-cdi-refresh.service"}', "The units that keep the card and the drive readings going."),
    ]
