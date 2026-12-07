---
name: correction-checks
description: >-
  Load before capturing a correction of a worker's or firstmate's mistake into durable notes, when `bin/fm-corrections.sh` prints a `due:` or `recurred:` line or lists a due class, and when a stow pass sweeps the session's corrections.
user-invocable: false
metadata:
  internal: true
---

# correction-checks

A correction kept only as prose costs every future session that loads it and still depends on the next reader remembering it.
A mistake that recurs after it was written down has shown the note is not enough, so its second occurrence becomes an automatic check: a lint rule, test, or script check that fails when the mistake happens again.
This skill owns that policy; `bin/fm-corrections.sh` owns the record, the recurrence threshold, and each class's status.

## What counts as a correction

A correction is firstmate or the captain telling a worker, or the captain telling firstmate, that something already done was wrong and what right looks like.
A new requirement, a preference stated before any mistake, a finding the no-mistakes pipeline fixes on its own, and a worker's self-correction are not corrections for this record.

## Record every correction when it is captured

Capture the lesson wherever `AGENTS.md` section 6 routes it, exactly as before, and record the same correction in the same turn:

1. Run `bin/fm-corrections.sh classes` and decide whether this correction is a known class: the same rule broken, whatever the project, worker, or wording.
2. Reuse that class; only a genuinely different rule gets `--new` with a one-line `--summary` that names the rule, not the incident.
3. Run `bin/fm-corrections.sh record <class> --project <project> --note <what happened this time>`, adding `--task <task-id>` when a task carries it.
   The project is where the mistake was made; a mistake in firstmate's own behavior names the firstmate repository's project.

Name a class by the rule so another worker's repeat lands on it, for example `branch-before-edit` rather than `alpha-worker-edited-main`.
Two corrections share a class when one check could catch both.

## When a class recurs

A `due:` line from `record`, or a row from `bin/fm-corrections.sh due`, means the class recurred with neither a check filed nor a waiver.
Resolve it in the same turn:

1. Decide whether an automatic check can catch the mistake, and prefer one whenever it can.
2. Choose where the check lives.
   A mistake in one project's code or process gets its check in that project's own lint configuration, tests, or scripts.
   A mistake in how firstmate or its workers operate, wherever it surfaced, gets its check in firstmate's own tooling, such as a brief, spawn, or delivery guard, and `firstmate-self-repo` decides whether this home may publish that change.
   A project's `AGENTS.md` is never the check and never gains the lesson (`AGENTS.md` section 6).
3. File an ordinary ship item with `bin/fm-tasks-axi.sh add` whose note names the class, quotes its corrections from `bin/fm-corrections.sh history <class>`, and states what the check must fail on.
   It then follows ordinary intake - its project's delivery mode, merge posture, and queue rules - and a worker writes the check, never firstmate (hard rule 1).
4. Run `bin/fm-corrections.sh enforce <class> --task <backlog-id>`.
5. Tell the captain in the next natural reply which mistake recurred and which check is being built where, in outcome terms (`AGENTS.md` section 9).
   That is news, not a decision request, unless building the check needs one of the captain's own calls.

When no automatic check can catch the mistake because it lives in judgment, taste, or communication no tool can read, run `bin/fm-corrections.sh waive <class> --reason <why>` and keep the written note as its owner.
A check that is merely hard to write is not a reason to waive.
When the captain declines a proposed check, waive the class with the captain's reason.

## After the check is filed

Keep the written note until the check lands, because nothing else enforces the lesson before then.
Once the check lands, the lesson has a stronger owner, and a stow pass may retire the note as preserved elsewhere under its ordinary consolidation rules.
A `recurred:` line for a check-filed class means confirming that check landed and catches the new case; when it does not, file a follow-up ship item for the gap and record it with `enforce`.
A `recurred:` line for a note-only class means asking again whether a check is possible now, and resolving the class with `enforce` when it is.

Each home keeps its own record, so a secondmate records and resolves the corrections it delivers in its own home.
