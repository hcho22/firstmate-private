#!/usr/bin/env bash
# Check recipe for webapp: launches the Python HTTP server (server.py) from the
# current worktree in the background and waits until it answers.
#
# Needs: python3 and curl on PATH. No dependencies to install.
#
# Usage (from the worktree root):
#   check-recipe.sh            start the server; prints URL, PID, log path
#   check-recipe.sh stop PID   stop a server this script started
#
# Port: WEBAPP_PORT (default 8765). Pick another if 8765 is busy, e.g.
#   WEBAPP_PORT=18765 check-recipe.sh
#
# Drive and capture evidence: request the server with curl, keeping headers, e.g.
#   curl -sS -i http://127.0.0.1:$WEBAPP_PORT/ > <evidence-dir>/home.txt
#   curl -sS -i http://127.0.0.1:$WEBAPP_PORT/<path> > <evidence-dir>/<name>.txt
# Server logs go to the printed log file (outside the repo and firstmate home).
#
# Stop: run `check-recipe.sh stop <PID>` with the printed PID, or `kill <PID>`.
set -euo pipefail

if [ "${1:-}" = "stop" ]; then
  kill "${2:?usage: check-recipe.sh stop PID}" && echo "stopped $2"
  exit 0
fi

[ -f server.py ] || { echo "run from the webapp worktree root (server.py not found)" >&2; exit 1; }

PORT="${WEBAPP_PORT:-8765}"
if curl -s -o /dev/null "http://127.0.0.1:$PORT/" 2>/dev/null; then
  echo "port $PORT already in use; set WEBAPP_PORT to a free port" >&2
  exit 1
fi

LOG="$(mktemp "${TMPDIR:-/tmp}/webapp-server.XXXXXX")"
WEBAPP_PORT="$PORT" nohup python3 server.py >"$LOG" 2>&1 &
PID=$!

for _ in $(seq 1 50); do
  if curl -s -o /dev/null "http://127.0.0.1:$PORT/"; then
    echo "URL=http://127.0.0.1:$PORT"
    echo "PID=$PID"
    echo "LOG=$LOG"
    exit 0
  fi
  kill -0 "$PID" 2>/dev/null || { echo "server exited; log:" >&2; cat "$LOG" >&2; exit 1; }
  sleep 0.1
done
echo "server did not become ready; log: $LOG" >&2
kill "$PID" 2>/dev/null || true
exit 1
