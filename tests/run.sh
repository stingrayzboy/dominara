#!/usr/bin/env bash
# Run every test file (or the ones named) and print a summary. Exit 0 only if nothing failed.
#   tests/run.sh                 everything
#   tests/run.sh secrets backup  only tests/secrets.test.sh and tests/backup.test.sh
#   tests/run.sh -v ...          also print each test's output (default: only for failures)
#   tests/run.sh -j 4 ...        run up to 4 test files at the same time (each test has its own sandbox, so they do not touch each other); the output is the same, in the same order
#   tests/run.sh --timing ...    report file times and individual tests taking at least two seconds
#   tests/run.sh --coverage ...  also trace the scripts under test and print an approximate per-script line coverage (see tests/coverage.sh)
# Plain Bash, no packages. Most tests need Linux (the scripts use GNU tools and systemd); on another system those tests say SKIP.
set -u
here="$(cd "$(dirname "$0")" && pwd)"; verbose=0; jobs=1; timing=0
cov=0; covlines=""
while [ $# -gt 0 ]; do case "$1" in -v) verbose=1; shift;; -j) jobs="${2:-}"; case "$jobs" in ''|*[!0-9]*|0) echo "-j needs a number of at least 1" >&2; exit 2 ;; esac; shift 2;; --coverage) cov=1; shift;; --coverage-lines) cov=1; covlines="--lines"; shift;; --timing) timing=1; shift;; *) break;; esac; done
if [ "$cov" = 1 ]; then HS_COV_DIR="$(mktemp -d "${TMPDIR:-/tmp}/hs-cov.XXXXXX")"; export HS_COV_DIR BASH_ENV="$here/cov-init.sh"
  # The Kodi scripts are /bin/sh (dash), which cannot write a trace file; while measuring, "sh" means bash (they are checked as POSIX sh by shellcheck in the static tests).
  mkdir -p "$HS_COV_DIR/shim"; printf '#!/bin/bash\nexec /bin/bash "$@"\n' > "$HS_COV_DIR/shim/sh"; chmod +x "$HS_COV_DIR/shim/sh"; PATH="$HS_COV_DIR/shim:$PATH"; export PATH
fi
if [ "$timing" = 1 ]; then HS_TEST_TIMING=1; export HS_TEST_TIMING; else unset HS_TEST_TIMING; fi
unset HS_TEST_EVIDENCE
if [ $# -gt 0 ]; then files=(); for n in "$@"; do files+=("$here/$n.test.sh"); done
else
  files=("$here"/*.test.sh)
  HS_TEST_EVIDENCE="$(mktemp -d "${TMPDIR:-/tmp}/hs-evidence.XXXXXX")" || exit 1
  export HS_TEST_EVIDENCE
  trap 'rm -rf -- "$HS_TEST_EVIDENCE"' EXIT
fi
tp=0; tf=0; ts=0; bad=()
for f in "${files[@]}"; do [ -f "$f" ] || { echo "no such test file: $f" >&2; exit 2; }; done
# several at once: every file runs in the background pool and writes its output and exit code to a folder; the report below reads them back in the usual order.
# (Coverage tracing stays one at a time.)
par=""; [ "$cov" = 0 ] && [ "$jobs" -gt 1 ] && par="$(mktemp -d "${TMPDIR:-/tmp}/hs-par.XXXXXX")"
if [ -n "$par" ]; then
  printf '%s\n' "${files[@]}" | xargs -P "$jobs" -I{} bash -c 'o="$1/$(basename "$2" .test.sh)"; start=$SECONDS; bash "$2" > "$o.out" 2>&1; rc=$?; echo "$rc" > "$o.rc"; echo "$((SECONDS-start))" > "$o.sec"' _ "$par" {}
fi
for f in "${files[@]}"; do
  printf '== %s\n' "$(basename "$f" .test.sh)"
  if [ -n "$par" ]; then n="$par/$(basename "$f" .test.sh)"; out="$(cat "$n.out" 2>/dev/null)"; rc="$(cat "$n.rc" 2>/dev/null)"; rc="${rc:-1}"; elapsed="$(cat "$n.sec" 2>/dev/null)"; else start=$SECONDS; out="$(bash "$f" 2>&1)"; rc=$?; elapsed=$((SECONDS-start)); fi
  [ "$timing" = 0 ] || echo "  file time: ${elapsed:-unknown}s"
  res="$(printf '%s\n' "$out" | grep '^RESULT ' | tail -1)"
  if [ "$verbose" = 1 ] || [ "$rc" != 0 ]; then printf '%s\n' "$out" | grep -v '^RESULT '; else printf '%s\n' "$out" | grep -E '^  - |FAIL|SKIP|function time' | { [ "$timing" = 1 ] && cat || grep -c '^  - ' | sed 's/^/  /;s/$/ tests/'; }; fi
  if [ -z "$res" ]; then echo "  !! $(basename "$f") did not finish (no RESULT line)"; tf=$((tf+1)); bad+=("$(basename "$f")"); continue; fi
  set -- $res; tp=$((tp+$2)); tf=$((tf+$3)); ts=$((ts+$4)); [ "$3" = 0 ] || bad+=("$(basename "$f" .test.sh)")
done
if [ -n "${HS_TEST_EVIDENCE:-}" ]; then
  if ! python3 -I "$here/check-evidence.py" "$here/../docs/contracts/safety.md" "$HS_TEST_EVIDENCE"; then
    tf=$((tf+1)); bad+=("safety contract")
  fi
fi
echo; echo "passed $tp, failed $tf, skipped $ts"
if [ "$cov" = 1 ]; then
  unset BASH_ENV; echo; echo "== line coverage (approximate)"
  bash "$here/coverage.sh" "$HS_COV_DIR" $covlines || true
  # the traces are hundreds of megabytes: they go once reported (HS_KEEP_COV=1 keeps them in $HS_COV_DIR to look at)
  if [ "${HS_KEEP_COV:-0}" = 1 ]; then echo "(traces kept in $HS_COV_DIR)"; else rm -rf "$HS_COV_DIR"; fi
fi
[ -z "$par" ] || rm -rf "$par"
[ "$tf" = 0 ] || { echo "failing files: ${bad[*]}"; exit 1; }
