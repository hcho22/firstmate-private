#!/usr/bin/env bash
# fm-check-recipe.sh - the single owner of a project's saved check recipe: the
# runnable steps that launch the app and check a change end to end, kept from
# what worked so the next worker reuses them instead of working them out again.
#
# Usage:
#   fm-check-recipe.sh path <project>
#   fm-check-recipe.sh brief-section <task-dir>
#   fm-check-recipe.sh adopt <task-id>
#
# Location. A project's recipe is data/<ProjectDir>/check-recipe.sh in each
# firstmate home: a file beside that project's task folders, where
# bin/fm-task-data-lib.sh owns <ProjectDir>. It is home-private operational
# state, not a file in the project repository, so it serves every project,
# including one this home only contributes to, it never rides in a pull
# request, and it adds nothing to a project's committed memory, which only
# deliberate human edits extend (AGENTS.md section 6). Each home keeps its own
# recipes, so a secondmate home's recipe is separate from the main home's.
#
# Format. One executable file, normally a shell script, that a worker runs from
# its task worktree root. Its header comment says what it launches (for example
# an iOS simulator build, install, and launch; a web dev server and the page to
# open in a browser; or a CLI invocation), what it needs installed, how to drive
# the running app and capture evidence that a change works, and how to stop what
# it started. Its body performs every launch step that can be scripted. It reads
# the project from the worktree it runs in, never from the clone under
# projects/, writes nothing into the firstmate home, and holds no credentials:
# it reads any secret from wherever the project already keeps it.
#
# Maintenance. Workers maintain the recipe, and firstmate never runs one or
# writes one by hand. Every ship and scout brief for a project carries the
# section brief-section prints, which names the recipe and tells the worker to
# use it rather than working the steps out again, to save the steps that worked
# there when it had to work them out, and to fix it in place when it is broken
# or incomplete for the code the worker started from. A worker whose own change
# alters how the app launches or is checked writes the version that change
# needs to its task folder instead, as data/<ProjectDir>/<task-id>/check-recipe.sh,
# so the saved recipe keeps matching the default branch rather than one
# unmerged branch. bin/fm-teardown.sh runs adopt for a ship task once it has
# proved that task's work landed, which installs that proposal as the project's
# recipe. A proposal from a task that never lands is never adopted.
#
# path prints the recipe path for <project> (a registered name, projects/<Name>,
# or a path, mapped to its folder exactly as a new task's project is), whether
# or not the file exists. A project with no usable folder name is refused.
#
# brief-section prints the brief section for the task folder <task-dir>, an
# absolute path that bin/fm-brief.sh already placed. The recipe belongs to the
# project folder that holds <task-dir>; the section's opening says whether the
# recipe exists when the brief is written. It prints nothing for a task filed
# under a reserved underscore folder, which has no project.
#
# adopt installs <task-id>'s proposal as its project's recipe: written through a
# temporary file and renamed into place, left executable, with the recipe it
# replaces kept as check-recipe.sh.prev. The proposal is then renamed to
# check-recipe.sh.adopted in the task folder, so adopting again is a no-op. A
# task with no folder or no proposal, and a proposal identical to the saved
# recipe, are no-op successes. A task filed under a reserved underscore folder
# or in a pre-layout flat folder, a proposal or recipe that is a symlink or not a
# regular file, and an ambiguous or invalid task id are refused.
#
# Exit codes: 0 done or nothing to do, 1 refused or failed, 2 usage error.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-$FM_ROOT}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
# shellcheck source=bin/fm-task-data-lib.sh
. "$SCRIPT_DIR/fm-task-data-lib.sh"

RECIPE_NAME='check-recipe.sh'

usage() {
  sed -n '2,/^set -eu$/s/^# \{0,1\}//p' "$0"
}
fail() {
  printf 'fm-check-recipe: %s\n' "$*" >&2
  exit 1
}
usage_error() {
  printf 'fm-check-recipe: %s\n' "$*" >&2
  exit 2
}

shell_quote() {
  printf "'"
  printf '%s' "$1" | sed "s/'/'\\\\''/g"
  printf "'"
}

# A path that names something, including a dangling symlink.
present() {
  [ -e "$1" ] || [ -L "$1" ]
}

# The data directory with every trailing slash removed, so the paths printed
# here match the ones bin/fm-task-data-lib.sh lookups return.
data_root() {
  local data=$DATA
  while [ "${data%/}" != "$data" ] && [ "$data" != / ]; do data=${data%/}; done
  printf '%s\n' "$data"
}

cmd_path() {
  local project dirname
  [ "$#" -eq 1 ] && [ -n "$1" ] || usage_error "path takes exactly one project"
  project=$1
  # The library warns that an unusable name files under _unassigned, which is
  # a task-placement message; this command reports its own refusal instead.
  dirname=$(fm_task_data_project_dirname "$DATA" "$project" 2>/dev/null)
  case "$dirname" in
    _*) fail "project '$project' has no usable folder name, so it has no check recipe" ;;
  esac
  printf '%s/%s/%s\n' "$(data_root)" "$dirname" "$RECIPE_NAME"
}

