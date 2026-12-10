#!/usr/bin/env bash
# Usage: guards-drive.sh <firstmate git repo> <rev>
# Clones <rev> into a plain (non-worktree) primary-shaped checkout and pipes
# real Claude-shaped PreToolUse payloads into the cd and subagent guards from
# inside it, printing each decision, plus a per-call timing over 100 calls of
# the common (allowed) payload, and how many of those calls started jq.
set -u
SRC=$1 REV=$2
P=$(mktemp -d /tmp/fmguard.XXXXXX); P=$(cd "$P" && pwd -P)
trap 'rm -rf "$P"' EXIT
git clone -q --no-checkout "$SRC" "$P/fm" && git -C "$P/fm" checkout -q "$REV"
cd "$P/fm" || exit 1; mkdir -p state  # a primary home carries state/
mkdir -p "$P/shim"; REALJQ=$(command -v jq)
printf '#!/bin/sh\necho x >> %s/jq.calls\nexec %s "$@"\n' "$P" "$REALJQ" > "$P/shim/jq"; chmod +x "$P/shim/jq"
export PATH="$P/shim:$PATH"
cd_case() { local cmd=$1 out rc
  out=$(jq -cn --arg c "$cmd" '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c}}' | bin/fm-cd-pretool-check.sh --claude 2>&1); rc=$?
  printf 'cd-guard  rc=%s  %-45s %s\n' "$rc" "$cmd" "$(printf '%s' "$out" | head -c 110 | tr '\n' ' ')"; }
sa_case() { local tool=$1 out rc
  out=$(jq -cn --arg t "$tool" '{hook_event_name:"PreToolUse",tool_name:$t,tool_input:{}}' | bin/fm-subagent-pretool-check.sh --claude 2>&1); rc=$?
  printf 'subagent  rc=%s  %-45s %s\n' "$rc" "$tool" "$(printf '%s' "$out" | head -c 110 | tr '\n' ' ')"; }
echo "== decisions at $REV"
cd_case 'ls -la'
cd_case 'git status'
cd_case 'cd projects/foo'
cd_case 'cd projects/foo && make'
cd_case '(cd projects/foo && make)'
cd_case 'echo abcd; grep -r cdn .'
cd_case 'pushd projects/foo'
sa_case Bash
sa_case Read
sa_case Agent
sa_case Task
sa_case TaskStop
sa_case TaskCreate
sa_case mcp__x__dispatch_job
echo "== timing at $REV (100 allowed Bash 'git status' payloads through each guard)"
PAY=$(jq -cn '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:"git status"}}')
rm -f "$P/jq.calls"
s=$(python3 -c 'import time;print(time.time())')
for i in $(seq 100); do printf '%s' "$PAY" | bin/fm-cd-pretool-check.sh --claude >/dev/null 2>&1; done
m=$(python3 -c 'import time;print(time.time())')
cdjq=$( [ -f "$P/jq.calls" ] && wc -l < "$P/jq.calls" | tr -d ' ' || echo 0); rm -f "$P/jq.calls"
for i in $(seq 100); do printf '%s' "$PAY" | bin/fm-subagent-pretool-check.sh --claude >/dev/null 2>&1; done
e=$(python3 -c 'import time;print(time.time())')
sajq=$( [ -f "$P/jq.calls" ] && wc -l < "$P/jq.calls" | tr -d ' ' || echo 0)
python3 -c "print('cd-guard  : %.1f ms/call, jq started %s times' % (($m-$s)*10, '$cdjq')); print('subagent  : %.1f ms/call, jq started %s times' % (($e-$m)*10, '$sajq'))"
