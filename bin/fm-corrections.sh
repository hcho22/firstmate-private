#!/usr/bin/env bash
# fm-corrections.sh - record each correction firstmate delivers or receives
# under a named class of mistake, and report a class once it recurs so the
# recurrence becomes an automatic check instead of one more written note.
#
# Usage:
#   fm-corrections.sh classes
#   fm-corrections.sh record <class> --project <name> --note <text>
#     [--task <task-id>] [--new --summary <text>]
#   fm-corrections.sh due
#   fm-corrections.sh history <class>
#   fm-corrections.sh enforce <class> --task <backlog-id>
#   fm-corrections.sh waive <class> --reason <text>
#
# The policy - what counts as a correction, how to name its class, and what
# firstmate does when a class recurs - is owned by
# .agents/skills/correction-checks/SKILL.md; this script owns the record, the
# recurrence threshold, and each class's status.
#
# Classes. A class names one kind of mistake by the rule it breaks, not by the
# incident, as a lowercase slug of letters and digits joined by single dashes,
# at most 64 characters. `record` refuses a class the record has never seen
# unless `--new` is passed with a one-line `--summary`, and that refusal lists
# every known class with its summary, so a repeat is filed under its existing
# class rather than a near-duplicate that would hide it. `--new` is refused
# for a class that already exists. `classes` lists every class in the order it
# was first recorded, one per line, tab-separated: class, corrections, status,
# and summary.
#
# Threshold and status. A class recurs once it holds at least 2 corrections.
#   watching     fewer than 2 corrections and no resolution
#   due          recurred with no check filed and no waiver
#   check-filed  `enforce` recorded the backlog item that builds its check
#   note-only    `waive` recorded why no automatic check can catch it, so its
#                written note stays the owner
# The latest `enforce` or `waive` decides, so a waived class later found
# checkable is resolved again by `enforce`, and either may be recorded before
# the class recurs.
#
# `record` appends one correction and prints one tab-separated line: class,
# corrections, and status. Whenever the class is due after the append, a
# second line begins `due:` and names the class, its corrections, and the
# projects they came from. A correction recorded against a class that is
# already check-filed prints a second line beginning `recurred:` naming the
# backlog item, so firstmate can confirm that check landed and catches this
# case; against a note-only class the `recurred:` line names the waiver reason,
# so firstmate can revisit whether a check can catch it now.
# A correction with `--task` is recorded once per class and task: recording the
# same class for the same task again is refused, so capturing one correction
# when it is delivered and again in a later sweep never counts as a recurrence.
# A correction without `--task` always counts.
#
# `due` lists every due class, one per line, tab-separated: class, corrections,
# projects (comma-separated, first-seen order), and summary. It prints nothing
# when no class is due, and is the restart-safe way to find a recurrence whose
# `due:` line was never acted on.
# `history` prints one class's events in order, one per line, tab-separated:
# at, event, project, task, and text (the summary, note, or waiver reason);
# an empty field is printed as `-`.
# `enforce` and `waive` require a class the record knows and print the same
# line `record` does.
#
# Record. One JSON object per line, appended to data/corrections.jsonl in the
# active home (FM_HOME, or FM_DATA_OVERRIDE), never a tracked path: before
# writing, a record inside a git work tree must be ignored by it, or the write
# is refused. Each home keeps its own record and never reads another's.
# Fields: event (class, correction, enforce, waive), at (UTC), and class;
# class adds summary; correction adds project, task (null when none), and
# note; enforce adds task; waive adds reason. Writers serialize on
# state/.corrections.lock.
#
# Exit status: 0 on success, 1 on a refused or failed command, 2 on bad usage.
set -eu
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
LEDGER="$DATA/corrections.jsonl"
LOCK="$STATE/.corrections.lock"

# shellcheck source=bin/fm-wake-lib.sh
# shellcheck disable=SC1091
. "$SCRIPT_DIR/fm-wake-lib.sh"

THRESHOLD=2
MAX_CLASS_LENGTH=64

usage() {
  sed -n '2,/^set -eu$/s/^# \{0,1\}//p' "$0"
}
fail() {
  printf 'fm-corrections: %s\n' "$*" >&2
  exit 1
}
bad_usage() {
  printf 'fm-corrections: %s\n' "$*" >&2
  exit 2
}

require_jq() {
  command -v jq >/dev/null 2>&1 || fail "jq is required"
}
now_utc() {
  TZ=UTC0 date +%Y-%m-%dT%H:%M:%SZ
}
require_class_slug() {  # <class>
  local class=$1
  [ "${#class}" -le "$MAX_CLASS_LENGTH" ] \
    || bad_usage "class is longer than $MAX_CLASS_LENGTH characters: $class"
  printf '%s\n' "$class" | grep -Eqx '[a-z0-9]+(-[a-z0-9]+)*' \
    || bad_usage "class must be lowercase letters and digits joined by single dashes: $class"
}

