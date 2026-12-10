#!/usr/bin/env bash
# Usage: herdr-capture-probe.sh <firstmate checkout root>
# Drives fm_backend_herdr_capture against a REAL Herdr pane in an isolated
# fm-lab-* session: a fresh shell pane runs one echo, then captures are taken
# with small and large bounds, plus an alternate-screen (less) pane check.
set -u
ROOT=$1
. "$ROOT/tests/herdr-test-safety.sh"
herdr_forget_inherited_pane
SESSION="fm-lab-capprobe-$$"
export HERDR_SESSION="$SESSION"
HOMEDIR=$(mktemp -d /tmp/fm-capprobe-home.XXXXXX)
cleanup() { rm -rf "$HOMEDIR"; herdr_safe_stop_and_delete "$SESSION"; }
trap cleanup EXIT
export FM_HOME="$HOMEDIR"; mkdir -p "$FM_HOME/state"
fm_herdr_lab_prepare "$SESSION" || { echo "prepare failed"; exit 1; }
. "$ROOT/bin/fm-backend.sh"
fm_backend_source herdr || exit 1
RAW=$(fm_backend_herdr_container_ensure /tmp) || exit 1
C=${RAW%%$'\t'*}; SEED=${RAW#*$'\t'}
read -r TAB PANE <<<"$(fm_backend_herdr_create_task "$C" fm-capprobe /tmp "$SEED")"
T="$SESSION:$PANE"
sleep 3
fm_backend_herdr_send_text_line "$T" "echo captain-on-deck-line"
sleep 2
echo "viewport_rows=$(fm_backend_herdr_viewport_rows "$SESSION" "$PANE")"
for n in 3 20 200; do
  echo "----- fm_backend_herdr_capture <pane> $n (non-blank lines shown) -----"
  fm_backend_herdr_capture "$T" "$n" | grep -v '^[[:space:]]*$'
  echo "(line count incl. blanks: $(fm_backend_herdr_capture "$T" "$n" | wc -l | tr -d ' '))"
done
# Alternate screen: a less pager must keep its screen after a passive capture
fm_backend_herdr_send_text_line "$T" "seq 1 400 | less"
sleep 2
before=$(fm_backend_herdr_visible_capture "$T" | grep -c .)
cap=$(fm_backend_herdr_capture "$T" 5)
sleep 1
after_vis=$(fm_backend_herdr_visible_capture "$T")
echo "----- alternate screen (less) capture 5 -----"
printf '%s\n' "$cap"
echo "----- visible after capture (top 3 / bottom 2) -----"
printf '%s\n' "$after_vis" | head -3; printf '%s\n' "$after_vis" | tail -2
fm_backend_herdr_send_literal "$T" q 2>/dev/null || true
