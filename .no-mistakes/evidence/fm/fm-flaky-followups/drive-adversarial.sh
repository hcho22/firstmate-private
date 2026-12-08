#!/bin/bash
# Adversarial drives of fm_run_timed's perl runner under bash 3.2.
W=$1; P=$(mktemp -d); for t in perl bash sleep; do ln -s "$(command -v $t)" $P/$t; done
echo "bash: $BASH_VERSION"
echo "== closed caller stderr: command still runs, status passes through"
( . $W/bin/fm-timeout-lib.sh; PATH=$P fm_run_timed 5 bash -c 'echo ran; echo e >&2; exit 4' ) 2>&-; echo "rc=$?"
echo "== bound expiry still returns 124 and kills the command (sleep 30 under a 1s bound)"
s=$(date +%s); ( . $W/bin/fm-timeout-lib.sh; PATH=$P fm_run_timed 1 sleep 30 ); echo "rc=$? elapsed=$(( $(date +%s)-s ))s"
echo "== piped stdin still reaches the command"
echo piped | ( . $W/bin/fm-timeout-lib.sh; PATH=$P fm_run_timed 5 bash -c 'read l; echo "got:$l"' ); echo "rc=$?"
echo "== caller's 2>&1 capture still receives the command's stderr"
out=$( ( . $W/bin/fm-timeout-lib.sh; PATH=$P fm_run_timed 5 bash -c 'echo to-err >&2' ) 2>&1 ); printf 'captured=%q\n' "$out"
echo "== fd 3 is not leaked to the command"
( . $W/bin/fm-timeout-lib.sh; PATH=$P fm_run_timed 5 bash -c '{ : >&3; } 2>/dev/null && echo fd3-open || echo fd3-closed' )
echo "== caller job control state preserved (set +m before/after)"
( . $W/bin/fm-timeout-lib.sh; PATH=$P fm_run_timed 5 bash -c 'exit 0'; case $- in *m*) echo monitor-left-on;; *) echo monitor-off;; esac )
rm -rf $P
