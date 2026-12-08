#!/bin/bash
# load-compare.sh <target-root> <base-root> <outdir> <cpu-loops> <exec-churn>
# Runs tests/fm-procevent.test.sh from the target and base trees concurrently
# under bounded synthetic host load, with the gate's 256 fd limit.
T=$1 B=$2 O=$3 CPU=$4 CHURN=$5
ulimit -n 256
pids=()
for _ in $(seq 1 "$CPU"); do ( while :; do :; done ) & pids+=($!); done
for _ in $(seq 1 "$CHURN"); do ( while :; do /usr/bin/true; done ) & pids+=($!); done
trap 'kill "${pids[@]}" 2>/dev/null' EXIT
( cd "$T" && s=$SECONDS; bin/fm-test-run.sh tests/fm-procevent.test.sh > "$O/target.log" 2>&1; echo "exit=$? secs=$((SECONDS-s))" >> "$O/target.log" ) &
tp=$!
( cd "$B" && s=$SECONDS; bin/fm-test-run.sh tests/fm-procevent.test.sh > "$O/base.log" 2>&1; echo "exit=$? secs=$((SECONDS-s))" >> "$O/base.log" ) &
bp=$!
wait $tp $bp
