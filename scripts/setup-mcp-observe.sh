#!/usr/bin/env bash
# Set up the optional Python environment for the local read-only MCP adapter.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
target="${HS_MCP_OBSERVE_ENV:-$HOME/.local/share/dominara-mcp}"
yes=0; dry=0
while [ $# -gt 0 ]; do
  case "$1" in
    --yes) yes=1 ;;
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
[ ! -L "$target" ] || { echo "setup-mcp-observe: refusing a symlink at $target." >&2; exit 1; }
if [ -e "$target" ] && { [ ! -d "$target" ] || [ ! -f "$target/.dominara-mcp-observe" ]; }; then
  echo "setup-mcp-observe: $target already exists and is not a Dominara MCP environment; leaving it unchanged." >&2
  exit 1
fi

echo "Optional MCP OBSERVE setup"
echo "  Environment: $target"
echo "  Dependency:  $(sed -n 's/^mcp==//p' "$here/requirements-mcp.txt")"
echo "  Client launcher: $here/mcp-observe-launch.sh"
echo "  The launcher uses a transient scope (512 MiB RAM, no swap, one CPU, 32 tasks)."
echo "  Setup downloads the pinned Python package; it starts no service and changes no Dominara module."
[ "$dry" = 0 ] || { echo "(dry run: nothing was changed)"; exit 0; }
if [ "$yes" = 0 ]; then
  [ -t 0 ] && [ -t 1 ] || { echo "setup-mcp-observe: run from a terminal or pass --yes after reviewing the plan." >&2; exit 1; }
  printf 'Set up MCP OBSERVE? [y/N] '
  IFS= read -r answer || answer=""
  case "$answer" in y|Y|yes|YES) ;; *) echo "Nothing was changed."; exit 1 ;; esac
fi

probe_root="$(mktemp -d "${TMPDIR:-/tmp}/dominara-mcp-venv-check.XXXXXX")"
trap 'rm -rf -- "$probe_root"' EXIT
if ! python3 -m venv "$probe_root/venv" >/dev/null 2>&1; then
  python_venv_package="$(python3 -c 'import sys; print("python%d.%d-venv" % sys.version_info[:2])')"
  echo "setup-mcp-observe: Python venv support (ensurepip) is missing." >&2
  if ! command -v apt-get >/dev/null 2>&1 || ! command -v sudo >/dev/null 2>&1; then
    echo "Install the matching package with: sudo apt install $python_venv_package" >&2
    echo "Then rerun scripts/setup-mcp-observe.sh. No changes were made to the MCP environment." >&2
    exit 1
  fi
  if [ ! -t 0 ] || [ ! -t 1 ]; then
    echo "setup-mcp-observe: cannot request system package installation without an interactive terminal." >&2
    echo "Install it with: sudo apt install $python_venv_package" >&2
    echo "Then rerun scripts/setup-mcp-observe.sh. No changes were made to the MCP environment." >&2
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
if [ ! -e "$target" ]; then
  mkdir -m 700 "$target"
  printf 'Dominara optional MCP OBSERVE environment\n' > "$target/.dominara-mcp-observe"
fi
python3 -m venv "$target"
"$target/bin/python" -m pip install --disable-pip-version-check --requirement "$here/requirements-mcp.txt"
echo "MCP OBSERVE is ready. See docs/MCP_OBSERVE.md to connect a compatible MCP client."
