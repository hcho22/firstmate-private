#!/usr/bin/env bash
# Behavior tests for bin/fm-corrections.sh through its public commands: a
# correction is recorded only under a class the record knows or one created
# with --new and a summary, and the refusal lists the known classes; a class
# turns due on its second correction, across projects or tasks, and `record`
# says so while `due` lists it; one task's correction counts once per class;
# `enforce` and `waive` resolve a class with the latest winning, and a later
# correction against a resolved class prints a recurred line naming the filed
# check or the waiver; `history` replays a class; concurrent writers each land;
# bad usage is refused; and the record never lands on a path a git work tree
# tracks.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

command -v jq >/dev/null 2>&1 || { echo "skip: jq not found"; exit 0; }

fm_git_identity
CORRECTIONS="$ROOT/bin/fm-corrections.sh"
TMP_ROOT=$(fm_test_tmproot fm-corrections)

make_home() {  # <name>
  local home="$TMP_ROOT/$1"
  mkdir -p "$home/data" "$home/state" "$home/config"
  printf '%s\n' "$home"
}

corr() {  # <home> <command args...>
  local home=$1
  shift
  FM_HOME="$home" FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    bash "$CORRECTIONS" "$@"
}

# One class's status column from `classes`.
class_status() {  # <home> <class>
  corr "$1" classes | awk -F '\t' -v c="$2" '$1 == c { print $3 }'
}

test_classes_must_be_known_or_new() {
  local home rc out
  home=$(make_home classes)
  rc=0
  corr "$home" record branch-before-edit --project alpha --note "edited main" \
    >/dev/null 2>"$home/err" || rc=$?
  expect_code 1 "$rc" "record accepted a class the record has never seen"
  assert_grep "unknown class: branch-before-edit" "$home/err" "the refusal does not name the class"
  assert_grep "no classes recorded yet" "$home/err" "the refusal does not say no class exists yet"
  assert_absent "$home/data/corrections.jsonl" "a refused record still wrote the record"

  rc=0
  corr "$home" record branch-before-edit --new --project alpha --note n >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "--new was accepted without a summary"

  out=$(corr "$home" record branch-before-edit --new --summary "create the task branch before editing" \
    --project alpha --note "edited main" --task t1) || fail "record --new failed"
  assert_equals "branch-before-edit"$'\t'"1"$'\t'"watching" "$out" "a first correction did not print the watching line"

  rc=0
  corr "$home" record branch-before-edit --new --summary again --project alpha --note n \
    >/dev/null 2>&1 || rc=$?
  expect_code 1 "$rc" "--new was accepted for a class that already exists"

  rc=0
  corr "$home" record branch-before-edit --summary stray --project alpha --note n >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "--summary was accepted without --new"

  rc=0
  corr "$home" record edited-main-again --project beta --note "edited main" >/dev/null 2>"$home/err" || rc=$?
  expect_code 1 "$rc" "record accepted a near-duplicate class without --new"
  assert_grep "branch-before-edit"$'\t'"create the task branch before editing" "$home/err" \
    "the refusal does not list the known class with its summary"
  assert_equals "branch-before-edit"$'\t'"1"$'\t'"watching"$'\t'"create the task branch before editing" \
    "$(corr "$home" classes)" "classes does not list the class with its count, status, and summary"
  pass "a correction lands only under a known class or a new one with a summary, and the refusal lists known classes"
}

