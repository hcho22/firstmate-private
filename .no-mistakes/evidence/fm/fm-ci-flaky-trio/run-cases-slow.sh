#!/usr/bin/env bash
# run-cases.sh <rev|WORK> <file> <cutline> <case>... : run selected cases of a test
# file's version at <rev> (only tests changed in this branch, so bin/ is shared)
# against the worktree's product scripts. The filtered copy is removed afterwards.
set -u
rev=$1 file=$2 cut=$3; shift 3
wt=/Users/hcho/.no-mistakes/worktrees/5e4a80ba0eae/01M995KGVSAP4VS67GEF7H8W5E
tmp="$wt/tests/.filtered-$$.test.sh"
if [ "$rev" = WORK ]; then src=$(cat "$wt/$file"); else src=$(git -C "$wt" show "$rev:$file"); fi
{ printf "%s\n" "$src" | head -n $((cut-1)); [ -z "${SLOW_TEARDOWN:-}" ] || printf 'export REAL_TEARDOWN="$TEARDOWN"; TEARDOWN=%s\n' "$SLOW_TEARDOWN"; if [ "$file" = tests/fm-lane-capacity-integration.test.sh ]; then printf '%s\n' "$@"; else printf 'fm_test_run_cases %s\n' "$*"; fi; } > "$tmp"
bash "$tmp"; rc=$?
rm -f "$tmp"
exit $rc
