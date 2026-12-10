#!/usr/bin/env bash
# Usage: fleet-sync-unlinked-cutoff.sh <firstmate checkout root>
# git replaces a tracked file by unlinking it and then creating it O_EXCL. A
# SIGKILL in between leaves that path absent (' D') while the target commit
# still has it. Deterministic version of that leftover.
set -u
ROOT=$1
unset NO_MISTAKES_GATE FM_GATE_REFUSE_BYPASS FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE
gi() { git -c user.name=lab -c user.email=lab@example.invalid "$@"; }
LAB=$(mktemp -d /tmp/fm-lab.XXXXXX); LAB=$(cd "$LAB" && pwd -P)
trap 'case "$LAB" in /private/tmp/fm-lab.*) rm -rf "$LAB";; esac' EXIT
"$ROOT/bin/fm-lab-home.sh" create "$LAB" >/dev/null; export FM_HOME="$LAB"
S="$LAB/seed"; git init -q -b main "$S"
for f in a b c; do echo "old $f" > "$S/$f"; done; gi -C "$S" add -A; gi -C "$S" commit -q -m v1
git init -q --bare -b main "$LAB/origin.git"; git -C "$S" push -q "$LAB/origin.git" main
git clone -q "$LAB/origin.git" "$LAB/projects/demo"
for f in a b c; do echo "new content of $f" > "$S/$f"; done; gi -C "$S" commit -q -am v2; git -C "$S" push -q "$LAB/origin.git" main
D="$LAB/projects/demo"; git -C "$D" fetch -q origin
git -C "$D" update-ref ORIG_HEAD HEAD
git -C "$D" show origin/main:a > "$D/a"; git -C "$D" show origin/main:b > "$D/b"; rm "$D/c"
echo "== a, b at target; c unlinked, not yet re-created; target has c: $(git -C "$D" cat-file -t origin/main:c)"
echo "  status: $(git -C "$D" status --porcelain | tr '\n' ' ')"
echo "  sync: $(bash "$ROOT/bin/fm-fleet-sync.sh" demo 2>&1 | sed "s|$LAB|\$LAB|g")"
