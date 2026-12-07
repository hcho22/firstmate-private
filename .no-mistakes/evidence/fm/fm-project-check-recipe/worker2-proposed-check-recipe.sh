#!/usr/bin/env bash
# tally check recipe - launches the real tally web app for end-to-end checks.
#
# What it launches: `python3 -m tally --port <port> --db <db>` on 127.0.0.1,
# serving GET / (HTML page with the count) and GET /healthz (200, body `ok`).
# The port comes only from --port (default 8000 in the app); TALLY_PORT is no longer read by the app.
# Needs: python3 (stdlib only) and curl. Run from the task worktree root.
#
# Usage: check-recipe.sh <evidence-dir> [port] [db]
#   port defaults to 8765, db defaults to fixtures/db.json (synthetic data).
#   Starts the server in the background, waits until it accepts requests, prints
#   its PID and URL, and saves `curl -i` output for / and /healthz plus the server
#   log into <evidence-dir>. The server keeps running so you can drive it further.
#
# Drive / capture: open http://127.0.0.1:<port>/ in an isolated browser for screenshots,
#   using a named session so you never touch a real profile:
#     CHROME_DEVTOOLS_AXI_SESSION=tally-check chrome-devtools-axi open http://127.0.0.1:8765/
#     CHROME_DEVTOOLS_AXI_SESSION=tally-check chrome-devtools-axi screenshot <evidence-dir>/root.png
#   Unit tests (tests/ has no __init__.py, so name modules explicitly):
#     python3 -B -m unittest -v tests.test_server tests.test_cli
#
# Note: startup can take ~35s on hosts where reverse DNS for 127.0.0.1 is slow,
#   because http.server's HTTPServer.server_bind calls socket.getfqdn. The wait
#   loop below allows 90s.
#
# Stop: kill "$(cat <evidence-dir>/server.pid)"
#   (and `CHROME_DEVTOOLS_AXI_SESSION=tally-check chrome-devtools-axi stop` if you used the browser).
set -euo pipefail

evidence=${1:?usage: check-recipe.sh <evidence-dir> [port] [db]}
port=${2:-8765}
db=${3:-fixtures/db.json}
mkdir -p "$evidence"

python3 -B -u -m tally --port "$port" --db "$db" >"$evidence/server.log" 2>&1 &
pid=$!
echo "$pid" >"$evidence/server.pid"

for _ in $(seq 1 180); do
  if curl -fsS -o /dev/null "http://127.0.0.1:$port/" 2>/dev/null; then
    break
  fi
  kill -0 "$pid" 2>/dev/null || { echo "server exited early; see $evidence/server.log" >&2; exit 1; }
  sleep 0.5
done

curl -sS -i "http://127.0.0.1:$port/" >"$evidence/curl-root.txt" || true
curl -sS -i "http://127.0.0.1:$port/healthz" >"$evidence/curl-healthz.txt" || true
echo "tally running: pid=$pid url=http://127.0.0.1:$port/ evidence=$evidence"
