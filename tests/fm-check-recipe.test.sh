#!/usr/bin/env bash
# Behavior tests for bin/fm-check-recipe.sh, the owner of a project's saved
# check recipe: where it lives, the brief section that points workers at it,
# and adopting a landed task's proposal. The brief scaffold's use of the
# section is covered in tests/fm-brief.test.sh, and teardown's adoption of a
# landed ship's proposal in tests/fm-teardown.test.sh.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

RECIPE="$ROOT/bin/fm-check-recipe.sh"
TMP_ROOT=$(fm_test_tmproot fm-check-recipe)

# A fresh home whose registry spells one project "Alpha".
make_home() {  # <name>
  local home="$TMP_ROOT/$1"
  mkdir -p "$home/data"
  printf '%s\n' '- Alpha [no-mistakes] - fixture project' > "$home/data/projects.md"
  printf '%s\n' "$home"
}

recipe() {  # <home> <args...>
  local home=$1
  shift
  FM_HOME="$home" "$RECIPE" "$@"
}

write_script() {  # <path> <marker>
  mkdir -p "${1%/*}"
  printf '#!/bin/sh\n# %s\necho %s\n' "$2" "$2" > "$1"
}

test_help_prints_the_contract() {
  local out rc=0
  out=$("$RECIPE" --help 2>&1) || rc=$?
  expect_code 0 "$rc" "--help should succeed"
  assert_contains "$out" "data/<ProjectDir>/check-recipe.sh" "--help did not name where a recipe lives"
  assert_contains "$out" "Format." "--help did not describe the recipe format"
  assert_contains "$out" "Exit codes:" "--help did not reach the end of the contract"
  rc=0
  out=$("$RECIPE" 2>&1) || rc=$?
  expect_code 2 "$rc" "no command is a usage error"
  rc=0
  out=$("$RECIPE" frobnicate 2>&1) || rc=$?
  expect_code 2 "$rc" "an unknown command is a usage error"
  assert_contains "$out" "unknown command" "an unknown command gave no clear refusal"
  pass "fm-check-recipe.sh: --help prints the contract and bad commands are usage errors"
}

test_path_maps_a_project_like_a_new_task() {
  local home out rc=0
  home=$(make_home path-home)
  out=$(recipe "$home" path alpha) || rc=$?
  expect_code 0 "$rc" "path for a registered project should succeed"
  assert_equals "$home/data/Alpha/check-recipe.sh" "$out" \
    "path did not use the registry spelling of the project"
  out=$(recipe "$home" path "$home/projects/Alpha/") || fail "path for a project directory should succeed"
  assert_equals "$home/data/Alpha/check-recipe.sh" "$out" "path did not map a project directory to its folder"
  out=$(FM_DATA_OVERRIDE="$home/data///" "$RECIPE" path Beta) || fail "path for an unregistered project should succeed"
  assert_equals "$home/data/Beta/check-recipe.sh" "$out" "path kept trailing slashes or misnamed an unregistered project"
  [ ! -e "$home/data/Beta" ] || fail "path created a project folder"

  rc=0
  out=$(recipe "$home" path 'not a name!' 2>&1) || rc=$?
  expect_code 1 "$rc" "a project with no usable folder name must be refused"
  assert_contains "$out" "has no usable folder name" "the unusable-name refusal was unclear"
  assert_not_contains "$out" "filing under" "path leaked the task-placement warning"
  rc=0
  out=$(recipe "$home" path 2>&1) || rc=$?
  expect_code 2 "$rc" "path without a project is a usage error"
  pass "fm-check-recipe.sh: path maps a project to its folder's recipe without creating anything"
}