test_second_correction_makes_class_due() {
  local home out rc
  home=$(make_home recur)
  corr "$home" record no-cd-prefix --new --summary "commands start with cd" \
    --project alpha --note "cd first" --task t1 >/dev/null || fail "first record failed"
  assert_equals "" "$(corr "$home" due)" "a class with one correction is already due"

  rc=0
  corr "$home" record no-cd-prefix --project alpha --note "same task again" --task t1 \
    >/dev/null 2>"$home/err" || rc=$?
  expect_code 1 "$rc" "a second correction for the same task and class was counted"
  assert_grep "already has a correction recorded for task t1" "$home/err" "the duplicate refusal does not say why"
  assert_equals "watching" "$(class_status "$home" no-cd-prefix)" "a refused duplicate changed the class status"

  out=$(corr "$home" record no-cd-prefix --project beta --note "beta worker did it too" --task t2) \
    || fail "second record failed"
  assert_contains "$out" "no-cd-prefix"$'\t'"2"$'\t'"due" "the recurring correction did not print the due status"
  assert_contains "$out" "due: no-cd-prefix recurred (2 corrections from alpha, beta)" \
    "the recurring correction did not print the due line naming its projects"
  assert_equals "no-cd-prefix"$'\t'"2"$'\t'"alpha,beta"$'\t'"commands start with cd" "$(corr "$home" due)" \
    "due does not list the recurring class"

  out=$(corr "$home" record no-cd-prefix --project beta --note "no task") || fail "taskless record failed"
  assert_contains "$out" "due: no-cd-prefix recurred (3 corrections from alpha, beta)" \
    "a further correction on an unresolved class does not keep it due"
  out=$(corr "$home" record no-cd-prefix --project beta --note "no task again") || fail "second taskless record failed"
  assert_contains "$out" "no-cd-prefix"$'\t'"4" "a correction without a task was not counted every time"
  pass "a class turns due on its second correction and one task's correction counts once"
}

test_enforce_and_waive_resolve_with_latest_winning() {
  local home out rc
  home=$(make_home resolve)
  corr "$home" record skip-lint --new --summary "ran no lint before done" --project alpha --note a --task t1 >/dev/null \
    || fail "first record failed"
  corr "$home" record skip-lint --project alpha --note b --task t2 >/dev/null || fail "second record failed"

  rc=0
  corr "$home" enforce skip-lint >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "enforce was accepted without a backlog item"
  rc=0
  corr "$home" enforce never-seen --task check-1 >/dev/null 2>&1 || rc=$?
  expect_code 1 "$rc" "enforce was accepted for an unknown class"

  out=$(corr "$home" enforce skip-lint --task lint-check) || fail "enforce failed"
  assert_equals "skip-lint"$'\t'"2"$'\t'"check-filed" "$out" "enforce did not print the check-filed line"
  assert_equals "" "$(corr "$home" due)" "an enforced class is still due"

  out=$(corr "$home" record skip-lint --project gamma --note c --task t3) || fail "third record failed"
  assert_contains "$out" "recurred: skip-lint already has a check filed as lint-check" \
    "a correction after enforce does not name the filed check"
  assert_not_contains "$out" "due:" "a correction after enforce made the class due again"

  rc=0
  corr "$home" waive skip-lint >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "waive was accepted without a reason"
  out=$(corr "$home" waive skip-lint --reason "no tool sees it") || fail "waive failed"
  assert_equals "skip-lint"$'\t'"3"$'\t'"note-only" "$out" "waive did not print the note-only line"
  out=$(corr "$home" record skip-lint --project gamma --note d --task t4) || fail "fourth record failed"
  assert_contains "$out" "recurred: skip-lint was waived as note-only (no tool sees it)" \
    "a correction after waive does not name the waiver reason"

  corr "$home" enforce skip-lint --task lint-check-2 >/dev/null || fail "re-enforce failed"
  assert_equals "check-filed" "$(class_status "$home" skip-lint)" "the latest resolution did not win"

  corr "$home" record taste-call --new --summary "a judgment call" --project alpha --note e --task t5 >/dev/null \
    || fail "taste record failed"
  corr "$home" waive taste-call --reason "judgment only" >/dev/null || fail "early waive failed"
  out=$(corr "$home" record taste-call --project beta --note f --task t6) || fail "second taste record failed"
  assert_not_contains "$out" "due:" "a class waived before it recurred still turned due"
  assert_equals "" "$(corr "$home" due)" "due lists a resolved class"
  pass "enforce and waive resolve a class, the latest wins, and later corrections print a recurred line"
}

