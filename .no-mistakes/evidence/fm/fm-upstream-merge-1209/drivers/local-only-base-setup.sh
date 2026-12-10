#!/usr/bin/env bash
# Usage: local-only-base-setup.sh <firstmate worktree> <out-env-file>
# Mints a marked lab home with a project whose origin has main + develop.
set -eu
WT=$1 OUT=$2
LAB=$(mktemp -d /tmp/fm-lab.XXXXXX); LAB=$(cd "$LAB" && pwd -P)
"$WT/bin/fm-lab-home.sh" create "$LAB" >/dev/null
TMUXD=$("$WT/bin/fm-lab-home.sh" tmux-dir "$LAB")
mkdir -p "$LAB/origin" "$LAB/bin" "$LAB/treehouse"
git init -q --bare -b main "$LAB/origin/demo.git"
S="$LAB/seed"; git init -q -b main "$S"
git -C "$S" -c user.name=lab -c user.email=lab@example.invalid commit -q --allow-empty -m "main: root"
echo base > "$S/README"; git -C "$S" add README
git -C "$S" -c user.name=lab -c user.email=lab@example.invalid commit -q -m "main: readme"
git -C "$S" checkout -q -b develop
echo dev > "$S/DEVELOP"; git -C "$S" add DEVELOP
git -C "$S" -c user.name=lab -c user.email=lab@example.invalid commit -q -m "develop: only on develop"
git -C "$S" push -q "$LAB/origin/demo.git" main develop
git -C "$LAB/origin/demo.git" symbolic-ref HEAD refs/heads/main
git clone -q "$LAB/origin/demo.git" "$LAB/projects/demo"
cat > "$LAB/bin/pi" <<PI
#!/bin/sh
case "\$1" in --help|-h|--version|-v) echo "pi stand-in 0.0"; exit 0;; esac
pwd > "$LAB/pi-launch.cwd"
exec sleep 3600
PI
chmod +x "$LAB/bin/pi"
printf 'LAB=%s\nTMUXD=%s\n' "$LAB" "$TMUXD" > "$OUT"
