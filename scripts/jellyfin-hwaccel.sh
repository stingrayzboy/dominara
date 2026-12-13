#!/usr/bin/env bash
# Switch on Jellyfin's hardware video acceleration when the machine has what it needs, so nobody has to find the setting.
#   scripts/jellyfin-hwaccel.sh            apply (only changes Jellyfin while its setting is still "none")
#   scripts/jellyfin-hwaccel.sh --dry-run  say what it would do, change nothing
# Why: giving Jellyfin the GPU device is not enough. Jellyfin ships with hardware acceleration OFF (Dashboard > Playback > Transcoding), so until someone
# switches it on, every transcode still runs on the processor. This does that one step for you, from what bootstrap.sh already gave Jellyfin:
#   NVIDIA drop-in (20-gpu.conf with nvidia.com/gpu)  ->  NVENC, with hardware decoding of H.264, HEVC, VP9, AV1, MPEG-2 and VC-1
#   Intel or AMD drop-in (20-gpu.conf with /dev/dri)   ->  nothing yet: that path is verified as it is, so it is left alone until it is tested the same way
# It NEVER overrides a choice: if the setting is not "none" it says so and leaves it alone. It keeps a copy of the file (encoding.xml.before-dominara)
# and restarts Jellyfin once, only when it changed something. Needs Jellyfin to have started once (that is when it writes its settings file).
set -euo pipefail
dry=0; [ "${1:-}" = "--dry-run" ] && dry=1
D="${HS_UNIT_DIR:-$HOME/.config/containers/systemd}/jellyfin.container.d/20-gpu.conf"
X="${HS_JELLYFIN_ENCODING:-$HOME/homeserver/jellyfin/config/config/encoding.xml}"
say() { printf '  %s\n' "$*"; }
[ -e "$D" ] || { say "Jellyfin has no GPU device (no 20-gpu.conf), so hardware acceleration stays off."; exit 0; }
if grep -q '^AddDevice=nvidia.com/gpu' "$D"; then kind=nvenc; codecs="h264 hevc mpeg2video vc1 vp9 av1"
elif grep -q '^AddDevice=/dev/dri' "$D"; then say "Intel/AMD graphics: Jellyfin's acceleration setting is left as it is (switch it on in Jellyfin: Dashboard > Playback > Transcoding > VAAPI). Only NVIDIA is set up for you so far."; exit 0
else say "20-gpu.conf is not one of the known GPU files: nothing to do."; exit 0; fi
[ -e "$X" ] || { say "Jellyfin has not written its settings yet ($X). Open Jellyfin once, then run:  scripts/jellyfin-hwaccel.sh"; exit 0; }
cur="$(sed -n 's:.*<HardwareAccelerationType>\(.*\)</HardwareAccelerationType>.*:\1:p' "$X" | head -1)"
if [ "$cur" != none ]; then say "Jellyfin's hardware acceleration is already set to \"${cur:-unknown}\": left as you have it."; exit 0; fi
if [ "$dry" = 1 ]; then say "would set Jellyfin's hardware acceleration to $kind, with decoding of: $codecs"; exit 0; fi
cp -p "$X" "$X.before-dominara"
python3 -I - "$X" "$kind" "$codecs" <<'PY'
import re, sys
path, kind, codecs = sys.argv[1], sys.argv[2], sys.argv[3].split()
s = open(path, encoding="utf-8").read()
s = re.sub(r"<HardwareAccelerationType>[^<]*</HardwareAccelerationType>", "<HardwareAccelerationType>%s</HardwareAccelerationType>" % kind, s, count=1)
items = "\n".join("    <string>%s</string>" % c for c in codecs)
block = "<HardwareDecodingCodecs>\n%s\n  </HardwareDecodingCodecs>" % items
if re.search(r"<HardwareDecodingCodecs\s*/>", s): s = re.sub(r"<HardwareDecodingCodecs\s*/>", block, s, count=1)
else: s = re.sub(r"<HardwareDecodingCodecs>.*?</HardwareDecodingCodecs>", block, s, count=1, flags=re.S)
if "<EnableHardwareEncoding>" in s: s = re.sub(r"<EnableHardwareEncoding>[^<]*</EnableHardwareEncoding>", "<EnableHardwareEncoding>true</EnableHardwareEncoding>", s, count=1)
open(path, "w", encoding="utf-8").write(s)
PY
say "Jellyfin's hardware acceleration is now $kind (decoding: $codecs). A copy of the old file: $X.before-dominara"
systemctl --user restart jellyfin.service 2>/dev/null && say "Jellyfin was restarted to pick it up." || say "Restart Jellyfin to pick it up:  systemctl --user restart jellyfin"
