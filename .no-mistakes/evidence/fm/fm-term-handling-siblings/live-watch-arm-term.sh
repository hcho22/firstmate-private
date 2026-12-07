#!/usr/bin/env bash
# Live: start the real fm-watch-arm.sh (which starts a real fm-watch.sh watcher)
# in a marked lab home, TERM the arm once, and observe how it stops.
set -u
WT=$1
LAB=$(cd "$(mktemp -d /tmp/fm-lab.XXXXXX)" && pwd -P)
"$WT/bin/fm-lab-home.sh" create "$LAB" >/dev/null
: > "$LAB/state/demo.meta"
trap 'pkill -f "$LAB" 2>/dev/null; rm -rf "$LAB"' EXIT
cd "$LAB"
echo "lab=$LAB bash=$BASH_VERSION"
env -u NO_MISTAKES_GATE -u FM_GATE_REFUSE_BYPASS -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE \
  -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u FM_PROJECTS_OVERRIDE FM_HOME="$LAB" \
  FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 \
  "$WT/bin/fm-watch-arm.sh" > "$LAB/arm.out" 2>&1 &
arm=$!
for _ in $(seq 1 300); do grep -q '^watcher: started pid=' "$LAB/arm.out" 2>/dev/null && break; sleep 0.1; done
cat "$LAB/arm.out"
wpid=$(sed -n 's/^watcher: started pid=\([0-9]*\).*/\1/p' "$LAB/arm.out" | head -1)
[ -n "$wpid" ] || { echo "no watcher started"; kill -KILL $arm; exit 1; }
sleep 2
echo "before TERM: arm alive=$(kill -0 $arm 2>/dev/null && echo yes || echo no) watcher($wpid) alive=$(kill -0 $wpid 2>/dev/null && echo yes || echo no)"
echo "lock: $(cat "$LAB/state/.watch.lock"/pid 2>/dev/null || cat "$LAB/state/.watch.lock" 2>/dev/null)"
t0=$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
kill -TERM $arm
wait $arm; rc=$?
t1=$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
echo "arm exit rc=$rc after $(echo "$t1 - $t0" | bc)s from one TERM"
sleep 0.5
echo "after: watcher($wpid) alive=$(kill -0 $wpid 2>/dev/null && echo yes || echo no)"
echo "lock left: $(ls -a "$LAB/state" | grep -E '^\.watch\.lock' || echo none)"
echo "temp outputs left: $(ls -a "$LAB/state" | grep -c '^\.watch-arm-output\.')"
echo "--- cycle ledger:"; cat "$LAB/state/.watch-cycle-exits.log" 2>/dev/null
