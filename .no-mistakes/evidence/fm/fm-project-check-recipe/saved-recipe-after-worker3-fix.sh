#!/usr/bin/env bash
# tally check recipe - launches the real tally web app for end-to-end checks.
#
# What it launches: `python3 -m tally --port $TALLY_PORT --db <db>` on 127.0.0.1,
# serving GET / (HTML page with the count) and GET /healthz (200, body `ok`).
# The app takes its port only from --port; it ignores the TALLY_PORT env var,
# which this recipe reads only to choose what to pass as --port.
# Needs: python3 (stdlib only) and curl. Run from the task worktree root.
#
# Usage: check-recipe.sh <evidence-dir>
#   Env: TALLY_PORT (default 8765), TALLY_DB (default fixtures/db.json, synthetic data).
#   Starts the server in the background, waits until it accepts requests, prints
#   its PID and URL, and saves `curl -i` output for / and /healthz plus the server
#   log into <evidence-dir>. The server keeps running so you can drive it further.
#   Exits non-zero if the port is already taken or the server never answers.
#
# Drive / capture: open http://127.0.0.1:$TALLY_PORT/ and /healthz in an isolated
#   browser for screenshots, e.g. with a named session so you never touch a real profile:
#     CHROME_DEVTOOLS_AXI_SESSION=tally-check chrome-devtools-axi open http://127.0.0.1:8765/healthz
#     CHROME_DEVTOOLS_AXI_SESSION=tally-check chrome-devtools-axi screenshot <evidence-dir>/healthz.png
#   Unit tests (tests/ is not a package, so name the modules):
#     python3 -B -m unittest -v tests.test_cli tests.test_server
#
# Note: startup can take ~35s on hosts where reverse DNS for 127.0.0.1 is slow,
#   because http.server's HTTPServer.server_bind calls socket.getfqdn. The wait
#   loop below allows 90s.
#
# Stop: kill "$(cat <evidence-dir>/server.pid)"
#   (and `CHROME_DEVTOOLS_AXI_SESSION=tally-check chrome-devtools-axi stop` if you used the browser).
set -euo pipefail

evidence=${1:?usage: check-recipe.sh <evidence-dir>}
mkdir -p "$evidence"
port=${TALLY_PORT:-8765}
db=${TALLY_DB:-fixtures/db.json}

if curl -s -o /dev/null "http://127.0.0.1:$port/" 2>/dev/null; then
  echo "port $port is already in use; set TALLY_PORT to a free port" >&2
  exit 1
fi

python3 -B -u -m tally --port "$port" --db "$db" >"$evidence/server.log" 2>&1 &
pid=$!
echo "$pid" >"$evidence/server.pid"

up=0
for _ in $(seq 1 180); do
  if curl -fsS -o /dev/null "http://127.0.0.1:$port/healthz" 2>/dev/null; then
    up=1
    break
  fi
  kill -0 "$pid" 2>/dev/null || { echo "server exited early; see $evidence/server.log" >&2; exit 1; }
  sleep 0.5
done
if [ "$up" != 1 ]; then
  kill "$pid" 2>/dev/null || true
  echo "server did not answer on port $port within 90s; see $evidence/server.log" >&2
  exit 1
fi

curl -sS -i "http://127.0.0.1:$port/" >"$evidence/curl-root.txt"
curl -sS -i "http://127.0.0.1:$port/healthz" >"$evidence/curl-healthz.txt"
echo "tally running: pid=$pid url=http://127.0.0.1:$port/ evidence=$evidence"
