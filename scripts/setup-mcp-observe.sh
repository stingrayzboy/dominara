#!/usr/bin/env bash
# Set up the optional Python environment for the local read-only MCP adapter.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
module_dir="$HOME/homelab/mcp"
target="$module_dir/venv"
module_marker="$module_dir/.dominara-mcp-module"
# shellcheck source=../lib/brand.sh
. "$here/../lib/brand.sh"; hs_brand_load || exit 1
dry=0
while [ $# -gt 0 ]; do
  case "$1" in
    --yes) : ;; # module.sh has already received the owner's install confirmation
    --dry-run) dry=1 ;;
    -h|--help) echo "Usage: scripts/setup-mcp-observe.sh [--dry-run] [--yes]"; exit 0 ;;
    *) echo "setup-mcp-observe: unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

command -v python3 >/dev/null 2>&1 || { echo "setup-mcp-observe: python3 is required." >&2; exit 1; }
python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)' || {
  echo "setup-mcp-observe: Python 3.11 or newer is required." >&2; exit 1;
}
[[ "$target" = /* && "$target" != / && "$target" != "$HOME" ]] || {
  echo "setup-mcp-observe: refusing an unsafe environment path." >&2; exit 1;
}
[ ! -L "$HOME/homelab" ] && [ ! -L "$module_dir" ] || {
  echo "setup-mcp-observe: refusing a symlink in the MCP module path." >&2; exit 1;
}
[ ! -L "$target" ] || { echo "setup-mcp-observe: refusing a symlink at $target." >&2; exit 1; }
marker="$target/.dominara-mcp-observe"
launcher="$module_dir/launch"
[ ! -L "$module_marker" ] && [ ! -L "$marker" ] && [ ! -L "$launcher" ] || {
  echo "setup-mcp-observe: refusing a symlink in the MCP module files." >&2; exit 1;
}
if [ -e "$target" ] && [ ! -d "$target" ]; then
  echo "setup-mcp-observe: $target is not a directory; leaving it unchanged." >&2
  exit 1
fi
module_owned=0
if [ -f "$module_marker" ] && grep -qxE 'STATE=in-progress|STATE=complete' "$module_marker"; then module_owned=1; fi
if [ -f "$marker" ] && grep -qxE 'STATE=in-progress|STATE=complete' "$marker"; then module_owned=1; fi
if [ -e "$target" ] && [ "$module_owned" = 0 ]; then
  echo "setup-mcp-observe: $target already exists and is not owned by the Dominara MCP module; leaving it unchanged." >&2
  exit 1
fi
if [ -e "$module_dir" ]; then
  [ -d "$module_dir" ] || { echo "setup-mcp-observe: $module_dir is not a directory; leaving it unchanged." >&2; exit 1; }
  for entry in "$module_dir"/* "$module_dir"/.[!.]* "$module_dir"/..?*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    case "$entry" in "$target"|"$module_marker") continue ;; esac
    if [ "$module_owned" = 0 ]; then
      echo "setup-mcp-observe: $module_dir contains files not owned by the MCP module; leaving them unchanged." >&2
      exit 1
    fi
  done
  if [ -e "$module_marker" ] && { [ ! -f "$module_marker" ] || ! grep -qxE 'STATE=in-progress|STATE=complete' "$module_marker"; }; then
    echo "setup-mcp-observe: refusing the unrecognized marker at $module_marker." >&2
    exit 1
  fi
fi

echo "Optional MCP OBSERVE setup"
echo "  Environment: $target"
echo "  Dependency:  $(sed -n 's/^mcp==//p' "$here/requirements-mcp.txt")"
echo "  Client launcher: $here/mcp-observe-launch.sh"
echo "  The launcher uses a transient scope (512 MiB RAM, no swap, one CPU, 32 tasks)."
echo "  This installs the MCP module's private Python environment; it starts no service and opens no port."
[ "$dry" = 0 ] || { echo "(dry run: nothing was changed)"; exit 0; }

probe_root="$(mktemp -d "${TMPDIR:-/tmp}/dominara-mcp-venv-check.XXXXXX")"
trap 'rm -rf -- "$probe_root"' EXIT
if ! python3 -m venv "$probe_root/venv" >/dev/null 2>&1; then
  python_venv_package="$(python3 -c 'import sys; print("python%d.%d-venv" % sys.version_info[:2])')"
  echo "setup-mcp-observe: Python venv support (ensurepip) is missing." >&2
  if ! command -v apt-get >/dev/null 2>&1 || ! command -v sudo >/dev/null 2>&1; then
    echo "Install the matching package with: sudo apt install $python_venv_package" >&2
    echo "Then rerun dominara add mcp. No changes were made to the MCP environment." >&2
    exit 1
  fi
  if [ ! -t 0 ] || [ ! -t 1 ]; then
    echo "setup-mcp-observe: cannot request system package installation without an interactive terminal." >&2
    echo "Install it with: sudo apt install $python_venv_package" >&2
    echo "Then rerun dominara add mcp. No changes were made to the MCP environment." >&2
    exit 1
  fi
  printf 'Install Python venv support package %s with sudo apt-get? [y/N] ' "$python_venv_package"
  IFS= read -r install_venv || install_venv=""
  case "$install_venv" in
    y|Y|yes|YES) ;;
    *) echo "MCP OBSERVE setup stopped; no system package or MCP environment was changed."; exit 1 ;;
  esac
  if ! sudo apt-get install -y "$python_venv_package"; then
    echo "setup-mcp-observe: package installation failed. No MCP environment was changed." >&2
    exit 1
  fi
  rm -rf -- "$probe_root/venv"
  if ! python3 -m venv "$probe_root/venv" >/dev/null 2>&1; then
    echo "setup-mcp-observe: Python venv support is still unavailable after installing $python_venv_package." >&2
    echo "No changes were made to the MCP environment." >&2
    exit 1
  fi
fi
rm -rf -- "$probe_root"
trap - EXIT

mkdir -p "$(dirname "$target")"
chmod 700 "$module_dir"
if [ ! -f "$module_marker" ]; then printf 'STATE=in-progress\n' > "$module_marker"; fi
if [ ! -e "$target" ]; then
  mkdir -m 700 "$target"
  printf 'STATE=in-progress\n' > "$marker"
fi
chmod 700 "$target"
python3 -m venv "$target"
"$target/bin/python" -m pip install --disable-pip-version-check --requirement "$here/requirements-mcp.txt"
printf 'STATE=complete\n' > "$marker"
mkdir -p "$module_dir"
{
  printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail'
  printf 'command_link=%q\n' "$HOME/.local/bin/$HS_BRAND_COMMAND"
  printf 'brand_command=%q\n' "$HS_BRAND_COMMAND"
  cat <<'SH'
command_script=""
if [ -e "$command_link" ] || [ -L "$command_link" ]; then
  command_script="$(readlink -f -- "$command_link" 2>/dev/null || true)"
else
  command_script="$(command -v "$brand_command" 2>/dev/null || true)"
  [ -z "$command_script" ] || command_script="$(readlink -f -- "$command_script" 2>/dev/null || true)"
fi
[ -n "$command_script" ] || { echo "MCP launch: cannot find the Dominara command. Install it with scripts/install-command.sh first." >&2; exit 1; }
repo="$(cd "$(dirname "$command_script")/.." && pwd)"
[ -x "$repo/scripts/mcp-observe-launch.sh" ] || { echo "MCP launch: the active Dominara install has no MCP launcher. Update Dominara and run dominara add mcp again." >&2; exit 1; }
exec "$repo/scripts/mcp-observe-launch.sh" "$@"
SH
} > "$launcher"
chmod 700 "$launcher"
printf 'STATE=complete\n' > "$module_marker"
echo "MCP OBSERVE is ready. See docs/MCP_OBSERVE.md to connect a compatible MCP client."