# The record is private: refuse to write it anywhere a git work tree would
# track it.
require_private_ledger() {
  local dir
  dir=${LEDGER%/*}
  mkdir -p "$dir" || fail "cannot create $dir"
  if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -C "$dir" check-ignore -q -- "$LEDGER" \
      || fail "refusing to write $LEDGER: it is not ignored by the git work tree that contains it"
  fi
}

LOCK_HELD=0
release_lock() {
  [ "$LOCK_HELD" = 0 ] || fm_lock_release "$LOCK" || true
  LOCK_HELD=0
}
trap release_lock EXIT
acquire_lock() {
  mkdir -p "$STATE" || fail "cannot create $STATE"
  fm_lock_acquire_wait "$LOCK"
  LOCK_HELD=1
}

append_event() {  # <json-object>
  require_private_ledger
  printf '%s\n' "$1" >> "$LEDGER" || fail "cannot append to $LEDGER"
}

# Prints the whole record as one JSON array, or [] when there is none.
read_events() {
  if [ ! -e "$LEDGER" ]; then
    printf '[]\n'
    return 0
  fi
  jq -cs . "$LEDGER" || fail "record is unreadable: $LEDGER"
}

# shellcheck disable=SC2016 # jq variables, not shell expansions.
JQ_DEFS='
def uniq_seen: reduce .[] as $x ([]; if any(.[]; . == $x) then . else . + [$x] end);
def class_state($c; $threshold):
  [.[] | select(.class == $c)] as $es
  | ([$es[] | select(.event == "class")] | first) as $defn
  | [$es[] | select(.event == "correction")] as $cs
  | ([$es[] | select(.event == "enforce" or .event == "waive")] | last) as $res
  | {class: $c, known: ($defn != null), summary: ($defn.summary // ""),
     corrections: ($cs | length),
     projects: ([$cs[].project] | uniq_seen),
     tasks: [$cs[] | .task | select(. != null)],
     resolution: $res,
     status: (if $res == null then
                (if ($cs | length) >= $threshold then "due" else "watching" end)
              elif $res.event == "enforce" then "check-filed"
              else "note-only" end)};
def all_states($threshold):
  . as $all
  | [.[] | select(.event == "class") | .class] | uniq_seen
  | map(. as $c | $all | class_state($c; $threshold));
'

# The state of <class>, as one JSON object.
class_state() {  # <class>
  read_events | jq -c --arg c "$1" --argjson threshold "$THRESHOLD" \
    "$JQ_DEFS class_state(\$c; \$threshold)"
}

# Every known class's state, as one JSON array.
all_states() {
  read_events | jq -c --argjson threshold "$THRESHOLD" "$JQ_DEFS all_states(\$threshold)"
}

# Prints the status line, plus the due: or recurred: line a correction earns.
print_state() {  # <state-json> <after-correction: 0|1>
  printf '%s\n' "$1" | jq -r '[.class, .corrections, .status] | @tsv'
  case "$(printf '%s' "$1" | jq -r .status)" in
    due)
      printf '%s\n' "$1" | jq -r '"due: \(.class) recurred (\(.corrections) corrections from \(.projects | join(", "))): file an automatic check for it, or waive it as note-only"'
      ;;
    check-filed)
      [ "$2" = 1 ] || return 0
      printf '%s\n' "$1" | jq -r '"recurred: \(.class) already has a check filed as \(.resolution.task); confirm it landed and catches this case"'
      ;;
    note-only)
      [ "$2" = 1 ] || return 0
      printf '%s\n' "$1" | jq -r '"recurred: \(.class) was waived as note-only (\(.resolution.reason)); revisit whether a check can catch it now"'
      ;;
  esac
}

# Refuses a class the record does not know, listing the known ones.
require_known() {  # <state-json> <class> <hint>
  [ "$(printf '%s' "$1" | jq -r .known)" = true ] && return 0
  {
    printf 'fm-corrections: unknown class: %s; %s\n' "$2" "$3"
    all_states | jq -r 'if length == 0 then "  (no classes recorded yet)"
      else .[] | "  \(.class)\t\(.summary)" end'
  } >&2
  exit 1
}

command_classes() {
  [ "$#" -eq 0 ] || bad_usage "classes takes no arguments"
  require_jq
  all_states | jq -r '.[] | [.class, .corrections, .status, .summary] | @tsv'
}

command_record() {
  local class=${1:-} project='' note='' task='' summary='' new=0 state event
  [ -n "$class" ] || bad_usage "record needs a class"
  shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --new) new=1; shift ;;
      --project|--note|--task|--summary)
        [ "$#" -ge 2 ] || bad_usage "$1 needs a value"
        case "$1" in
          --project) project=$2 ;;
          --note) note=$2 ;;
          --task) task=$2 ;;
          --summary) summary=$2 ;;
        esac
        shift 2
        ;;
      *) bad_usage "record: unexpected argument: $1" ;;
    esac
  done
  require_class_slug "$class"
  [ -n "$project" ] || bad_usage "record needs --project"
  [ -n "$note" ] || bad_usage "record needs --note"
  if [ "$new" = 1 ]; then
    [ -n "$summary" ] || bad_usage "--new needs --summary"
  else
    [ -z "$summary" ] || bad_usage "--summary is only for a --new class"
  fi
  require_jq
  acquire_lock
  state=$(class_state "$class") || fail "could not read the record"
  if [ "$new" = 1 ]; then
    [ "$(printf '%s' "$state" | jq -r .known)" = false ] \
      || fail "class $class already exists; record this correction under it without --new"
  else
    require_known "$state" "$class" \
      "reuse a known class below when this is the same mistake, or pass --new --summary <text> for a new one"
  fi
  if [ -n "$task" ] && printf '%s' "$state" | jq -e --arg t "$task" 'any(.tasks[]; . == $t)' >/dev/null; then
    fail "class $class already has a correction recorded for task $task"
  fi
  if [ "$new" = 1 ]; then
    event=$(jq -cn --arg at "$(now_utc)" --arg class "$class" --arg summary "$summary" \
      '{event: "class", at: $at, class: $class, summary: $summary}')
    append_event "$event"
  fi
  event=$(jq -cn --arg at "$(now_utc)" --arg class "$class" --arg project "$project" \
    --arg task "$task" --arg note "$note" '
    {event: "correction", at: $at, class: $class, project: $project,
     task: (if $task == "" then null else $task end), note: $note}')
  append_event "$event"
  state=$(class_state "$class") || fail "could not read the record"
  release_lock
  print_state "$state" 1
}

command_due() {
  [ "$#" -eq 0 ] || bad_usage "due takes no arguments"
  require_jq
  all_states | jq -r '.[] | select(.status == "due")
    | [.class, .corrections, (.projects | join(",")), .summary] | @tsv'
}

command_history() {
  local class=${1:-} state
  [ "$#" -eq 1 ] || bad_usage "history takes exactly one class"
  require_class_slug "$class"
  require_jq
  state=$(class_state "$class") || fail "could not read the record"
  require_known "$state" "$class" "see the known classes below"
  read_events | jq -r --arg c "$class" '.[] | select(.class == $c)
    | [.at, .event, (.project // "-"), (.task // "-"),
       ((.summary // .note // .reason // "-") | if . == "" then "-" else . end)]
    | @tsv'
}

# Shared body of enforce and waive: <event> <class> <field> <value>.
resolve_class() {
  local kind=$1 class=$2 field=$3 value=$4 state event
  require_class_slug "$class"
  require_jq
  acquire_lock
  state=$(class_state "$class") || fail "could not read the record"
  require_known "$state" "$class" "see the known classes below"
  event=$(jq -cn --arg event "$kind" --arg at "$(now_utc)" --arg class "$class" \
    --arg field "$field" --arg value "$value" \
    '{event: $event, at: $at, class: $class} + {($field): $value}')
  append_event "$event"
  state=$(class_state "$class") || fail "could not read the record"
  release_lock
  print_state "$state" 0
}

command_enforce() {
  local class=${1:-} task=''
  [ -n "$class" ] || bad_usage "enforce needs a class"
  shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --task) [ "$#" -ge 2 ] || bad_usage "--task needs a value"; task=$2; shift 2 ;;
      *) bad_usage "enforce: unexpected argument: $1" ;;
    esac
  done
  [ -n "$task" ] || bad_usage "enforce needs --task with the backlog item that builds the check"
  resolve_class enforce "$class" task "$task"
}

command_waive() {
  local class=${1:-} reason=''
  [ -n "$class" ] || bad_usage "waive needs a class"
  shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --reason) [ "$#" -ge 2 ] || bad_usage "--reason needs a value"; reason=$2; shift 2 ;;
      *) bad_usage "waive: unexpected argument: $1" ;;
    esac
  done
  [ -n "$reason" ] || bad_usage "waive needs --reason saying why no automatic check can catch it"
  resolve_class waive "$class" reason "$reason"
}

case "${1:-}" in
  classes) shift; command_classes "$@" ;;
  record) shift; command_record "$@" ;;
  due) shift; command_due "$@" ;;
  history) shift; command_history "$@" ;;
  enforce) shift; command_enforce "$@" ;;
  waive) shift; command_waive "$@" ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
