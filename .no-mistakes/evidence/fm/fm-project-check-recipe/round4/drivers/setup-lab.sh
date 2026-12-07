#!/usr/bin/env bash
# Mint a lab home with a tiny "tally" web app project (local origin), a saved
# 8000-port check recipe, and a private tmux server whose "primary" session is a shell.
set -eu
WT=/Users/hcho/.no-mistakes/worktrees/5e4a80ba0eae/01M98CRZ6NVPWKJTKW1GJXD5GM
LAB=$(cd "$(mktemp -d /tmp/fm-lab.XXXXXX)" && pwd -P)
"$WT/bin/fm-lab-home.sh" create "$LAB" >/dev/null
mkdir -p "$LAB/tmux" "$LAB/treehouse" "$LAB/origin"
git init -q --bare -b main "$LAB/origin/tally.git"
P="$LAB/projects/tally"
mkdir -p "$P/tally"
cd "$P"
git init -q -b main
cat > tally/__init__.py <<'PY'
PY
cat > tally/__main__.py <<'PY'
import argparse, http.server, socketserver
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"<html><body><h1>Tally</h1><p>count: 7</p></body></html>"
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
p = argparse.ArgumentParser(); p.add_argument("--port", type=int, default=8000)
a = p.parse_args()
with socketserver.TCPServer(("127.0.0.1", a.port), H) as s:
    print("serving on", a.port, flush=True); s.serve_forever()
PY
printf '# tally\nRun: python3 -m tally --port 8000\n' > README.md
git add -A && git -c user.name=lab -c user.email=lab@example.invalid commit -qm init
git remote add origin "$LAB/origin/tally.git"
git push -q origin main
git remote set-head origin main >/dev/null 2>&1 || true
printf -- '- tally [local-only] - lab web app (added 2026-12-07)\n' > "$LAB/data/projects.md"
mkdir -p "$LAB/data/tally"
cat > "$LAB/data/tally/check-recipe.sh" <<'R'
#!/usr/bin/env bash
# tally check recipe: launches the web app on port 8000 from the worktree root.
# Needs: python3 (stdlib only). Drive: open http://127.0.0.1:8000/ and screenshot.
# Stop: kill the printed pid.
set -eu
python3 -m tally --port 8000 & echo "pid=$!"
R
chmod +x "$LAB/data/tally/check-recipe.sh"
env -u NO_MISTAKES_GATE -u FM_GATE_REFUSE_BYPASS -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u FM_PROJECTS_OVERRIDE \
  TMUX_TMPDIR="$LAB/tmux" tmux -L fm-lab new-session -d -s primary -x 200 -y 50 -c "$WT" -e FM_HOME="$LAB" -e TREEHOUSE_ROOT="$LAB/treehouse" bash
echo "$LAB"
