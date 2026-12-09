#!/bin/bash
# Usage: fm-lock-term.sh <worktree> <base-commit>
# Drives bin/fm-lock.sh (base vs target) blocked on a foreign claim lock, TERMs it once,
# and reports exit status, latency, and lock state.
WT=$1 BASE=$2
W=$(mktemp -d /tmp/fmterm.XXXX); mkdir -p "$W/base"; git -C "$WT" archive "$BASE" bin | tar -x -C "$W/base"
drive() {
  local label=$1 root=$2 H="$W/$1"; mkdir -p "$H/state" "$H/config" "$H/fakebin"
  mkdir "$H/state/.lock.acquire"; /bin/sleep 600 & local holder=$!; echo $holder > "$H/state/.lock.acquire/pid"
  printf '#!/bin/bash\nexec /bin/sleep 30.%s\n' "$label" > "$H/fakebin/sleep"; chmod +x "$H/fakebin/sleep"
  ln -sf /bin/bash "$H/claude"
  ( cd "$WT"; env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_PID PATH="$H/fakebin:$PATH" FM_HOME="$H" FM_STATE_OVERRIDE="$H/state" \
     "$H/claude" -c 'bash "$1" & echo $! > "$2"; wait $!' _ "$root/bin/fm-lock.sh" "$H/pid" >"$H/out" 2>&1; echo "harness-rc=$?" >> "$H/out" ) &
  local w=$! i
  for i in $(seq 150); do pgrep -f "sleep 30.$label" >/dev/null && break; /bin/sleep 0.1; done
  local t0=$SECONDS; kill -TERM "$(cat "$H/pid")"
  for i in $(seq 450); do kill -0 $w 2>/dev/null || break; /bin/sleep 0.1; done
  echo "[$label] one TERM to fm-lock.sh blocked in its poll child: exited after $((SECONDS-t0))s; $(tail -1 "$H/out"); session lock written: $([ -e "$H/state/.lock" ] && echo yes || echo no); foreign claim holder intact: $([ "$(cat "$H/state/.lock.acquire/pid")" = $holder ] && echo yes || echo no)"
  pkill -f "sleep 30.$label"; kill $holder
}
drive base "$W/base"; drive target "$WT"
rm -rf -- "$W"
