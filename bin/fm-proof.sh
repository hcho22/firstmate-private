#!/usr/bin/env bash
# Check a ship task's visible proof before firstmate presents or lands it, and
# print that proof for the captain-facing ready message.
#
# Usage: fm-proof.sh <task-id>
#
# Reads the newest proof line in state/<task-id>.status and checks it against
# the contract bin/fm-proof-lib.sh owns, with the task's private data folder
# located through bin/fm-task-data-lib.sh. Read-only: it writes nothing, reads
# no forge, and spends no tokens.
# Exit 0 prints the proof, one key=value per line:
#   proof=visual   then file=<absolute path> per capture and url=<https> per
#                  published copy, in the order the worker named them
#   proof=none     then reason=<why no visual proof applies>
# Exit 1 prints `error: <reason>` on stderr when the task is not a ship, its
# status log or data folder is missing, it declares no proof, or its proof line
# names a missing, empty, linked, non-media, or misplaced file. Exit 2 is usage.
# .agents/skills/ship-landing/SKILL.md owns when firstmate runs it and what the
# captain sees.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"

# shellcheck source=bin/fm-task-data-lib.sh
. "$SCRIPT_DIR/fm-task-data-lib.sh"
# shellcheck source=bin/fm-proof-lib.sh
. "$SCRIPT_DIR/fm-proof-lib.sh"

usage() {
  echo "usage: fm-proof.sh <task-id>" >&2
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
esac
if [ "$#" -ne 1 ]; then
  usage
  exit 2
fi
ID=$1
if ! fm_pr_task_id_valid "$ID"; then
  echo "error: invalid task id" >&2
  exit 2
fi

META="$STATE/$ID.meta"
if [ -f "$META" ]; then
  KIND=$(grep '^kind=' "$META" 2>/dev/null | tail -1 | cut -d= -f2-) || KIND=
  if [ -n "$KIND" ] && [ "$KIND" != ship ]; then
    echo "error: $ID is a $KIND, not a ship; only a ship's ready report carries visible proof" >&2
    exit 1
  fi
fi
STATUS="$STATE/$ID.status"
if [ ! -f "$STATUS" ]; then
  echo "error: $ID has no status log to read a proof line from" >&2
  exit 1
fi
if ! DECLARATION=$(fm_proof_declaration "$STATUS"); then
  echo "error: $ID declares no visible proof: its ready report needs a 'note [at=<epoch>]: proof: ...' line naming each screenshot or recording, or 'proof: none - <why no visual proof applies>'" >&2
  exit 1
fi
FOLDER=$(fm_task_data_dir "$DATA" "$ID" 2>/dev/null) || FOLDER=
if ! OUT=$(fm_proof_check "$DECLARATION" "$FOLDER"); then
  echo "error: $ID: $OUT" >&2
  exit 1
fi
printf '%s\n' "$OUT"
