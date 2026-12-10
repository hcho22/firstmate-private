#!/usr/bin/env bash
# Usage: fleet-sync-killed-git-trials.sh <firstmate checkout root> <trials>
# SIGKILL a real `git merge --ff-only` mid-checkout (3000 rewritten files) at
# varying delays, then let bin/fm-fleet-sync.sh read the leftover clone.
set -u
ROOT=$1 N=${2:-8}
unset NO_MISTAKES_GATE FM_GATE_REFUSE_BYPASS FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE
LAB=$(mktemp -d /tmp/fm-lab.XXXXXX); LAB=$(cd "$LAB" && pwd -P)
trap 'case "$LAB" in /private/tmp/fm-lab.*) rm -rf "$LAB";; esac' EXIT
"$ROOT/bin/fm-lab-home.sh" create "$LAB" >/dev/null; export FM_HOME="$LAB"
gi() { git -c user.name=lab -c user.email=lab@example.invalid "$@"; }
S="$LAB/seed"; git init -q -b main "$S"; mkdir -p "$S/files"
for i in $(seq 1 3000); do printf 'v1 %s\n' "$i" > "$S/files/f$i"; done
gi -C "$S" add -A; gi -C "$S" commit -q -m v1
git init -q --bare -b main "$LAB/origin.git"; git -C "$S" push -q "$LAB/origin.git" main
for i in $(seq 1 3000); do head -c 30000 /dev/urandom | base64 > "$S/files/f$i"; done
gi -C "$S" add -A; gi -C "$S" commit -q -m v2; git -C "$S" push -q "$LAB/origin.git" main
D="$LAB/projects/demo"
for t in $(seq 1 "$N"); do
  rm -rf "$D"; git clone -q "$LAB/origin.git" "$D"
  git -C "$D" reset -q --hard origin/main~1
  delay=$(awk -v t="$t" 'BEGIN{printf "%.2f", 0.05 + 0.04*t}')
  git -C "$D" merge --ff-only origin/main >/dev/null 2>&1 & GP=$!
  sleep "$delay"; kill -KILL "$GP" 2>/dev/null; wait "$GP" 2>/dev/null
  rm -f "$D/.git/index.lock"
  summ=$(git -C "$D" status --porcelain | cut -c1-2 | sort | uniq -c | tr -s ' ' | tr '\n' ';')
  empties=$(git -C "$D" status --porcelain | awk '$1=="M"{print $2}' | while read -r p; do [ -s "$D/$p" ] || echo x; done | wc -l | tr -d ' ')
  out=$(bash "$ROOT/bin/fm-fleet-sync.sh" demo 2>&1 | sed "s|$LAB|\$LAB|g")
  echo "trial $t (kill after ${delay}s): status[$summ] empty_files=$empties -> $out"
done
