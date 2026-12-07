#!/usr/bin/env bash
# wait-status.sh <task-id> <timeout-s>: wait until the status file has a done/failed/blocked/needs-decision line
L=$(cat "$(dirname "$0")/LAB"); id=$1; t=${2:-600}; end=$(( $(date +%s) + t ))
while [ "$(date +%s)" -lt "$end" ]; do
  if grep -Eq '^(done|failed|blocked|needs-decision)' "$L/state/$id.status" 2>/dev/null; then tail -3 "$L/state/$id.status"; exit 0; fi
  sleep 5
done; echo TIMEOUT; tail -3 "$L/state/$id.status" 2>/dev/null; exit 1
