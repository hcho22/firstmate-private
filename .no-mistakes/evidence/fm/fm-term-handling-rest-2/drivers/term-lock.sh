#!/usr/bin/env bash
# Live driver: fm-lock.sh from <tree> waits on a claim lock (state/.lock.acquire)
# held by a live foreign process; its lock-poll sleep is held for 20s. Send ONE
# TERM to fm-lock.sh and report status, time to exit, and lock state.
set -u
tree=$1 label=$2
w=$(mktemp -d /tmp/fm-term-lock.XXXXXX)
mkdir -p "$w/home/state" "$w/fakebin"
/bin/sleep 120 & holder=$!
mkdir "$w/home/state/.lock.acquire"; echo "$holder" > "$w/home/state/.lock.acquire/pid"
cat > "$w/fakebin/sleep" <<SH
#!/bin/bash
if mkdir "$w/held" 2>/dev/null; then echo \$\$ > "$w/child"; exec /bin/sleep 20; fi
exec /bin/sleep "\$@"
SH
chmod +x "$w/fakebin/sleep"
env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_PID PATH="$w/fakebin:$PATH" FM_HOME="$w/home" FM_STATE_OVERRIDE="$w/home/state" \
  bash "$tree/bin/fm-lock.sh" > "$w/out" 2>&1 &
pid=$!
while [ ! -s "$w/child" ]; do sleep 0.05; done
sleep 0.3
t0=$(perl -MTime::HiRes=time -e 'printf "%.2f", time')
kill -TERM "$pid"; wait "$pid"; rc=$?
t1=$(perl -MTime::HiRes=time -e 'printf "%.2f", time')
child=$(cat "$w/child"); if kill -0 "$child" 2>/dev/null; then alive=yes; kill "$child"; else alive=no; fi
echo "[$label] fm-lock.sh: one TERM while waiting on a foreign claim lock (poll sleep held 20s)"
echo "[$label]   exit=$rc  seconds_to_exit=$(echo "$t1 - $t0" | bc)  held_child_still_running_at_exit=$alive"
echo "[$label]   session lock state/.lock written: $( [ -e "$w/home/state/.lock" ] && echo YES || echo no)  foreign claim holder intact: $( [ "$(cat "$w/home/state/.lock.acquire/pid" 2>/dev/null)" = "$holder" ] && echo yes || echo NO)"
kill "$holder" 2>/dev/null; rm -rf "$w"
