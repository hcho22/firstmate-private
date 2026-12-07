#!/usr/bin/env bash
# Live: a real arm whose real watcher wakes at once on a registered check. The
# check takes the cycle-ledger lock with a live foreign holder, so the arm's
# closing ledger append gives up after its 20 retries; a stand-in `sleep` frees
# the lock right after that give-up, before the arm's EXIT cleanup runs. The
# ledger must not then claim the arm was interrupted.
set -u
WT=$1 LAB=$2
"$WT/bin/fm-lab-home.sh" create "$LAB" >/dev/null
S=$LAB/state; mkdir -p "$LAB/fakebin"
/bin/sleep 600 & holder=$!
trap 'kill $holder 2>/dev/null' EXIT
cat > "$S/task.check.sh" <<CHK
#!/usr/bin/env bash
mkdir "$S/.watch-cycle-exits.lock" 2>/dev/null && printf '%s\n' $holder > "$S/.watch-cycle-exits.lock/pid"
printf 'merged: https://example.test/pr/7\n'
CHK
chmod 0700 "$S/task.check.sh"
cat > "$LAB/fakebin/sleep" <<FB
#!/bin/bash
if [ "\${1:-}" = 0.02 ] && [ "\$PPID" = "\$(cat "$LAB/arm.pid" 2>/dev/null)" ] && [ -d "$S/.watch-cycle-exits.lock" ]; then
  n=\$(( \$(cat "$LAB/tries" 2>/dev/null || echo 0) + 1 )); echo \$n > "$LAB/tries"
  if [ "\$n" -ge 21 ]; then rm -rf "$S/.watch-cycle-exits.lock"; echo "released after \$n arm retries" > "$LAB/released"; fi
fi
exec /bin/sleep "\$@"
FB
chmod +x "$LAB/fakebin/sleep"
genv() { env -u NO_MISTAKES_GATE -u FM_GATE_REFUSE_BYPASS -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE \
  -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u FM_PROJECTS_OVERRIDE FM_HOME="$LAB" "$@"; }
genv "$WT/bin/fm-check-register.sh" task >/dev/null || { echo "register failed"; exit 1; }
genv PATH="$LAB/fakebin:$PATH" FM_GUARD_GRACE=0 FM_POLL=5 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=0 \
  FM_HEARTBEAT=999999 FM_ARM_CONFIRM_TIMEOUT=60 bash -c 'echo $$ > "$1/arm.pid"; exec "$2/bin/fm-watch-arm.sh"' _ "$LAB" "$WT" > "$LAB/arm.out" 2>&1
echo "arm rc=$?"; cat "$LAB/arm.out"
cat "$LAB/released" 2>/dev/null || echo "lock never contended/released"
echo "--- ledger rows:"; cat "$S/.watch-cycle-exits.log" 2>/dev/null || echo "(no ledger file)"
if grep -q 'reason=arm-interrupted' "$S/.watch-cycle-exits.log" 2>/dev/null; then echo "VERDICT: spurious arm-interrupted row"; else echo "VERDICT: no false arm-interrupted row"; fi
