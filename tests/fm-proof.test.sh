#!/usr/bin/env bash
# Behavior tests for bin/fm-proof.sh, the visible-proof check firstmate runs on
# a ship's ready report before it presents or lands the work, and for the proof
# line contract bin/fm-proof-lib.sh owns. Every case drives the real command
# against a throwaway home whose task folder sits where bin/fm-task-data-lib.sh
# puts it.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-proof)
SUBJECT="$ROOT/bin/fm-proof.sh"
OUT=
ERR=
RC=

# make_task <home> <id> [kind]: a ship task record with an empty status log and
# its private data folder under data/Proj/<id>/. Prints the folder.
make_task() {
  local home=$1 id=$2 kind=${3:-ship}
  mkdir -p "$home/state" "$home/data/Proj/$id"
  fm_write_meta "$home/state/$id.meta" "kind=$kind" "mode=no-mistakes" "project=$home/project"
  : > "$home/state/$id.status"
  printf '%s\n' "$home/data/Proj/$id"
}

# capture <path>: a non-empty stand-in for a screenshot or recording.
capture() {
  mkdir -p "${1%/*}"
  printf 'captured pixels\n' > "$1"
}

status_line() {  # <home> <id> <line>
  printf '%s\n' "$3" >> "$1/state/$2.status"
}

# run_proof <home> <args...>: run the real command; sets OUT, ERR, and RC.
run_proof() {
  local home=$1
  shift
  OUT=$(FM_HOME="$home" "$SUBJECT" "$@" 2>"$TMP_ROOT/stderr")
  RC=$?
  ERR=$(cat "$TMP_ROOT/stderr")
}

test_visual_proof_prints_files_then_urls() {
  local home="$TMP_ROOT/visual" dir expected
  dir=$(make_task "$home" vis)
  capture "$dir/before.png"
  capture "$dir/shots/after.MOV"
  status_line "$home" vis "working [at=1]: setup done"
  status_line "$home" vis "note [at=2]: proof: $dir/before.png https://github.com/user-attachments/assets/abc $dir/shots/after.MOV"
  status_line "$home" vis "done [at=3]: PR https://github.com/o/r/pull/7 checks green"
  run_proof "$home" vis
  expect_code 0 "$RC" "visual proof inside the task folder must pass (stderr: $ERR)"
  expected="proof=visual
file=$dir/before.png
file=$dir/shots/after.MOV
url=https://github.com/user-attachments/assets/abc"
  assert_equals "$expected" "$OUT" "visual proof output"
  pass "visual proof: files in the task folder pass, any-case extensions and subfolders included, files print before published URLs"
}

test_none_needs_a_reason() {
  local home="$TMP_ROOT/none"
  make_task "$home" nop >/dev/null
  status_line "$home" nop "note [at=1]: proof: none - pure tooling, no screen changes"
  run_proof "$home" nop
  expect_code 0 "$RC" "none with a reason must pass (stderr: $ERR)"
  assert_equals "proof=none
reason=pure tooling, no screen changes" "$OUT" "none output"

  status_line "$home" nop "note [at=2]: proof: none"
  run_proof "$home" nop
  expect_code 1 "$RC" "a bare none must be refused"
  assert_contains "$ERR" "without saying why" "bare none refusal reason"

  status_line "$home" nop "note [at=3]: proof: none -   "
  run_proof "$home" nop
  expect_code 1 "$RC" "none with an empty reason must be refused"
  pass "none: passes with a reason, refused bare or with an empty reason"
}

test_missing_declaration_is_refused() {
  local home="$TMP_ROOT/missing" dir
  dir=$(make_task "$home" mis)
  capture "$dir/after.png"
  status_line "$home" mis "done [at=1]: PR https://github.com/o/r/pull/1 checks green proof: $dir/after.png"
  status_line "$home" mis "working [at=2]: still going; proof: $dir/after.png"
  run_proof "$home" mis
  expect_code 1 "$RC" "a ready report with no proof note must be refused"
  assert_contains "$ERR" "declares no visible proof" "missing proof refusal"
  pass "missing proof: a proof token in a done or working line is not a declaration"
}

test_newest_declaration_wins() {
  local home="$TMP_ROOT/newest" dir
  dir=$(make_task "$home" new)
  capture "$dir/after.png"
  status_line "$home" new "note [at=1]: proof: none - thought it was backend only"
  status_line "$home" new "note [at=2]: proof: $dir/after.png"
  run_proof "$home" new
  expect_code 0 "$RC" "the newest declaration must decide (stderr: $ERR)"
  assert_equals "proof=visual
file=$dir/after.png" "$OUT" "newest declaration output"
  status_line "$home" new "note [at=3]: proof: $dir/gone.png"
  run_proof "$home" new
  expect_code 1 "$RC" "a newer broken declaration must not fall back to an older good one"
  pass "newest declaration wins, in both directions"
}

