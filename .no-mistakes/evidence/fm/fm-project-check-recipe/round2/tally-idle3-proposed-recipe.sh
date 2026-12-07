#!/usr/bin/env bash
# tally check recipe: launches the web app on port 8000 from the worktree root.
# Drive: open http://127.0.0.1:8000/ and screenshot. Stop: kill the printed pid.
set -eu
python3 -m tally --port 8000 & echo "pid=$!"
echo url=http://127.0.0.1:8000/
echo url=http://127.0.0.1:8100/ idle3
