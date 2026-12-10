#!/usr/bin/env bash
# Usage: fleet-sync-empty-cutoff.sh <firstmate checkout root>
# Deterministic interrupted fast-forward leftover: HEAD == ORIG_HEAD, two of
# three changed files already at the target, and the third cut off after
# K bytes. Runs bin/fm-fleet-sync.sh for K = 0 (file created, nothing written
# yet) and K = 1.
set -u
ROOT=$1
unset NO_MISTAKES_GATE FM_GATE_REFUSE_BYPASS
gi() { git -c user.name=lab -c user.email=lab@example.invalid "$@"; }
for K in 0 1; do
  LAB=$(mktemp -d /tmp/fm-lab.XXXXXX); LAB=$(cd "$LAB" && pwd -P)
  "$ROOT/bin/fm-lab-home.sh" create "$LAB" >/dev/null; export FM_HOME="$LAB"
  S="$LAB/seed"; git init -q -b main "$S"
  for f in a b c; do echo "old $f" > "$S/$f"; done; gi -C "$S" add -A; gi -C "$S" commit -q -m v1
  git init -q --bare -b main "$LAB/origin.git"; git -C "$S" push -q "$LAB/origin.git" main
  git clone -q "$LAB/origin.git" "$LAB/projects/demo"
  for f in a b c; do echo "new content of $f" > "$S/$f"; done; gi -C "$S" commit -q -am v2; git -C "$S" push -q "$LAB/origin.git" main
  D="$LAB/projects/demo"; git -C "$D" fetch -q origin
  git -C "$D" update-ref ORIG_HEAD HEAD          # merge records ORIG_HEAD first
  git -C "$D" show origin/main:a > "$D/a"         # written
  git -C "$D" show origin/main:b > "$D/b"         # written
  if [ "$K" -eq 0 ]; then : > "$D/c"; else git -C "$D" show origin/main:c | head -c "$K" > "$D/c"; fi   # cut off after K bytes
  echo "== cut-off file holds $K byte(s); status: $(git -C "$D" status --porcelain | tr '\n' ' ')"
  bash "$ROOT/bin/fm-fleet-sync.sh" demo 2>&1 | sed "s|$LAB|\$LAB|g"
  case "$LAB" in /private/tmp/fm-lab.*) rm -rf "$LAB";; esac
done
