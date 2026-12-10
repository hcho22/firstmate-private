. /tmp/fm-lob.env; L=$E/local-only-base-transcript.txt; . "$E/drivers/lob-lib.sh"
BR="$LAB/data/demo/lob1/brief.md"
python3 - "$BR" <<'PY'
import sys;p=sys.argv[1];s=open(p).read()
s=s.replace("{TASK}","Add a LANDED file saying the base-branch landing works, for the lab check.",1)
s=s.replace("{FIRSTMATE_SPEC}","Create LANDED with one line and commit it on the task branch.",1)
open(p,"w").write(s)
PY
export TMUX_TMPDIR="$TMUXD" TREEHOUSE_ROOT="$LAB/treehouse" PATH="$LAB/bin:$PATH"
unset TMUX
note "fm-spawn at head: local-only ship, --base-branch develop, real tmux (private socket) + real treehouse, stand-in pi agent"
run bin/fm-spawn.sh lob1 "$LAB/projects/demo" --mode local-only --yolo off --base-branch develop --harness pi --backend tmux
note "task record"
grep -E '^(kind|mode|branch|base_branch|worktree|backend|project)=' "$LAB/state/lob1.meta" | sed "s|$LAB|\$LAB|g" | tee -a "$L"
W=$(sed -n 's/^worktree=//p' "$LAB/state/lob1.meta")
note "worktree started from origin/develop, clone origin/HEAD untouched"
{ echo "worktree HEAD: $(git -C "$W" log --oneline -1)"; echo "origin/develop: $(git -C "$LAB/projects/demo" rev-parse --short origin/develop)"; echo "has DEVELOP file: $(test -f "$W/DEVELOP" && echo yes || echo no)"; echo "clone origin/HEAD: $(git -C "$LAB/projects/demo" symbolic-ref refs/remotes/origin/HEAD)"; echo "agent cwd: $(cat "$LAB/pi-launch.cwd" 2>/dev/null | sed "s|$LAB|\$LAB|g")"; } | tee -a "$L"
