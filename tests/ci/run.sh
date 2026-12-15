#!/usr/bin/env bash
set -euo pipefail

tar -xf -
git clone -q --no-checkout source.bundle checkout
cd checkout
git checkout -q --detach HEAD
if [ -s ../changes.patch ]; then
  git apply --index --whitespace=nowarn ../changes.patch
fi
exec bash tests/run.sh "$@"
