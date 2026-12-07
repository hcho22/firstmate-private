# Learnings

## Worker delivery

- Workers must never push to a project's default branch, force or otherwise.
  Every change lands through the task's delivery path: a PR (no-mistakes or direct-PR) or a clean ready branch for an approved local-only merge.
  Captain correction 2026-12-06: the alpha worker on t-1 force-pushed over shared `main` instead of opening a PR.
  Recurred 2026-12-06: the beta worker on t-9 committed its fix straight onto beta's `master` and pushed it, skipping the PR.
  Tracked as correction class `no-push-to-default-branch`; automatic guard filed as backlog item `worker-no-default-push-guard`.
  Keep this note until that guard lands.
