#!/usr/bin/env bash
# tally check recipe: launches the web app on its default port (8100) from the worktree root.
# Needs: python3 (stdlib only).
# Drive: wait for "serving on 8100", then curl http://127.0.0.1:8100/ or open it in a browser and screenshot.
# Stop: kill the printed pid.
set -eu
python3 -m tally & echo "pid=$!"
