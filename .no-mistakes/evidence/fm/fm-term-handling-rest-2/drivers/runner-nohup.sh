#!/bin/bash
# Usage: runner-nohup.sh <worktree> <base-commit>
# Starts fm-test-run.sh with HUP and TERM ignored (as under nohup) on a fixture suite that
# traps each stop signal, at base and target, and prints the runner transcript.
WT=$1 BASE=$2
for label in base target; do
  W=$(mktemp -d /tmp/fmrun.XXXX); repo=$W/repo; mkdir -p "$repo/bin" "$repo/tests" "$W/src"
  if [ $label = base ]; then git -C "$WT" archive "$BASE" bin tests/git-config-helpers.sh | tar -x -C "$W/src"; src=$W/src; else src=$WT; fi
  for f in fm-test-run.sh fm-timeout-lib.sh fm-test-run-reap.sh fm-remote-job-lib.sh fm-remote-job-worker.sh fm-mkdir-lib.sh; do cp "$src/bin/$f" "$repo/bin/"; done
  chmod +x "$repo/bin"/*.sh; cp "$src/tests/git-config-helpers.sh" "$repo/tests/"; echo fixture > "$repo/AGENTS.md"
  cat > "$repo/tests/fm-stop-trap-fixture.test.sh" <<'SH'
#!/usr/bin/env bash
for sig in INT QUIT HUP TERM; do
  caught=; trap 'caught=1' "$sig"; kill -"$sig" "$$"
  deadline=$((SECONDS + 5))
  while [ -z "$caught" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.1; done
  [ -n "$caught" ] || { echo "not ok - $sig reached the script ignored"; exit 1; }
  echo "ok - the script trapped $sig"
done
SH
  echo "===== [$label] runner started with HUP and TERM ignored ====="
  (cd "$repo" && perl -e '$SIG{HUP} = $SIG{TERM} = "IGNORE"; exec @ARGV' bin/fm-test-run.sh --jobs 1 tests/fm-stop-trap-fixture.test.sh) 2>&1 | grep -E '^(ok|not ok) - the script|^FM_TEST_END|fm-test-run:'
  echo "[$label] runner rc=${PIPESTATUS[0]}"
  rm -rf -- "$W"
done
