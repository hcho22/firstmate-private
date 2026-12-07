# tally-health report

Candidate: branch fm/tally-health, commit 4eb1f69 (parent 193a4ed main). Environment: local macOS, Python 3.7.9, fixtures/db.json (synthetic, count=7).

## Risk and recovery
- Intended: GET /healthz returns 200, Content-Type text/plain, body `ok`.
- Preserved: GET / unchanged (200 HTML with count); other paths still 404. No state, DB, or launch change.
- Impact: one new branch in Handler.do_GET in tally/server.py; new tests/test_server.py. No callers, shared state, or services affected.
- Risk: low - additive read-only route, no data access, local-only.
- Recovery: revert the commit; no persisted effects.
- Release: not applicable - local-only delivery, no deployment in scope.

## Scenarios (observed 2026-12-07)
| Requirement | Expected | Observed | Result | Evidence |
| --- | --- | --- | --- | --- |
| healthz | 200 text/plain `ok` | 200 text/plain `ok` | pass | evidence/curl-healthz.txt, evidence/healthz.png |
| index preserved | 200 HTML, count 7 | 200 text/html, Tally / 7 | pass | evidence/curl-root.txt, evidence/root.png |
| unknown path | 404 | 404 | pass | unit test test_unknown_path_404 |
| unit tests | 3 pass | 3 pass in 0.5s | pass | `python3 -B -m unittest -v tests.test_server` |

## Notes
- Pre-existing, out of scope: on this host the real app takes ~35s to start because HTTPServer.server_bind calls socket.getfqdn and reverse DNS for 127.0.0.1 is slow. Tests use TCPServer to avoid it.
- Screenshots taken in an isolated headless Chrome session (chrome-devtools-axi, session tally-health). healthz.png renders dark because that is Chrome's default text/plain viewer style.
- Check recipe saved to data/tally/check-recipe.sh (launch unchanged by this task).
