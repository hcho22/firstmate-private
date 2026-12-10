#!/usr/bin/env bash
# Usage: fleet-sync-unlinked-adversarial.sh <firstmate checkout root>
# Round 3: a single path unlinked (not re-created) by a cut-off fast-forward is
# reported as interrupted and the advised reset finishes it; deletions that are
# NOT that leftover stay on the generic STUCK report.
set -u
ROOT=$1
unset NO_MISTAKES_GATE FM_GATE_REFUSE_BYPASS FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE
gi() { git -c user.name=lab -c user.email=lab@example.invalid "$@"; }
# setup [files changed by v2] (default: a b c)
setup() {
  local changed=${1:-"a b c"}
  LAB=$(mktemp -d /tmp/fm-lab.XXXXXX); LAB=$(cd "$LAB" && pwd -P)
  "$ROOT/bin/fm-lab-home.sh" create "$LAB" >/dev/null; export FM_HOME="$LAB"
  S="$LAB/seed"; git init -q -b main "$S"
  for f in a b c; do echo "old $f" > "$S/$f"; done; gi -C "$S" add -A; gi -C "$S" commit -q -m v1
  git init -q --bare -b main "$LAB/origin.git"; git -C "$S" push -q "$LAB/origin.git" main
  git clone -q "$LAB/origin.git" "$LAB/projects/demo"
  for f in $changed; do echo "new content of $f" > "$S/$f"; done; gi -C "$S" commit -q -am v2; git -C "$S" push -q "$LAB/origin.git" main
  D="$LAB/projects/demo"; git -C "$D" fetch -q origin
}
tgt() { git -C "$D" show "origin/main:$1" > "$D/$1"; }
sync() { bash "$ROOT/bin/fm-fleet-sync.sh" demo 2>&1 | sed "s|$LAB|\$LAB|g"; }
done_lab() { case "$LAB" in /private/tmp/fm-lab.*) rm -rf "$LAB";; esac; }
st() { echo "  status: $(git -C "$D" status --porcelain | tr '\n' ' ')"; }

echo "== F: a, b at target, c unlinked; run the advised reset, then sync again"
setup; git -C "$D" update-ref ORIG_HEAD HEAD; tgt a; tgt b; rm "$D/c"; st
out=$(sync); echo "  sync: $out"
cmd=$(printf '%s\n' "$out" | sed -n 's/.*finish it with: //p' | sed "s|\\\$LAB|$LAB|")
echo "  running advised: ${cmd//$LAB/\$LAB}"; eval "$cmd" >/dev/null
echo "  HEAD=$(git -C "$D" rev-parse --short HEAD) origin/main=$(git -C "$D" rev-parse --short origin/main) c=$(cat "$D/c")"; st
echo "  sync again: $(sync)"; done_lab

echo "== G: target changes only a, b; c (unchanged by the fast-forward) deleted by hand"
setup "a b"; git -C "$D" update-ref ORIG_HEAD HEAD; tgt a; tgt b; rm "$D/c"; st
echo "  sync: $(sync)"; done_lab

echo "== H: c unlinked AND b left empty (two partials at once)"
setup; git -C "$D" update-ref ORIG_HEAD HEAD; tgt a; : > "$D/b"; rm "$D/c"; st
echo "  sync: $(sync)"; done_lab

echo "== I: b and c both unlinked (two missing paths)"
setup; git -C "$D" update-ref ORIG_HEAD HEAD; tgt a; rm "$D/b" "$D/c"; st
echo "  sync: $(sync)"; done_lab

echo "== J: c unlinked plus b hand-edited away from the target"
setup; git -C "$D" update-ref ORIG_HEAD HEAD; tgt a; echo "hand edit" > "$D/b"; rm "$D/c"; st
echo "  sync: $(sync)"; done_lab

echo "== K: same unlinked leftover but HEAD != ORIG_HEAD (no fast-forward in flight)"
setup; tgt a; tgt b; rm "$D/c"
gi -C "$D" commit -q --allow-empty -m local; git -C "$D" update-ref ORIG_HEAD HEAD~1; st
echo "  sync: $(sync)"; done_lab

echo "== L: c unlinked plus a staged change (index touched)"
setup; git -C "$D" update-ref ORIG_HEAD HEAD; tgt a; tgt b; git -C "$D" add a; rm "$D/c"; st
echo "  sync: $(sync)"; done_lab