cmd_brief_section() {
  local task_dir project_dir recipe proposal
  [ "$#" -eq 1 ] && [ -n "$1" ] || usage_error "brief-section takes exactly one task folder"
  task_dir=$1
  while [ "${task_dir%/}" != "$task_dir" ] && [ "$task_dir" != / ]; do task_dir=${task_dir%/}; done
  case "$task_dir" in
    /*/*) ;;
    *) usage_error "brief-section needs the task folder as an absolute path inside a project folder (got '$1')" ;;
  esac
  project_dir=${task_dir%/*}
  case "${project_dir##*/}" in
    _*) return 0 ;;
  esac
  recipe=$(shell_quote "$project_dir/$RECIPE_NAME")
  proposal=$(shell_quote "$task_dir/$RECIPE_NAME")
  printf '%s\n' '# Check recipe'
  if [ -f "$project_dir/$RECIPE_NAME" ]; then
    printf '%s\n' \
      "This project has a saved check recipe: \`$recipe\`." \
      "It is one executable file, run from your worktree root, that launches the app so a change can be checked end to end; its header says how to drive the app, capture evidence, and stop what it started." \
      "When you launch or check the app, use it instead of working those steps out again."
  else
    printf '%s\n' \
      "This project has no saved check recipe yet; its path is \`$recipe\`, so use that file if it has appeared since this brief was written." \
      "A check recipe is one executable file, run from your worktree root, that launches the app so a change can be checked end to end; its header says how to drive the app, capture evidence, and stop what it started."
  fi
  printf '%s\n' \
    "If you have to work out how to launch or check the app, save the steps that worked as that file before you report done, so the next worker reuses them instead of rediscovering them." \
    "If the recipe is broken or incomplete for the code you started from, fix that file as part of this task." \
    "If your own change alters how the app launches or is checked, leave that file alone and write the version your change needs to \`$proposal\` instead; it replaces the saved recipe when your change lands." \
    "Those two files are the only check recipe paths outside your worktree that you may write." \
    "\`$(shell_quote "$FM_ROOT/bin/fm-check-recipe.sh") --help\` describes the recipe format in full."
}

cmd_adopt() {
  local id task_dir rc=0 data project_dir proposal recipe prev tmp kept
  [ "$#" -eq 1 ] && [ -n "$1" ] || usage_error "adopt takes exactly one task id"
  id=$1
  data=$(data_root)
  task_dir=$(fm_task_data_dir "$data" "$id") || rc=$?
  case "$rc" in
    0) ;;
    1) printf 'no task folder for %s; nothing to adopt\n' "$id"; return 0 ;;
    2) fail "invalid task id '$id'" ;;
    3) fail "task $id exists under more than one project folder; adopt refused rather than guessed" ;;
    *) fail "could not locate the task folder for $id" ;;
  esac
  proposal="$task_dir/$RECIPE_NAME"
  if ! present "$proposal"; then
    printf 'task %s proposed no check recipe; nothing to adopt\n' "$id"
    return 0
  fi
  if [ -L "$proposal" ] || [ ! -f "$proposal" ]; then
    fail "task $id's proposed check recipe $proposal is not a regular file; adopt refused"
  fi
  project_dir=${task_dir%/*}
  if [ "$project_dir" = "$data" ]; then
    fail "task $id is in a pre-layout flat folder with no project folder; migrate the home (bin/fm-data-migrate.sh) before adopting its check recipe"
  fi
  case "${project_dir##*/}" in
    _*) fail "task $id is filed under ${project_dir##*/}, which has no project, so its check recipe cannot be adopted" ;;
  esac
  recipe="$project_dir/$RECIPE_NAME"
  prev="$recipe.prev"
  kept=
  if present "$recipe"; then
    if [ -L "$recipe" ] || [ ! -f "$recipe" ]; then
      fail "the saved check recipe $recipe is not a regular file; adopt refused rather than replace it"
    fi
    if cmp -s "$proposal" "$recipe"; then
      mv -f "$proposal" "$proposal.adopted" \
        || fail "could not mark task $id's proposed check recipe as adopted"
      printf "task %s's proposed check recipe already matches %s\n" "$id" "$recipe"
      return 0
    fi
    if present "$prev" && { [ -L "$prev" ] || [ ! -f "$prev" ]; }; then
      fail "the previous-recipe slot $prev is not a regular file; adopt refused rather than replace it"
    fi
  fi
  tmp=$(mktemp "$project_dir/.$RECIPE_NAME.XXXXXX") \
    || fail "could not create a temporary file in $project_dir"
  # shellcheck disable=SC2064 # Expand now: the trap removes this exact file.
  trap "rm -f '$tmp'" EXIT
  cp "$proposal" "$tmp" || fail "could not copy task $id's proposed check recipe"
  chmod u+x "$tmp" || fail "could not make the adopted check recipe executable"
  if present "$recipe"; then
    if ! { cp -p "$recipe" "$prev.tmp.$$" && mv -f "$prev.tmp.$$" "$prev"; }; then
      rm -f "$prev.tmp.$$"
      fail "could not keep the current check recipe as $prev; nothing was replaced"
    fi
    kept=" (the recipe it replaced is kept as $prev)"
  fi
  mv -f "$tmp" "$recipe" || fail "could not install the adopted check recipe at $recipe"
  trap - EXIT
  mv -f "$proposal" "$proposal.adopted" \
    || printf 'fm-check-recipe: warning: adopted, but could not mark %s as adopted\n' "$proposal" >&2
  printf "adopted task %s's check recipe as %s%s\n" "$id" "$recipe" "$kept"
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  path) shift; cmd_path "$@" ;;
  brief-section) shift; cmd_brief_section "$@" ;;
  adopt) shift; cmd_adopt "$@" ;;
  '') usage >&2; exit 2 ;;
  *) usage_error "unknown command '$1'; see --help" ;;
esac