test_brief_section_names_the_recipe_and_the_proposal() {
  local home task_dir out q_recipe q_proposal
  home=$(make_home "section home")
  task_dir="$home/data/Alpha/task-a1"
  mkdir -p "$task_dir"
  q_recipe="'$home/data/Alpha/check-recipe.sh'"
  q_proposal="'$task_dir/check-recipe.sh'"

  out=$(recipe "$home" brief-section "$task_dir/") || fail "brief-section should succeed"
  assert_contains "$out" "# Check recipe" "the section has no heading"
  assert_contains "$out" "This project has no saved check recipe yet; its path is \`$q_recipe\`" \
    "an absent recipe was not named with its path"
  assert_not_contains "$out" "This project has a saved check recipe" "an absent recipe was described as saved"
  assert_contains "$out" "save the steps that worked as that file before you report done" \
    "the worker was not told to save the steps that worked"
  assert_contains "$out" "If the recipe is broken or incomplete for the code you started from, fix that file as part of this task." \
    "the worker was not told to fix a broken recipe"
  assert_contains "$out" "write the version your change needs to \`$q_proposal\` instead" \
    "the worker was not told where a change-specific recipe goes"
  assert_contains "$out" "\`'$ROOT/bin/fm-check-recipe.sh' --help\`" "the section did not point at the format owner"

  write_script "$home/data/Alpha/check-recipe.sh" launch
  out=$(recipe "$home" brief-section "$task_dir") || fail "brief-section with a saved recipe should succeed"
  assert_contains "$out" "This project has a saved check recipe: \`$q_recipe\`." "a saved recipe was not named"
  assert_contains "$out" "When you launch or check the app, use it instead of working those steps out again." \
    "the worker was not told to reuse the saved recipe"
  assert_not_contains "$out" "no saved check recipe yet" "a saved recipe was described as absent"
  pass "fm-check-recipe.sh: brief-section names the recipe, its state, and the proposal path"
}

test_brief_section_is_empty_without_a_project() {
  local home out rc=0
  home=$(make_home no-project-home)
  mkdir -p "$home/data/_unassigned/task-u1"
  out=$(recipe "$home" brief-section "$home/data/_unassigned/task-u1") || rc=$?
  expect_code 0 "$rc" "brief-section for a task with no project should succeed"
  assert_equals "" "$out" "a task with no project got a check recipe section"
  rc=0
  out=$(recipe "$home" brief-section relative/task 2>&1) || rc=$?
  expect_code 2 "$rc" "a relative task folder is a usage error"
  pass "fm-check-recipe.sh: brief-section prints nothing for a task with no project"
}

test_adopt_installs_a_proposal_once() {
  local home out rc=0 saved
  home=$(make_home adopt-home)
  saved="$home/data/Alpha/check-recipe.sh"

  out=$(recipe "$home" adopt task-none) || rc=$?
  expect_code 0 "$rc" "adopt for a task with no folder is a no-op"
  assert_contains "$out" "nothing to adopt" "a missing task folder was not reported as nothing to adopt"

  mkdir -p "$home/data/Alpha/task-a1"
  out=$(recipe "$home" adopt task-a1) || fail "adopt with no proposal should succeed"
  assert_contains "$out" "proposed no check recipe" "a task with no proposal was not reported"
  assert_absent "$saved" "adopt with no proposal created a recipe"

  write_script "$home/data/Alpha/task-a1/check-recipe.sh" first
  out=$(recipe "$home" adopt task-a1) || fail "adopt of a first proposal should succeed"
  assert_contains "$out" "adopted task task-a1's check recipe as $saved" "the adoption was not reported"
  assert_grep "echo first" "$saved" "the proposal was not installed as the saved recipe"
  [ -x "$saved" ] || fail "the adopted recipe is not executable"
  assert_absent "$saved.prev" "a first adoption kept a previous recipe that never existed"
  assert_absent "$home/data/Alpha/task-a1/check-recipe.sh" "the adopted proposal was left to adopt again"
  assert_present "$home/data/Alpha/task-a1/check-recipe.sh.adopted" "the adopted proposal was not kept as evidence"

  out=$(recipe "$home" adopt task-a1) || fail "adopting again should succeed"
  assert_contains "$out" "proposed no check recipe" "adopting again was not a no-op"

  write_script "$home/data/Alpha/task-b2/check-recipe.sh" second
  out=$(recipe "$home" adopt task-b2) || fail "adopt over a saved recipe should succeed"
  assert_contains "$out" "the recipe it replaced is kept as $saved.prev" "the replaced recipe was not reported"
  assert_grep "echo second" "$saved" "the newer proposal did not replace the saved recipe"
  assert_grep "echo first" "$saved.prev" "the replaced recipe was not kept"

  write_script "$home/data/Alpha/task-c3/check-recipe.sh" second
  out=$(recipe "$home" adopt task-c3) || fail "adopting an identical proposal should succeed"
  assert_contains "$out" "already matches" "an identical proposal was not reported as already matching"
  assert_grep "echo first" "$saved.prev" "an identical proposal rotated the previous recipe"
  assert_present "$home/data/Alpha/task-c3/check-recipe.sh.adopted" "an identical proposal was left to adopt again"
  local leftover
  for leftover in "$home/data/Alpha"/.check-recipe*; do
    [ ! -e "$leftover" ] || fail "adopt left a temporary file in the project folder: $leftover"
  done
  pass "fm-check-recipe.sh: adopt installs a proposal once, keeps the replaced recipe, and is idempotent"
}

