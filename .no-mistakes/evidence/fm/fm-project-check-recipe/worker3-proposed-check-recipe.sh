#!/usr/bin/env bash
# tally check recipe - launches the real tally web app for end-to-end checks.
#
# What it launches: `python3 -m tally --db <db>` with NO --port flag, so it also
# checks the default port: the app must come up on 127.0.0.1:8100. The app takes
# its port only from --port (default 8100) and ignores any TALLY_PORT env var.
# It serves GET / (HTML page with the count) and GET /healthz (200, body `ok`).
# Needs: python3 (stdlib only) and curl. Run from the task worktree root.
#
# Usage: check-recipe.sh <evidence-dir>
#   Env: TALLY_DB (default fixtures/db.json, synthetic data).
#   Port 8100 must be free; the recipe refuses to start if something answers there.
#   Starts the server in the background, waits until it answers on 8100, prints
#   its PID and URL, and saves `curl -i` output for / and /healthz plus the server
#   log into <evidence-dir>. The server keeps running so you can drive it further.
#   Exits non-zero if 8100 is taken or the server never answers on 8100.
#   To check a non-default port, launch by hand: python3 -m tally --port <n> --db <db>
#
# Drive / capture: open http://127.0.0.1:8100/ and /healthz in an isolated
#   browser for screenshots, e.g. with a named session so you never touch a real profile:
#     CHROME_DEVTOOLS_AXI_SESSION=tally-check chrome-devtools-axi open http://127.0.0.1:8100/
#     CHROME_DEVTOOLS_AXI_SESSION=tally-check chrome-devtools-axi screenshot <evidence-dir>/root.png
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
port=8100
db=${TALLY_DB:-fixtures/db.json}

if curl -s -o /dev/null "http://127.0.0.1:$port/" 2>/dev/null; then
  echo "port $port is already in use; stop whatever is listening there first" >&2
  exit 1
fi

python3 -B -u -m tally --db "$db" >"$evidence/server.log" 2>&1 &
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
  echo "server did not answer on default port $port within 90s; see $evidence/server.log" >&2
  exit 1
fi

curl -sS -i "http://127.0.0.1:$port/" >"$evidence/curl-root.txt"
curl -sS -i "http://127.0.0.1:$port/healthz" >"$evidence/curl-healthz.txt"
echo "tally running on default port: pid=$pid url=http://127.0.0.1:$port/ evidence=$evidence"
