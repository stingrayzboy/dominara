#!/usr/bin/env bash
# Writes two files for node-exporter's textfile collector. Needs no root.
#   gpu.prom             integrated-GPU metrics. Intel (i915) only: it reads the files the kernel already
#                        exposes under /sys/class/drm/card*/gt/gt0. AMD and NVIDIA need their own exporters
#                        (docs/HARDWARE_ACCELERATION.md).
#   nvidia.prom          NVIDIA card metrics (busy %, video encoder/decoder busy %, temperature, power, clocks, memory), read with the
#                        nvidia-smi that comes with the driver. Only where nvidia-smi answers; nothing is written otherwise.
#   cpu_throttle.prom    how often and for how long the CPU slowed itself down because it was too hot.
#                        node-exporter does not export these kernel counters in a container. Intel and AMD
#                        x86 kernels; nothing is written where the files do not exist.
#
#   gpu-metrics.sh [output-folder]      default: ~/homelab/monitoring/textfile
#
# Busy percent is NOT computed here. The GPU reports how long it spent asleep (RC6), as a counter.
# Prometheus turns that into busy time:  100 * (1 - rate(homeserver_gpu_rc6_seconds_total[1m]))
set -euo pipefail
OUT="${1:-$HOME/homelab/monitoring/textfile}"
mkdir -p "$OUT"
tmp=$(mktemp "$OUT/.gpu.XXXXXX")
trap 'rm -f "$tmp" "$OUT"/.thr.* "$OUT"/.nv.* 2>/dev/null' EXIT

found=0
{
  echo '# HELP homeserver_gpu_rc6_seconds_total Time the GPU has spent asleep (RC6). Busy = 1 - rate().'
  echo '# TYPE homeserver_gpu_rc6_seconds_total counter'
  for c in /sys/class/drm/card[0-9]*; do
    [ -r "$c/gt/gt0/rc6_residency_ms" ] || continue
    [ "$(cat "$c/device/vendor" 2>/dev/null)" = "0x8086" ] || continue
    ms=$(cat "$c/gt/gt0/rc6_residency_ms")
    echo "homeserver_gpu_rc6_seconds_total{card=\"${c##*/}\"} $(awk -v m="$ms" 'BEGIN{printf "%.3f", m/1000}')"
    found=1
  done
  echo '# HELP homeserver_gpu_frequency_mhz GPU clock. actual is 0 while the GPU sleeps.'
  echo '# TYPE homeserver_gpu_frequency_mhz gauge'
  for c in /sys/class/drm/card[0-9]*; do
    [ -r "$c/gt/gt0/rc6_residency_ms" ] || continue
    [ "$(cat "$c/device/vendor" 2>/dev/null)" = "0x8086" ] || continue
    for kv in actual:rps_act_freq_mhz requested:rps_cur_freq_mhz max:rps_max_freq_mhz; do
      f="$c/gt/gt0/${kv#*:}"; [ -r "$f" ] || continue
      echo "homeserver_gpu_frequency_mhz{card=\"${c##*/}\",kind=\"${kv%%:*}\"} $(cat "$f")"
    done
  done
} > "$tmp"

