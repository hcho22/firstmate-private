#!/usr/bin/env bash
# Live driver: start fm-test-run.sh from <tree> with HUP and TERM ignored (as
# under nohup) and run a suite that traps INT, QUIT, HUP, and TERM on itself.
set -u
tree=$1 label=$2
w=$(mktemp -d /tmp/fm-runner-trap.XXXXXX); repo="$w/repo"; mkdir -p "$repo/bin" "$repo/tests"
for f in fm-test-run.sh fm-timeout-lib.sh fm-test-run-reap.sh fm-remote-job-lib.sh fm-remote-job-worker.sh fm-mkdir-lib.sh; do cp "$tree/bin/$f" "$repo/bin/"; done
chmod +x "$repo/bin"/*.sh; cp "$tree/tests/git-config-helpers.sh" "$repo/tests/"; echo fixture > "$repo/AGENTS.md"
cat > "$repo/tests/fm-stop-trap-fixture.test.sh" <<'SH'
#!/usr/bin/env bash
for sig in INT QUIT HUP TERM; do
  caught=; trap 'caught=1' "$sig"; kill -"$sig" "$$"
  deadline=$((SECONDS + 5)); while [ -z "$caught" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.1; done
  [ -n "$caught" ] && echo "ok - the suite trapped $sig" || echo "not ok - $sig reached the suite ignored"
done
SH
chmod +x "$repo/tests/fm-stop-trap-fixture.test.sh"
(cd "$repo" && git init -q && git add -A && git -c user.email=x@x -c user.name=x commit -qm fixture)
(cd "$repo" && perl -e '$SIG{HUP} = $SIG{TERM} = "IGNORE"; exec @ARGV' bin/fm-test-run.sh --jobs 1 tests/fm-stop-trap-fixture.test.sh) > "$w/out" 2>&1; rc=$?
echo "[$label] runner started with HUP/TERM ignored: exit=$rc"; grep -E '^(not )?ok - the suite' "$w/out" | sed "s/^/[$label]   /"
rm -rf "$w"
