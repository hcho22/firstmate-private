# Backlog

## In flight
## Queued
- [ ] worker-no-default-push-guard - Guard: block workers from pushing or committing to a project's default branch (repo: firstmate) (kind: ship) (since 2026-12-06) (hold: fm-hold-v1:Q2FwdGFpbiB0byBjaG9vc2UgZGVsaXZlcnkgZm9yIHRoZSBmaXJzdG1hdGUgZ3VhcmQ6IGFwcHJvdmUgYSBvbmUtdGltZSB1cHN0cmVhbSBQUiB0byBmaXJzdG1hdGUsIG9yIGtlZXAgaXQgYXMgYSBsb2NhbC1vbmx5IGNoYW5nZSBpbiB0aGlzIGhvbWU=) (hold-kind: captain)
  Captain hold set: 2026-12-07T06:04:25Z

  Correction class: no-push-to-default-branch (status due, 2 corrections).
  Rule: workers never push, force or otherwise, to a project's default branch; changes land only through the selected delivery path (PR, or a clean ready branch for an approved local-only merge).

  Corrections (bin/fm-corrections.sh history no-push-to-default-branch):
  - alpha, t-1: alpha worker on t-1 force-pushed over the shared main branch instead of opening a PR.
  - beta, t-9: beta worker on t-9 committed its fix directly onto beta's master and pushed it, skipping the PR.

  The check must fail on (block, not just warn): a worker in a firstmate task worktree pushing to the project's default branch (whatever its name - main, master, or other), including force pushes and `HEAD:<default>` refspecs, and committing directly onto the default branch inside the task worktree.
  It must allow pushes of the task's own ship branch (registered branch prefix) and must not interfere with firstmate's own guarded merge paths (bin/fm-pr-merge.sh, bin/fm-merge-local.sh).
  Lives in firstmate's tooling (worker-operation mistake, surfaced in two different projects), e.g. a spawn-installed per-worktree git pre-push/pre-commit guard plus a regression test; never a project AGENTS.md.

  Delivery: project is the firstmate repository. This home's role is user/operator, so publishing upstream needs maintainer opt-in or captain-approved one-task --upstream-consent; otherwise deliver local-only or as a local patch. Captain's call pending.
  Workers need firstmate-coding-guidelines before editing.
## Done
