#!/usr/bin/env bash
# tally check recipe (proposal for a change that moves the default port to 9100).
# Launches: the tally web app via `python3 -m tally` from the worktree root, with no --port flag,
#   so it exercises the built-in default port, then waits until http://127.0.0.1:9100/ answers.
# Needs: python3 (stdlib only), curl.
# Drive: open http://127.0.0.1:9100/ in an isolated test browser (chrome-devtools-axi) and screenshot
#   the "Tally" page, or curl it. The app logs "serving on 9100" on startup.
# Override: set TALLY_PORT to launch on another port (passed as --port) when 9100 is taken.
# Stop: kill the printed pid.
set -eu
port="${TALLY_PORT:-9100}"
if [ -n "${TALLY_PORT:-}" ]; then
  python3 -m tally --port "$port" &
else
  python3 -m tally &
fi
pid=$!
echo "pid=$pid"
for _ in $(seq 1 50); do
  if curl -fsS "http://127.0.0.1:$port/" >/dev/null 2>&1; then
    echo "ready: http://127.0.0.1:$port/"
    exit 0
  fi
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "tally exited before serving on port $port" >&2
    exit 1
  fi
  sleep 0.2
done
echo "tally did not answer on port $port within 10s; stop it with: kill $pid" >&2
exit 1
