#!/usr/bin/env bash
# Refresh the managed Dominara release and APT indexes, then show app image changes.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
dry=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1 ;;
    -h|--help) echo 'Refresh Dominara and package indexes, then report app image updates.'; echo 'Usage: dominara update [--dry-run]'; exit 0 ;;
    *) echo "update: unknown option $1 (try --help)" >&2; exit 2 ;;
  esac
  shift
done

if [ "$dry" = 1 ]; then
  echo 'Dry run: release files and package indexes were not refreshed.'
  exec "$repo/scripts/upgrade.sh" --dry-run
fi

[ -f "$repo/.release-version" ] || { echo 'update: this is not a managed Dominara release install; run install.sh first.' >&2; exit 1; }
[ -x "$repo/install.sh" ] || { echo 'update: install.sh is missing.' >&2; exit 1; }
"$repo/install.sh" --no-wizard --dest "$repo"
if command -v apt-get >/dev/null 2>&1; then
  echo 'Refreshing APT package indexes (this does not install packages).'
  sudo apt-get update
fi
exec "$repo/scripts/upgrade.sh" --dry-run