# ---- CPU thermal throttling (lifetime counters since boot) ---------------------------------------------
T=/sys/devices/system/cpu
if [ -r "$T/cpu0/thermal_throttle/package_throttle_count" ]; then
  tmp2=$(mktemp "$OUT/.thr.XXXXXX")
  {
    # package counters are the same on every CPU (reads race by a count or two): take the highest
    pe=$(cat $T/cpu[0-9]*/thermal_throttle/package_throttle_count | sort -n | tail -1)
    pt=$(cat $T/cpu[0-9]*/thermal_throttle/package_throttle_total_time_ms | sort -n | tail -1)
    # core counters are per physical core: count each core once (the first thread of each sibling list)
    ce=0; ct=0
    for c in $T/cpu[0-9]*; do
      n=${c##*cpu}; first=$(cut -d, -f1 "$c/topology/thread_siblings_list" 2>/dev/null | cut -d- -f1 || true)
      [ "${first:-$n}" = "$n" ] || continue
      ce=$((ce + $(cat "$c/thermal_throttle/core_throttle_count"))); ct=$((ct + $(cat "$c/thermal_throttle/core_throttle_total_time_ms")))
    done
    echo '# HELP homeserver_cpu_throttle_events_total Times the CPU slowed itself down because of heat, since boot.'
    echo '# TYPE homeserver_cpu_throttle_events_total counter'
    echo "homeserver_cpu_throttle_events_total{scope=\"package\"} $pe"
    echo "homeserver_cpu_throttle_events_total{scope=\"core\"} $ce"
    echo '# HELP homeserver_cpu_throttle_seconds_total Time spent slowed down because of heat, since boot.'
    echo '# TYPE homeserver_cpu_throttle_seconds_total counter'
    echo "homeserver_cpu_throttle_seconds_total{scope=\"package\"} $(awk -v m="$pt" 'BEGIN{printf "%.3f", m/1000}')"
    echo "homeserver_cpu_throttle_seconds_total{scope=\"core\"} $(awk -v m="$ct" 'BEGIN{printf "%.3f", m/1000}')"
  } > "$tmp2"
  chmod 644 "$tmp2"; mv -f "$tmp2" "$OUT/cpu_throttle.prom"
fi


# ---- NVIDIA (through the driver's own nvidia-smi: no extra container, no extra package) ----------------
if command -v nvidia-smi >/dev/null 2>&1 && q="$(nvidia-smi --query-gpu=index,utilization.gpu,utilization.memory,utilization.encoder,utilization.decoder,temperature.gpu,power.draw,clocks.gr,clocks.mem,memory.used,memory.total,fan.speed,power.limit,pcie.link.gen.current,pcie.link.width.current --format=csv,noheader,nounits 2>/dev/null)" && [ -n "$q" ]; then
  tmp3=$(mktemp "$OUT/.nv.XXXXXX")
  {
    echo '# HELP homeserver_nvidia_utilization_percent NVIDIA card busy time: kind is gpu, memory, encoder (NVENC) or decoder (NVDEC).'
    echo '# TYPE homeserver_nvidia_utilization_percent gauge'
    echo "$q" | awk -F', *' '{ for (i=1;i<=NF;i++) gsub(/ /,"",$i); k[2]="gpu"; k[3]="memory"; k[4]="encoder"; k[5]="decoder"; for (j=2;j<=5;j++) if ($j ~ /^[0-9.]+$/) printf "homeserver_nvidia_utilization_percent{gpu=\"%s\",kind=\"%s\"} %s\n", $1, k[j], $j }'
    echo '# HELP homeserver_nvidia_temperature_celsius NVIDIA card temperature.'
    echo '# TYPE homeserver_nvidia_temperature_celsius gauge'
    echo "$q" | awk -F', *' '$6 ~ /^[0-9.]+$/ { printf "homeserver_nvidia_temperature_celsius{gpu=\"%s\"} %s\n", $1, $6 }'
    echo '# HELP homeserver_nvidia_power_watts NVIDIA card power draw.'
    echo '# TYPE homeserver_nvidia_power_watts gauge'
    echo "$q" | awk -F', *' '$7 ~ /^[0-9.]+$/ { printf "homeserver_nvidia_power_watts{gpu=\"%s\"} %s\n", $1, $7 }'
    echo '# HELP homeserver_nvidia_clock_mhz NVIDIA clocks: kind is graphics or memory.'
    echo '# TYPE homeserver_nvidia_clock_mhz gauge'
    echo "$q" | awk -F', *' '{ if ($8 ~ /^[0-9.]+$/) printf "homeserver_nvidia_clock_mhz{gpu=\"%s\",kind=\"graphics\"} %s\n", $1, $8; if ($9 ~ /^[0-9.]+$/) printf "homeserver_nvidia_clock_mhz{gpu=\"%s\",kind=\"memory\"} %s\n", $1, $9 }'
    echo '# HELP homeserver_nvidia_memory_bytes NVIDIA card memory: kind is used or total.'
    echo '# TYPE homeserver_nvidia_memory_bytes gauge'
    echo "$q" | awk -F', *' '{ if ($10 ~ /^[0-9.]+$/) printf "homeserver_nvidia_memory_bytes{gpu=\"%s\",kind=\"used\"} %d\n", $1, $10*1048576; if ($11 ~ /^[0-9.]+$/) printf "homeserver_nvidia_memory_bytes{gpu=\"%s\",kind=\"total\"} %d\n", $1, $11*1048576 }'
    echo '# HELP homeserver_nvidia_fan_percent NVIDIA card fan speed, percent of its maximum.'
    echo '# TYPE homeserver_nvidia_fan_percent gauge'
    echo "$q" | awk -F', *' '$12 ~ /^[0-9.]+$/ { printf "homeserver_nvidia_fan_percent{gpu=\"%s\"} %s\n", $1, $12 }'
    echo '# HELP homeserver_nvidia_power_limit_watts NVIDIA card power limit.'
    echo '# TYPE homeserver_nvidia_power_limit_watts gauge'
    echo "$q" | awk -F', *' '$13 ~ /^[0-9.]+$/ { printf "homeserver_nvidia_power_limit_watts{gpu=\"%s\"} %s\n", $1, $13 }'
    echo '# HELP homeserver_nvidia_pcie_link NVIDIA card PCIe link in use: kind is generation or width (a card in a slower slot than it supports shows here).'
    echo '# TYPE homeserver_nvidia_pcie_link gauge'
    echo "$q" | awk -F', *' '{ if ($14 ~ /^[0-9]+$/) printf "homeserver_nvidia_pcie_link{gpu=\"%s\",kind=\"generation\"} %s\n", $1, $14; if ($15 ~ /^[0-9]+$/) printf "homeserver_nvidia_pcie_link{gpu=\"%s\",kind=\"width\"} %s\n", $1, $15 }'
  } > "$tmp3"
  chmod 644 "$tmp3"; mv -f "$tmp3" "$OUT/nvidia.prom"
else rm -f "$OUT/nvidia.prom"; fi

# No Intel GPU found: write nothing, so the panels show "No data" instead of a made-up zero.
if [ "$found" = 1 ]; then chmod 644 "$tmp"; mv -f "$tmp" "$OUT/gpu.prom"; else rm -f "$OUT/gpu.prom"; fi
