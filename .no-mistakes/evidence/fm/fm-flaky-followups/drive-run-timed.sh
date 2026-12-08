#!/bin/bash
# Drive fm_run_timed's perl runner N times under bash 3.2 (the lib turns on
# set -m itself around the fork), capturing everything on the caller's stderr.
# usage: drive-run-timed.sh <lib> <iterations>
lib=$1; n=$2; perl_only=$(mktemp -d); ln -s "$(command -v perl)" "$perl_only/perl"
for b in bash sleep; do ln -s "$(command -v $b)" "$perl_only/$b"; done
setpgid=0; other=0; wrong=0; sample=''
for i in $(seq "$n"); do
  err=$( ( . "$lib"; PATH=$perl_only fm_run_timed 5 bash -c 'echo out; echo cmd-err >&2; exit 3' >/dev/null ) 2>&1 )
  rc=$?
  case "$err" in
    cmd-err) ;;
    *setpgid*) setpgid=$((setpgid+1)); [ -n "$sample" ] || sample=$err ;;
    *) other=$((other+1)); printf 'iter %s stderr=%q\n' "$i" "$err" ;;
  esac
  [ "$rc" -eq 3 ] || wrong=$((wrong+1))
done
echo "iterations=$n setpgid_noise=$setpgid other_unexpected_stderr=$other wrong_status=$wrong"
[ -z "$sample" ] || printf 'sample noisy stderr: %q\n' "$sample"
rm -rf "$perl_only"
