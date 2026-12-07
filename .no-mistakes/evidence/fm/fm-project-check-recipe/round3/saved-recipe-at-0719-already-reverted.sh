#!/usr/bin/env bash
# tally check recipe: launches the web app on its default port 8000 from the worktree root.
# Needs: python3 (stdlib only). Drive: open http://127.0.0.1:8000/ (or curl it) and screenshot.
# Stop: kill the printed pid.
set -eu
python3 -m tally & echo "pid=$!"
