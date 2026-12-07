#!/usr/bin/env bash
# Run a firstmate script as the lab primary would: lab FM_HOME, lab tmux socket as $TMUX, lab treehouse root.
LAB=$(cat /Users/hcho/.no-mistakes/evidence/01M98CRZ6NVPWKJTKW1GJXD5GM/round4/drivers/LAB)
WT=/Users/hcho/.no-mistakes/worktrees/5e4a80ba0eae/01M98CRZ6NVPWKJTKW1GJXD5GM
sock=$(TMUX_TMPDIR="$LAB/tmux" tmux -L fm-lab display -p -t primary '#{socket_path},#{pid},#{session_id}' | tr -d '$')
cd "$WT"
exec env -u FM_GATE_REFUSE_BYPASS -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u FM_PROJECTS_OVERRIDE   FM_HOME="$LAB" TREEHOUSE_ROOT="$LAB/treehouse" TMUX_TMPDIR="$LAB/tmux" TMUX="$sock" TMUX_PANE=%0 "$@"
