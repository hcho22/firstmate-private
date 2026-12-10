#!/usr/bin/env bash
# Usage: wake-drain-presented.sh <firstmate checkout root> <label>
# A lab home with two queued wakes: main drains them, then a guarded command
# runs mid-handling, a late wake arrives, and main acknowledges.
set -u
ROOT=$1 TAG=$2
unset NO_MISTAKES_GATE FM_GATE_REFUSE_BYPASS FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE
LAB=$(mktemp -d /tmp/fm-lab.XXXXXX); LAB=$(cd "$LAB" && pwd -P)
trap 'case "$LAB" in /private/tmp/fm-lab.*) rm -rf "$LAB";; esac' EXIT
"$ROOT/bin/fm-lab-home.sh" create "$LAB" >/dev/null 2>&1 || mkdir -p "$LAB/state" "$LAB/data" "$LAB/config"
export FM_HOME="$LAB"
printf 'window=test:fm-x\nkind=ship\n' > "$LAB/state/x.meta"
enq() { bash -c '. "$1/bin/fm-wake-lib.sh"; fm_wake_append "$2" "$3" "$4"' _ "$ROOT" "$@"; }
show() { sed "s|$LAB|\$LAB|g" | grep -v -E '^●|WARNING: watcher still down' ; }
enq stale "fleet:w2:p3" "stale: fleet:w2:p3 (idle 400s, possible wedge, escalation 1)"
enq check "merge-poll" "check: merge landed"
echo "== [$TAG] main runs bin/fm-wake-drain.sh (2 rows queued)"
bash "$ROOT/bin/fm-wake-drain.sh" > "$LAB/d.out" 2> "$LAB/d.err"; echo "[rc=$?]"
echo "-- stdout:"; show < "$LAB/d.out"; echo "-- stderr:"; show < "$LAB/d.err"
echo "== [$TAG] a guarded command mid-handling (bin/fm-guard.sh)"
bash "$ROOT/bin/fm-guard.sh" 2>&1 | show
echo "== [$TAG] a late wake arrives, guard again"
enq signal "late-task" "signal: late arrival"
bash "$ROOT/bin/fm-guard.sh" 2>&1 | show
ACK=$(sed -n 's/^WAKE_ACK_REQUIRED: *//p' "$LAB/d.err" | head -1)
echo "== [$TAG] main acknowledges: $ACK" | sed "s|$ROOT|<root>|g"
seq=$(sed -n 's/.*--ack-through \([0-9]*\).*/\1/p' <<<"$ACK"); gen=$(sed -n 's/.*--recovery-generation \([^ ]*\).*/\1/p' <<<"$ACK")
bash "$ROOT/bin/fm-wake-drain.sh" --ack-through "$seq" --recovery-generation "$gen" 2>&1 | show; echo "[rc=${PIPESTATUS[0]}]"
echo "== [$TAG] guard after the acknowledgement"
bash "$ROOT/bin/fm-guard.sh" 2>&1 | show