test_bad_files_are_refused() {
  local home="$TMP_ROOT/bad" dir outside
  dir=$(make_task "$home" bad)
  outside="$TMP_ROOT/outside"
  mkdir -p "$outside"
  capture "$outside/elsewhere.png"
  capture "$dir/notes.txt"
  : > "$dir/empty.png"
  ln -s "$outside/elsewhere.png" "$dir/link.png"
  ln -s "$outside" "$dir/linked-dir"
  capture "$dir/a.png"

  status_line "$home" bad "note [at=1]: proof: $dir/absent.png"
  run_proof "$home" bad
  expect_code 1 "$RC" "a missing file must be refused"
  assert_contains "$ERR" "$dir/absent.png is missing, empty, or unreadable" "missing file reason"

  status_line "$home" bad "note [at=2]: proof: $dir/empty.png"
  run_proof "$home" bad
  expect_code 1 "$RC" "an empty file must be refused"

  status_line "$home" bad "note [at=3]: proof: $dir/notes.txt"
  run_proof "$home" bad
  expect_code 1 "$RC" "a non-media file must be refused"
  assert_contains "$ERR" "is not a screenshot or recording" "non-media reason"

  status_line "$home" bad "note [at=4]: proof: $outside/elsewhere.png"
  run_proof "$home" bad
  expect_code 1 "$RC" "a capture outside the task folder must be refused"
  assert_contains "$ERR" "outside the task folder" "outside reason"

  status_line "$home" bad "note [at=5]: proof: $dir/link.png"
  run_proof "$home" bad
  expect_code 1 "$RC" "a linked capture must be refused"
  assert_contains "$ERR" "is a link" "link reason"

  status_line "$home" bad "note [at=6]: proof: $dir/linked-dir/elsewhere.png"
  run_proof "$home" bad
  expect_code 1 "$RC" "a capture reached through a linked folder must be refused"
  assert_contains "$ERR" "outside the task folder" "linked folder reason"

  status_line "$home" bad "note [at=7]: proof: after.png"
  run_proof "$home" bad
  expect_code 1 "$RC" "a relative path must be refused"
  assert_contains "$ERR" "neither an absolute file path nor an https URL" "relative path reason"

  status_line "$home" bad "note [at=8]: proof: $dir/a.png http://example.test/a.png"
  run_proof "$home" bad
  expect_code 1 "$RC" "a plain http URL must be refused"

  # A glob stays one literal ref: $dir/*.png would otherwise expand to a.png.
  status_line "$home" bad "note [at=9]: proof: $dir/*.png"
  run_proof "$home" bad
  expect_code 1 "$RC" "a glob ref must not expand into a real capture"
  pass "bad refs: missing, empty, non-media, outside, linked, relative, http, and glob refs are refused"
}

test_urls_alone_are_not_proof() {
  local home="$TMP_ROOT/urls"
  make_task "$home" url >/dev/null
  status_line "$home" url "note [at=1]: proof: https://github.com/user-attachments/assets/abc"
  run_proof "$home" url
  expect_code 1 "$RC" "a published URL with no private capture must be refused"
  assert_contains "$ERR" "names no screenshot or recording file" "url-only reason"
  pass "published URLs only add to a capture kept in the task folder"
}

test_only_ship_tasks_carry_proof() {
  local home="$TMP_ROOT/kinds"
  make_task "$home" sco scout >/dev/null
  status_line "$home" sco "note [at=1]: proof: none - a report, not a change"
  run_proof "$home" sco
  expect_code 1 "$RC" "a scout must be refused"
  assert_contains "$ERR" "is a scout, not a ship" "scout reason"
  make_task "$home" mate secondmate >/dev/null
  status_line "$home" mate "note [at=1]: proof: none - a persistent home"
  run_proof "$home" mate
  expect_code 1 "$RC" "a secondmate must be refused"
  assert_contains "$ERR" "is a secondmate, not a ship" "secondmate reason"
  pass "a scout or secondmate record is refused"
}

test_usage_and_missing_records() {
  local home="$TMP_ROOT/usage"
  mkdir -p "$home/state" "$home/data"
  run_proof "$home"
  expect_code 2 "$RC" "no arguments is usage"
  run_proof "$home" a b
  expect_code 2 "$RC" "two arguments is usage"
  run_proof "$home" '../escape'
  expect_code 2 "$RC" "an invalid task id is usage"
  run_proof "$home" --help
  expect_code 0 "$RC" "--help exits 0"
  run_proof "$home" ghost
  expect_code 1 "$RC" "a task with no status log is refused"
  assert_contains "$ERR" "no status log" "missing status reason"

  # A visual declaration for a task whose data folder is gone cannot be checked.
  fm_write_meta "$home/state/lost.meta" "kind=ship"
  printf '%s\n' "note [at=1]: proof: $home/data/Proj/lost/after.png" > "$home/state/lost.status"
  run_proof "$home" lost
  expect_code 1 "$RC" "a visual declaration with no task folder is refused"
  assert_contains "$ERR" "task folder" "missing folder reason"
  pass "usage errors exit 2; missing status logs and task folders are refused"
}

test_proof_check_is_read_only() {
  local home="$TMP_ROOT/readonly" dir before after
  dir=$(make_task "$home" ro)
  capture "$dir/after.png"
  status_line "$home" ro "note [at=1]: proof: $dir/after.png"
  before=$(find "$home" -print0 | xargs -0 ls -ld | sort; cat "$home/state/ro.status" "$home/state/ro.meta")
  run_proof "$home" ro
  expect_code 0 "$RC" "read-only check must pass (stderr: $ERR)"
  after=$(find "$home" -print0 | xargs -0 ls -ld | sort; cat "$home/state/ro.status" "$home/state/ro.meta")
  assert_equals "$before" "$after" "the proof check changed the home"
  pass "the proof check writes nothing"
}

fm_test_run \
  test_visual_proof_prints_files_then_urls \
  test_none_needs_a_reason \
  test_missing_declaration_is_refused \
  test_newest_declaration_wins \
  test_bad_files_are_refused \
  test_urls_alone_are_not_proof \
  test_only_ship_tasks_carry_proof \
  test_usage_and_missing_records \
  test_proof_check_is_read_only