test_history_replays_a_class() {
  local home out
  home=$(make_home history)
  corr "$home" record wrong-base --new --summary "branched from a stale base" --project alpha --note "old base" --task t1 \
    >/dev/null || fail "record failed"
  corr "$home" record wrong-base --project beta --note "old base again" >/dev/null || fail "second record failed"
  corr "$home" enforce wrong-base --task base-check >/dev/null || fail "enforce failed"
  out=$(corr "$home" history wrong-base | cut -f2-) || fail "history failed"
  assert_equals "class"$'\t'"-"$'\t'"-"$'\t'"branched from a stale base"$'\n'"correction"$'\t'"alpha"$'\t'"t1"$'\t'"old base"$'\n'"correction"$'\t'"beta"$'\t'"-"$'\t'"old base again"$'\n'"enforce"$'\t'"-"$'\t'"base-check"$'\t'"-" \
    "$out" "history does not replay the class's events in order"
  pass "history replays a class's events in order"
}

test_concurrent_writers_each_land() {
  local home i pids='' pid
  home=$(make_home concurrent)
  corr "$home" record race-class --new --summary "a raced class" --project alpha --note seed --task t0 >/dev/null \
    || fail "seed record failed"
  for i in 1 2 3 4 5 6; do
    corr "$home" record race-class --project alpha --note "writer $i" --task "t$i" >/dev/null &
    pids="$pids $!"
  done
  for pid in $pids; do
    wait "$pid" || fail "a concurrent record failed"
  done
  assert_equals "7" "$(corr "$home" classes | cut -f2)" "concurrent records did not all land"
  assert_equals "7" "$(jq -s '[.[] | select(.event == "correction")] | length' "$home/data/corrections.jsonl")" \
    "the record does not hold one line per concurrent correction"
  pass "concurrent writers each land one correction"
}

test_record_stays_off_tracked_paths() {
  local repo home rc
  repo="$TMP_ROOT/tracked-repo"
  fm_git_init_commit "$repo"
  mkdir -p "$repo/data" "$repo/state"
  rc=0
  FM_HOME="$repo" bash "$CORRECTIONS" record c1 --new --summary s --project p --note n >/dev/null 2>"$repo.err" || rc=$?
  expect_code 1 "$rc" "record wrote into a data directory a git work tree tracks"
  assert_absent "$repo/data/corrections.jsonl" "a refused record still wrote the record"
  assert_grep "not ignored" "$repo.err" "the refusal does not say why"

  home="$TMP_ROOT/ignored-home"
  fm_git_init_commit "$home"
  mkdir -p "$home/data" "$home/state"
  printf 'data/\nstate/\n' > "$home/.gitignore"
  git -C "$home" add .gitignore && git -C "$home" commit -qm ignore
  FM_HOME="$home" bash "$CORRECTIONS" record c1 --new --summary s --project p --note n >/dev/null \
    || fail "record refused an ignored data directory"
  assert_present "$home/data/corrections.jsonl" "record did not write the record"
  assert_equals "" "$(git -C "$home" status --porcelain)" "the record left a tracked or untracked change"
  pass "the record is written only where git ignores it"
}

test_bad_usage_and_read_only_commands() {
  local home rc
  home=$(make_home usage)
  rc=0
  corr "$home" record Bad_Class --new --summary s --project p --note n >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "record accepted a class that is not a slug"
  rc=0
  corr "$home" record good-class --new --summary s --note n >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "record accepted a correction without a project"
  rc=0
  corr "$home" record good-class --new --summary s --project p >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "record accepted a correction without a note"
  rc=0
  corr "$home" history unknown-class >/dev/null 2>&1 || rc=$?
  expect_code 1 "$rc" "history accepted an unknown class"
  rc=0
  corr "$home" nonsense >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "an unknown command was accepted"
  assert_equals "" "$(corr "$home" classes)" "classes printed a class on an empty record"
  assert_equals "" "$(corr "$home" due)" "due printed a class on an empty record"
  assert_contains "$(corr "$home" --help)" "fm-corrections.sh record <class>" "help does not show usage"
  assert_absent "$home/data/corrections.jsonl" "a refused or read-only command wrote the record"
  pass "bad usage is refused and read-only commands write nothing"
}

test_classes_must_be_known_or_new
test_second_correction_makes_class_due
test_enforce_and_waive_resolve_with_latest_winning
test_history_replays_a_class
test_concurrent_writers_each_land
test_record_stays_off_tracked_paths
test_bad_usage_and_read_only_commands
