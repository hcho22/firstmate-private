. /tmp/fm-lob.env; L=$E/local-only-base-transcript.txt; . "$E/drivers/lob-lib.sh"
export TMUX_TMPDIR="$TMUXD" TREEHOUSE_ROOT="$LAB/treehouse" PATH="$LAB/bin:$PATH"; unset TMUX
W=$(sed -n 's/^worktree=//p' "$LAB/state/lob1.meta"); P="$LAB/projects/demo"; X=$(git -C "$W" rev-parse fm/lob1)
note "stand-in agent exits (worker finished), pane is an idle shell; re-read the done report"
tmux send-keys -t firstmate:fm-lob1 C-c; sleep 2
run bin/fm-busy-event.sh apply "$LAB/state" lob1 idle --gen "$(cat "$LAB/state/lob1.busy-gen")" --source pi-ext --event agent-settled --turn-ended  # what the Pi extension does on agent_settled
FM_CREW_STATE_NO_FORGE=1 run bin/fm-crew-state.sh lob1
grep -E '^local_done_head=' "$LAB/state/lob1.meta" | tee -a "$L"
note "adversarial: project checkout back on main, land"
git -C "$P" checkout -q main
run bin/fm-merge-local.sh lob1
echo "main=$(git -C "$P" rev-parse --short main) develop=$(git -C "$P" rev-parse --short refs/heads/develop)" | tee -a "$L"
note "project checkout on develop, land"
git -C "$P" checkout -q develop
run bin/fm-merge-local.sh lob1
{ echo "develop now: $(git -C "$P" log --oneline -1 refs/heads/develop --)"; echo "main unchanged: $(git -C "$P" log --oneline -1 refs/heads/main --)"; echo "develop == X: $([ "$(git -C "$P" rev-parse refs/heads/develop)" = "$X" ] && echo yes || echo no)"; echo "checkout clean: $([ -z "$(git -C "$P" status --porcelain)" ] && echo yes || echo no)"; echo "LANDED in checkout: $(cat "$P/LANDED")"; echo "clone origin/HEAD: $(git -C "$P" symbolic-ref refs/remotes/origin/HEAD)"; } | tee -a "$L"
note "fm-teardown judges the task landed against local develop"
run bin/fm-teardown.sh lob1
{ echo "meta gone: $([ -e "$LAB/state/lob1.meta" ] && echo no || echo yes)"; echo "tmux windows: $(tmux list-windows -t firstmate -F '#W' 2>&1 | tr '\n' ' ')"; } | tee -a "$L"
