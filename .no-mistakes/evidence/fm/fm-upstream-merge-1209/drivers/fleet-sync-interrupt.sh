#!/usr/bin/env bash
# Usage: fleet-sync-interrupt.sh <firstmate checkout root> <label>
# A lab home with one clone 1 commit behind an origin commit that rewrites
# 6000 files. (1) TERM the running bin/fm-fleet-sync.sh mid fast-forward.
# (2) SIGKILL git itself mid-checkout, then run fleet sync to read the leftover.
set -u
ROOT=$1 TAG=$2
unset NO_MISTAKES_GATE FM_GATE_REFUSE_BYPASS FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE
LAB=$(mktemp -d /tmp/fm-lab.XXXXXX); LAB=$(cd "$LAB" && pwd -P)
trap 'case "$LAB" in /private/tmp/fm-lab.*) rm -rf "$LAB";; esac' EXIT
"$ROOT/bin/fm-lab-home.sh" create "$LAB" >/dev/null
export FM_HOME="$LAB"
gi() { git -c user.name=lab -c user.email=lab@example.invalid "$@"; }
S="$LAB/seed"; git init -q -b main "$S"
mkdir -p "$S/files"; for i in $(seq 1 6000); do printf 'v1 %s\n' "$i" > "$S/files/f$i"; done
gi -C "$S" add -A; gi -C "$S" commit -q -m v1
git init -q --bare -b main "$LAB/origin.git"; git -C "$S" push -q "$LAB/origin.git" main
mkclone() { rm -rf "$LAB/projects/demo"; git clone -q "$LAB/origin.git" "$LAB/projects/demo"; }
mkclone
for i in $(seq 1 6000); do head -c 4000 /dev/urandom | base64 > "$S/files/f$i"; done
gi -C "$S" add -A; gi -C "$S" commit -q -m v2; git -C "$S" push -q "$LAB/origin.git" main
V2=$(git -C "$S" rev-parse --short HEAD)
st() { local d="$LAB/projects/demo"; echo "  HEAD=$(git -C "$d" rev-parse --short HEAD) origin/main=$(git -C "$d" rev-parse --short origin/main 2>/dev/null) dirty_paths=$(git -C "$d" status --porcelain | wc -l | tr -d ' ')"; }

echo "== [$TAG] (1) TERM bin/fm-fleet-sync.sh while its fast-forward to $V2 runs"
git -C "$LAB/projects/demo" fetch -q origin
bash "$ROOT/bin/fm-fleet-sync.sh" demo > "$LAB/sync1.out" 2>&1 &
SP=$!
# wait until git merge is running under the sync, then TERM the sync shell
for _ in $(seq 1 400); do pgrep -f "merge --ff-only" >/dev/null && break; sleep 0.01; done
sleep 0.15; kill -TERM "$SP"; wait "$SP"; rc=$?
echo "  fleet-sync exit=$rc"; sed 's/^/  out: /' "$LAB/sync1.out"; st

echo "== [$TAG] (2) SIGKILL git mid-checkout, then fleet sync reads the clone"
mkclone; git -C "$LAB/projects/demo" reset -q --hard HEAD~0
git -C "$LAB/projects/demo" fetch -q origin
git -C "$LAB/projects/demo" update-ref refs/heads/main "$(git -C "$LAB/projects/demo" rev-parse origin/main~1)"
git -C "$LAB/projects/demo" reset -q --hard origin/main~1
git -C "$LAB/projects/demo" merge --ff-only origin/main >/dev/null 2>&1 &
GP=$!; sleep 0.25; kill -KILL "$GP" 2>/dev/null; wait "$GP" 2>/dev/null
rm -f "$LAB/projects/demo/.git/index.lock"
echo "  after the kill:"; st
bash "$ROOT/bin/fm-fleet-sync.sh" demo 2>&1 | sed "s|$LAB|\$LAB|g; s/^/  out: /"
