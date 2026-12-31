#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

test_history_records_correlated_outcomes_in_order() {
  new_sandbox; mkrepo
  XDG_STATE_HOME="$HOME/state" python3 - "$FAKE/scripts/event-history.py" <<'PY'
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location("event_history", sys.argv[1])
module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
store = module.EventHistory(pathlib.Path.home() / "state/log.jsonl")
run = "a" * 32
for outcome in ("started", "failed", "started", "interrupted", "started", "succeeded"):
    store.append("install", "photos", outcome, run)
events = store.read()
assert [e["outcome"] for e in events] == ["started", "failed", "started", "interrupted", "started", "succeeded"]
assert {e["run_id"] for e in events} == {run}
PY
  assert_rc 0
}

test_history_rejects_secret_canaries_and_keeps_private_permissions() {
  new_sandbox; mkrepo
  XDG_STATE_HOME="$HOME/state" python3 - "$FAKE/scripts/event-history.py" <<'PY'
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location("event_history", sys.argv[1])
module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
path = pathlib.Path.home() / "state/log.jsonl"
store = module.EventHistory(path)
try:
    store.append("install", "synthetic-secret-canary", "failed", "b" * 32)
except module.HistoryError as error:
    assert "synthetic-secret-canary" not in str(error)
else:
    raise AssertionError("secret canary was accepted as a target")
store.append("install", "photos", "succeeded", "b" * 32)
assert path.parent.stat().st_mode & 0o777 == 0o700
assert path.stat().st_mode & 0o777 == 0o600
assert path.with_name(path.name + ".lock").stat().st_mode & 0o777 == 0o600
assert "synthetic-secret-canary" not in path.read_text()
PY
  assert_rc 0
}

test_history_rotation_is_bounded_and_retains_recent_events() {
  new_sandbox; mkrepo
  python3 - "$FAKE/scripts/event-history.py" "$SB/events.jsonl" <<'PY'
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location("event_history", sys.argv[1])
module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
path = pathlib.Path(sys.argv[2]); store = module.EventHistory(path, max_bytes=320, keep_rotated=2)
for n in range(12): store.append("backup", "server", "succeeded", f"{n:032x}")
paths = [path, path.with_name(path.name + ".1"), path.with_name(path.name + ".2")]
present = [p for p in paths if p.exists()]
assert len(present) <= 3
assert all(p.stat().st_size <= 320 for p in present)
events = store.read()
assert events[-1]["run_id"] == f"{11:032x}"
assert len(events) < 12
PY
  assert_rc 0
}

test_history_command_lists_and_filters_without_writing() {
  new_sandbox; mkrepo
  export XDG_STATE_HOME="$HOME/state"
  run bash "$FAKE/scripts/history.sh"
  assert_rc 0; assert_out "No matching events."; assert_no_file "$XDG_STATE_HOME"
  run python3 "$FAKE/scripts/event-history.py" start backup server
  assert_rc 0; run_id="$O"
  run python3 "$FAKE/scripts/event-history.py" finish "$run_id" backup server failed
  assert_rc 0
  run bash "$FAKE/scripts/history.sh" --operation backup --outcome failed
  assert_rc 0; assert_out "backup"; assert_out "failed"; assert_out "$run_id"
  before="$(cat "$XDG_STATE_HOME/dominara/event-history.jsonl")"
  run bash "$FAKE/scripts/history.sh" --target photos
  assert_rc 0; assert_out "No matching events."
  assert_eq "$before" "$(cat "$XDG_STATE_HOME/dominara/event-history.jsonl")" "history query is read-only"
}

test_lifecycle_traps_record_success_and_interruption() {
  new_sandbox; mkrepo
  export XDG_STATE_HOME="$HOME/state"
  run env HS_OP_LOCKED=1 HS_CFG_MACHINE_DIR="$HOME/config" bash -c '. "$1/lib/operation-lock.sh"; hs_op_begin install photos; exit 0' _ "$FAKE"
  assert_rc 0
  run env HS_OP_LOCKED=1 HS_CFG_MACHINE_DIR="$HOME/config" bash -c '. "$1/lib/operation-lock.sh"; hs_op_begin repair media; kill -TERM $$' _ "$FAKE"
  assert_rc 143
  python3 - "$XDG_STATE_HOME/dominara/event-history.jsonl" <<'PY'
import json, sys
events = [json.loads(line) for line in open(sys.argv[1])]
assert [(e["operation"], e["target"], e["outcome"]) for e in events] == [
    ("install", "photos", "started"), ("install", "photos", "succeeded"),
    ("repair", "media", "started"), ("repair", "media", "interrupted"),
]
PY
  assert_rc 0
}

run_tests "$@"
