#!/bin/bash
# Usage: afk-launch-term-root-state.sh <worktree> <commit>
# Reproduces tests/fm-afk-return.test.sh test_term_stops_a_launch_blocked_in_a_child in an
# isolated archive of <commit>: hold the launcher lock, hold the poll sleep, TERM the launch,
# then report its exit status and whether the code root grew a state/ directory.
WT=$1 C=$2
T=$(mktemp -d /tmp/afkterm.XXXX); R=$T/root; mkdir -p "$R"; git -C "$WT" archive "$C" | tar -x -C "$R"
D=$T/case; mkdir -p "$D/home/state" "$D/home/data" "$D/home/config" "$D/fakebin"
mkdir "$D/home/state/.afk-launch.lock"; /bin/sleep 300 & holder=$!; echo $holder > "$D/home/state/.afk-launch.lock/pid"
bash -c '. "$1"; fm_pid_identity "$2"' _ "$R/bin/fm-wake-lib.sh" "$holder" > "$D/home/state/.afk-launch.lock/pid-identity"
cat > "$D/fakebin/sleep" <<SH
#!/bin/bash
if [ -s "$D/pid" ] && [ "\$PPID" = "\$(cat "$D/pid")" ] && /bin/mkdir "$D/held" 2>/dev/null; then echo \$\$ > "$D/child"; exec /bin/sleep 120; fi
exec /bin/sleep "\$@"
SH
chmod +x "$D/fakebin/sleep"
( PATH="$D/fakebin:$PATH" FM_HOME="$D/home" FM_STATE_OVERRIDE="$D/home/state" \
  exec /bin/sh -c 'echo $$ > "$0"; exec bash -x "$@"' "$D/pid" "$R/bin/fm-afk-launch.sh" stop > "$D/out" 2>&1 ) &
w=$!
for i in $(seq 300); do [ -s "$D/child" ] && break; /bin/sleep 0.1; done
echo "launch blocked in held child: $([ -s "$D/child" ] && echo yes || echo no); code-root state/ before TERM: $([ -e "$R/state" ] && echo present || echo absent)"
kill -TERM "$(cat "$D/pid")"; wait $w; echo "launch exit status after one TERM: $?"
echo "code-root state/ after TERM: $([ -e "$R/state" ] && echo PRESENT || echo absent)"
echo "--- xtrace lines after the TERM that touch a state path ---"
awk -v c="$(cat "$D/child")" 'f; /sleep/ {f=1}' "$D/out" | grep -nE 'state|FM_HOME|mkdir|cd ' | tail -15
kill "$(cat "$D/child")" $holder 2>/dev/null
rm -rf -- "$T"
