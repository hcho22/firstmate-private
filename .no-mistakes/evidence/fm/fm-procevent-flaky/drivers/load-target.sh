#!/bin/bash
# load-target.sh <root> <log> <cpu-loops> <exec-churn>: one fm-procevent run under synthetic load.
R=$1 O=$2 CPU=$3 CHURN=$4
ulimit -n 256
pids=()
for _ in $(seq 1 "$CPU"); do ( while :; do :; done ) & pids+=($!); done
for _ in $(seq 1 "$CHURN"); do ( while :; do /usr/bin/true; done ) & pids+=($!); done
trap 'kill "${pids[@]}" 2>/dev/null' EXIT
cd "$R" && s=$SECONDS
bin/fm-test-run.sh tests/fm-procevent.test.sh > "$O" 2>&1
echo "exit=$? secs=$((SECONDS-s))" >> "$O"