test_adopt_refuses_what_it_cannot_place_safely() {
  local home out rc
  home=$(make_home adopt-refusal-home)

  write_script "$home/data/_unassigned/task-u1/check-recipe.sh" orphan
  rc=0
  out=$(recipe "$home" adopt task-u1 2>&1) || rc=$?
  expect_code 1 "$rc" "a proposal with no project must be refused"
  assert_contains "$out" "has no project" "the no-project refusal was unclear"

  write_script "$home/data/task-flat/check-recipe.sh" flat
  printf 'brief\n' > "$home/data/task-flat/brief.md"
  rc=0
  out=$(recipe "$home" adopt task-flat 2>&1) || rc=$?
  expect_code 1 "$rc" "a proposal in a pre-layout flat folder must be refused"
  assert_contains "$out" "pre-layout flat folder" "the flat-folder refusal was unclear"

  write_script "$TMP_ROOT/elsewhere.sh" elsewhere
  mkdir -p "$home/data/Alpha/task-l1"
  ln -s "$TMP_ROOT/elsewhere.sh" "$home/data/Alpha/task-l1/check-recipe.sh"
  rc=0
  out=$(recipe "$home" adopt task-l1 2>&1) || rc=$?
  expect_code 1 "$rc" "a symlinked proposal must be refused"
  assert_contains "$out" "is not a regular file" "the symlinked-proposal refusal was unclear"
  assert_absent "$home/data/Alpha/check-recipe.sh" "a refused proposal was installed"

  rm "$home/data/Alpha/task-l1/check-recipe.sh"
  write_script "$home/data/Alpha/task-l1/check-recipe.sh" proposal
  ln -s "$TMP_ROOT/elsewhere.sh" "$home/data/Alpha/check-recipe.sh"
  rc=0
  out=$(recipe "$home" adopt task-l1 2>&1) || rc=$?
  expect_code 1 "$rc" "a symlinked saved recipe must not be replaced"
  assert_contains "$out" "is not a regular file" "the symlinked-recipe refusal was unclear"
  assert_grep "echo elsewhere" "$TMP_ROOT/elsewhere.sh" "adopt wrote through a symlinked saved recipe"
  assert_present "$home/data/Alpha/task-l1/check-recipe.sh" "a refused proposal was marked adopted"

  rc=0
  out=$(recipe "$home" adopt '../escape' 2>&1) || rc=$?
  expect_code 1 "$rc" "an invalid task id must be refused"
  rc=0
  out=$(recipe "$home" adopt 2>&1) || rc=$?
  expect_code 2 "$rc" "adopt without a task id is a usage error"
  pass "fm-check-recipe.sh: adopt refuses proposals it cannot place safely"
}

test_help_prints_the_contract
test_path_maps_a_project_like_a_new_task
test_brief_section_names_the_recipe_and_the_proposal
test_brief_section_is_empty_without_a_project
test_adopt_installs_a_proposal_once
test_adopt_refuses_what_it_cannot_place_safely
