#!/usr/bin/env bash
# Drives bin/fm-proof.sh against a disposable lab FM_HOME ($1) from the gate worktree.
LAB=$1; cd "$2"; unset FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE
export FM_HOME=$LAB; S=$LAB/state; D=$LAB/data/demo-app
run() { echo "\$ bin/fm-proof.sh $1"; bin/fm-proof.sh "$1"; echo "[exit $?]"; echo; }
st() { printf '%s\n' "$2" >> "$S/$1.status"; echo "  + $1.status <- $2"; }
mkdir -p "$S"
echo "### S1 visual proof (no-mistakes ship, real headless-Chrome screenshot + published URL)"
printf 'kind=ship\nmode=no-mistakes\n' > $S/ship-nm.meta
st ship-nm "working [at=1]: implementing settings save"
st ship-nm "note [at=2]: proof: $D/ship-nm/settings-after.png https://github.com/user-attachments/assets/1234abcd"
st ship-nm "done [at=3]: PR https://github.com/example/demo/pull/7 checks green"
run ship-nm
echo "### S2 none with reason (local-only ship)"
printf 'kind=ship\nmode=local-only\n' > $S/ship-local.meta
st ship-local "note [at=1]: proof: none - CI script refactor, nothing a user can see"
st ship-local "done [at=2]: branch fm/ship-local ready"
run ship-local
echo "### S3 adversarial: ready report with no proof line"
printf 'kind=ship\nmode=direct-PR\n' > $S/ship-direct.meta
st ship-direct "done [at=1]: PR https://github.com/example/demo/pull/8 checks green proof: looks good"
run ship-direct
echo "### S3b adversarial: bare none"
st ship-direct "note [at=2]: proof: none"; st ship-direct "done [at=3]: PR https://github.com/example/demo/pull/8 checks green"
run ship-direct
echo "### S3c adversarial: URL only, no private capture"
st ship-direct "note [at=4]: proof: https://github.com/user-attachments/assets/x"; st ship-direct "done [at=5]: PR ready"
run ship-direct
echo "### S3d adversarial: capture outside the task folder (worktree/tmp)"
cp $D/ship-nm/settings-after.png $LAB/outside.png
st ship-direct "note [at=6]: proof: $LAB/outside.png"; st ship-direct "done [at=7]: PR ready"
run ship-direct
echo "### S3e adversarial: symlink inside the task folder pointing outside"
ln -s $LAB/outside.png $D/ship-direct/link.png
st ship-direct "note [at=8]: proof: $D/ship-direct/link.png"; st ship-direct "done [at=9]: PR ready"
run ship-direct
echo "### S3f adversarial: ../ traversal out of the task folder"
st ship-direct "note [at=10]: proof: $D/ship-direct/../ship-nm/settings-after.png"; st ship-direct "done [at=11]: PR ready"
run ship-direct
echo "### S3g adversarial: non-media file"
echo "it works, trust me" > $D/ship-direct/proof.txt
st ship-direct "note [at=12]: proof: $D/ship-direct/proof.txt"; st ship-direct "done [at=13]: PR ready"
run ship-direct
echo "### S3h adversarial: missing file / http url"
st ship-direct "note [at=14]: proof: $D/ship-direct/gone.png"; run ship-direct
st ship-direct "note [at=15]: proof: $D/ship-nm/settings-after.png http://evil.example/x.png"; run ship-direct
echo "### S3i recovery: corrected proof appended then ready report repeated"
cp $D/ship-nm/settings-after.png $D/ship-direct/fixed.png
st ship-direct "note [at=16]: proof: $D/ship-direct/fixed.png"; st ship-direct "done [at=17]: PR https://github.com/example/demo/pull/8 checks green"
run ship-direct
echo "### S4 scout is refused"
printf 'kind=scout\n' > $S/scout1.meta; : > $S/scout1.status; run scout1
echo "### S5 read-only: state/data tree unchanged across checks"
a=$(cd $LAB && find state data -exec ls -ld {} + | shasum); bin/fm-proof.sh ship-nm >/dev/null; bin/fm-proof.sh ship-direct >/dev/null; b=$(cd $LAB && find state data -exec ls -ld {} + | shasum); [ "$a" = "$b" ] && echo "tree unchanged" || echo "TREE CHANGED"
