#!/usr/bin/env bash
# Usage: teardown-observe.sh <task-id> <out-file> [teardown flags...]
# Runs a real fm-teardown.sh as the lab primary while polling the pool copy's
# HEAD/branch and the saved recipe checksum, then records the outcome.
set -u
id=$1; out=$2; shift 2
D=$(cd "$(dirname "$0")" && pwd); L=$(cat /Users/hcho/.no-mistakes/evidence/01M98CRZ6NVPWKJTKW1GJXD5GM/round4/drivers/LAB)
wt=$(awk -F= '$1=="worktree"{print $2}' "$L/state/$id.meta"); branch=$(awk -F= '$1=="branch"{print $2}' "$L/state/$id.meta")
{
echo "# task $id branch $branch worktree $wt"
echo "# branch tip: $(git -C "$wt" rev-parse --short "refs/heads/$branch" 2>&1); created at: $(git -C "$wt" reflog show --format=%h "refs/heads/$branch" -- | tail -1)"
echo "# local main: $(git -C "$L/projects/tally" rev-parse --short main); origin main: $(git -C "$L/origin/tally.git" rev-parse --short main)"
echo "# saved recipe before: $(shasum "$L/data/tally/check-recipe.sh" | cut -c1-12)"
echo "# proposal before: $(shasum "$L/data/tally/$id/check-recipe.sh" 2>/dev/null | cut -c1-12)"
} > "$out"
( while :; do printf 'poll %s HEAD=%s branch=%s\n' "$(date +%T)" "$(git -C "$wt" rev-parse --short HEAD 2>/dev/null)" "$(git -C "$wt" symbolic-ref --quiet --short HEAD 2>/dev/null)"; sleep 1; done ) > "$out.poll" &
poller=$!
echo "## fm-teardown.sh $id $*" >> "$out"
"$D/fm.sh" bin/fm-teardown.sh "$id" "$@" >> "$out" 2>&1; rc=$?
kill $poller
echo "## exit $rc" >> "$out"
echo "## pool HEAD poll (deduplicated)" >> "$out"; awk '{k=$3" "$4} k!=p{print; p=k}' "$out.poll" >> "$out"; rm -f "$out.poll"
{
echo "## after"
echo "# saved recipe after: $(shasum "$L/data/tally/check-recipe.sh" | cut -c1-12)"
ls -la "$L/data/tally" "$L/data/tally/$id"
echo "## saved recipe now"; cat "$L/data/tally/check-recipe.sh"
} >> "$out" 2>&1
cat "$out"
