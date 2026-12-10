#!/usr/bin/env bash
# Usage: fleet-sync-empty-cutoff-adversarial.sh <firstmate checkout root>
# Round 2: the 0-byte cut-off is reported as interrupted and the advised reset
# finishes it; leftovers that are NOT a single cut-off stay on the generic STUCK.
set -u
ROOT=$1
unset NO_MISTAKES_GATE FM_GATE_REFUSE_BYPASS FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE
gi() { git -c user.name=lab -c user.email=lab@example.invalid "$@"; }
setup() {
  LAB=$(mktemp -d /tmp/fm-lab.XXXXXX); LAB=$(cd "$LAB" && pwd -P)
  "$ROOT/bin/fm-lab-home.sh" create "$LAB" >/dev/null; export FM_HOME="$LAB"
  S="$LAB/seed"; git init -q -b main "$S"
  for f in a b c; do echo "old $f" > "$S/$f"; done; gi -C "$S" add -A; gi -C "$S" commit -q -m v1
  git init -q --bare -b main "$LAB/origin.git"; git -C "$S" push -q "$LAB/origin.git" main
  git clone -q "$LAB/origin.git" "$LAB/projects/demo"
  for f in a b c; do echo "new content of $f" > "$S/$f"; done; gi -C "$S" commit -q -am v2; git -C "$S" push -q "$LAB/origin.git" main
  D="$LAB/projects/demo"; git -C "$D" fetch -q origin
}
sync() { bash "$ROOT/bin/fm-fleet-sync.sh" demo 2>&1 | sed "s|$LAB|\$LAB|g"; }
done_lab() { case "$LAB" in /private/tmp/fm-lab.*) rm -rf "$LAB";; esac; }
st() { echo "  status: $(git -C "$D" status --porcelain | tr '\n' ' ')"; }

echo "== A: 0-byte cut-off, then run the advised reset, then sync again"
setup; git -C "$D" update-ref ORIG_HEAD HEAD
git -C "$D" show origin/main:a > "$D/a"; git -C "$D" show origin/main:b > "$D/b"; : > "$D/c"; st
out=$(sync); echo "  sync: $out"
cmd=$(printf '%s\n' "$out" | sed -n 's/.*finish it with: //p' | sed "s|\\\$LAB|$LAB|")
echo "  running advised: ${cmd//$LAB/\$LAB}"; eval "$cmd" >/dev/null
echo "  HEAD=$(git -C "$D" rev-parse --short HEAD) origin/main=$(git -C "$D" rev-parse --short origin/main)"; st
echo "  sync again: $(sync)"; done_lab

echo "== B: empty file plus a second file hand-edited away from the target"
setup; git -C "$D" update-ref ORIG_HEAD HEAD
git -C "$D" show origin/main:a > "$D/a"; echo "hand edit" > "$D/b"; : > "$D/c"; st
echo "  sync: $(sync)"; done_lab

echo "== C: two empty files (two partials at once)"
setup; git -C "$D" update-ref ORIG_HEAD HEAD
git -C "$D" show origin/main:a > "$D/a"; : > "$D/b"; : > "$D/c"; st
echo "  sync: $(sync)"; done_lab

echo "== D: empty untracked file that the target does not contain"
setup; git -C "$D" update-ref ORIG_HEAD HEAD
git -C "$D" show origin/main:a > "$D/a"; git -C "$D" show origin/main:b > "$D/b"; git -C "$D" show origin/main:c > "$D/c"; : > "$D/stray"; st
echo "  sync: $(sync)"; done_lab

echo "== E: same 0-byte leftover but HEAD != ORIG_HEAD (not a merge in progress)"
setup; git -C "$D" show origin/main:a > "$D/a"; git -C "$D" show origin/main:b > "$D/b"; : > "$D/c"
gi -C "$D" commit -q --allow-empty -m local; git -C "$D" update-ref ORIG_HEAD HEAD~1; st
echo "  sync: $(sync)"; done_lab
