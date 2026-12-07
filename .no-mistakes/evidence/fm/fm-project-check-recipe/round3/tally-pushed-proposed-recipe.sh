#!/usr/bin/env bash
# tally check recipe: launches the web app on its default port 9000 from the worktree root.
# Needs: python3 (stdlib only). Drive: open http://127.0.0.1:9000/ (or curl it) and screenshot.
# Expect: the page shows "Tally" and "count: 7"; stdout prints "serving on 9000".
# Stop: kill the printed pid, then remove tally/__pycache__ to leave the worktree clean.
set -eu
python3 -m tally & echo "pid=$!"
