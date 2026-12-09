#!/usr/bin/env bash
# Live driver: run fm-check-register.sh from <tree> with its staged chmod held
# in a 30s child, send ONE TERM to the script, and report exit status, time to
# exit, whether the held child was still running, and staged/published files.
set -u
tree=$1 label=$2
w=$(mktemp -d /tmp/fm-term-reg.XXXXXX)
mkdir -p "$w/home/state" "$w/fakebin"
printf "printf 'custom-ready\\\\n'\n" > "$w/home/state/t1.check.sh"; chmod 0700 "$w/home/state/t1.check.sh"
realchmod=$(command -v chmod)
cat > "$w/fakebin/chmod" <<SH
#!/bin/bash
case "\$1" in 0600) echo \$\$ > "$w/child"; /bin/sleep 30 ;; esac
exec "$realchmod" "\$@"
SH
/bin/chmod +x "$w/fakebin/chmod"
PATH="$w/fakebin:$PATH" FM_HOME="$w/home" "$tree/bin/fm-check-register.sh" t1 > "$w/out" 2>&1 &
pid=$!
while [ ! -s "$w/child" ]; do sleep 0.05; done
sleep 0.3
t0=$(perl -MTime::HiRes=time -e 'printf "%.2f", time')
kill -TERM "$pid"
wait "$pid"; rc=$?
t1=$(perl -MTime::HiRes=time -e 'printf "%.2f", time')
child=$(cat "$w/child")
if kill -0 "$child" 2>/dev/null; then alive=yes; kill "$child"; else alive=no; fi
echo "[$label] fm-check-register.sh: one TERM while chmod child blocked (30s)"
echo "[$label]   exit=$rc  seconds_to_exit=$(echo "$t1 - $t0" | bc)  held_child_still_running_at_exit=$alive"
echo "[$label]   published trust record: $( [ -e "$w/home/state/t1.check-trust" ] && echo PRESENT || echo absent)"
echo "[$label]   leftover staged files: $(ls -A "$w/home/state" | grep -c '^\.fm-custom-check-trust' )"
echo "[$label]   script output: $(tr '\n' ' ' < "$w/out")"
rm -rf "$w"
