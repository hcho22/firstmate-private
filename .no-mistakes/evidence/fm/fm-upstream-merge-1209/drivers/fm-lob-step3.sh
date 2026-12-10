. /tmp/fm-lob.env; L=$E/local-only-base-transcript.txt; . "$E/drivers/lob-lib.sh"
export TMUX_TMPDIR="$TMUXD" TREEHOUSE_ROOT="$LAB/treehouse" PATH="$LAB/bin:$PATH"; unset TMUX
W=$(sed -n 's/^worktree=//p' "$LAB/state/lob1.meta"); P="$LAB/projects/demo"
note "worker: commit LANDED on fm/lob1 and report done (as the worker would)"
git -C "$W" checkout -q -B fm/lob1
echo "base-branch landing works" > "$W/LANDED"; git -C "$W" add LANDED
git -C "$W" -c user.name=worker -c user.email=w@example.invalid commit -q -m "add LANDED"
X=$(git -C "$W" rev-parse HEAD); echo "task head X=$(git -C "$W" rev-parse --short HEAD)" | tee -a "$L"
printf 'done [at=%s]: ready in branch fm/lob1\n' "$(date +%s)" >> "$LAB/state/lob1.status"
note "fm-crew-state reads the done report (accepts and pins local_done_head)"
FM_CREW_STATE_NO_FORGE=1 run bin/fm-crew-state.sh lob1
grep -E '^local_done_head=' "$LAB/state/lob1.meta" | tee -a "$L"
note "adversarial: land while the project checkout is on main (the default branch)"
run bin/fm-merge-local.sh lob1
echo "main=$(git -C "$P" rev-parse --short main) develop=$(git -C "$P" rev-parse --short develop 2>/dev/null || echo none)" | tee -a "$L"
note "check out develop in the project and land"
git -C "$P" checkout -q -b develop origin/develop
run bin/fm-merge-local.sh lob1
{ echo "develop now: $(git -C "$P" log --oneline -1 develop)"; echo "main unchanged: $(git -C "$P" log --oneline -1 main)"; echo "develop == X: $([ "$(git -C "$P" rev-parse develop)" = "$X" ] && echo yes || echo no)"; echo "checkout clean: $([ -z "$(git -C "$P" status --porcelain)" ] && echo yes || echo no)"; echo "LANDED in checkout: $(cat "$P/LANDED")"; } | tee -a "$L"
note "fm-teardown judges the task landed against local develop"
run bin/fm-teardown.sh lob1
{ echo "meta gone: $([ -e "$LAB/state/lob1.meta" ] && echo no || echo yes)"; echo "tmux windows: $(tmux list-windows -t firstmate -F '#W' 2>&1 | tr '\n' ' ')"; } | tee -a "$L"
