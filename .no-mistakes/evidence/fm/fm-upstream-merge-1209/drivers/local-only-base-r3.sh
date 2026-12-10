#!/usr/bin/env bash
# Usage: local-only-base-r3.sh <firstmate worktree> <transcript>
# One-pass local-only ship landing on a named base branch (develop): brief,
# spawn (real tmux on the lab socket + real treehouse, stand-in pi agent),
# worker done report, crew-state pin, refused landing on main, landing on
# develop, teardown. Lab home is removed at the end.
set -u
WT=$1 L=$2; : > "$L"; cd "$WT"
ENVF=$(mktemp /tmp/fm-lob-r3.XXXXXX); bash "$(dirname "$0")/local-only-base-setup.sh" "$WT" "$ENVF"; . "$ENVF"; rm -f "$ENVF"
. "$(dirname "$0")/lob-lib.sh"
trap 'TMUX_TMPDIR="$TMUXD" tmux kill-server 2>/dev/null; case "$LAB" in /private/tmp/fm-lab.*) chmod -R u+w "$LAB" 2>/dev/null; rm -rf "$LAB";; esac' EXIT
export TMUX_TMPDIR="$TMUXD" TREEHOUSE_ROOT="$LAB/treehouse" PATH="$LAB/bin:$PATH"; unset TMUX
P="$LAB/projects/demo"
note "fm-brief: local-only ship with --base-branch develop"
run bin/fm-brief.sh lob1 demo --mode local-only --base-branch develop
grep -nE 'Base branch: develop|base branch `develop`|mode=local-only' "$LAB/data/demo/lob1/brief.md" | sed "s|$LAB|\$LAB|g" | tee -a "$L"
BR="$LAB/data/demo/lob1/brief.md"
python3 - "$BR" <<'PY'
import sys;p=sys.argv[1];s=open(p).read()
s=s.replace("{TASK}","Add a LANDED file saying the base-branch landing works, for the lab check.",1)
s=s.replace("{FIRSTMATE_SPEC}","Create LANDED with one line and commit it on the task branch.",1)
open(p,"w").write(s)
PY
note "fm-spawn: --mode local-only --base-branch develop, tmux backend, stand-in pi"
run bin/fm-spawn.sh lob1 "$P" --mode local-only --yolo off --base-branch develop --harness pi --backend tmux
grep -E '^(kind|mode|branch|base_branch)=' "$LAB/state/lob1.meta" | tee -a "$L"
W=$(sed -n 's/^worktree=//p' "$LAB/state/lob1.meta")
{ echo "worktree HEAD: $(git -C "$W" log --oneline -1)"; echo "origin/develop: $(git -C "$P" rev-parse --short origin/develop)"; echo "clone origin/HEAD: $(git -C "$P" symbolic-ref refs/remotes/origin/HEAD)"; } | tee -a "$L"
note "worker commits LANDED on fm/lob1, reports done, agent settles"
git -C "$W" checkout -q -B fm/lob1
echo "base-branch landing works" > "$W/LANDED"; git -C "$W" add LANDED
git -C "$W" -c user.name=worker -c user.email=w@example.invalid commit -q -m "add LANDED"
X=$(git -C "$W" rev-parse HEAD); echo "task head X=$(git -C "$W" rev-parse --short HEAD)" | tee -a "$L"
printf 'done [at=%s]: ready in branch fm/lob1\n' "$(date +%s)" >> "$LAB/state/lob1.status"
tmux send-keys -t firstmate:fm-lob1 C-c; sleep 2
run bin/fm-busy-event.sh apply "$LAB/state" lob1 idle --gen "$(cat "$LAB/state/lob1.busy-gen")" --source pi-ext --event agent-settled --turn-ended
FM_CREW_STATE_NO_FORGE=1 run bin/fm-crew-state.sh lob1
grep -E '^local_done_head=' "$LAB/state/lob1.meta" | tee -a "$L"
note "adversarial: project checkout on main, land"
run bin/fm-merge-local.sh lob1
echo "main=$(git -C "$P" rev-parse --short main) develop=$(git -C "$P" rev-parse --short --verify --quiet refs/heads/develop || echo none)" | tee -a "$L"
note "project checkout on develop, land"
git -C "$P" checkout -q -b develop origin/develop
run bin/fm-merge-local.sh lob1
{ echo "develop now: $(git -C "$P" log --oneline -1 refs/heads/develop --)"; echo "main unchanged: $(git -C "$P" log --oneline -1 refs/heads/main --)"; echo "develop == X: $([ "$(git -C "$P" rev-parse refs/heads/develop)" = "$X" ] && echo yes || echo no)"; echo "LANDED in checkout: $(cat "$P/LANDED")"; echo "clone origin/HEAD: $(git -C "$P" symbolic-ref refs/remotes/origin/HEAD)"; } | tee -a "$L"
note "fm-teardown judges the task landed against local develop"
run bin/fm-teardown.sh lob1
echo "meta gone: $([ -e "$LAB/state/lob1.meta" ] && echo no || echo yes)" | tee -a "$L"
