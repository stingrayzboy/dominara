#!/usr/bin/env bash
# Put the management command on your PATH under the name in brand.conf (today: dominara), as a link in ~/.local/bin. No root needed. Safe to run again.
#   scripts/install-command.sh            make the link (and remove the link of an earlier name)
#   scripts/install-command.sh --remove   take the link away (and the PATH lines it added)
# It also makes sure every new terminal finds the command: if ~/.local/bin is not on the PATH yet, a small marked block is added to ~/.bashrc
# (nothing else in that file is touched, and --remove takes exactly that block out again).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../lib/brand.sh
. "$here/../lib/brand.sh"; hs_brand_load || exit 1
bin="${HS_BIN_DIR:-$HOME/.local/bin}"; link="$bin/$HS_BRAND_COMMAND"; mark="$bin/.${HS_BRAND_COMMAND}.managed"
rc="${HS_BASHRC:-$HOME/.bashrc}"; blk_start="# >>> dominara >>>"; blk_end="# <<< dominara <<<"
# a link made earlier under another name goes (only one this script made: the marker file says so)
for m in "$bin"/.*.managed; do
  [ -f "$m" ] || continue; old="$(basename "$m" .managed)"; old="${old#.}"
  [ "$old" = "$HS_BRAND_COMMAND" ] || { [ -L "$bin/$old" ] && rm -f "$bin/$old" "$m" && echo "Removed the old command: $old"; }
done
if [ "${1:-}" = --remove ]; then
  rm -f "$link" "$mark"; echo "Removed $link"
  if [ -f "$rc" ] && grep -qF "$blk_start" "$rc"; then sed -i.dominara-bak "/$blk_start/,/$blk_end/d" "$rc" && rm -f "$rc.dominara-bak"; echo "Removed the PATH lines this script added to $rc"; fi
  exit 0
fi
[ ! -e "$link" ] || [ -L "$link" ] || { echo "$link exists and is not a link made here: left alone. Nothing was changed." >&2; exit 1; }
mkdir -p "$bin"; ln -sfn "$here/dominara" "$link"; : > "$mark"
echo "The command is now:  $HS_BRAND_COMMAND   ($link)"
# every new terminal should find it: one marked block in ~/.bashrc, added once (Ubuntu's own ~/.profile already does this at login when the folder
# exists, but a terminal that was open before the install does not, and neither do some non-login shells)
if [ "$bin" = "$HOME/.local/bin" ] && ! grep -qF "$blk_start" "$rc" 2>/dev/null; then
  { printf '\n%s\n# added by the dominara installer: puts ~/.local/bin on the PATH (scripts/install-command.sh --remove takes this block out)\n' "$blk_start"
    printf 'case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac\n%s\n' "$blk_end"; } >> "$rc"
  echo "Added ~/.local/bin to the PATH of every new terminal ($rc)."
fi
case ":$PATH:" in *":$bin:"*) ;; *) echo "This terminal does not have it yet: open a new one, or run:  export PATH=\"$bin:\$PATH\"" ;; esac
