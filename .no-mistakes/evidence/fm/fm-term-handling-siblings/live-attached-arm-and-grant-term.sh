#!/usr/bin/env bash
# Live, in a marked lab home:
#  A) arm #1 starts a real watcher; arm #2 attaches to it. One TERM to arm #2
#     must stop it promptly, record an attached cycle, and leave the watcher alive.
#  B) fm-wake-grant.sh activate while a live foreign holder owns the wake-queue
#     lock; one TERM must stop it at once (143) with no grant written.
set -u
WT=$1
LAB=$(cd "$(mktemp -d /tmp/fm-lab.XXXXXX)" && pwd -P)
"$WT/bin/fm-lab-home.sh" create "$LAB" >/dev/null
: > "$LAB/state/demo.meta"
trap 'pkill -f "$LAB" 2>/dev/null; kill $holder 2>/dev/null; rm -rf "$LAB"' EXIT
cd "$LAB"
now() { perl -MTime::HiRes=time -e 'printf "%.3f", time'; }
run() { exec env -u NO_MISTAKES_GATE -u FM_GATE_REFUSE_BYPASS -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE \
  -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u FM_PROJECTS_OVERRIDE FM_HOME="$LAB" \
  FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 "$@"; }
echo "== A) attached arm"
run "$WT/bin/fm-watch-arm.sh" > "$LAB/arm1.out" 2>&1 & arm1=$!
for _ in $(seq 1 300); do grep -q '^watcher: started pid=' "$LAB/arm1.out" && break; sleep 0.1; done
wpid=$(sed -n 's/^watcher: started pid=\([0-9]*\).*/\1/p' "$LAB/arm1.out" | head -1); echo "watcher=$wpid"
sleep 1
run "$WT/bin/fm-watch-arm.sh" > "$LAB/arm2.out" 2>&1 & arm2=$!
for _ in $(seq 1 100); do [ -s "$LAB/arm2.out" ] && break; sleep 0.1; done
sleep 1; echo "arm2 said: $(cat "$LAB/arm2.out")"
t0=$(now); kill -TERM $arm2; wait $arm2 2>/dev/null; rc=$?; t1=$(now)
echo "attached arm2 exit rc=$rc after $(echo "$t1 - $t0" | bc)s from one TERM"
echo "watcher($wpid) still alive=$(kill -0 $wpid 2>/dev/null && echo yes || echo no); arm1 still alive=$(kill -0 $arm1 2>/dev/null && echo yes || echo no)"
ls -a "$LAB/state" | tr "\n" " "; echo; grep "arm_pid=$arm2" "$LAB/state/.watch-cycle-exits.log"
kill -TERM $arm1; wait $arm1 2>/dev/null; echo "arm1 stopped rc=$?, watcher alive=$(kill -0 $wpid 2>/dev/null && echo yes || echo no)"
echo "== B) wake grant blocked on a held queue lock"
/bin/sleep 600 & holder=$!
mkdir "$LAB/state/.wake-queue.lock"; printf '%s\n' "$holder" > "$LAB/state/.wake-queue.lock/pid"
run bash "$WT/bin/fm-wake-grant.sh" activate "$$" live-term > "$LAB/grant.out" 2>&1 & g=$!
sleep 2; echo "grant alive while lock held=$(kill -0 $g 2>/dev/null && echo yes || echo no)"
t0=$(now); kill -TERM $g; wait $g; rc=$?; t1=$(now)
echo "grant exit rc=$rc after $(echo "$t1 - $t0" | bc)s from one TERM; output: $(cat "$LAB/grant.out")"
echo "grant owner record written: $([ -e "$LAB/state/.branch-eligible-owner" ] && echo YES || echo no); tmp records: $(ls -a "$LAB/state" | grep tmp | tr "\n" " ")"
echo "foreign lock holder untouched: $([ "$(cat "$LAB/state/.wake-queue.lock/pid")" = "$holder" ] && echo yes || echo no)"
