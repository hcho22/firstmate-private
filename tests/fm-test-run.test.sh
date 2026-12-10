#!/usr/bin/env bash
# Contract tests for bin/fm-test-run.sh - the single owner of behavior suite
# selection, portable lane composition, bounded concurrency, budgets, timing
# markers, JSON artifacts, coverage guard, and aggregate exit status.
#
# These tests intentionally exercise the runner with fixtures, --list, and
# focused scheduler checks, not the complete Firstmate suite.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

RUNNER="$ROOT/bin/fm-test-run.sh"

assert_present "$RUNNER" "bin/fm-test-run.sh is missing"
[ -x "$RUNNER" ] || fail "bin/fm-test-run.sh must be executable"

test_runtime_selection() {
  local tmp repo support tool real_python real_node out rc jobs
  tmp=$(fm_test_tmproot fm-test-runtime)
  repo="$tmp/repo"
  support="$tmp/support"
  real_python=$(command -v python3)
  real_node=$(command -v node)
  mkdir -p "$repo/bin" "$repo/tests" "$support" "$tmp/old" \
    "$tmp/installed runtimes" "$tmp/caller" "$tmp/run-tmp"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$ROOT/bin/fm-timeout-lib.sh" "$repo/bin/fm-timeout-lib.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  # A closed PATH proves discovery cannot borrow the host's fallback runtimes.
  for tool in bash dirname basename date mktemp cat mkdir chmod rm ln sort \
    awk sed grep getconf sysctl sleep stat tee head tail wc tr uniq comm git touch mv uname; do
    if command -v "$tool" >/dev/null 2>&1; then
      ln -s "$(command -v "$tool")" "$support/$tool"
    fi
  done
  cat >"$tmp/old/python3" <<'SH'
#!/bin/bash
case "$*" in *tomllib*) exit 91 ;; esac
exec "$FM_RUNTIME_TEST_PYTHON" "$@"
SH
  printf '#!/bin/bash\nexit 92\n' >"$tmp/old/node"
  chmod +x "$tmp/old/python3" "$tmp/old/node"
  ln -s "$real_python" "$tmp/installed runtimes/python3.99"
  ln -s "$real_node" "$tmp/installed runtimes/node"
  ln -s "$real_python" "$tmp/caller/python3"
  ln -s "$real_node" "$tmp/caller/node"
  printf 'const value: number = 42; console.log(value);\n' >"$repo/value.ts"
  cat >"$repo/tests/fm-brief.test.sh" <<'SH'
#!/usr/bin/env bash
set -eu
python3 -c 'import tomllib; assert tomllib.loads("value = 42")["value"] == 42'
[ "$(node value.ts)" = 42 ]
printf '%s\n' "$(command -v python3)" "$(command -v node)" >"$0.runtimes"
touch "$0.executed"
SH
  cp "$repo/tests/fm-brief.test.sh" "$repo/tests/fm-release.test.sh"
  git -C "$repo" init -q
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm baseline
  git -C "$repo" update-ref refs/remotes/origin/main HEAD
  printf '\n' >>"$repo/tests/fm-brief.test.sh"
  printf '\n' >>"$repo/tests/fm-release.test.sh"
  # Cover both dispatch paths, preserving the runner's real child environment.
  for jobs in 1 2; do
    out=$(PATH="$tmp/old:$support:$tmp/installed runtimes" \
      FM_RUNTIME_TEST_PYTHON="$real_python" TMPDIR="$tmp/run-tmp" \
      "$repo/bin/fm-test-run.sh" --jobs "$jobs" \
      tests/fm-brief.test.sh tests/fm-release.test.sh 2>&1) \
      || fail "runtime fallback failed (jobs=$jobs): $out"
    assert_contains "$out" 'total=2 failed=0' "capable runtimes must reach both children"
    [ -f "$repo/tests/fm-brief.test.sh.executed" ] \
      && [ -f "$repo/tests/fm-release.test.sh.executed" ] || fail "child checks never ran"
    [ -z "$(ls -A "$tmp/run-tmp")" ] || fail "runtime staging survived runner exit"
    rm "$repo/tests/"*.executed "$repo/tests/"*.runtimes
  done
  out=$(PATH="$tmp/old:$support:$tmp/installed runtimes" \
    FM_RUNTIME_TEST_PYTHON="$real_python" TMPDIR="$tmp/run-tmp" \
    "$repo/bin/fm-test-run.sh" --changed --exclude-family real-herdr-gated 2>&1) \
    || fail "configured changed entry did not select capable child runtimes: $out"
  assert_contains "$out" 'total=2 failed=0' "configured changed command must execute both checks"
  rm "$repo/tests/"*.executed
  out=$(PATH="$tmp/caller:$support:$tmp/installed runtimes" \
    "$repo/bin/fm-test-run.sh" tests/fm-brief.test.sh 2>&1) \
    || fail "compatible caller selection failed: $out"
  [ "$(cat "$repo/tests/fm-brief.test.sh.runtimes")" = \
    "$(printf '%s\n' "$tmp/caller/python3" "$tmp/caller/node")" ] \
    || fail "compatible caller executables were replaced"
  rm "$repo/tests/fm-brief.test.sh.executed"

  for tool in python3 node; do
    # Keep one capability available and remove every candidate for the other.
    mkdir "$tmp/only-$tool"
    case "$tool" in
      python3) ln -s "$real_node" "$tmp/only-$tool/node" ;;
      node) ln -s "$real_python" "$tmp/only-$tool/python3" ;;
    esac
    rc=0
    out=$(PATH="$tmp/only-$tool:$tmp/old:$support" \
      FM_RUNTIME_TEST_PYTHON="$real_python" TMPDIR="$tmp/run-tmp" \
      "$repo/bin/fm-test-run.sh" tests/fm-brief.test.sh 2>&1) || rc=$?
    [ "$rc" -eq 2 ] || fail "missing $tool capability must fail explicitly: $out"
    assert_contains "$out" "test runtime unavailable: $tool" "missing capability diagnostic"
    [ ! -e "$repo/tests/fm-brief.test.sh.executed" ] || fail "test ran without required capability"
    [ -z "$(ls -A "$tmp/run-tmp")" ] || fail "failed preflight leaked staging files"
    out=$(PATH="$tmp/only-$tool:$tmp/old:$support" FM_RUNTIME_TEST_PYTHON="$real_python" \
      "$repo/bin/fm-test-run.sh" --list tests/fm-brief.test.sh 2>&1) \
      || fail "inspection incorrectly requires $tool capability: $out"
    [ "$out" = tests/fm-brief.test.sh ] || fail "inspection unexpectedly ran a preflight: $out"
  done
  rm -rf "$tmp"
  pass "runtime selection preserves callers, finds installed capabilities, fails closed, and cleans up"
}

test_list_all_exact_suite_coverage() {
  local listed expected missing extra f
  listed=$("$RUNNER" --list --all | LC_ALL=C sort)
  expected=$(
    for f in "$ROOT"/tests/*.test.sh; do
      [ -f "$f" ] || continue
      printf 'tests/%s\n' "$(basename "$f")"
    done | LC_ALL=C sort
  )
  [ -n "$listed" ] || fail "--list --all printed nothing"
  missing=$(comm -23 <(printf '%s\n' "$expected") <(printf '%s\n' "$listed") || true)
  extra=$(comm -13 <(printf '%s\n' "$expected") <(printf '%s\n' "$listed") || true)
  [ -z "$missing" ] || fail "--list --all missing scripts: $missing"
  [ -z "$extra" ] || fail "--list --all unexpected scripts: $extra"
  # No duplicates.
  [ "$(printf '%s\n' "$listed" | uniq | wc -l | tr -d ' ')" = \
    "$(printf '%s\n' "$listed" | wc -l | tr -d ' ')" ] \
    || fail "--list --all must not duplicate scripts"
  pass "exact suite coverage: --all lists every tests/*.test.sh once"
}

test_family_selection() {
  local listed line
  listed=$("$RUNNER" --list --family pure-contract-unit)
  [ -n "$listed" ] || fail "--family pure-contract-unit selected nothing"
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-test-run.test.sh' \
    || fail "pure-contract-unit must include fm-test-run.test.sh"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      tests/*.test.sh) ;;
      *) fail "family selection produced non-test path: $line" ;;
    esac
  done <<<"$listed"
  # Family mode must not equal the complete suite for a narrow family.
  local all_count fam_count
  all_count=$("$RUNNER" --list --all | wc -l | tr -d ' ')
  fam_count=$(printf '%s\n' "$listed" | wc -l | tr -d ' ')
  [ "$fam_count" -lt "$all_count" ] \
    || fail "pure-contract-unit must be a proper subset of --all"
  pass "family selection returns a proper subset of the suite"
}

test_single_script_selection() {
  local listed
  listed=$("$RUNNER" --list tests/fm-lint.test.sh)
  [ "$listed" = "tests/fm-lint.test.sh" ] \
    || fail "single-script list expected tests/fm-lint.test.sh, got: $listed"
  pass "single-script selection lists exactly that path"
}

test_changed_file_selection_is_conservative() {
  local listed all_count fam_count listed_count
  # A path-mapped pure unit should not expand to --all.
  listed=$("$RUNNER" --list --family pure-contract-unit)
  all_count=$("$RUNNER" --list --all | wc -l | tr -d ' ')
  fam_count=$(printf '%s\n' "$listed" | wc -l | tr -d ' ')
  [ "$fam_count" -lt "$all_count" ] || fail "changed-informed pure family still full suite"
  # Directly exercise --changed: empty or partial selection is ok; must not
  # exceed the suite and must never silently become --all by accident.
  listed=$("$RUNNER" --list --changed --base HEAD 2>/dev/null || true)
  if [ -n "$listed" ]; then
    listed_count=$(printf '%s\n' "$listed" | wc -l | tr -d ' ')
    [ "$listed_count" -le "$all_count" ] || fail "changed selection larger than suite"
  fi
  # A single test path selects only that script (same contract as a
  # tests/*.test.sh change entry in the map).
  listed=$("$RUNNER" --list tests/fm-brief.test.sh)
  [ "$listed" = "tests/fm-brief.test.sh" ] \
    || fail "test-file-only change contract should select one script"
  pass "changed-file selection stays conservative (never silent full suite)"
}

init_changed_fixture_repo() {
  local repo=$1 script
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  chmod +x "$repo/bin/fm-test-run.sh"
  for script in \
    fm-brief.test.sh \
    fm-ask-user-authority.test.sh \
    fm-documentation-audiences.test.sh \
    fm-structural-review-guidance-live-e2e.test.sh \
    fm-test-isolation-proof.test.sh \
    fm-test-run.test.sh \
    fm-test-fixtures.test.sh \
    fm-cd-pretool-check.test.sh \
    fm-daemon.test.sh \
    fm-harness-adapter-instructions-live-e2e.test.sh \
    fm-harness-adapter-references.test.sh \
    fm-backend-herdr-smoke.test.sh \
    fm-secondmate-safety.test.sh \
    fm-session-start.test.sh \
    fm-afk-pi-herdr-return-e2e.test.sh \
    fm-backend.test.sh \
    fm-pr-merge.test.sh \
    fm-procevent-quota.test.sh \
    fm-quota-choose.test.sh \
    fm-pi-watch-extension.test.sh \
    fm-pi-windows-shell-invocation.test.sh \
    fm-afk-return.test.sh \
    fm-bearings-snapshot.test.sh \
    fm-backend-cmux.test.sh \
    fm-backend-zellij.test.sh \
    fm-control-herdr-smoke.test.sh \
    fm-backend-orca.test.sh; do
    printf '#!/usr/bin/env bash\n# tests/lib.sh\n' >"$repo/tests/$script"
    chmod +x "$repo/tests/$script"
  done
  : >"$repo/tests/lib.sh"
  : >"$repo/tests/fm-backend-herdr-eventwait.test.py"
  : >"$repo/bin/fm-supervisor-target-lib.sh"
  : >"$repo/bin/fm-control-lib.sh"
  : >"$repo/bin/fm-timeout-lib.sh"
  : >"$repo/bin/fm-nm-run-lib.sh"
  : >"$repo/bin/fm-procevent-quota.sh"
  : >"$repo/bin/fm-quota-axi-lib.sh"
  : >"$repo/bin/fm-quota-choose.sh"
  : >"$repo/bin/unmapped-source.sh"
  # A shared top-level test fixture read by two suites in different families,
  # beside a tests/ file nothing reads at all.
  : >"$repo/tests/shared-probe-fixture.sh"
  : >"$repo/tests/unread-thing.sh"
  printf '# shared-probe-fixture.sh\n' >>"$repo/tests/fm-pr-merge.test.sh"
  printf '# shared-probe-fixture.sh\n' >>"$repo/tests/fm-secondmate-safety.test.sh"
  # A nested fixture whose consuming suite names only the fixture directory,
  # the shape the tests/fixtures/<dir>/ arm is keyed for.
  mkdir -p "$repo/tests/fixtures/demo"
  : >"$repo/tests/fixtures/demo/demo-fixture.sh"
  printf '# tests/fixtures/demo\n' >>"$repo/tests/fm-backend-orca.test.sh"
  # A shared helper with no curated family of its own, named by exactly ONE
  # script of the expensive real-Herdr family and consumed by one curated
  # watcher script. This is the shape that made a one-line helper change select
  # every real-Herdr E2E.
  : >"$repo/bin/shared-probe-lib.sh"
  printf '# shared-probe-lib.sh\n' >>"$repo/tests/fm-backend-herdr-smoke.test.sh"
  # shellcheck disable=SC2016  # literal fixture text: the reference must reach
  # the file verbatim so the changed-file scan can find it, not expand here.
  printf '. "$ROOT/bin/shared-probe-lib.sh"\n' >"$repo/bin/fm-watch-probe.sh"
  printf '# .claude/settings.json\n# .pi/extensions/fm-primary-turnend-guard.ts\n' \
    >>"$repo/tests/fm-cd-pretool-check.test.sh"
  printf '# .pi/extensions/fm-primary-pi-watch.ts\n' >>"$repo/tests/fm-pi-watch-extension.test.sh"
  mkdir -p \
    "$repo/.agents/skills/example" \
    "$repo/.agents/skills/harness-adapters/references/common" \
    "$repo/.claude" "$repo/.pi/extensions" "$repo/docs" "$repo/src"
  : >"$repo/.agents/skills/example/SKILL.md"
  : >"$repo/.agents/skills/harness-adapters/SKILL.md"
  : >"$repo/.agents/skills/harness-adapters/references/common/dispatch.md"
  : >"$repo/.claude/settings.json"
  : >"$repo/.pi/extensions/fm-primary-pi-watch.ts"
  : >"$repo/.pi/extensions/fm-primary-turnend-guard.ts"
  mkdir -p "$repo/.pi/extensions/lib"
  : >"$repo/.pi/extensions/lib/fm-operational-input.ts"
  : >"$repo/docs/fm-test-isolation-proof.md"
  : >"$repo/CONTEXT.md"
  : >"$repo/CONTRIBUTING.md"
  : >"$repo/src/unmapped.ts"
  git -C "$repo" init -q
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm baseline
}

# Build a repository with a primary checkout and one linked worktree, each
# holding a runnable copy of the runner and a probe suite that records the fact
# that it ran. Untracked copies are enough: the runner resolves its root from
# its own path, and the probe is named explicitly.
init_primary_and_linked_worktree() {
  local repo=$1 linked=$2 tree
  fm_git_init_commit "$repo"
  git -C "$repo" worktree add --quiet -b linked-probe "$linked"
  for tree in "$repo" "$linked"; do
    mkdir -p "$tree/bin" "$tree/tests"
    cp "$RUNNER" "$tree/bin/fm-test-run.sh"
    cp "$ROOT/tests/git-config-helpers.sh" "$tree/tests/"
    chmod +x "$tree/bin/fm-test-run.sh"
    cat >"$tree/tests/probe.test.sh" <<PROBE
#!/usr/bin/env bash
echo "ok - probe suite"
: >"$tree/ran"
PROBE
    chmod +x "$tree/tests/probe.test.sh"
  done
}

# A task worker's isolated placement is checked once, when the task starts.
# Nothing re-checks it, so a worker that later changes directory into the
# repository's primary checkout would run this branch-switching suite in the one
# checkout every linked worktree resolves against. The runner refuses that.
test_task_marker_refuses_the_primary_checkout() {
  local tmp repo linked out rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-primary.XXXXXX")
  repo="$tmp/repo"
  linked="$tmp/linked"
  init_primary_and_linked_worktree "$repo" "$linked"

  # Marker set, primary checkout: refuse, name the primary, and run nothing.
  out=$(FM_TASK_ID=probe-task "$repo/bin/fm-test-run.sh" tests/probe.test.sh 2>&1) && rc=0 || rc=$?
  [ "$rc" -ne 0 ] || { rm -rf "$tmp"; fail "the runner must refuse the primary checkout under a task marker"; }
  assert_contains "$out" "primary checkout" "refusal did not name the primary checkout"
  assert_contains "$out" "FM_TASK_ID=probe-task" "refusal did not name the task marker"
  assert_contains "$out" "task worktree" "refusal did not point at the task worktree"
  assert_not_contains "$out" "FM_TEST_BEGIN" "the refusal must happen before any suite runs"
  assert_absent "$repo/ran" "the refused run still executed a suite"

  # Marker set, linked worktree: the assigned placement, so the suite runs.
  FM_TASK_ID=probe-task "$linked/bin/fm-test-run.sh" tests/probe.test.sh >/dev/null 2>&1 \
    || { rm -rf "$tmp"; fail "the runner must still run in a linked task worktree"; }
  assert_present "$linked/ran" "the linked-worktree run did not execute its suite"

  # No marker: a person in their own checkout is unaffected.
  "$repo/bin/fm-test-run.sh" tests/probe.test.sh >/dev/null 2>&1 \
    || { rm -rf "$tmp"; fail "an unmarked run in the primary checkout must be unchanged"; }
  assert_present "$repo/ran" "the unmarked run did not execute its suite"

  # Inspection executes nothing, so it stays available even in the primary.
  rm -f "$repo/ran"
  out=$(FM_TASK_ID=probe-task "$repo/bin/fm-test-run.sh" --list tests/probe.test.sh 2>&1) \
    || { rm -rf "$tmp"; fail "--list must remain available under a task marker"; }
  [ "$out" = "tests/probe.test.sh" ] \
    || { rm -rf "$tmp"; fail "--list under a task marker printed: $out"; }
  assert_absent "$repo/ran" "--list must not execute a suite"

  rm -rf "$tmp"
  pass "a task marker refuses execution in the primary checkout and leaves worktrees and inspection alone"
}

test_changed_runner_surfaces_select_their_family() {
  local tmp repo listed
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-owner-scope.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"

  # A change to the runner selects the WHOLE pure-contract-unit family, not
  # just its own contract test. The runner executes every script in that
  # family, so its own test passing proves its logic is right, not that the
  # suite it drives still runs. Narrowing this to the contract owners would
  # also make any wall-clock claim about the changed suite trivially true by
  # not running the work.
  printf '\n' >>"$repo/bin/fm-test-run.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD | LC_ALL=C sort)
  case "$listed" in
    *tests/fm-test-run.test.sh*) ;;
    *) fail "runner change did not select its own contract test: $listed" ;;
  esac
  case "$listed" in
    *tests/fm-brief.test.sh*) ;;
    *) fail "runner change did not select its pure-contract-unit family: $listed" ;;
  esac
  case "$listed" in
    *tests/fm-ask-user-authority.test.sh*) ;;
    *) fail "runner change did not select its pure-contract-unit family: $listed" ;;
  esac
  # The suite that proves the runner's per-suite fixture Git isolation lives in
  # the standalone family, which pure-contract-unit never reaches.
  case "$listed" in
    *tests/fm-test-fixtures.test.sh*) ;;
    *) fail "runner change did not select its fixture-isolation regression: $listed" ;;
  esac
  git -C "$repo" add bin/fm-test-run.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm runner-change

  # The same holds for the surfaces that document that contract.
  printf '\n' >>"$repo/docs/fm-test-isolation-proof.md"
  printf '\n' >>"$repo/CONTRIBUTING.md"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD | LC_ALL=C sort)
  case "$listed" in
    *tests/fm-documentation-audiences.test.sh*) ;;
    *) fail "documentation surface change did not select audience coverage: $listed" ;;
  esac
  case "$listed" in
    *tests/fm-brief.test.sh*) ;;
    *) fail "documentation surface change did not select its curated family: $listed" ;;
  esac

  rm -rf "$tmp"
  pass "runner and its documentation surfaces select their curated family, not just their contract owners"
}

test_changed_context_selects_documentation_and_guidance_checks() {
  local tmp repo listed
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-context-scope.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"

  printf '\n' >>"$repo/CONTEXT.md"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD | LC_ALL=C sort)
  assert_contains "$listed" "tests/fm-documentation-audiences.test.sh" \
    "CONTEXT.md change selects maintained-documentation coverage"
  assert_contains "$listed" "tests/fm-structural-review-guidance-live-e2e.test.sh" \
    "CONTEXT.md change selects conditional Structural Review evaluation"

  rm -rf "$tmp"
  pass "CONTEXT.md changes select documentation and guidance checks"
}

test_changed_root_prose_selects_documentation_audiences() {
  local tmp repo listed doc rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-root-prose.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  # No suite names these files, so the reference scan alone cannot place them.
  # The audience check still validates their classification and local links.
  for doc in GROK_BOT.md VISION.md; do
    : >"$repo/$doc"
    git -C "$repo" add "$doc"
  done
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm root-prose

  for doc in GROK_BOT.md VISION.md; do
    printf '[link](AGENTS.md#anchor)\n' >>"$repo/$doc"
    rc=0
    listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD 2>&1) || rc=$?
    [ "$rc" -eq 0 ] || fail "$doc change did not select its tests (rc=$rc): $listed"
    [ "$listed" = "tests/fm-documentation-audiences.test.sh" ] \
      || fail "$doc change should select only the audience check: $listed"
    git -C "$repo" checkout -q -- "$doc"
  done

  rm -rf "$tmp"
  pass "root prose with no naming suite selects the documentation audience check"
}

test_shell_line_ending_policy_selects_runner_contract() {
  local tmp repo listed
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-attributes.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  printf '*.sh text eol=lf\n' >"$repo/.gitattributes"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-test-run.test.sh" \
    "shell line-ending policy selects the runner contract"
  rm -rf "$tmp"
  pass "shell line-ending policy selects runner coverage"
}

test_changed_remote_inheritance_selects_generation_contract() {
  local tmp repo listed source
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-inheritance.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  printf '#!/usr/bin/env bash\n' >"$repo/tests/fm-remote-inherit-generation.test.sh"
  chmod +x "$repo/tests/fm-remote-inherit-generation.test.sh"
  for source in fm-remote-inherit-push.sh fm-remote-inherit.sh fm-secondmate-nudge-lib.sh; do
    : >"$repo/bin/$source"
  done
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm inheritance-fixture
  for source in fm-remote-inherit-push.sh fm-remote-inherit.sh fm-secondmate-nudge-lib.sh; do
    printf '\n' >>"$repo/bin/$source"
    listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
    assert_contains "$listed" "tests/fm-remote-inherit-generation.test.sh" \
      "$source change must select the generation regression"
    assert_contains "$listed" "tests/fm-secondmate-safety.test.sh" \
      "$source change must retain secondmate coverage"
    assert_not_contains "$listed" "tests/fm-ask-user-authority.test.sh" \
      "$source change must not select the whole pure-contract-unit family"
    git -C "$repo" checkout -q -- "bin/$source"
  done
  rm -rf "$tmp"
  pass "changed inheritance sender, receiver and counter select the focused generation contract"
}

test_changed_dependency_selection_and_unmapped_failure() {
  local tmp repo listed rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-changed.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"

  printf '\n' >>"$repo/tests/lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-pr-merge.test.sh" "shared helper selects pr-forge dependents"
  assert_contains "$listed" "tests/fm-secondmate-safety.test.sh" "shared helper selects secondmate dependents"
  assert_contains "$listed" "tests/fm-bearings-snapshot.test.sh" "shared helper selects snapshot dependents"
  git -C "$repo" add tests/lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm helper-change

  printf '\n' >>"$repo/tests/git-config-helpers.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-pr-merge.test.sh" "git-config helper selects lib.sh dependents"
  assert_contains "$listed" "tests/fm-secondmate-safety.test.sh" "git-config helper selects secondmate dependents"
  assert_contains "$listed" "tests/fm-bearings-snapshot.test.sh" "git-config helper selects snapshot dependents"
  git -C "$repo" add tests/git-config-helpers.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm git-config-helper-change

  printf '\n' >>"$repo/tests/fm-backend-herdr-eventwait.test.py"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-backend-herdr-smoke.test.sh" "eventwait test selects Herdr coverage"
  assert_contains "$listed" "tests/fm-backend.test.sh" "eventwait test selects backend coverage"
  git -C "$repo" add tests/fm-backend-herdr-eventwait.test.py
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm eventwait-change

  printf '\n' >>"$repo/bin/fm-supervisor-target-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-daemon.test.sh" "supervisor target selects daemon coverage"
  assert_contains "$listed" "tests/fm-afk-return.test.sh" "supervisor target selects afk coverage"
  git -C "$repo" add bin/fm-supervisor-target-lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm supervisor-change

  printf '\n' >>"$repo/bin/fm-nm-run-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-brief.test.sh" "no-mistakes run library selects crew-state coverage"
  assert_contains "$listed" "tests/fm-pr-merge.test.sh" "no-mistakes run library selects teardown coverage"
  assert_contains "$listed" "tests/fm-daemon.test.sh" "no-mistakes run library selects wedge-deferral coverage"
  git -C "$repo" add bin/fm-nm-run-lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm nm-run-lib-change

  printf '\n' >>"$repo/.agents/skills/example/SKILL.md"
  printf '\n' >>"$repo/.claude/settings.json"
  printf '\n' >>"$repo/.pi/extensions/fm-primary-pi-watch.ts"
  printf '\n' >>"$repo/.pi/extensions/fm-primary-turnend-guard.ts"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-ask-user-authority.test.sh" "skill source selects pure contract coverage"
  assert_contains "$listed" "tests/fm-cd-pretool-check.test.sh" "Claude and Pi source selects hook coverage"
  assert_contains "$listed" "tests/fm-pi-watch-extension.test.sh" "Pi source selects watcher coverage"
  assert_contains "$listed" "tests/fm-pi-windows-shell-invocation.test.sh" \
    "turn-end extension selects native-Windows shell coverage"
  git -C "$repo" add .agents .claude .pi
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm non-bin-source-change

  printf '\n' >>"$repo/.pi/extensions/lib/fm-operational-input.ts"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-pi-windows-shell-invocation.test.sh" \
    "operational-input extension selects native-Windows shell coverage"
  git -C "$repo" add .pi/extensions/lib/fm-operational-input.ts
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm operational-input-source-change

  printf '\n' >>"$repo/.agents/skills/harness-adapters/references/common/dispatch.md"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-harness-adapter-references.test.sh" "harness adapter reference selects portable structural coverage"
  assert_contains "$listed" "tests/fm-harness-adapter-instructions-live-e2e.test.sh" "harness adapter reference selects opt-in instruction coverage"
  git -C "$repo" add .agents/skills/harness-adapters
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm harness-adapter-reference-change

  printf '\n' >>"$repo/.agents/skills/harness-adapters/SKILL.md"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-harness-adapter-references.test.sh" "harness adapter router selects portable structural coverage"
  assert_contains "$listed" "tests/fm-harness-adapter-instructions-live-e2e.test.sh" "harness adapter router selects opt-in instruction coverage"
  git -C "$repo" add .agents/skills/harness-adapters/SKILL.md
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm harness-adapter-router-change

  printf '\n' >>"$repo/bin/fm-procevent-quota.sh"
  printf '\n' >>"$repo/bin/fm-quota-choose.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-procevent-quota.test.sh" \
    "quota process-event source selects its focused test"
  assert_contains "$listed" "tests/fm-quota-choose.test.sh" \
    "quota chooser source selects its focused test"
  git -C "$repo" add bin/fm-procevent-quota.sh bin/fm-quota-choose.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm quota-source-change

  printf '\n' >>"$repo/bin/fm-quota-axi-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-procevent-quota.test.sh" \
    "shared quota validator selects process-event coverage"
  assert_contains "$listed" "tests/fm-quota-choose.test.sh" \
    "shared quota validator selects chooser coverage"
  git -C "$repo" add bin/fm-quota-axi-lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm quota-validator-change

  printf '\n' >>"$repo/bin/fm-control-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-backend.test.sh" \
    "control library keeps backend coverage"
  assert_contains "$listed" "tests/fm-session-start.test.sh" \
    "control library keeps session coverage"
  assert_contains "$listed" "tests/fm-quota-choose.test.sh" \
    "control library selects chooser coverage"
  git -C "$repo" add bin/fm-control-lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm control-lib-change

  printf '\n' >>"$repo/bin/fm-timeout-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-procevent-quota.test.sh" \
    "timeout library selects quota polling coverage"
  git -C "$repo" add bin/fm-timeout-lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm timeout-lib-change

  # The definition-of-done library has no curated family: a suite that names it
  # and a consumer whose own family is curated both carry its blast radius.
  : >"$repo/bin/fm-dod-lib.sh"
  printf '#!/usr/bin/env bash\n# fm-dod-lib.sh\n' >"$repo/tests/fm-self-repo-role.test.sh"
  chmod +x "$repo/tests/fm-self-repo-role.test.sh"
  # shellcheck disable=SC2016  # literal fixture text: the consumer names the lib verbatim.
  printf '. "$ROOT/bin/fm-dod-lib.sh"\n' >"$repo/bin/fm-pr-check.sh"
  git -C "$repo" add bin/fm-dod-lib.sh bin/fm-pr-check.sh tests/fm-self-repo-role.test.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm dod-lib-consumers
  printf '\n' >>"$repo/bin/fm-dod-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-self-repo-role.test.sh" \
    "definition-of-done library selects the suites that name it"
  assert_contains "$listed" "tests/fm-pr-merge.test.sh" \
    "definition-of-done library selects its consumers' curated families"
  git -C "$repo" add bin/fm-dod-lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm dod-lib-change

  printf '\n' >>"$repo/src/unmapped.ts"
  set +e
  (cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD) >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "unmapped changed source must fail with exit 2, got $rc"
  grep -Fq 'no changed-test mapping for source path: src/unmapped.ts' "$tmp/err" \
    || fail "unmapped changed source failure is not actionable: $(cat "$tmp/err")"

  rm -f "$repo/src/unmapped.ts"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  [ -z "$listed" ] || fail "a retired unmapped source without consumers selected tests: $listed"
  rm -rf "$tmp"
  pass "changed selection covers dependents, fails closed for live unmapped source, and accepts retired unconsumed source"
}

# A direct test reference is per-script evidence. Widening it to the referencing
# test's whole family is what turned a one-line change to a shared helper into
# every real-Herdr E2E, including scripts with no dependency on it at all.
# Consumer bin/ scripts must still resolve through the curated map, so recorded
# family-level coupling is not lost along the way.
test_changed_bin_reference_selects_per_script_not_per_family() {
  local tmp repo listed
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-changed-scope.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"

  printf '\n' >>"$repo/bin/shared-probe-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)

  assert_contains "$listed" "tests/fm-backend-herdr-smoke.test.sh" \
    "the one gated script that names the helper must still be selected"
  case "$listed" in
    *tests/fm-control-herdr-smoke.test.sh*)
      fail "a single gated script's reference dragged in its whole family: $listed"
      ;;
  esac
  # The curated consumer keeps its family-level coupling.
  assert_contains "$listed" "tests/fm-daemon.test.sh" \
    "a curated consumer of the helper must still select its whole family"
  assert_contains "$listed" "tests/fm-pi-watch-extension.test.sh" \
    "a curated consumer of the helper must still select its whole family"

  rm -rf "$tmp"
  pass "a bin reference selects the referencing scripts, and consumers still select their curated families"
}

# Exercise begin/end markers from real fixture processes to prove the automatic
# changed-suite default and its explicit serial override.
test_changed_uses_bounded_automatic_concurrency() {
  local tmp repo script serial_shape parallel_shape timeout_repo timeout_script expected_jobs rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-changed-consent.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  cp "$ROOT/bin/fm-timeout-lib.sh" "$repo/bin/fm-timeout-lib.sh"
  for script in fm-backend-herdr-smoke.test.sh fm-daemon.test.sh fm-pi-watch-extension.test.sh; do
    cat >"$repo/tests/$script" <<'SH'
#!/usr/bin/env bash
sleep 1
echo "ok - concurrency consent fixture"
SH
    chmod +x "$repo/tests/$script"
  done
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm fixtures
  printf '\n' >>"$repo/bin/shared-probe-lib.sh"

  (cd "$repo" && bin/fm-test-run.sh --changed --base HEAD --json "$tmp/parallel.json") \
    >"$tmp/parallel.out" 2>"$tmp/parallel.err" \
    || fail "default changed fixture run failed: $(cat "$tmp/parallel.err")"
  parallel_shape=$(grep -E '^FM_TEST_(BEGIN|END)' "$tmp/parallel.out" | head -n 2 | awk '{print $1}' | paste -sd, -)
  [ "$parallel_shape" = FM_TEST_BEGIN,FM_TEST_BEGIN ] \
    || fail "plain --changed did not use bounded concurrent scheduling: $parallel_shape"

  (cd "$repo" && bin/fm-test-run.sh --changed --base HEAD --jobs 1 --json "$tmp/serial.json") \
    >"$tmp/serial.out" 2>"$tmp/serial.err" \
    || fail "explicit serial changed fixture run failed: $(cat "$tmp/serial.err")"
  serial_shape=$(grep -E '^FM_TEST_(BEGIN|END)' "$tmp/serial.out" | head -n 2 | awk '{print $1}' | paste -sd, -)
  [ "$serial_shape" = FM_TEST_BEGIN,FM_TEST_END ] \
    || fail "explicit --jobs 1 did not force serial execution: $serial_shape"
  expected_jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)
  case "$expected_jobs" in
    ''|*[!0-9]*) expected_jobs=1 ;;
  esac
  [ "$expected_jobs" -le 4 ] || expected_jobs=4
  [ "$expected_jobs" -ge 1 ] || expected_jobs=1
  python3 - "$tmp/parallel.json" "$tmp/serial.json" "$expected_jobs" <<'PY' \
    || fail "changed timing artifacts did not record their resolved worker counts"
import json, sys
automatic = json.load(open(sys.argv[1], encoding="utf-8"))
serial = json.load(open(sys.argv[2], encoding="utf-8"))
expected = int(sys.argv[3])
assert automatic["selection"].split(";")[-1] == f"jobs={expected}"
assert serial["selection"].split(";")[-1] == "jobs=1"
PY

  timeout_repo="$tmp/timeout-repo"
  timeout_script=tests/fm-calm-pi-extension.test.sh
  mkdir -p "$timeout_repo/bin" "$timeout_repo/tests"
  cp "$RUNNER" "$timeout_repo/bin/fm-test-run.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$timeout_repo/tests/"
  # The automatic path's guard is the progress-aware runner; this stub reports a
  # silent script at the 1500s floor without running it.
  cat >"$timeout_repo/bin/fm-timeout-lib.sh" <<'SH'
fm_run_progress_bounded() {
  [ "$1" -eq 1500 ] || return 99
  printf 'idle\n' >"$4"
  return 124
}
SH
  cat >"$timeout_repo/$timeout_script" <<'SH'
#!/usr/bin/env bash
touch should-not-run
echo "not ok - automatic timeout helper was bypassed"
SH
  chmod +x "$timeout_repo/bin/fm-test-run.sh" "$timeout_repo/$timeout_script"
  git -C "$timeout_repo" init -q
  git -C "$timeout_repo" add .
  git -C "$timeout_repo" -c user.name=test -c user.email=test@example.invalid commit -qm baseline
  printf '\n' >>"$timeout_repo/$timeout_script"
  set +e
  (cd "$timeout_repo" && bin/fm-test-run.sh --changed --base HEAD) \
    >"$tmp/timeout.out" 2>"$tmp/timeout.err"
  rc=$?
  set -e
  [ "$rc" -eq 1 ] || fail "single-script automatic timeout must fail the run, got $rc"
  grep -Eq '^FM_TEST_END .+ tests/fm-calm-pi-extension\.test\.sh exit=124 ' "$tmp/timeout.out" \
    || fail "single unproven changed script did not receive the automatic timeout: $(cat "$tmp/timeout.out")"
  [ ! -e "$timeout_repo/should-not-run" ] || fail "automatic timeout helper did not own the single changed script"

  rm -rf "$tmp"
  pass "changed defaults to bounded automatic scheduling with serial override"
}

# The automatic --changed bound is a hang guard with a 1500s floor, but a script
# whose measured duration hint is long can stay silent longer than that on a slow
# shared host while still progressing. A script with a hint therefore gets the
# larger of the floor and twice the hint (the hints already record the slowest
# loaded CI sample), a script without one keeps the floor, an explicit
# --per-script-timeout-secs stays flat, and a hung script still fails at its bound.
test_changed_bound_scales_with_the_duration_hint() {
  local tmp repo hinted unhinted log rc bound backstop
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-hintbound.XXXXXX")
  repo="$tmp/repo"
  # The runner schedules its longest-hinted serial script first, so twice that
  # hint clears the floor while any measured script runs past half of it.
  hinted=$("$RUNNER" --list-scheduled --lane portable-serial | awk 'NR == 1')
  case "$hinted" in tests/*.test.sh) ;; *) fail "the runner scheduled no portable-serial script first: '$hinted'" ;; esac
  # A name the hint table can never carry, so it always keeps the floor.
  unhinted=tests/fm-unhinted-bound-fixture.test.sh
  log="$tmp/bounds.log"
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  # The runner reads its duration hints from the committed timings table.
  cp "$ROOT/tests/fm-test-ci-timings.tsv" "$repo/tests/"
  # Both bounded runners log the bound they were handed and report a hang: the
  # automatic path's progress-aware guard (bound, backstop, watched output,
  # reason file) and the explicit flat bound. The guard runs the wrapped command,
  # as the real one does, and logs watched-own-output only when the file it was
  # told to watch received that script's output, however the runner schedules it.
  cat >"$repo/bin/fm-timeout-lib.sh" <<'SH'
fm_run_progress_bounded() {
  local watch=$3
  printf '%s\n' "$*" >>"$FM_TEST_BOUND_LOG"
  printf 'idle\n' >"$4"
  shift 4
  "$@"
  if grep -qx 'fixture: the script wrote this' "$watch" 2>/dev/null; then
    printf 'watched-own-output %s\n' "$*" >>"$FM_TEST_BOUND_LOG"
  fi
  return 124
}
fm_run_timed() {
  printf '%s\n' "$*" >>"$FM_TEST_BOUND_LOG"
  return 124
}
SH
  for s in "$hinted" "$unhinted"; do
    printf '#!/usr/bin/env bash\necho "fixture: the script wrote this"\n' >"$repo/$s"
    chmod +x "$repo/$s"
  done
  chmod +x "$repo/bin/fm-test-run.sh"
  git -C "$repo" init -q
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm baseline
  for s in "$hinted" "$unhinted"; do printf '\n' >>"$repo/$s"; done

  : >"$log"
  set +e
  (cd "$repo" && FM_TEST_BOUND_LOG="$log" bin/fm-test-run.sh --changed --base HEAD) >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 1 ] || fail "hung scripts must fail the run, got $rc: $(cat "$tmp/out")"
  # The hinted script's bound is read back from what the runner handed the timeout
  # helper. The exact hint is the runner's own balance data and is refreshed over
  # time, so assert the rule rather than a number: above the 1500s floor, and in
  # the range of a small multiple of a hint that is under half an hour long.
  bound=$(awk -v s="$hinted" 'index($0, s) { print $1; exit }' "$log")
  case "$bound" in ''|*[!0-9]*) fail "$hinted was not run under a numeric bound: $(cat "$log")" ;; esac
  [ "$bound" -gt 1500 ] || fail "$hinted kept the flat 1500s floor instead of a hint-proportional bound ($bound s)"
  [ "$bound" -le 6000 ] || fail "$hinted got an implausibly large bound ($bound s)"
  backstop=$(awk -v s="$hinted" 'index($0, s) { print $2; exit }' "$log")
  [ "$backstop" = "$((bound * 4))" ] \
    || fail "$hinted got backstop $backstop instead of 4 x its ${bound}s bound: $(cat "$log")"
  grep -Eq "^1500 6000 .*$unhinted" "$log" || fail "$unhinted lost the 1500s floor or its backstop: $(cat "$log")"
  grep -Fq "$hinted made no progress for ${bound}s, its per-script bound, and was terminated" "$tmp/out" \
    || fail "a silent hinted script was not reported at its own bound: $(cat "$tmp/out")"
  grep -Eq "^FM_TEST_END .+ $hinted exit=124 " "$tmp/out" || fail "a hung hinted script was not recorded as exit 124"
  for s in "$hinted" "$unhinted"; do
    grep -Eq "^watched-own-output .*$s" "$log" \
      || fail "the guard did not watch $s's own output file: $(cat "$log")"
  done

  : >"$log"
  set +e
  (cd "$repo" && FM_TEST_BOUND_LOG="$log" bin/fm-test-run.sh --changed --base HEAD --per-script-timeout-secs 7) >"$tmp/out2" 2>"$tmp/err2"
  set -e
  grep -Eq "^7 .*$hinted" "$log" || fail "an explicit bound was scaled for a hinted script: $(cat "$log")"
  grep -Eq "^7 .*$unhinted" "$log" || fail "an explicit bound was not applied flat: $(cat "$log")"

  rm -rf "$tmp"
  pass "the automatic changed bound scales with the duration hint and stays flat when explicit"
}

test_windows_posix_mode_emulation_does_not_fail_parallel_runs() {
  local tmp repo fakebin real_stat out rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-windows-modes.XXXXXX")
  repo="$tmp/repo"
  fakebin="$tmp/fakebin"
  real_stat=$(command -v stat)
  init_changed_fixture_repo "$repo"
  mkdir -p "$fakebin"
  cat >"$fakebin/uname" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "${FAKE_UNAME:-MINGW64_NT-10.0}"
SH
  cat >"$fakebin/stat" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = -c ] && [ "${2:-}" = %a ]; then
  printf '%s\n' 755
  exit 0
fi
exec "$REAL_STAT" "$@"
SH
  chmod +x "$fakebin/uname" "$fakebin/stat"
  set +e
  out=$(cd "$repo" && PATH="$fakebin:$PATH" REAL_STAT="$real_stat" \
    bin/fm-test-run.sh --jobs 2 \
      tests/fm-cd-pretool-check.test.sh tests/fm-ask-user-authority.test.sh 2>&1)
  rc=$?
  set -e
  expect_code 0 "$rc" "native-Windows POSIX-mode emulation"
  assert_contains "$out" "FM_TEST_SUMMARY total=2 failed=0" \
    "Windows mode emulation did not complete both parallel scripts"

  set +e
  out=$(cd "$repo" && PATH="$fakebin:$PATH" REAL_STAT="$real_stat" FAKE_UNAME=CYGWIN_NT-10.0 \
    bin/fm-test-run.sh --jobs 2 \
      tests/fm-cd-pretool-check.test.sh tests/fm-ask-user-authority.test.sh 2>&1)
  rc=$?
  set -e
  expect_code 1 "$rc" "Cygwin POSIX-mode enforcement"
  assert_contains "$out" "isolation failure: worker root mode is 755, expected 0700" \
    "Cygwin mode enforcement did not reject a non-0700 worker root"
  rm -rf "$tmp"
  pass "Windows emulation exempts only synthetic POSIX modes"
}

# A local verification round names the subjects it cares about. Exercise begin/end
# markers from real fixture processes to prove that a plain list of script paths
# gets bounded automatic scheduling without changing its per-script timeout
# contract, so verifying several subjects is one bounded concurrent run rather
# than a serial chain of separate `bash tests/X.test.sh` invocations.
test_script_list_uses_bounded_automatic_concurrency() {
  local tmp repo script parallel_shape serial_shape mixed_shape expected_jobs
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-script-list.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  rm -f "$repo/bin/fm-timeout-lib.sh"
  # fm-cd-pretool-check and fm-pr-merge are individually proven isolated;
  # fm-backend-orca is not, so it must still land in the serial tail.
  for script in fm-cd-pretool-check.test.sh fm-pr-merge.test.sh fm-backend-orca.test.sh; do
    cat >"$repo/tests/$script" <<'SH'
#!/usr/bin/env bash
sleep 1
echo "ok - script-list concurrency fixture"
SH
    chmod +x "$repo/tests/$script"
  done

  (cd "$repo" && bin/fm-test-run.sh tests/fm-cd-pretool-check.test.sh tests/fm-pr-merge.test.sh \
      --json "$tmp/parallel.json") >"$tmp/parallel.out" 2>"$tmp/parallel.err" \
    || fail "default script-list run failed: $(cat "$tmp/parallel.err")"
  parallel_shape=$(grep -E '^FM_TEST_(BEGIN|END)' "$tmp/parallel.out" | head -n 2 | awk '{print $1}' | paste -sd, -)
  [ "$parallel_shape" = FM_TEST_BEGIN,FM_TEST_BEGIN ] \
    || fail "a plain script list did not use bounded concurrent scheduling: $parallel_shape"

  (cd "$repo" && bin/fm-test-run.sh tests/fm-cd-pretool-check.test.sh tests/fm-pr-merge.test.sh \
      --jobs 1 --json "$tmp/serial.json") >"$tmp/serial.out" 2>"$tmp/serial.err" \
    || fail "explicit serial script-list run failed: $(cat "$tmp/serial.err")"
  serial_shape=$(grep -E '^FM_TEST_(BEGIN|END)' "$tmp/serial.out" | head -n 2 | awk '{print $1}' | paste -sd, -)
  [ "$serial_shape" = FM_TEST_BEGIN,FM_TEST_END ] \
    || fail "explicit --jobs 1 did not force a serial script list: $serial_shape"

  # An unproven script in the list is scheduled around, never refused and never
  # run beside another script.
  (cd "$repo" && bin/fm-test-run.sh tests/fm-cd-pretool-check.test.sh tests/fm-pr-merge.test.sh \
      tests/fm-backend-orca.test.sh) >"$tmp/mixed.out" 2>"$tmp/mixed.err" \
    || fail "mixed proven/unproven script list failed: $(cat "$tmp/mixed.err")"
  mixed_shape=$(grep -E '^FM_TEST_(BEGIN|END)' "$tmp/mixed.out" | awk '{print $1}' | paste -sd, -)
  [ "$mixed_shape" = FM_TEST_BEGIN,FM_TEST_BEGIN,FM_TEST_END,FM_TEST_END,FM_TEST_BEGIN,FM_TEST_END ] \
    || fail "an unproven script was not kept in the serial tail: $mixed_shape"

  expected_jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)
  case "$expected_jobs" in
    ''|*[!0-9]*) expected_jobs=1 ;;
  esac
  [ "$expected_jobs" -le 4 ] || expected_jobs=4
  [ "$expected_jobs" -ge 1 ] || expected_jobs=1
  python3 - "$tmp/parallel.json" "$tmp/serial.json" "$expected_jobs" <<'PYJSON' \
    || fail "script-list timing artifacts did not record their resolved worker counts"
import json, sys
automatic = json.load(open(sys.argv[1], encoding="utf-8"))
serial = json.load(open(sys.argv[2], encoding="utf-8"))
expected = int(sys.argv[3])
assert automatic["selection"].split(";")[-1] == f"jobs={expected}"
assert serial["selection"].split(";")[-1] == "jobs=1"
PYJSON

  (cd "$repo" && bin/fm-test-run.sh tests/fm-backend-orca.test.sh) \
    >"$tmp/named.out" 2>"$tmp/named.err" \
    || fail "a named script unexpectedly required a timeout helper: $(cat "$tmp/named.err")"
  grep -Eq '^FM_TEST_END .+ tests/fm-backend-orca\.test\.sh exit=0 ' "$tmp/named.out" \
    || fail "a named script did not run without an automatic bound: $(cat "$tmp/named.out")"

  rm -rf "$tmp"
  pass "a plain script list defaults to bounded automatic concurrency without an automatic timeout"
}

# Every script, serial or concurrent, runs with its own private mode-0700 TMPDIR
# under the run's temporary root, never the caller's shared one: temp roots
# cannot collide, and the orphaned-worker sweeps a test's fixtures run (which
# tests/lib.sh scopes to TMPDIR) cannot reach another script's or run's fixtures.
test_every_script_gets_a_private_tmpdir() {
  local tmp repo script report caller_tmp count distinct row name dir tmpvar mode
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-private-tmp.XXXXXX")
  tmp=$(cd "$tmp" && pwd -P)
  repo="$tmp/repo"
  caller_tmp="$tmp/caller-tmp"
  report="$tmp/report.tsv"
  mkdir -p "$caller_tmp"
  init_changed_fixture_repo "$repo"
  # fm-cd-pretool-check and fm-pr-merge are individually proven isolated, so a
  # plain list runs them concurrently; fm-backend-orca is not, so it runs in the
  # serial tail, and --jobs 1 runs all three serially.
  for script in fm-cd-pretool-check.test.sh fm-pr-merge.test.sh fm-backend-orca.test.sh; do
    cat >"$repo/tests/$script" <<'SH'
#!/usr/bin/env bash
mode=$(stat -c %a "$TMPDIR" 2>/dev/null || stat -f %Lp "$TMPDIR" 2>/dev/null)
printf '%s\t%s\t%s\t%s\n' "$(basename "$0")" "$TMPDIR" "${TMP:-}" "$mode" >>"$FM_TEST_TMPDIR_REPORT"
echo "ok - private tmpdir fixture"
SH
    chmod +x "$repo/tests/$script"
  done

  for jobs in 1 auto; do
    : >"$report"
    if [ "$jobs" = 1 ]; then
      set -- --jobs 1
    else
      set --
    fi
    (cd "$repo" && TMPDIR="$caller_tmp" FM_TEST_TMPDIR_REPORT="$report" bin/fm-test-run.sh \
        tests/fm-cd-pretool-check.test.sh tests/fm-pr-merge.test.sh tests/fm-backend-orca.test.sh "$@") \
      >"$tmp/run-$jobs.out" 2>"$tmp/run-$jobs.err" \
      || fail "the private-tmpdir run (jobs=$jobs) failed: $(cat "$tmp/run-$jobs.err")"
    count=$(wc -l <"$report" | tr -d ' ')
    [ "$count" = 3 ] || fail "expected 3 private-tmpdir reports (jobs=$jobs), got $count: $(cat "$report")"
    distinct=$(cut -f2 "$report" | sort -u | wc -l | tr -d ' ')
    [ "$distinct" = 3 ] || fail "scripts shared a TMPDIR (jobs=$jobs): $(cat "$report")"
    while IFS= read -r row; do
      IFS=$'\t' read -r name dir tmpvar mode <<EOF
$row
EOF
      case "$dir" in
        "$caller_tmp"/fm-test-run.*/*) ;;
        *) fail "$name ran with TMPDIR outside the run's own root (jobs=$jobs): $dir" ;;
      esac
      [ "$tmpvar" = "$dir" ] || fail "$name saw TMP=$tmpvar beside TMPDIR=$dir (jobs=$jobs)"
      [ "$mode" = 700 ] || fail "$name's TMPDIR was mode $mode, not 700 (jobs=$jobs)"
    done <"$report"
  done

  rm -rf "$tmp"
  pass "every script, serial or concurrent, runs with its own private TMPDIR"
}

# Only the real-herdr-gated and live-harness-optin families may reach the real
# herdr binary. Every other script finds the runner's refusing stand-in first on
# PATH, so it can neither talk to a live Herdr session nor start a server in the
# real Herdr config, and the runner fails it even when the script exits 0.
test_non_herdr_scripts_cannot_reach_the_real_herdr() {
  local tmp repo realbin script jobs rc out
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-herdr-guard.XXXXXX")
  repo="$tmp/repo"
  realbin="$tmp/realbin"
  mkdir -p "$realbin"
  init_changed_fixture_repo "$repo"
  # Stands in for the installed binary: every call it receives is recorded.
  cat >"$realbin/herdr" <<'SH'
#!/usr/bin/env bash
printf '%s %s\n' "$(basename "$FM_TEST_HERDR_CALLER")" "$*" >>"$FM_TEST_REAL_HERDR_LOG"
SH
  chmod +x "$realbin/herdr"
  # fm-cd-pretool-check is proven isolated (concurrent under auto), fm-backend-orca
  # is a guarded family in the serial tail, fm-pr-merge never calls herdr, and
  # fm-backend-herdr-smoke is real-herdr-gated.
  for script in fm-cd-pretool-check.test.sh fm-backend-orca.test.sh fm-backend-herdr-smoke.test.sh; do
    cat >"$repo/tests/$script" <<'SH'
#!/usr/bin/env bash
FM_TEST_HERDR_CALLER=$0 herdr status --json >/dev/null 2>&1 || true
echo "ok - herdr guard fixture"
SH
    chmod +x "$repo/tests/$script"
  done
  cat >"$repo/tests/fm-pr-merge.test.sh" <<'SH'
#!/usr/bin/env bash
echo "ok - no herdr fixture"
SH
  chmod +x "$repo/tests/fm-pr-merge.test.sh"

  for jobs in 1 auto; do
    : >"$tmp/real.log"
    if [ "$jobs" = 1 ]; then
      set -- --jobs 1
    else
      set --
    fi
    rc=0
    (cd "$repo" && PATH="$realbin:$PATH" FM_TEST_REAL_HERDR_LOG="$tmp/real.log" bin/fm-test-run.sh \
        tests/fm-cd-pretool-check.test.sh tests/fm-backend-orca.test.sh tests/fm-pr-merge.test.sh \
        tests/fm-backend-herdr-smoke.test.sh "$@") >"$tmp/run-$jobs.out" 2>&1 || rc=$?
    out=$(cat "$tmp/run-$jobs.out")
    [ "$rc" -ne 0 ] || fail "a run whose scripts reached the real herdr passed (jobs=$jobs): $out"
    for script in fm-cd-pretool-check.test.sh fm-backend-orca.test.sh; do
      assert_contains "$out" "not ok - tests/$script reached the real herdr binary 1 time(s) (first: herdr status --json)" \
        "the guarded $script was not failed for reaching herdr (jobs=$jobs)"
      printf '%s\n' "$out" | grep -E "^FM_TEST_END .* tests/$script exit=1 " >/dev/null \
        || fail "the guarded $script did not record exit 1 (jobs=$jobs): $out"
    done
    printf '%s\n' "$out" | grep -E '^FM_TEST_END .* tests/fm-pr-merge.test.sh exit=0 ' >/dev/null \
      || fail "a guarded script that never calls herdr was failed (jobs=$jobs): $out"
    printf '%s\n' "$out" | grep -E '^FM_TEST_END .* tests/fm-backend-herdr-smoke.test.sh exit=0 ' >/dev/null \
      || fail "the real-herdr-gated script was failed (jobs=$jobs): $out"
    assert_not_contains "$out" "fm-backend-herdr-smoke.test.sh reached the real herdr" \
      "the real-herdr-gated script was refused (jobs=$jobs)"
    [ "$(cat "$tmp/real.log")" = "fm-backend-herdr-smoke.test.sh status --json" ] \
      || fail "only the real-herdr-gated script may reach the real binary (jobs=$jobs): $(cat "$tmp/real.log")"
  done

  rm -rf "$tmp"
  pass "only the real-herdr-gated and live-harness-optin families reach the real herdr; any other script that does is failed"
}

# No test may use the checkout it runs from as its Firstmate home. A script that
# leaves <code root>/state behind fails even when it exits 0, and the runner
# removes the directory so a later script still starts from a fresh checkout's
# code root. A checkout that is already a home is neither checked nor touched.
test_scripts_cannot_leave_a_code_root_home_behind() {
  local tmp repo jobs rc out script
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-home-guard.XXXXXX")
  # The runner names its code root as pwd prints it.
  tmp=$(cd "$tmp" && pwd)
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  # fm-cd-pretool-check is proven isolated, so it runs concurrently under auto;
  # fm-backend-orca is neither proven isolated nor in a concurrent-safe family,
  # so it runs in the serial tail after every concurrent worker has finished.
  # No other script joins the run: under auto a concurrent neighbour shares the
  # code root with the leaking script and could see or be blamed for its home.
  cat >"$repo/tests/fm-cd-pretool-check.test.sh" <<'SH'
#!/usr/bin/env bash
mkdir -p "$(cd "$(dirname "$0")/.." && pwd)/state"
echo "ok - leaks a code-root home"
SH
  cat >"$repo/tests/fm-backend-orca.test.sh" <<'SH'
#!/usr/bin/env bash
if [ -e "$(cd "$(dirname "$0")/.." && pwd)/state" ]; then
  echo present >"$FM_TEST_HOME_GUARD_SEEN"
else
  echo absent >"$FM_TEST_HOME_GUARD_SEEN"
fi
echo "ok - reads the code root and leaves it alone"
SH
  chmod +x "$repo/tests/fm-cd-pretool-check.test.sh" "$repo/tests/fm-backend-orca.test.sh"

  for jobs in 1 auto; do
    rm -rf "$repo/state" "$tmp/seen"
    if [ "$jobs" = 1 ]; then
      set -- --jobs 1
    else
      set --
    fi
    rc=0
    (cd "$repo" && FM_TEST_HOME_GUARD_SEEN="$tmp/seen" bin/fm-test-run.sh \
        tests/fm-cd-pretool-check.test.sh tests/fm-backend-orca.test.sh "$@") \
      >"$tmp/run-$jobs.out" 2>&1 || rc=$?
    out=$(cat "$tmp/run-$jobs.out")
    [ "$rc" -ne 0 ] || fail "a run whose script left a code-root home behind passed (jobs=$jobs): $out"
    assert_contains "$out" "not ok - tests/fm-cd-pretool-check.test.sh left $repo/state behind" \
      "the leaking script was not named (jobs=$jobs)"
    printf '%s\n' "$out" | grep -E '^FM_TEST_END .* tests/fm-cd-pretool-check.test.sh exit=1 ' >/dev/null \
      || fail "the leaking script did not record exit 1 (jobs=$jobs): $out"
    printf '%s\n' "$out" | grep -E '^FM_TEST_END .* tests/fm-backend-orca.test.sh exit=0 ' >/dev/null \
      || fail "a script that left no home behind was failed (jobs=$jobs): $out"
    [ "$(cat "$tmp/seen" 2>/dev/null)" = absent ] \
      || fail "a later script still saw the leaked code-root home (jobs=$jobs): $(cat "$tmp/seen" 2>/dev/null)"
    [ ! -e "$repo/state" ] || fail "the leaked code-root home was left in place (jobs=$jobs)"
  done

  # A checkout that is already a home keeps its state and is not judged by it.
  rm -rf "$repo/state"
  mkdir -p "$repo/state"
  : >"$repo/state/keep"
  rc=0
  (cd "$repo" && FM_TEST_HOME_GUARD_SEEN="$tmp/seen" bin/fm-test-run.sh --jobs 1 \
      tests/fm-cd-pretool-check.test.sh tests/fm-backend-orca.test.sh) >"$tmp/run-home.out" 2>&1 || rc=$?
  out=$(cat "$tmp/run-home.out")
  [ "$rc" -eq 0 ] || fail "a run in a checkout that is already a home failed: $out"
  assert_not_contains "$out" "behind" "a checkout that is already a home was judged by its own state"
  [ -e "$repo/state/keep" ] || fail "the runner touched a checkout's existing home state"

  rm -rf "$tmp"
  pass "a script that leaves a code-root home behind is failed and the directory removed; an existing home is untouched"
}

test_family_proofs_run_in_separate_concurrent_phases() {
  local tmp repo script
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-family-phases.XXXXXX")
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  cp "$ROOT/bin/fm-timeout-lib.sh" "$repo/bin/fm-timeout-lib.sh"
  chmod +x "$repo/bin/fm-test-run.sh"
  for script in \
    fm-calm-pi-extension.test.sh fm-vendor-auth-probe.test.sh \
    fm-pr-check-security.test.sh fm-teardown.test.sh; do
    cat >"$repo/tests/$script" <<'SH'
#!/usr/bin/env bash
sleep 1
echo "ok - family phase fixture"
SH
    chmod +x "$repo/tests/$script"
  done

  (cd "$repo" && bin/fm-test-run.sh \
      tests/fm-pr-check-security.test.sh tests/fm-calm-pi-extension.test.sh \
      tests/fm-teardown.test.sh tests/fm-vendor-auth-probe.test.sh --jobs 4) \
    >"$tmp/out" 2>"$tmp/err" \
    || fail "cross-family phase fixture failed: $(cat "$tmp/err")"

  python3 - "$tmp/out" <<'PY' \
    || fail "family-proof scripts from different families overlapped: $(cat "$tmp/out")"
import re, sys
active = {}
overlap = {"pure-contract-unit": False, "pr-forge": False}
for line in open(sys.argv[1], encoding="utf-8"):
    if line.startswith("FM_TEST_BEGIN "):
        match = re.search(r" (tests/\S+) family=(\S+) ", line)
        assert match, line
        path, family = match.groups()
        assert not active or set(active.values()) == {family}, (active, line)
        active[path] = family
        if sum(value == family for value in active.values()) > 1:
            overlap[family] = True
    elif line.startswith("FM_TEST_END "):
        match = re.search(r" (tests/\S+) exit=", line)
        assert match and match.group(1) in active, (active, line)
        del active[match.group(1)]
assert not active, active
assert all(overlap.values()), overlap
PY

  rm -rf "$tmp"
  pass "family proofs run concurrently only within separate family phases"
}

test_empty_selection_emits_summary() {
  local tmp repo out json rc fake_bin real_git
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-empty.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  printf 'documentation only\n' >"$repo/README.md"
  out=$(cd "$repo" && bin/fm-test-run.sh --changed --base HEAD --json "$tmp/artifacts/timing.json" 2>"$tmp/err") \
    || fail "empty valid changed selection must pass"
  printf '%s\n' "$out" | grep -Eq \
    '^FM_TEST_SUMMARY total=0 failed=0 skipped_gate=0 duration_ms=[0-9]+$' \
    || fail "empty selection summary is missing or malformed: $out"
  json="$tmp/artifacts/timing.json"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["summary"]["total"] == 0
assert doc["summary"]["failed"] == 0
assert doc["summary"]["skipped_gate"] == 0
assert doc["summary"]["duration_ms"] >= 0
assert doc["scripts"] == []
assert doc["families"] == []
' "$json" || { rm -rf "$tmp"; fail "empty selection JSON summary is wrong"; }
  fake_bin="$tmp/fake-bin"
  real_git=$(command -v git)
  mkdir -p "$fake_bin"
  cat >"$fake_bin/git" <<'SH'
#!/usr/bin/env bash
if [ ! -e "$SLOW_GIT_MARKER" ]; then
  : >"$SLOW_GIT_MARKER"
  sleep 1
fi
exec "$REAL_GIT" "$@"
SH
  chmod +x "$fake_bin/git"
  set +e
  (cd "$repo" && PATH="$fake_bin:$PATH" REAL_GIT="$real_git" SLOW_GIT_MARKER="$tmp/slow-git" \
    bin/fm-test-run.sh --changed --base HEAD --max-wall-ms 100) \
    >"$tmp/slow-selection.out" 2>"$tmp/slow-selection.err"
  rc=$?
  set -e
  [ "$rc" -eq 1 ] || fail "an empty run past its budget must fail normally, got $rc"
  grep -Eq '^FM_TEST_SUMMARY total=0 failed=0 skipped_gate=0 duration_ms=[0-9]+$' "$tmp/slow-selection.out" \
    || fail "over-budget empty selection omitted its summary"
  grep -Eq '^FM_TEST_BUDGET max_wall_ms=100 duration_ms=[0-9]+$' "$tmp/slow-selection.out" \
    || fail "over-budget empty selection omitted its budget result"
  [ -e "$tmp/slow-git" ] || fail "the slow selection fixture did not run"
  set +e
  (cd "$repo" && bin/fm-test-run.sh --changed --base HEAD --max-wall-ms nope) \
    >"$tmp/bad-budget.out" 2>"$tmp/bad-budget.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "malformed budget on an empty selection must be refused, got $rc"
  set +e
  (cd "$repo" && bin/fm-test-run.sh --changed --base HEAD --per-script-timeout-secs nope) \
    >"$tmp/bad-timeout.out" 2>"$tmp/bad-timeout.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "malformed timeout on an empty selection must be refused, got $rc"
  rm -rf "$tmp"
  pass "empty changed selection emits deterministic text and JSON summaries"
}

test_timing_markers_and_json() {
  local tmp fixture out json begin_n end_n summary
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-timing.XXXXXX")
  fixture="$tmp/ok.test.sh"
  out="$tmp/out.txt"
  json="$tmp/timing.json"
  cat >"$fixture" <<'SH'
#!/usr/bin/env bash
echo "ok - fixture"
exit 0
SH
  chmod +x "$fixture"
  "$RUNNER" --json "$json" "$fixture" >"$out" 2>"$tmp/err.txt" \
    || { rm -rf "$tmp"; fail "runner should pass on a green fixture"; }
  begin_n=$(grep -c '^FM_TEST_BEGIN ' "$out" || true)
  end_n=$(grep -c '^FM_TEST_END ' "$out" || true)
  [ "$begin_n" -eq 1 ] || fail "expected one FM_TEST_BEGIN, got $begin_n"
  [ "$end_n" -eq 1 ] || fail "expected one FM_TEST_END, got $end_n"
  grep -Eq '^FM_TEST_BEGIN .+ family=unclassified expected_gate_skip=none$' "$out" \
    || fail "BEGIN line missing family/expected_gate_skip: $(grep '^FM_TEST_BEGIN' "$out")"
  grep -Eq '^FM_TEST_END .+ exit=0 duration_ms=[0-9]+ gate_skip=false$' "$out" \
    || fail "END line missing exit/duration/gate_skip: $(grep '^FM_TEST_END' "$out")"
  summary=$(grep '^FM_TEST_SUMMARY ' "$out" || true)
  assert_contains "$summary" "total=1" "summary total"
  assert_contains "$summary" "failed=0" "summary failed"
  assert_contains "$summary" "skipped_gate=0" "summary skipped_gate"
  grep -q '^FM_TEST_SLOWEST rank=1 ' "$out" \
    || fail "expected FM_TEST_SLOWEST rank=1"
  [ -f "$json" ] || fail "JSON timing artifact was not written"
  python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$json" \
    || fail "JSON timing artifact is not valid JSON"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
assert "scripts" in doc and len(doc["scripts"]) == 1, doc
assert doc["scripts"][0]["exit"] == 0
assert doc["scripts"][0]["gate_skip"] is False
assert doc["summary"]["total"] == 1
assert doc["summary"]["failed"] == 0
assert "duration_ms" in doc["scripts"][0]
assert "family" in doc["scripts"][0]
' "$json" || { rm -rf "$tmp"; fail "JSON timing artifact missing required fields"; }
  rm -rf "$tmp"
  pass "timing markers and JSON artifact are valid"
}

test_aggregate_exit_behavior() {
  local tmp pass_f fail_f rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-agg.XXXXXX")
  pass_f="$tmp/pass.test.sh"
  fail_f="$tmp/fail.test.sh"
  cat >"$pass_f" <<'SH'
#!/usr/bin/env bash
echo "ok - pass"
exit 0
SH
  cat >"$fail_f" <<'SH'
#!/usr/bin/env bash
echo "not ok - fail"
exit 1
SH
  chmod +x "$pass_f" "$fail_f"
  set +e
  "$RUNNER" "$pass_f" "$fail_f" >"$tmp/out.txt" 2>"$tmp/err.txt"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate exit must be non-zero when any script fails"
  grep -q 'FM_TEST_SUMMARY total=2 failed=1' "$tmp/out.txt" \
    || fail "summary should report total=2 failed=1: $(grep FM_TEST_SUMMARY "$tmp/out.txt")"
  # All-green stays 0.
  set +e
  "$RUNNER" "$pass_f" >"$tmp/out2.txt" 2>"$tmp/err2.txt"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || { rm -rf "$tmp"; fail "aggregate exit must be 0 when every script passes"; }
  rm -rf "$tmp"
  pass "aggregate exit reflects any script failure"
}

test_gate_skip_accounting() {
  local tmp skip_f out json
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-skip.XXXXXX")
  skip_f="$tmp/skip.test.sh"
  out="$tmp/out.txt"
  json="$tmp/timing.json"
  cat >"$skip_f" <<'SH'
#!/usr/bin/env bash
echo "skip: herdr not found"
exit 0
SH
  chmod +x "$skip_f"
  "$RUNNER" --json "$json" "$skip_f" >"$out" 2>"$tmp/err.txt" \
    || fail "gate-skip fixture must exit 0 from the runner"
  grep -Eq '^FM_TEST_END .+ exit=0 duration_ms=[0-9]+ gate_skip=true$' "$out" \
    || fail "END must mark gate_skip=true: $(grep '^FM_TEST_END' "$out")"
  grep -q 'FM_TEST_SUMMARY total=1 failed=0 skipped_gate=1' "$out" \
    || fail "summary must count skipped_gate=1: $(grep FM_TEST_SUMMARY "$out")"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["scripts"][0]["gate_skip"] is True
assert doc["summary"]["skipped_gate"] == 1
assert doc["summary"]["failed"] == 0
' "$json" || { rm -rf "$tmp"; fail "JSON gate_skip accounting is wrong"; }
  rm -rf "$tmp"
  pass "gate-skip accounting is honest and non-failing"
}

test_gate_skip_reason_is_recorded() {
  local tmp skip_f out json
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-skipreason.XXXXXX")
  skip_f="$tmp/skip.test.sh"
  out="$tmp/out.txt"
  json="$tmp/timing.json"
  cat >"$skip_f" <<'SH'
#!/usr/bin/env bash
echo "skip: live: fmnosuchharness absent"
exit 0
SH
  chmod +x "$skip_f"
  "$RUNNER" --json "$json" "$skip_f" >"$out" 2>"$tmp/err.txt" \
    || fail "a capability skip must still exit 0 from the runner"
  grep -q 'live: fmnosuchharness absent' "$tmp/err.txt" \
    || fail "the runner log must name what this host could not exercise: $(cat "$tmp/err.txt")"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
record = doc["scripts"][0]
assert record["gate_skip"] is True, record
assert record["gate_skip_reason"] == "live: fmnosuchharness absent", record
' "$json" || { rm -rf "$tmp"; fail "the timing artifact must carry the skip reason"; }
  rm -rf "$tmp"
  pass "a gate skip records why it skipped"
}

test_a_run_that_ran_records_no_skip_reason() {
  local tmp ran_f json
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-ranreason.XXXXXX")
  ran_f="$tmp/ran.test.sh"
  json="$tmp/timing.json"
  cat >"$ran_f" <<'SH'
#!/usr/bin/env bash
echo "ok - ran"
exit 0
SH
  chmod +x "$ran_f"
  "$RUNNER" --json "$json" "$ran_f" >"$tmp/out.txt" 2>&1 \
    || fail "a passing fixture must exit 0 from the runner"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
record = doc["scripts"][0]
assert record["gate_skip"] is False, record
assert record["gate_skip_reason"] == "", record
' "$json" || { rm -rf "$tmp"; fail "a script that ran must carry an empty skip reason"; }
  rm -rf "$tmp"
  pass "a script that actually ran records no skip reason"
}

test_live_guards_expect_a_capability_skip_class() {
  local tmp out
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-liveclass.XXXXXX")
  out="$tmp/out.txt"
  # FM_LIVE=0 makes every live guard refuse without touching a harness, so this
  # exercises the real family through the real runner in bounded time.
  FM_LIVE=0 "$RUNNER" --json "$tmp/timing.json" \
    tests/fm-composer-matrix-live-e2e.test.sh >"$out" 2>"$tmp/err.txt" \
    || fail "a disabled live guard must not fail the runner: $(cat "$tmp/err.txt")"
  grep -q 'expected_gate_skip=live-capability' "$out" \
    || fail "the live-harness family must expect a capability skip: $(grep FM_TEST_BEGIN "$out")"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
record = doc["scripts"][0]
assert record["expected_gate_skip"] == "live-capability", record
assert record["gate_skip"] is True, record
assert record["gate_skip_reason"].startswith("live: "), record
' "$tmp/timing.json" || { rm -rf "$tmp"; fail "the live guard record is wrong"; }
  rm -rf "$tmp"
  pass "live guards are recorded as a capability class, not a bare env opt-in"
}

test_fail_on_gate_skip_token() {
  local tmp skip_f out rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-fail-skip.XXXXXX")
  skip_f="$tmp/skip.test.sh"
  out="$tmp/out.txt"
  cat >"$skip_f" <<'SH'
#!/usr/bin/env bash
echo "skip: herdr not found"
exit 0
SH
  chmod +x "$skip_f"
  set +e
  "$RUNNER" --fail-on-gate-skip 'herdr not found' "$skip_f" >"$out" 2>"$tmp/err.txt"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "fail-on-gate-skip must make herdr-not-found a hard failure"
  grep -q 'FM_TEST_SUMMARY total=1 failed=1' "$out" \
    || fail "summary must report failed=1 under fail-on-gate-skip: $(grep FM_TEST_SUMMARY "$out")"
  grep -q 'required gate skip token' "$tmp/err.txt" \
    || fail "runner must log the required gate skip token"
  rm -rf "$tmp"
  pass "fail-on-gate-skip converts herdr-not-found into a hard failure"
}

test_exclude_family() {
  local listed
  listed=$("$RUNNER" --list --all --exclude-family real-herdr-gated)
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    && fail "exclude-family real-herdr-gated left a real-herdr script"
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-lint.test.sh' \
    || fail "exclude-family must retain pure-contract-unit scripts"
  # Explicit family mode still works; exclude of a different family is a no-op.
  listed=$("$RUNNER" --list --family real-herdr-gated)
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    || fail "family real-herdr-gated must list smoke test"
  pass "exclude-family drops the named primary family after selection"
}

test_tern_family_selection() {
  local listed families
  families=$("$RUNNER" --list-families)
  printf '%s\n' "$families" | grep -qx tern || fail "--list-families must name the tern family"
  listed=$("$RUNNER" --list --family tern)
  assert_contains "$listed" "tests/fm-backend-tern.test.sh" "family tern must select the fake-CLI suite"
  assert_contains "$listed" "tests/fm-backend-tern-smoke.test.sh" "family tern must select the real-binary smoke test"
  assert_not_contains "$listed" "tests/tern-test-safety.sh" "the safety helper is a shared library, not a runnable suite"
  assert_not_contains "$listed" "tests/fm-backend-cmux.test.sh" "family tern must not absorb the cmux suite"
  # The scripts are real members of the portable lanes, so the coverage guard
  # (every tests/*.test.sh belongs to exactly one lane) sees them.
  "$RUNNER" --list-lanes >/dev/null || fail "--list-lanes failed with the tern scripts present"
  pass "fm-test-run: family tern selects the tern suite and smoke test, and the lane coverage guard accepts them"
}

test_list_scheduled_proven_isolated_uses_serial_weights() {
  local tmp
  tmp=$(fm_test_tmproot fm-test-run-proven-schedule)
  "$RUNNER" --list --proven-isolated >"$tmp/members" \
    || fail "--list --proven-isolated failed"
  awk -F '\t' '
    NR == FNR {
      if (NF >= 2 && $1 !~ /^#/ && $1 != "path" && $2 ~ /^[0-9]+$/) hint[$1] = $2 + 0
      next
    }
    NF { print hint[$1] + 0 "\t" $1 }
  ' "$ROOT/tests/fm-test-ci-timings.tsv" "$tmp/members" \
    | LC_ALL=C sort -t "$(printf '\t')" -k1,1nr -k2,2 \
    | awk -F '\t' '{ print $2 }' >"$tmp/expected"
  "$RUNNER" --list-scheduled --proven-isolated >"$tmp/actual" \
    || fail "--list-scheduled --proven-isolated failed"
  cmp -s "$tmp/expected" "$tmp/actual" \
    || fail "proven-isolated scheduling must use committed duration weights, longest first"
  pass "proven-isolated scheduling uses committed CI duration weights"
}

test_list_scheduled_non_lane_selections_use_serial_weights() {
  local tmp repo script selection
  local -a scripts=(
    tests/fm-operational-input.test.sh
    tests/fm-lint.test.sh
    tests/fm-muse-harness.test.sh
    tests/fm-captain-hold-lifecycle.test.sh
    tests/fm-kimi-harness.test.sh
    tests/fm-brief.test.sh
  )
  tmp=$(fm_test_tmproot fm-test-run-non-lane-schedule)
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  mkdir -p "$repo/tests"
  cp "$ROOT/tests/fm-test-ci-timings.tsv" "$repo/tests/fm-test-ci-timings.tsv"
  for script in "${scripts[@]}"; do
    printf '#!/usr/bin/env bash\nexit 0\n' >"$repo/$script"
    chmod +x "$repo/$script"
  done
  git -C "$repo" init -q
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm baseline
  for script in "${scripts[@]}"; do
    printf '\n' >>"$repo/$script"
  done
  printf '%s\n' \
    tests/fm-lint.test.sh \
    tests/fm-captain-hold-lifecycle.test.sh \
    tests/fm-kimi-harness.test.sh \
    tests/fm-muse-harness.test.sh \
    tests/fm-brief.test.sh \
    tests/fm-operational-input.test.sh >"$tmp/expected"
  for selection in family all changed scripts; do
    case "$selection" in
      family) set -- --family pure-contract-unit ;;
      all) set -- --all ;;
      changed) set -- --changed --base HEAD ;;
      scripts) set -- "${scripts[@]}" ;;
    esac
    "$repo/bin/fm-test-run.sh" --list-scheduled "$@" >"$tmp/actual" \
      || fail "--list-scheduled $selection failed"
    cmp -s "$tmp/expected" "$tmp/actual" \
      || fail "$selection scheduling must use serial hints and path-ordered default ties"
  done
  pass "family, all, changed, and script selections ignore parallel hints"
}

test_portable_shard_union_and_coverage_guard() {
  local s1 s2 proven serial herdr all_count union_count overlap out lane
  s1=$("$RUNNER" --list --lane portable-parallel-1)
  s2=$("$RUNNER" --list --lane portable-parallel-2)
  proven=$("$RUNNER" --list --proven-isolated)
  serial=$("$RUNNER" --list --lane portable-serial)
  herdr=$("$RUNNER" --list --family real-herdr-gated)
  [ -n "$s1" ] && [ -n "$s2" ] || fail "portable parallel shards must be non-empty"
  # Shards disjoint.
  overlap=$(comm -12 <(printf '%s\n' "$s1" | LC_ALL=C sort) <(printf '%s\n' "$s2" | LC_ALL=C sort) || true)
  [ -z "$overlap" ] || fail "portable parallel shards overlap: $overlap"
  # Union of shards equals proven-isolated.
  [ "$(printf '%s\n' "$s1" "$s2" | LC_ALL=C sort -u)" = \
    "$(printf '%s\n' "$proven" | LC_ALL=C sort -u)" ] \
    || fail "shard union must equal proven-isolated set"
  # No herdr in portable lanes.
  printf '%s\n' "$s1" "$s2" "$serial" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    && fail "portable lanes must not include real-herdr-gated smoke"
  printf '%s\n' "$herdr" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    || fail "herdr family must include smoke"
  out=$("$RUNNER" --check-coverage)
  assert_contains "$out" "FM_TEST_COVERAGE ok" "coverage guard success marker"
  all_count=$("$RUNNER" --list --all | wc -l | tr -d ' ')
  union_count=$(printf '%s\n' "$s1" "$s2" "$serial" "$herdr" | LC_ALL=C sort -u | wc -l | tr -d ' ')
  [ "$union_count" = "$all_count" ] \
    || fail "union of lanes ($union_count) must equal --all ($all_count)"
  # No duplicates across the four partitions.
  [ "$(printf '%s\n' "$s1" "$s2" "$serial" "$herdr" | LC_ALL=C sort | uniq -d | wc -l | tr -d ' ')" = "0" ] \
    || fail "lanes must not duplicate scripts"
  # LPT execution order, asserted against the runner's own measured schedule
  # rather than against a script name: naming the current longest script here is
  # what let the recorded lane duration go stale unnoticed in the first place.
  for lane in portable-parallel-1 portable-parallel-2; do
    [ "$("$RUNNER" --list --lane "$lane")" = "$("$RUNNER" --list-scheduled --lane "$lane")" ] \
      || fail "$lane membership must be stored longest-measured-first"
  done
  pass "portable shard union, disjointness, and coverage guard hold"
}

# The two parallel lanes are only "duration-balanced" while every member has a
# measured hint and the packing over those hints stays even. Both halves went
# unchecked until one lane grew past its CI job cap and was cancelled on every
# run, so assert them through the guard's own reported numbers.
test_portable_parallel_lanes_stay_duration_balanced() {
  local out max imbalance unhinted
  out=$("$RUNNER" --check-coverage)
  unhinted=$(printf '%s\n' "$out" | sed -n 's/.*parallel_unhinted=\([0-9]*\).*/\1/p')
  max=$(printf '%s\n' "$out" | sed -n 's/.*parallel_max_ms=\([0-9]*\).*/\1/p')
  imbalance=$(printf '%s\n' "$out" | sed -n 's/.*parallel_imbalance_ms=\([0-9]*\).*/\1/p')
  [ -n "$unhinted" ] && [ -n "$max" ] && [ -n "$imbalance" ] \
    || fail "coverage guard must report parallel_unhinted, parallel_max_ms, parallel_imbalance_ms: $out"
  [ "$unhinted" = "0" ] \
    || fail "$unhinted proven-isolated scripts have no measured parallel hint, so the lanes are packed on a guess"
  [ "$max" -gt 0 ] || fail "parallel_max_ms must be a positive packed duration, got $max"
  # 5% of the worst lane: wide enough that one script's growth does not trip it,
  # narrow enough that a lopsided partition cannot call itself balanced.
  [ "$((imbalance * 20))" -le "$max" ] \
    || fail "parallel lanes differ by ${imbalance}ms against a ${max}ms worst lane, more than 5%"
  pass "portable parallel lanes are fully hinted and packed within 5% of each other"
}

test_portable_serial_shards_partition_the_serial_lane() {
  local lanes count serial shard listed union dups shard_lane total cap
  lanes=$("$RUNNER" --list-lanes)
  count=$(printf '%s\n' "$lanes" | grep -c '^portable-serial-[0-9]*of[0-9]*$')
  [ "$count" -ge 2 ] || fail "expected at least two portable serial shard lanes, got $count"
  printf '%s\n' "$lanes" | grep -q "^portable-serial-1of${count}\$" \
    || fail "shard lane names must carry the shard count ${count}: $lanes"

  serial=$("$RUNNER" --list --lane portable-serial | LC_ALL=C sort)
  union=""
  shard=1
  while [ "$shard" -le "$count" ]; do
    shard_lane="portable-serial-${shard}of${count}"
    listed=$("$RUNNER" --list --lane "$shard_lane")
    [ -n "$listed" ] || fail "$shard_lane selected no tests"
    union=$(printf '%s\n%s' "$union" "$listed")
    shard=$((shard + 1))
  done
  union=$(printf '%s\n' "$union" | grep -v '^$' || true)

  dups=$(printf '%s\n' "$union" | LC_ALL=C sort | uniq -d || true)
  [ -z "$dups" ] || fail "portable serial shards run the same script twice: $dups"
  [ "$(printf '%s\n' "$union" | LC_ALL=C sort)" = "$serial" ] \
    || fail "portable serial shards must exactly cover the portable serial lane"

  # Every shard carries a real share of the lane, so no degenerate partition
  # leaves one runner doing nearly all of the work the split exists to spread.
  total=$(printf '%s\n' "$serial" | wc -l | tr -d ' ')
  cap=$((total * 6 / 10))
  shard=1
  while [ "$shard" -le "$count" ]; do
    listed=$("$RUNNER" --list --lane "portable-serial-${shard}of${count}" | wc -l | tr -d ' ')
    # One expensive suite can legitimately occupy a whole runner. Non-empty
    # coverage is asserted above; script counts are not duration weights.
    [ "$listed" -le "$cap" ] \
      || fail "portable-serial-${shard}of${count} holds $listed of $total scripts"
    shard=$((shard + 1))
  done

  # Assignment is deterministic across invocations.
  [ "$("$RUNNER" --list --lane "portable-serial-1of${count}")" = \
    "$("$RUNNER" --list --lane "portable-serial-1of${count}")" ] \
    || fail "portable serial shard membership must be deterministic"
  pass "portable serial shards are a deterministic disjoint cover of the serial lane"
}

test_portable_serial_hint_coverage_is_reported_and_bounded() {
  local out serial unhinted max budget
  # Shards are packed from measured duration hints, so an unmeasured script is
  # placed on a guess. Enough of them and the partition still looks balanced by
  # script count while one shard carries far more real work than another and
  # reaches its CI job cap. The coverage guard therefore reports the unmeasured
  # share and refuses past its bound; assert that contract is live rather than
  # trusting the hint table to stay fresh on its own.
  out=$("$RUNNER" --check-coverage)
  assert_contains "$out" "serial_unhinted=" "coverage guard must report the unmeasured serial share"
  serial=$(printf '%s\n' "$out" | sed -n 's/.*[^_]serial=\([0-9][0-9]*\).*/\1/p')
  unhinted=$(printf '%s\n' "$out" | sed -n 's/.*serial_unhinted=\([0-9][0-9]*\).*/\1/p')
  [ -n "$serial" ] && [ -n "$unhinted" ] \
    || fail "coverage summary must carry numeric serial counts: $out"
  [ "$serial" -gt 0 ] || fail "portable serial lane must be non-empty, got $serial"
  [ "$unhinted" -le "$serial" ] \
    || fail "unmeasured count $unhinted exceeds the serial lane size $serial"
  # 15% is the guard's own bound; staying well inside it is what keeps the
  # balance evidence-based. Refresh from a green run's timing artifacts when
  # this trips (docs/fm-test-portable-shards.md).
  [ "$((unhinted * 100))" -le "$((serial * 15))" ] \
    || fail "$unhinted of $serial portable serial scripts lack a measured hint; refresh them"
  # A complete partition can still overflow a CI job. Assert the runner's
  # modeled packing target through its executable interface, not source hints.
  # An indivisible suite may exceed the 15-minute target when it occupies a
  # shard alone; the guard still refuses a multi-script overflow.
  max=$(printf '%s\n' "$out" | sed -n 's/.*serial_max_ms=\([0-9][0-9]*\).*/\1/p')
  budget=$(printf '%s\n' "$out" | sed -n 's/.*serial_budget_ms=\([0-9][0-9]*\).*/\1/p')
  [ -n "$max" ] && [ -n "$budget" ] \
    || fail "coverage summary must carry serial packing and budget: $out"
  [ "$budget" -eq 900000 ] || fail "packing target must be fifteen minutes, got $budget"
  [ "$max" -gt 0 ] || fail "largest serial shard packed ${max}ms"
  pass "coverage guard bounds the unmeasured share and serial packing within fifteen minutes"
}

write_fixture_timings() {  # <repo> <triage-ms> [second-script] [second-ms]
  local repo=$1 triage_ms=$2 second=${3:-} second_ms=${4:-1}
  local script
  {
    printf 'path\tduration_ms\n'
    while IFS= read -r script; do
      if [ "$script" = "tests/fm-watch-triage.test.sh" ]; then
        printf '%s\t%s\n' "$script" "$triage_ms"
      elif [ -n "$second" ] && [ "$script" = "$second" ]; then
        printf '%s\t%s\n' "$script" "$second_ms"
      else
        printf '%s\t1\n' "$script"
      fi
    done < <("$RUNNER" --list --all)
  } >"$repo/tests/fm-test-ci-timings.tsv"
}

test_portable_serial_packing_budget_boundary() {
  local tmp repo out rc
  tmp=$(fm_test_tmproot fm-test-run-packing-boundary)
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests"
  # Preserve the real inventory and packing policy without executing suites.
  # Give every inventory member a fixture hint so an unmeasured real script
  # cannot take the default weight and join the at-budget shard.
  while IFS= read -r script; do
    printf '#!/usr/bin/env bash\nexit 0\n' >"$repo/$script"
  done < <("$RUNNER" --list --all)
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"

  write_fixture_timings "$repo" 900000
  out=$(bash "$repo/bin/fm-test-run.sh" --check-coverage 2>&1) && rc=0 || rc=$?
  expect_code 0 "$rc" "packing exactly at the budget must be accepted"
  assert_contains "$out" "FM_TEST_COVERAGE ok" "boundary coverage did not pass"
  assert_contains "$out" "serial_max_ms=900000" "fixture did not pack exactly at the budget"
  assert_contains "$out" "serial_budget_ms=900000" "fixture changed the packing budget"

  write_fixture_timings "$repo" 900001
  out=$(bash "$repo/bin/fm-test-run.sh" --check-coverage 2>&1) && rc=0 || rc=$?
  expect_code 0 "$rc" "an indivisible suite one millisecond above the budget must occupy its own shard"
  assert_contains "$out" "FM_TEST_COVERAGE ok" "singleton overflow coverage did not pass"
  assert_contains "$out" "serial_max_ms=900001" "singleton overflow did not keep the script's own hint"

  python3 - "$repo/bin/fm-test-run.sh" <<'PY' || fail "could not pin the fixture to one serial shard"
from pathlib import Path
import re, sys
runner = Path(sys.argv[1])
text = runner.read_text()
new, n = re.subn(
    r"^PORTABLE_SERIAL_SHARDS=[0-9]+$",
    "PORTABLE_SERIAL_SHARDS=1",
    text,
    count=1,
    flags=re.M,
)
if n != 1:
    sys.exit("serial shard count not found")
runner.write_text(new)
PY
  write_fixture_timings "$repo" 450001 tests/fm-watch-triage-pause.test.sh 450001
  out=$(bash "$repo/bin/fm-test-run.sh" --check-coverage 2>&1) && rc=0 || rc=$?
  expect_code 1 "$rc" "a multi-script shard above the budget must be refused"
  assert_contains "$out" "packs above the 900000ms target with more than one script" \
    "over-budget refusal did not explain the modeled excess"
  assert_not_contains "$out" "FM_TEST_COVERAGE ok" "over-budget packing reported success"
  pass "serial packing accepts the exact budget, keeps an indivisible overflow, and refuses a multi-script overflow"
}

test_portable_serial_shard_lane_refusals() {
  local tmp count rc other
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-shard-lane.XXXXXX")
  count=$("$RUNNER" --list-lanes | grep -c '^portable-serial-[0-9]*of[0-9]*$')
  other=$((count + 1))

  # A lane built for a different shard count must refuse rather than run a
  # partial suite: this is what keeps a CI matrix from silently dropping tests.
  set +e
  "$RUNNER" --list --lane "portable-serial-1of${other}" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "mismatched shard count must refuse (exit 2), got $rc"
  [ ! -s "$tmp/out" ] || fail "mismatched shard count must not list tests"
  grep -Fq "configured for $count" "$tmp/err" \
    || fail "mismatch refusal must name the configured count: $(cat "$tmp/err")"

  set +e
  "$RUNNER" --list --lane "portable-serial-$((count + 1))of${count}" >"$tmp/out2" 2>"$tmp/err2"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "out-of-range shard index must refuse (exit 2), got $rc"
  grep -Fq "outside 1..$count" "$tmp/err2" \
    || fail "range refusal message missing: $(cat "$tmp/err2")"

  set +e
  "$RUNNER" --list --lane portable-serial-1 >"$tmp/out3" 2>"$tmp/err3"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "shard lane without a count must refuse (exit 2), got $rc"
  rm -rf "$tmp"
  pass "portable serial shard lanes refuse mismatched, out-of-range, and countless names"
}

test_jobs_requires_proven_isolated() {
  local tmp rc shard_lane
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-jobs.XXXXXX")
  set +e
  "$RUNNER" --jobs 2 --lane portable-serial >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--jobs with portable-serial must refuse (exit 2), got $rc"
  grep -Fq 'portable serial lanes stay serial' "$tmp/err" \
    || fail "--jobs refusal message missing: $(cat "$tmp/err")"
  set +e
  "$RUNNER" --jobs 2 tests/fm-afk-inject-e2e.test.sh >"$tmp/out2" 2>"$tmp/err2"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--jobs on a family with no recorded proof must refuse, got $rc"
  # Sharding across runners never relaxes the serial rule inside one shard.
  shard_lane=$("$RUNNER" --list-lanes | grep -m1 '^portable-serial-[0-9]*of[0-9]*$')
  set +e
  "$RUNNER" --jobs 2 --lane "$shard_lane" >"$tmp/out3" 2>"$tmp/err3"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--jobs with a portable serial shard must refuse, got $rc"
  grep -Fq 'portable serial lanes stay serial' "$tmp/err3" \
    || fail "shard --jobs refusal message missing: $(cat "$tmp/err3")"
  rm -rf "$tmp"
  pass "--jobs refuses non-proven / stateful selections"
}

# The complement of the refusal above: a family carrying a recorded concurrent
# proof is admitted and actually scheduled, so the admission rule is two-sided
# rather than a blanket refusal that happens to pass its negative cases.
test_jobs_admits_a_concurrent_safe_family() {
  local tmp rc external
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-jobs-admit.XXXXXX")
  # --list exits before the admission guard, so this has to be a real run for
  # the assertion to mean anything. Two cheap watcher-wake-lock scripts exercise
  # admission and the concurrent scheduler for real.
  set +e
  "$RUNNER" --jobs 2 \
    tests/fm-supervision-events.test.sh tests/fm-session-lock-ancestry.test.sh \
    >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || fail "--jobs on a proven family must be admitted, got $rc: $(cat "$tmp/err") $(cat "$tmp/out")"
  grep -Fq 'FM_TEST_SUMMARY total=2 failed=0' "$tmp/out" \
    || fail "the admitted concurrent run did not report both scripts green: $(cat "$tmp/out")"

  set +e
  "$RUNNER" --jobs 5 tests/fm-session-lock-ancestry.test.sh \
    >"$tmp/over-cap.out" 2>"$tmp/over-cap.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "a family run above its proven four-worker cap must be refused, got $rc"

  external="$tmp/fm-session-lock-ancestry.test.sh"
  printf '#!/usr/bin/env bash\necho "ok - colliding external fixture"\n' >"$external"
  chmod +x "$external"
  set +e
  "$RUNNER" --jobs 2 "$external" >"$tmp/external.out" 2>"$tmp/external.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] \
    || fail "an external script colliding with a proven family member must be refused, got $rc"
  rm -rf "$tmp"
  pass "--jobs admits and schedules a family with a recorded concurrent proof"
}

# The residual `standalone` family carries a concurrent proof, but the `*)`
# catch-all it was split out of must not: a test nobody has classified yet is
# exactly the one with no proof, so it has to stay serial rather than inherit
# concurrency from the family map's default arm.
test_unmapped_new_test_never_inherits_family_concurrency() {
  local tmp repo rc script
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-unmapped.XXXXXX")
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  chmod +x "$repo/bin/fm-test-run.sh"
  # Two members of the proven residual family, plus a test basename the family
  # map has never seen - the shape of any test added tomorrow.
  for script in fm-procevent.test.sh fm-quota-choose.test.sh fm-zz-unmapped-fixture.test.sh; do
    printf '#!/usr/bin/env bash\necho "ok - %s fixture"\n' "$script" >"$repo/tests/$script"
    chmod +x "$repo/tests/$script"
  done

  set +e
  (cd "$repo" && bin/fm-test-run.sh --jobs 2 \
    tests/fm-procevent.test.sh tests/fm-quota-choose.test.sh) \
    >"$tmp/family.out" 2>"$tmp/family.err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] \
    || fail "two members of the proven residual family must be admitted, got $rc: $(cat "$tmp/family.err")"
  grep -Fq 'FM_TEST_SUMMARY total=2 failed=0' "$tmp/family.out" \
    || fail "the admitted residual-family run did not report both scripts green: $(cat "$tmp/family.out")"

  set +e
  (cd "$repo" && bin/fm-test-run.sh --jobs 2 \
    tests/fm-procevent.test.sh tests/fm-zz-unmapped-fixture.test.sh) \
    >"$tmp/unmapped.out" 2>"$tmp/unmapped.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] \
    || fail "an unclassified new test must not be admitted under --jobs, got $rc: $(cat "$tmp/unmapped.out")"
  grep -Fq 'fm-zz-unmapped-fixture.test.sh' "$tmp/unmapped.err" \
    || fail "the refusal did not name the unclassified script: $(cat "$tmp/unmapped.err")"

  # It is only concurrency that is refused: the same script still runs serially.
  set +e
  (cd "$repo" && bin/fm-test-run.sh tests/fm-zz-unmapped-fixture.test.sh) \
    >"$tmp/serial.out" 2>"$tmp/serial.err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] \
    || fail "an unclassified test must still run serially, got $rc: $(cat "$tmp/serial.err")"
  grep -Eq '^FM_TEST_BEGIN .+ family=unclassified expected_gate_skip=none$' "$tmp/serial.out" \
    || fail "the unmapped fixture did not land in the catch-all family: $(cat "$tmp/serial.out")"
  rm -rf "$tmp"
  pass "an unclassified new test stays serial while the proven residual family runs concurrently"
}

test_changed_shared_fixture_selects_its_readers() {
  local tmp repo listed rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-fixture.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"

  printf '\n' >>"$repo/tests/shared-probe-fixture.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-pr-merge.test.sh" \
    "shared test fixture selects its pr-forge reader"
  assert_contains "$listed" "tests/fm-secondmate-safety.test.sh" \
    "shared test fixture selects its secondmate reader"
  case "$listed" in
    *fm-backend-orca.test.sh*)
      fail "shared test fixture selection widened past its readers: $listed" ;;
  esac
  git -C "$repo" add tests/shared-probe-fixture.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm fixture-change

  printf '\n' >>"$repo/tests/unread-thing.sh"
  set +e
  (cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD) >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "an unread tests/ path must still fail with exit 2, got $rc"
  grep -Fq 'no changed-test mapping for source path: tests/unread-thing.sh' "$tmp/err" \
    || fail "the refusal did not name the unread tests/ path: $(cat "$tmp/err")"
  git -C "$repo" checkout -q -- tests/unread-thing.sh

  # A nested tests/fixtures/<dir>/<name>-fixture.sh still reaches the
  # directory-scan arm rather than the top-level fixture arm's basename scan.
  printf '\n' >>"$repo/tests/fixtures/demo/demo-fixture.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-backend-orca.test.sh" \
    "a nested fixture selects the suite that reads its directory"

  rm -rf "$tmp"
  pass "a changed shared test fixture selects its readers while an unread tests/ path still refuses"
}

test_changed_test_support_files_select_their_readers() {
  local tmp repo listed rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-support.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  # A recorded capture directory whose reader names each file only through a
  # variable, a browser harness asset, and a top-level helper program, each
  # read by one suite, beside an asset nothing reads.
  mkdir -p "$repo/tests/captures/demo-v1" "$repo/tests/assets"
  : >"$repo/tests/captures/demo-v1/parked.toon"
  : >"$repo/tests/captures/demo-v1/README.md"
  : >"$repo/tests/assets/demo-harness.mjs"
  : >"$repo/tests/assets/unread-harness.mjs"
  : >"$repo/tests/demo-repro.py"
  # shellcheck disable=SC2016  # literal reader text the reference scan must find.
  printf '# "$ROOT/tests/captures/demo-v1/$1.toon"\n' >>"$repo/tests/fm-afk-return.test.sh"
  # shellcheck disable=SC2016  # literal reader text the reference scan must find.
  printf '# HARNESS="$ROOT/tests/assets/demo-harness.mjs"\n' >>"$repo/tests/fm-bearings-snapshot.test.sh"
  # shellcheck disable=SC2016  # literal reader text the reference scan must find.
  printf '# python3 "$(dirname "${BASH_SOURCE[0]}")/demo-repro.py"\n' >>"$repo/tests/fm-quota-choose.test.sh"
  git -C "$repo" add -A
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm support-files

  printf 'x\n' >>"$repo/tests/captures/demo-v1/parked.toon"
  printf 'x\n' >>"$repo/tests/captures/demo-v1/README.md"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD 2>&1) \
    || fail "a changed capture did not select its reader: $listed"
  assert_contains "$listed" "tests/fm-afk-return.test.sh" \
    "a changed capture selects the suite that reads its directory"
  git -C "$repo" checkout -q -- tests/captures

  printf 'x\n' >>"$repo/tests/assets/demo-harness.mjs"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD 2>&1) \
    || fail "a changed test asset did not select its reader: $listed"
  assert_contains "$listed" "tests/fm-bearings-snapshot.test.sh" \
    "a changed test asset selects the suite that names it"
  git -C "$repo" checkout -q -- tests/assets

  printf 'x\n' >>"$repo/tests/demo-repro.py"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD 2>&1) \
    || fail "a changed test helper program did not select its reader: $listed"
  assert_contains "$listed" "tests/fm-quota-choose.test.sh" \
    "a changed test helper program selects the suite that runs it"
  git -C "$repo" checkout -q -- tests/demo-repro.py

  printf 'x\n' >>"$repo/tests/assets/unread-harness.mjs"
  rc=0
  (cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD) >"$tmp/out" 2>"$tmp/err" || rc=$?
  [ "$rc" -eq 2 ] || fail "an unread test asset must still fail with exit 2, got $rc"
  grep -Fq 'no changed-test mapping for source path: tests/assets/unread-harness.mjs' "$tmp/err" \
    || fail "the refusal did not name the unread test asset: $(cat "$tmp/err")"
  git -C "$repo" checkout -q -- tests/assets

  # A retired capture directory has no reader left to select.
  git -C "$repo" rm -rq tests/captures/demo-v1
  rc=0
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD 2>&1) || rc=$?
  [ "$rc" -eq 0 ] || fail "a removed capture directory refused selection ($rc): $listed"

  rm -rf "$tmp"
  pass "changed captures, assets, and helper programs select the suites that read them"
}

# A merge-sized change set can name more paths than a launchd-started shell
# may hold open files (macOS gives it 256). Selection must hold no per-path
# file descriptor: bash 3.2 keeps each `done < <(...)` pipe open until the
# enclosing function returns, so exhausting them dropped every later path's
# tests and the family expansion while selection still exited 0.
test_changed_selection_survives_a_low_open_file_limit() {
  local tmp repo i f unlimited limited rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-fd-limit.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  mkdir -p "$repo/docs"
  : >"$repo/docs/fm-test-portable-shards.md"
  i=0
  while [ "$i" -lt 100 ]; do
    i=$((i + 1))
    : >"$repo/docs/note-$i.md"
  done
  git -C "$repo" add -A
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm many-paths

  # The shard doc sorts first and selects a whole family, the notes select
  # nothing, and the changed suite sorts after every note.
  for f in "$repo"/docs/*.md "$repo/tests/fm-pr-merge.test.sh"; do
    printf 'x\n' >>"$f"
  done

  unlimited=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD 2>"$tmp/unlimited.err") \
    || fail "the unlimited selection failed: $(cat "$tmp/unlimited.err")"
  assert_contains "$unlimited" "tests/fm-brief.test.sh" \
    "the early shard doc selects its pure-contract-unit family"
  assert_contains "$unlimited" "tests/fm-pr-merge.test.sh" \
    "the late changed suite selects itself"

  rc=0
  (cd "$repo" && ulimit -n 64 && bin/fm-test-run.sh --list --changed --base HEAD) \
    >"$tmp/out" 2>"$tmp/err" || rc=$?
  [ "$rc" -eq 0 ] || fail "the limited selection failed (rc=$rc): $(cat "$tmp/err")"
  [ ! -s "$tmp/err" ] || fail "the limited selection reported errors: $(cat "$tmp/err")"
  limited=$(cat "$tmp/out")
  [ "$limited" = "$unlimited" ] \
    || fail "a 64-file limit changed the selection: unlimited [$unlimited] limited [$limited]"

  rm -rf "$tmp"
  pass "changed selection over many paths is identical under a low open-file limit"
}

# Suites outside backend-dispatch source the T3 fake and the T3 adapter, so a
# change to either selects the suites that read them as well.
test_changed_t3_sources_select_their_readers() {
  local tmp repo listed
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-t3.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  mkdir -p "$repo/bin/backends"
  : >"$repo/bin/backends/t3code.sh"
  : >"$repo/tests/t3-fake-lib.sh"
  printf '#!/usr/bin/env bash\n# tests/lib.sh\n. tests/t3-fake-lib.sh\n' >"$repo/tests/fm-secondmate-restart.test.sh"
  chmod +x "$repo/tests/fm-secondmate-restart.test.sh"
  printf '# bin/backends/t3code.sh\n' >>"$repo/bin/fm-supervisor-target-lib.sh"
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm t3

  printf '\n' >>"$repo/tests/t3-fake-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-secondmate-restart.test.sh" \
    "a changed T3 fake selects the suite that sources it"
  git -C "$repo" checkout -q -- tests/t3-fake-lib.sh

  printf '\n' >>"$repo/bin/backends/t3code.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-backend.test.sh" \
    "a changed T3 adapter still selects backend-dispatch"
  assert_contains "$listed" "tests/fm-daemon.test.sh" \
    "a changed T3 adapter selects the curated family of a script that consumes it"

  rm -rf "$tmp"
  pass "a changed T3 fake or adapter selects the suites that read it beyond backend-dispatch"
}

# Workers are handed scripts in order, so the slowest script must start first or
# it runs alone at the tail and throws away most of the concurrency.
test_concurrent_runs_are_ordered_longest_first() {
  local tmp listed first
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-order.XXXXXX")
  set +e
  "$RUNNER" --jobs 2 --family watcher-wake-lock --list >"$tmp/serial" 2>&1
  set -e
  # The scheduler reorders the real run, so assert on the begin-marker order of
  # a real concurrent run over scripts whose hints differ by a wide margin.
  set +e
  "$RUNNER" --jobs 2 \
    tests/fm-session-lock-ancestry.test.sh tests/fm-task-inbox.test.sh \
    >"$tmp/out" 2>"$tmp/err"
  set -e
  first=$(grep -m1 '^FM_TEST_BEGIN' "$tmp/out" | awk '{print $3}')
  [ "$first" = tests/fm-task-inbox.test.sh ] \
    || fail "concurrent run did not start the longest script first, started: $first"
  rm -rf "$tmp"
  pass "a concurrent run starts the longest-hint script first"
}

# --max-wall-ms is checked after the run, so it cannot end a run that never
# finishes. A hung script has to become a bounded failure, because an unbounded
# suite is exactly what silently outruns its caller's invocation budget.
# The automatic --changed bound is fm_run_progress_bounded: it measures silence,
# not total time. Driven here with small bounds against real processes. Each
# verdict is read from the guard's own reason file and the command's output, so
# no case depends on how fast the host is: a command that stops writing is
# stopped (with its whole process group), one that keeps writing runs as long as
# it needs, and one that writes forever meets the backstop. Each guard watches
# the very file its command writes to, and the fixture programs are
# single-quoted for the child processes that run them.
# shellcheck disable=SC2094,SC2016
test_progress_guard_bounds_silence_not_slowness() {
  local tmp rc grandchild
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-progress-guard.XXXXXX")

  # Silent: prints one line, then a TERM-ignoring grandchild and the command
  # both sit idle far longer than the 3 s bound.
  rc=0
  (. "$ROOT/bin/fm-timeout-lib.sh"
    fm_run_progress_bounded 3 60 "$tmp/silent.out" "$tmp/silent.why" bash -c '
      echo started
      sh -c "trap \"\" TERM; echo \$\$ >\"\$1\"; sleep 120" _ "$1" &
      sleep 120' _ "$tmp/grandchild.pid" >"$tmp/silent.out" 2>&1) || rc=$?
  [ "$rc" -eq 124 ] || fail "a silent command was not stopped (rc=$rc): $(cat "$tmp/silent.out")"
  [ "$(cat "$tmp/silent.why" 2>/dev/null)" = idle ] \
    || fail "a silent command was stopped for the wrong reason: $(cat "$tmp/silent.why" 2>/dev/null)"
  [ -s "$tmp/grandchild.pid" ] || fail "the silent fixture did not record its grandchild"
  grandchild=$(cat "$tmp/grandchild.pid")
  local deadline=$((SECONDS + 60))
  while kill -0 "$grandchild" 2>/dev/null && [ "$SECONDS" -lt "$deadline" ]; do
    sleep 0.1
  done
  kill -0 "$grandchild" 2>/dev/null && fail "the guard left a TERM-ignoring grandchild alive"

  # Progressing: 16 lines half a second apart, about 8 s in all, against a 4 s
  # silence bound - slower than the bound, never silent for it.
  rc=0
  (. "$ROOT/bin/fm-timeout-lib.sh"
    fm_run_progress_bounded 4 120 "$tmp/progress.out" "$tmp/progress.why" perl -e \
      '$| = 1; for (1 .. 16) { print "ok - tick $_\n"; select undef, undef, undef, 0.5 }' \
      >"$tmp/progress.out" 2>&1) || rc=$?
  [ "$rc" -eq 0 ] || fail "a progressing command was stopped (rc=$rc, reason $(cat "$tmp/progress.why" 2>/dev/null))"
  [ ! -e "$tmp/progress.why" ] || fail "a completed command left a guard reason behind"
  [ "$(grep -c '^ok - tick' "$tmp/progress.out")" -eq 16 ] \
    || fail "a progressing command did not finish its work: $(cat "$tmp/progress.out")"

  # Printing forever: never silent, so only the backstop can stop it.
  rc=0
  (. "$ROOT/bin/fm-timeout-lib.sh"
    fm_run_progress_bounded 4 8 "$tmp/forever.out" "$tmp/forever.why" perl -e \
      '$| = 1; while (1) { print "ok - tick\n"; select undef, undef, undef, 0.5 }' \
      >"$tmp/forever.out" 2>&1) || rc=$?
  [ "$rc" -eq 124 ] || fail "a command printing forever was not stopped (rc=$rc)"
  [ "$(cat "$tmp/forever.why" 2>/dev/null)" = backstop ] \
    || fail "a command printing forever was stopped for the wrong reason: $(cat "$tmp/forever.why" 2>/dev/null)"
  grep -q '^ok - tick' "$tmp/forever.out" || fail "the backstop case never made progress"

  # The command's own status passes through, and a signal death is not success.
  rc=0
  (. "$ROOT/bin/fm-timeout-lib.sh"
    fm_run_progress_bounded 30 60 "$tmp/status.out" "$tmp/status.why" bash -c 'exit 3' \
      >"$tmp/status.out" 2>&1) || rc=$?
  [ "$rc" -eq 3 ] || fail "the command's own status was not passed through (rc=$rc)"
  rc=0
  (. "$ROOT/bin/fm-timeout-lib.sh"
    fm_run_progress_bounded 30 60 "$tmp/signal.out" "$tmp/signal.why" bash -c 'kill -TERM $$' \
      >"$tmp/signal.out" 2>&1) || rc=$?
  [ "$rc" -eq 143 ] || fail "a command ended by TERM was not reported as 143 (rc=$rc)"

  rm -rf "$tmp"
  pass "the progress-aware guard stops silence and the backstop, never slow progress"
}

test_per_script_timeout_bounds_a_hang() {
  local tmp repo runner hang rc began ended grandchild_pid grandchild
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-hang.XXXXXX")
  repo="$tmp/repo"
  runner="$repo/bin/fm-test-run.sh"
  hang=tests/fm-hang-fixture.test.sh
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$runner"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  cp "$ROOT/bin/fm-timeout-lib.sh" "$repo/bin/fm-timeout-lib.sh"
  grandchild_pid="$tmp/grandchild.pid"
  cat >"$repo/$hang" <<'SH'
#!/usr/bin/env bash
echo "ok - fixture is about to hang"
sh -c 'trap "" TERM; echo $$ >"$1"; sleep 600' _ "$GRANDCHILD_PID" &
sleep 600
SH
  chmod +x "$runner" "$repo/$hang"

  began=$(date +%s)
  set +e
  GRANDCHILD_PID="$grandchild_pid" \
    "$runner" --per-script-timeout-secs 3 "$hang" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  ended=$(date +%s)

  [ "$rc" -ne 0 ] || fail "a terminated script must fail the run: $(cat "$tmp/out")"
  [ "$((ended - began))" -lt 120 ] \
    || fail "the per-script bound did not stop a 600s hang (took $((ended - began))s)"
  grep -Fq 'exceeded the per-script bound' "$tmp/out" \
    || fail "the terminated script was not named: $(cat "$tmp/out")"
  grep -Eq 'FM_TEST_END .* exit=124 ' "$tmp/out" \
    || fail "a terminated script must be recorded as exit 124: $(cat "$tmp/out")"
  # The run still completes and accounts for the script, rather than dying.
  grep -Fq 'FM_TEST_SUMMARY total=1 failed=1' "$tmp/out" \
    || fail "the bounded run did not report a complete summary: $(cat "$tmp/out")"
  [ -s "$grandchild_pid" ] || fail "the hanging fixture did not record its grandchild"
  grandchild=$(cat "$grandchild_pid")
  local deadline=$((SECONDS + 60))
  while kill -0 "$grandchild" 2>/dev/null && [ "$SECONDS" -lt "$deadline" ]; do
    sleep 0.1
  done
  if kill -0 "$grandchild" 2>/dev/null; then
    kill -KILL "$grandchild" 2>/dev/null || true
    fail "the timed-out script left grandchild $grandchild running"
  fi

  # 0 keeps the historical unbounded behavior, so no existing caller changes.
  set +e
  "$runner" --per-script-timeout-secs nope "$hang" >"$tmp/o2" 2>"$tmp/e2"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--per-script-timeout-secs with a non-number must be refused, got $rc"

  rm -rf "$tmp"
  pass "--per-script-timeout-secs turns a hung script into a bounded failure"
}

# A script that starts a remote job worker gets back a worker in a process group
# of its own: the Linux start path isolates the worker tree on purpose. So
# neither the per-script hang guard's group kill nor a Ctrl-C reaches it, and a
# run that ended without the script's own cleanup left it polling its fixture
# for as long as that fixture existed (a sandbox from an interrupted remote
# secondmate e2e run kept its worker alive for almost two days). Each case runs
# a fixture script that starts a real worker exactly that way and then hangs,
# ends the run the way its name says, and requires that no worker the run
# started is alive once the run is over.
#
# init_worker_leak_fixture <repo>: a runner checkout whose one script starts a
# real remote job worker with its state inside its own private TMPDIR, waits
# for the worker to reach FIXTURE_PHASE, records that TMPDIR in
# $FIXTURE_EVENTS/started, and then hangs, or kills itself without cleaning up
# when FIXTURE_MODE is killed. The worker's code root is a copy inside that
# TMPDIR too, or with FIXTURE_ROOT=checkout the runner's own checkout, as
# tests/fm-remote-reply.test.sh runs its worker from the real one. A serving
# worker has published worker.pid. A starting one is held before it does, inside
# the git call that computes its code identity. A backoff one has had its
# serving child fail that call at least twice, so its supervisor has cleaned up
# after the child and waits to start the next, with no worker.pid at all. git
# is the account's own ~/.local/bin/git stub, which the worker's tool path
# resolves first. With FIXTURE_FOREIGN set, the script also starts a second
# worker with its code and state under that directory, outside the run, and
# waits for it to serve.
init_worker_leak_fixture() {
  local repo=$1 file
  mkdir -p "$repo/bin" "$repo/tests"
  for file in fm-test-run.sh fm-timeout-lib.sh fm-test-run-reap.sh \
    fm-remote-job-lib.sh fm-remote-job-worker.sh fm-mkdir-lib.sh; do
    cp "$ROOT/bin/$file" "$repo/bin/$file"
  done
  chmod +x "$repo/bin"/*.sh
  # The runner sources the shared Git configuration contract before each script.
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  printf 'fixture\n' >"$repo/AGENTS.md"
  cat >"$repo/tests/fm-worker-leak-fixture.test.sh" <<'SH'
#!/usr/bin/env bash
set -u
repo=$(cd "$(dirname "$0")/.." && pwd -P)
mkdir -p "$TMPDIR/account/.local/bin"
git_calls="$TMPDIR/account/.local/bin/calls"
case "$FIXTURE_PHASE" in
  starting) printf '#!/bin/sh\necho called >>"${0%%/*}/calls"\nexec sleep 600\n' >"$TMPDIR/account/.local/bin/git" ;;
  backoff) printf '#!/bin/sh\necho called >>"${0%%/*}/calls"\nexit 1\n' >"$TMPDIR/account/.local/bin/git" ;;
esac
[ ! -e "$TMPDIR/account/.local/bin/git" ] || chmod +x "$TMPDIR/account/.local/bin/git"
worker_reached_phase() {
  case "$FIXTURE_PHASE" in
    serving) [ -s "$TMPDIR/remote-jobs/worker.pid" ] ;;
    starting) [ -s "$git_calls" ] ;;
    backoff) [ -f "$git_calls" ] && [ "$(wc -l <"$git_calls")" -ge 2 ] ;;
  esac
}
if [ "$FIXTURE_ROOT" = checkout ]; then
  root=$repo
else
  root="$TMPDIR/remote-root"
  mkdir -p "$root/bin"
  cp "$repo/bin/fm-remote-job-lib.sh" "$repo/bin/fm-remote-job-worker.sh" \
    "$repo/bin/fm-mkdir-lib.sh" "$root/bin/"
  printf 'fixture\n' >"$root/AGENTS.md"
  git -C "$root" init -q -b main
  git -C "$root" -c user.email=test@example.com -c user.name=Test add AGENTS.md bin
  git -C "$root" -c user.email=test@example.com -c user.name=Test commit -qm fixture
fi
export FM_REMOTE_JOB_STATE_ROOT="$TMPDIR/remote-jobs" FM_REMOTE_JOB_PLATFORM_OVERRIDE=Linux
. "$root/bin/fm-remote-job-lib.sh"
fm_remote_job_start_linux_worker "$root" "$TMPDIR/account" \
  || { echo "not ok - fixture worker did not start: $FM_REMOTE_JOB_ERROR"; exit 1; }
deadline=$((SECONDS + 180))
until worker_reached_phase; do
  [ "$SECONDS" -lt "$deadline" ] || { echo "not ok - fixture worker never reached $FIXTURE_PHASE"; exit 1; }
  sleep 0.05
done
[ "$FIXTURE_PHASE" = serving ] || [ ! -e "$TMPDIR/remote-jobs/worker.pid" ] \
  || { echo "not ok - the $FIXTURE_PHASE fixture worker has published its pid"; exit 1; }
if [ -n "$FIXTURE_FOREIGN" ]; then
  (FM_REMOTE_JOB_STATE_ROOT="$FIXTURE_FOREIGN/during"
    fm_remote_job_start_linux_worker "$FIXTURE_FOREIGN/root" "$FIXTURE_FOREIGN/account") \
    || { echo "not ok - the foreign fixture worker did not start"; exit 1; }
  until [ -s "$FIXTURE_FOREIGN/during/worker.pid" ]; do
    [ "$SECONDS" -lt "$deadline" ] || { echo "not ok - the foreign fixture worker never published its pid"; exit 1; }
    sleep 0.05
  done
fi
echo "ok - fixture worker is $FIXTURE_PHASE"
printf '%s\n' "$TMPDIR" >"$FIXTURE_EVENTS/started"
[ "$FIXTURE_MODE" != killed ] || kill -KILL $$
sleep 600
SH
  chmod +x "$repo/tests/fm-worker-leak-fixture.test.sh"
}

# The nested runner a worker leak case started and has not yet waited for, the
# TMPDIR it runs with, and the directory of the foreign workers it started
# outside that run. A case that fails or is interrupted while the runner is
# still going stops it here, so the runner's own interrupt path (or, failing
# that, its sentinel) reaps its script and worker instead of leaving them to the
# fixture's hang, and then stops the foreign workers, which no reaper of that
# run may touch. It runs as FM_TEST_CASE_TEARDOWN and from the file's EXIT trap.
WORKER_LEAK_RUNNER=
WORKER_LEAK_CALLER=
WORKER_LEAK_FOREIGN=
stop_worker_leak_case() {
  local state
  if [ -n "$WORKER_LEAK_RUNNER" ]; then
    # Only a case that already failed, or a file stopped mid-case, leaves a
    # runner here (a passing case collects its own). The wait is bounded, so
    # the file still ends and reports instead of hanging on that runner.
    fm_test_stop_nested_runner "$WORKER_LEAK_RUNNER" "$WORKER_LEAK_CALLER"
    WORKER_LEAK_RUNNER=
  fi
  if [ -n "$WORKER_LEAK_FOREIGN" ]; then
    for state in before during; do fm_test_stop_remote_job_worker "$WORKER_LEAK_FOREIGN/$state"; done
    WORKER_LEAK_FOREIGN=
  fi
}

# run_worker_leak_case <mode> [sandbox|checkout] [serving|starting|backoff]
# [foreign-dir]: int sends Ctrl-C's INT to the runner's process group, term
# sends TERM to the runner alone, killed has the script die without its cleanup
# (what the hang guard's KILL leaves behind), and abort kills the runner's whole
# process group outright. checkout runs the worker from the runner's checkout
# instead of from inside the script's TMPDIR, and the phase is the worker's when
# the run ends (see init_worker_leak_fixture). A foreign-dir has the script start
# a foreign worker there too, and puts <foreign-dir>/shim first on the runner's
# PATH.
run_worker_leak_case() {
  local mode=$1 root=${2:-sandbox} phase=${3:-serving} foreign=${4:-}
  local tmp repo caller events runner rc=0 deadline started survivors pid pgid
  tmp=$(fm_test_tmproot fm-test-run-worker-leak)
  repo="$tmp/repo"
  caller="$tmp/caller-tmp"
  events="$tmp/events"
  mkdir -p "$caller" "$events"
  init_worker_leak_fixture "$repo"
  # The runner leads its own process group with INT at its default, as it would
  # in a terminal, so a group signal reaches it alone.
  (cd "$repo" && PATH="${foreign:+$foreign/shim:}$PATH" TMPDIR="$caller" FIXTURE_EVENTS="$events" \
    FIXTURE_MODE="$mode" FIXTURE_ROOT="$root" FIXTURE_PHASE="$phase" FIXTURE_FOREIGN="$foreign" \
    exec perl -e '$SIG{INT} = "DEFAULT"; setpgrp(0, 0); exec @ARGV' \
    bin/fm-test-run.sh --jobs 1 tests/fm-worker-leak-fixture.test.sh) >"$tmp/out" 2>"$tmp/err" &
  runner=$!
  WORKER_LEAK_RUNNER=$runner WORKER_LEAK_CALLER=$caller
  deadline=$((SECONDS + 180))
  while [ ! -s "$events/started" ]; do
    kill -0 "$runner" 2>/dev/null || fail "$mode: the run ended before its worker started: $(cat "$tmp/out" "$tmp/err")"
    [ "$SECONDS" -lt "$deadline" ] || fail "$mode: the fixture never started its worker: $(cat "$tmp/out")"
    sleep 0.05
  done
  started=$(cat "$events/started")
  pid=$(fm_test_remote_job_workers_under "$tmp" | head -n 1)
  [ -n "$pid" ] || fail "$mode: no worker process was found under the run before the interruption"
  pgid=$(ps -o pgid= -p "$pid" | tr -d '[:space:]')
  [ "$pgid" != "$(ps -o pgid= -p "$runner" | tr -d '[:space:]')" ] \
    || fail "$mode: the fixture worker shares the runner's group, so this case does not reproduce the leak"
  case "$mode" in
    int) kill -INT -- "-$runner" ;;
    term) kill -TERM "$runner" ;;
    abort) kill -KILL -- "-$runner" ;;
  esac
  fm_test_await_child_exit "$runner" 120 \
    || fail "$mode: the run was still going 120s after it was ended: $(ps -A -o pid=,ppid=,pgid=,stat=,command= | awk -v g="$runner" '$3 == g') $(cat "$tmp/out" "$tmp/err")"
  rc=$FM_TEST_CHILD_RC
  WORKER_LEAK_RUNNER=
  if [ "$mode" = abort ]; then
    # Nothing in the dead run cleans up; the sentinel it left behind must.
    deadline=$((SECONDS + 180))
    while [ -n "$(fm_test_remote_job_workers_under "$tmp")" ] || [ -d "$(dirname "$started")" ]; do
      [ "$SECONDS" -lt "$deadline" ] || break
      sleep 0.1
    done
  fi
  survivors=$(fm_test_remote_job_workers_under "$tmp")
  if [ -n "$survivors" ]; then
    for pid in $survivors; do fm_test_stop_remote_job_worker_tree "$pid"; done
    fail "$mode: remote job worker(s) $(printf '%s\n' "$survivors" | tr '\n' ' ')outlived the run: $(cat "$tmp/out" "$tmp/err")"
  fi
  [ ! -e "$started" ] || fail "$mode: the script's sandbox survived the run: $started"
  [ -z "$(find "$caller" -mindepth 1 -maxdepth 1 2>/dev/null)" ] \
    || fail "$mode: the run left its root behind: $(find "$caller" -maxdepth 3)"
  case "$mode" in
    int) [ "$rc" -eq 130 ] || fail "an interrupted run must exit 130, got $rc: $(cat "$tmp/err")" ;;
    term) [ "$rc" -eq 143 ] || fail "a terminated run must exit 143, got $rc: $(cat "$tmp/err")" ;;
    killed)
      [ "$rc" -eq 1 ] || fail "a run whose script was killed must fail, got $rc: $(cat "$tmp/out")"
      grep -Eq '^FM_TEST_END .* exit=137 ' "$tmp/out" || fail "the killed script was not recorded: $(cat "$tmp/out")"
      grep -Fq 'after the script ended, reaped abandoned remote job worker' "$tmp/out" \
        || fail "the run did not report the worker it had to stop: $(cat "$tmp/out")"
      ;;
  esac
  rm -rf "$tmp"
}

# The runner starts each script as a background job, and a non-interactive
# shell starts background jobs with INT and QUIT ignored; a runner started under
# nohup passes HUP on ignored too, and any parent can pass TERM on ignored. A
# script must still be able to trap each stop signal, as the suites that stop
# what they start rely on.
test_script_can_trap_stop_signals_under_the_runner() {
  local tmp repo file rc=0
  tmp=$(fm_test_tmproot fm-test-run-script-int)
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests"
  for file in fm-test-run.sh fm-timeout-lib.sh fm-test-run-reap.sh \
    fm-remote-job-lib.sh fm-remote-job-worker.sh fm-mkdir-lib.sh; do
    cp "$ROOT/bin/$file" "$repo/bin/$file"
  done
  chmod +x "$repo/bin"/*.sh
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  printf 'fixture\n' >"$repo/AGENTS.md"
  cat >"$repo/tests/fm-stop-trap-fixture.test.sh" <<'SH'
#!/usr/bin/env bash
for sig in INT QUIT HUP TERM; do
  caught=
  trap 'caught=1' "$sig"
  kill -"$sig" "$$"
  deadline=$((SECONDS + 10))
  while [ -z "$caught" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.1; done
  [ -n "$caught" ] || { echo "not ok - $sig reached the script ignored"; exit 1; }
  echo "ok - the script trapped $sig"
done
SH
  # The runner itself starts with HUP and TERM ignored, as under nohup.
  (cd "$repo" && perl -e '$SIG{HUP} = $SIG{TERM} = "IGNORE"; exec @ARGV' \
    bin/fm-test-run.sh --jobs 1 tests/fm-stop-trap-fixture.test.sh) >"$tmp/out" 2>&1 || rc=$?
  [ "$rc" -eq 0 ] || fail "a script that traps the stop signals failed under the runner (rc=$rc): $(cat "$tmp/out")"
  grep -Fq 'ok - the script trapped TERM' "$tmp/out" || fail "the script's stop-signal traps never all ran: $(cat "$tmp/out")"
  rm -rf "$tmp"
  pass "a script run by the runner can trap INT, QUIT, HUP, and TERM whatever the runner inherited"
}

test_interrupted_run_leaves_no_remote_job_worker() {
  run_worker_leak_case int
  pass "Ctrl-C stops the run and leaves no remote job worker or sandbox behind"
}

test_terminated_run_leaves_no_remote_job_worker() {
  run_worker_leak_case term
  pass "TERM stops the run and leaves no remote job worker or sandbox behind"
}

test_killed_script_leaves_no_remote_job_worker() {
  run_worker_leak_case killed
  pass "a script killed without its cleanup leaves no remote job worker behind once it ends"
}

test_aborted_run_leaves_no_remote_job_worker() {
  run_worker_leak_case abort
  pass "a run killed outright leaves no remote job worker or sandbox behind"
}

test_killed_script_leaves_no_checkout_rooted_worker() {
  run_worker_leak_case killed checkout
  pass "a script killed without its cleanup leaves no worker run from the checkout with its state in the sandbox"
}

test_killed_script_leaves_no_starting_checkout_rooted_worker() {
  run_worker_leak_case killed checkout starting
  pass "a script killed before its checkout-rooted worker published worker.pid leaves no worker behind"
}

test_killed_script_leaves_no_restarting_checkout_rooted_worker() {
  run_worker_leak_case killed checkout backoff
  pass "a script killed while its checkout-rooted worker waits to restart leaves no worker behind"
}

# Every case above judges survivors by fm_test_remote_job_workers_under, so it
# must report a process only when that process is itself a worker. A process
# that merely names a worker under the directory among its arguments - as the
# scan's own awk does in Linux ps, which shows its program text - is not one.
test_worker_scan_ignores_processes_that_only_name_a_worker() {
  local tmp decoy deadline found
  tmp=$(fm_test_tmproot fm-test-run-worker-scan)
  perl -e 'sleep 60' "$tmp/root/bin/fm-remote-job-worker.sh" --serve &
  decoy=$!
  deadline=$((SECONDS + 60))
  until ps -o command= -p "$decoy" 2>/dev/null | grep -Fq "$tmp/root/bin/fm-remote-job-worker.sh"; do
    [ "$SECONDS" -lt "$deadline" ] || { kill "$decoy"; fail "the decoy never showed its arguments in ps"; }
    sleep 0.05
  done
  found=$(fm_test_remote_job_workers_under "$tmp")
  kill "$decoy" 2>/dev/null || true
  wait "$decoy" 2>/dev/null || true
  [ -z "$found" ] || fail "the worker scan reported a process that only names a worker among its arguments: $found"
  pass "the worker scan never reports a process that only names a worker among its arguments"
}

# The reaper stops only workers whose state root lies inside the script's own
# sandbox. A worker that started before the run, as the account's own long-lived
# worker has, is left out before its open files are read at all, and one the
# script starts with its state outside the run is read and left running. macOS
# reads open files through lsof, so a stand-in lsof first on the runner's PATH
# records every pid the reaper reads; Linux reads /proc instead, so only the
# workers' survival is checked there.
test_reap_spares_workers_outside_the_sandbox() {
  local foreign real_lsof deadline state pid supervisor read_pids
  foreign=$(fm_test_tmproot fm-test-run-foreign-worker)
  mkdir -p "$foreign/root/bin" "$foreign/account" "$foreign/shim"
  cp "$ROOT/bin/fm-remote-job-lib.sh" "$ROOT/bin/fm-remote-job-worker.sh" \
    "$ROOT/bin/fm-mkdir-lib.sh" "$foreign/root/bin/"
  printf 'fixture\n' >"$foreign/root/AGENTS.md"
  real_lsof=$(command -v lsof || true)
  cat >"$foreign/shim/lsof" <<SH
#!/bin/sh
printf '%s\n' "\$*" >>"$foreign/lsof.log"
exec "$real_lsof" "\$@"
SH
  chmod +x "$foreign/shim/lsof"
  WORKER_LEAK_FOREIGN=$foreign
  FM_REMOTE_JOB_STATE_ROOT="$foreign/before" FM_REMOTE_JOB_PLATFORM_OVERRIDE=Linux \
    bash -c '. "$1" && fm_remote_job_start_linux_worker "$2" "$3"' _ \
    "$ROOT/bin/fm-remote-job-lib.sh" "$foreign/root" "$foreign/account" \
    || fail "the foreign worker started before the run did not start"
  deadline=$((SECONDS + 180))
  until [ -s "$foreign/before/worker.pid" ]; do
    [ "$SECONDS" -lt "$deadline" ] || fail "the foreign worker started before the run never published its pid"
    sleep 0.05
  done
  # The run must start well after this worker did, by more than the one second
  # the reaper allows for clock rounding.
  sleep 3
  run_worker_leak_case killed checkout serving "$foreign"
  read_pids=$(tr -c '0-9' '\n' <"$foreign/lsof.log" 2>/dev/null || true)
  for state in before during; do
    pid=$(cat "$foreign/$state/worker.pid" 2>/dev/null) || pid=
    supervisor=
    [ -z "$pid" ] || supervisor=$(ps -o pgid= -p "$pid" | tr -d '[:space:]')
    if [ -z "$supervisor" ] || ! kill -0 "$pid" 2>/dev/null || ! kill -0 "$supervisor" 2>/dev/null; then
      fail "the run stopped the $state foreign worker, whose state root lies outside it"
    fi
    if [ "$(uname -s)" = Darwin ]; then
      case "$state" in
        before)
          ! printf '%s\n' "$read_pids" | grep -Eqx "$pid|$supervisor" \
            || fail "the reaper read the open files of a worker that started before the run: $read_pids"
          ;;
        during)
          printf '%s\n' "$read_pids" | grep -qx "$pid" \
            || fail "the stand-in lsof never saw the worker started during the run read, so it proves nothing: $read_pids"
          ;;
      esac
    fi
    fm_test_stop_remote_job_worker_tree "$pid"
  done
  WORKER_LEAK_FOREIGN=
  pass "the reaper leaves workers outside the script's sandbox running, and never reads one older than the run"
}

# A script run from an agent's own pane inherits that firstmate session's
# internal variables and its live Herdr or tmux identity. The reproduced case:
# an inherited FM_SESSION_START_STAGE_FILE made fm-session-start.sh believe it
# was already the bounded child, so its runtime-bound test ran unbounded and
# hung for 44 minutes. Production-read names and live session identity must not
# reach a script; test-owned controls and opt-in gates must.
test_scripts_run_without_the_callers_firstmate_state() {
  local tmp repo runner fixture rc out
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-env.XXXXXX")
  repo="$tmp/repo"
  runner="$repo/bin/fm-test-run.sh"
  fixture=tests/fm-env-fixture.test.sh
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$runner"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  cat >"$repo/bin/fm-env-reader.sh" <<'SH'
#!/usr/bin/env bash
# A stand-in production script: the runner treats any FM_ name read here as one
# that an ambient value must not reach, except the test-owned controls and
# opt-in gates, which pass through even though production reads them.
printf '%s %s\n' "${FM_ENVFIX_STAGE_FILE:-}" "${FMX_ENVFIX_TOKEN:-}"
printf '%s %s %s %s %s %s %s\n' "${FM_TEST_ENVFIX_CONTROL:-}" "${FM_ISOLATION_ENVFIX_PROBE:-}" \
  "${FM_ENVFIX_PROBE_LIVE:-}" "${FM_ENVFIX_PROBE_LIVE_E2E:-}" "${FM_ENVFIX_PROBE_E2E:-}" \
  "${FM_ENVFIX_PROBE_EVAL:-}" "${FM_HARNESS_LIVENESS_DRIFT:-}"
SH
  cat >"$repo/$fixture" <<'SH'
#!/usr/bin/env bash
for name in FM_ENVFIX_STAGE_FILE FMX_ENVFIX_TOKEN HERDR_ENV HERDR_PANE_ID \
  HERDR_SOCKET_PATH TMUX TMUX_PANE ZELLIJ_PANE_ID CMUX_WORKSPACE_ID \
  ORCA_WORKTREE_ID DISABLE_AUTOUPDATER FM_ENVFIX_UNREAD FM_TEST_ENVFIX_CONTROL FM_ISOLATION_ENVFIX_PROBE \
  FM_ENVFIX_PROBE_LIVE FM_ENVFIX_PROBE_LIVE_E2E FM_ENVFIX_PROBE_E2E FM_ENVFIX_PROBE_EVAL \
  FM_HARNESS_LIVENESS_DRIFT; do
  if [ -n "$(printenv "$name" || true)" ]; then
    echo "ok - visible $name"
  else
    echo "ok - hidden $name"
  fi
done
SH
  chmod +x "$runner" "$repo/bin/fm-env-reader.sh" "$repo/$fixture"

  set +e
  FM_ENVFIX_STAGE_FILE=/stage FMX_ENVFIX_TOKEN=t HERDR_ENV=1 HERDR_PANE_ID=wG:pZ \
    HERDR_SOCKET_PATH=/live.sock TMUX=/tmp/tmux-1/default,1,0 TMUX_PANE=%1 \
    ZELLIJ_PANE_ID=1 CMUX_WORKSPACE_ID=w ORCA_WORKTREE_ID=o DISABLE_AUTOUPDATER=1 FM_ENVFIX_UNREAD=keep \
    FM_TEST_ENVFIX_CONTROL=keep FM_ISOLATION_ENVFIX_PROBE=1 FM_ENVFIX_PROBE_LIVE=1 \
    FM_ENVFIX_PROBE_LIVE_E2E=1 FM_ENVFIX_PROBE_E2E=1 FM_ENVFIX_PROBE_EVAL=1 \
    FM_HARNESS_LIVENESS_DRIFT=1 "$runner" "$fixture" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  out=$(cat "$tmp/out")
  [ "$rc" -eq 0 ] || fail "the environment fixture run failed: $out $(cat "$tmp/err")"
  for name in FM_ENVFIX_STAGE_FILE FMX_ENVFIX_TOKEN HERDR_ENV HERDR_PANE_ID HERDR_SOCKET_PATH \
    TMUX TMUX_PANE ZELLIJ_PANE_ID CMUX_WORKSPACE_ID ORCA_WORKTREE_ID DISABLE_AUTOUPDATER; do
    assert_contains "$out" "ok - hidden $name" "$name reached a script run by the runner"
  done
  for name in FM_ENVFIX_UNREAD FM_TEST_ENVFIX_CONTROL FM_ISOLATION_ENVFIX_PROBE FM_ENVFIX_PROBE_LIVE \
    FM_ENVFIX_PROBE_LIVE_E2E FM_ENVFIX_PROBE_E2E FM_ENVFIX_PROBE_EVAL FM_HARNESS_LIVENESS_DRIFT; do
    assert_contains "$out" "ok - visible $name" "$name is a test-owned control or opt-in gate and must pass through"
  done
  assert_contains "$(cat "$tmp/err")" "FM_ENVFIX_STAGE_FILE" "the runner did not name what it dropped"
  assert_not_contains "$(cat "$tmp/err")" "FM_ENVFIX_UNREAD" "the runner reported dropping a pass-through variable"

  # With nothing to drop the runner stays silent about it.
  set +e
  env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" "$runner" "$fixture" >"$tmp/out2" 2>"$tmp/err2"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || fail "the clean-environment fixture run failed: $(cat "$tmp/out2") $(cat "$tmp/err2")"
  for name in FM_ENVFIX_STAGE_FILE FMX_ENVFIX_TOKEN HERDR_ENV HERDR_PANE_ID HERDR_SOCKET_PATH \
    TMUX TMUX_PANE ZELLIJ_PANE_ID CMUX_WORKSPACE_ID ORCA_WORKTREE_ID DISABLE_AUTOUPDATER FM_ENVFIX_UNREAD \
    FM_TEST_ENVFIX_CONTROL FM_ISOLATION_ENVFIX_PROBE FM_ENVFIX_PROBE_LIVE FM_ENVFIX_PROBE_LIVE_E2E \
    FM_ENVFIX_PROBE_E2E FM_ENVFIX_PROBE_EVAL FM_HARNESS_LIVENESS_DRIFT; do
    assert_contains "$(cat "$tmp/out2")" "ok - hidden $name" "the clean-environment run did not run the fixture"
  done
  assert_not_contains "$(cat "$tmp/err2")" "ignoring ambient variables" \
    "the runner reported a drop when the environment was already clean"

  rm -rf "$tmp"
  pass "scripts run without the caller's firstmate state and live session identity"
}

# The duration regression this guard exists for: a suite whose scripts are all
# green but whose wall clock outgrew its caller's invocation budget. The caller
# gets killed mid-run and retries invisibly, so an over-budget run has to be a
# failure, not a note in the log.
# tests/fm-watch-triage.test.sh is the slowest watcher-wake-lock member at about
# 593s under CI load (pause and wedge-defer siblings are 467s and 527s), so the
# automatic --changed bound must leave a slow but healthy watcher-wake-lock
# script room while still bounding a genuinely hung one
# (upstream issue #3869). The stub records the bound the runner hands the
# automatic path's progress-aware guard, then runs the script as that guard does.
test_changed_bound_gives_slow_watcher_suites_headroom() {
  local tmp repo script bound rc
  tmp=$(mktemp -d)
  repo="$tmp/repo"
  script=tests/fm-watch-triage.test.sh
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  cat >"$repo/bin/fm-timeout-lib.sh" <<'SH'
fm_run_progress_bounded() {
  printf '%s\n' "$1" >bound-secs
  shift 4
  "$@"
}
SH
  cat >"$repo/$script" <<'SH'
#!/usr/bin/env bash
echo "ok - healthy but slow watcher suite"
SH
  chmod +x "$repo/bin/fm-test-run.sh" "$repo/$script"
  git -C "$repo" init -q
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm baseline
  printf '\n' >>"$repo/$script"
  set +e
  (cd "$repo" && bin/fm-test-run.sh --changed --base HEAD) >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || fail "healthy changed watcher script must pass, got $rc: $(cat "$tmp/out" "$tmp/err")"
  [ -s "$repo/bound-secs" ] || fail "changed watcher script did not run under the automatic bound: $(cat "$tmp/out")"
  bound=$(cat "$repo/bound-secs")
  [ "$bound" -ge 1500 ] \
    || fail "automatic --changed bound for $script must be at least 1500s, got ${bound}s"
  rm -rf "$tmp"
  pass "the automatic --changed bound gives the slow watcher suite at least 1500s"
}

test_max_wall_ms_is_a_result_not_advice() {
  local tmp repo runner fast rc summary_duration budget_duration
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-budget.XXXXXX")
  repo="$tmp/repo"
  runner="$repo/bin/fm-test-run.sh"
  fast=tests/fm-budget-fixture.test.sh
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$runner"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  cat >"$repo/$fast" <<'SH'
#!/usr/bin/env bash
sleep 1
echo "ok - budget fixture"
SH
  chmod +x "$runner" "$repo/$fast"

  # Comfortably inside budget: the run passes and states the budget it met.
  set +e
  "$runner" --max-wall-ms 60000 "$fast" >"$tmp/under" 2>"$tmp/under.err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || fail "a run inside its budget must pass, got $rc: $(cat "$tmp/under.err")"
  grep -Eq '^FM_TEST_BUDGET max_wall_ms=60000 duration_ms=[0-9]+$' "$tmp/under" \
    || fail "an inside-budget run did not report the budget: $(cat "$tmp/under")"

  # Same green script, budget it cannot meet: the run must FAIL.
  set +e
  "$runner" --max-wall-ms 500 "$fast" >"$tmp/over" 2>"$tmp/over.err"
  rc=$?
  set -e
  [ "$rc" -eq 1 ] || fail "an over-budget run must fail through the result path, got $rc"
  grep -Eq '^FM_TEST_SUMMARY total=1 failed=0 skipped_gate=0 duration_ms=[0-9]+$' "$tmp/over" \
    || fail "an over-budget run omitted its summary: $(cat "$tmp/over")"
  grep -Eq '^FM_TEST_SUMMARY_FAMILY .+$' "$tmp/over" \
    || fail "an over-budget run omitted its family summary: $(cat "$tmp/over")"
  grep -Eq '^FM_TEST_SLOWEST rank=1 .+$' "$tmp/over" \
    || fail "an over-budget run omitted its slowest result: $(cat "$tmp/over")"
  grep -Eq '^FM_TEST_BUDGET max_wall_ms=500 duration_ms=[0-9]+$' "$tmp/over" \
    || fail "an over-budget run omitted its budget result: $(cat "$tmp/over")"
  summary_duration=$(awk '/^FM_TEST_SUMMARY / { for (i=1;i<=NF;i++) if ($i ~ /^duration_ms=/) { sub(/^duration_ms=/, "", $i); print $i } }' "$tmp/over")
  budget_duration=$(awk '/^FM_TEST_BUDGET / { for (i=1;i<=NF;i++) if ($i ~ /^duration_ms=/) { sub(/^duration_ms=/, "", $i); print $i } }' "$tmp/over")
  [ "$budget_duration" = "$summary_duration" ] \
    || fail "budget verdict used a different duration than the summary: $(cat "$tmp/over")"

  # A malformed budget is refused rather than silently ignored.
  set +e
  "$runner" --max-wall-ms 0 "$fast" >"$tmp/bad" 2>"$tmp/bad.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--max-wall-ms 0 must be refused (exit 2), got $rc"
  set +e
  "$runner" --max-wall-ms nope "$fast" >"$tmp/bad2" 2>"$tmp/bad2.err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--max-wall-ms with a non-number must be refused (exit 2), got $rc"

  rm -rf "$tmp"
  pass "--max-wall-ms fails an over-budget run and refuses a malformed budget"
}

test_jobs_parallel_scheduler_and_failure_propagation() {
  local tmp repo runner evidence fake_bin a b c d rc begin_n end_n
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-jobs-sched.XXXXXX")
  repo="$tmp/repo"
  runner="$repo/bin/fm-test-run.sh"
  evidence="$tmp/evidence"
  fake_bin="$tmp/fake-bin"
  a=tests/fm-brief.test.sh
  b=tests/fm-composer-lib.test.sh
  c=tests/fm-lint.test.sh
  d=tests/fm-supervision-instructions.test.sh
  mkdir -p "$repo/bin" "$repo/tests" "$evidence" "$fake_bin"
  cp "$RUNNER" "$runner"
  cp "$ROOT/tests/git-config-helpers.sh" "$repo/tests/"
  cat >"$fake_bin/stat" <<'SH'
#!/usr/bin/env bash
if [ "$1" = "-c" ] && [ "$2" = "%a" ]; then
  printf '700\n'
  exit 0
fi
if [ "$1" = "-f" ] && [ "$2" = "%Lp" ]; then
  printf '  File: "%s"\n    ID: fake Namelen: 255 Type: ext2/ext3\n700\n' "$3"
  exit 0
fi
exit 1
SH
  # The slow fixture blocks on the replacement fixture's own signal rather than
  # a wall-clock sleep, so a loaded machine cannot let it finish first and turn
  # a correct scheduler into a failure. The bounded deadline is only there so a
  # scheduler that really does wait for the oldest worker still reports instead
  # of hanging.
  cat >"$repo/$a" <<'SH'
#!/usr/bin/env bash
if [ -n "${SCHED_WAIT_FOR_REPLACEMENT:-}" ]; then
  deadline=$((SECONDS + 60))
  while [ ! -e "$SCHED_EVIDENCE/replacement-started" ] && [ "$SECONDS" -lt "$deadline" ]; do
    sleep 0.05
  done
fi
touch "$SCHED_EVIDENCE/slow-done"
echo "ok - slow fixture"
SH
  cat >"$repo/$b" <<'SH'
#!/usr/bin/env bash
echo "ok - fast fixture"
SH
  cat >"$repo/$c" <<'SH'
#!/usr/bin/env bash
# Read the evidence before releasing the slow fixture, so the release can never
# race ahead of the check it is being used to make.
if [ -e "$SCHED_EVIDENCE/slow-done" ]; then
  touch "$SCHED_EVIDENCE/replacement-started"
  echo "not ok - scheduler waited for oldest worker"
  exit 1
fi
touch "$SCHED_EVIDENCE/replacement-started"
echo "ok - replacement fixture started before slow fixture finished"
SH
  chmod +x "$runner" "$repo/$a" "$repo/$b" "$repo/$c" "$fake_bin/stat"
  set +e
  PATH="$fake_bin:$PATH" SCHED_EVIDENCE="$evidence" SCHED_WAIT_FOR_REPLACEMENT=1 \
    "$runner" --jobs 2 --json "$tmp/timing.json" \
    "$a" "$b" "$c" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || { cat "$tmp/out" "$tmp/err"; rm -rf "$tmp"; fail "jobs=2 must refill the first completed slot"; }
  begin_n=$(grep -c '^FM_TEST_BEGIN ' "$tmp/out" || true)
  end_n=$(grep -c '^FM_TEST_END ' "$tmp/out" || true)
  [ "$begin_n" -eq 3 ] || fail "expected 3 BEGIN markers, got $begin_n"
  [ "$end_n" -eq 3 ] || fail "expected 3 END markers, got $end_n"
  grep -q 'FM_TEST_SUMMARY total=3 failed=0' "$tmp/out" \
    || fail "summary missing for jobs run: $(grep FM_TEST_SUMMARY "$tmp/out")"
  python3 -c '
import json,sys
doc=json.load(open(sys.argv[1]))
assert doc["summary"]["total"]==3
assert doc["summary"]["failed"]==0
assert "jobs=2" in doc["selection"]
' "$tmp/timing.json" || { rm -rf "$tmp"; fail "jobs JSON artifact wrong"; }

  # Non-proven path is refused before any worker starts (no race masking).
  cat >"$tmp/fail.test.sh" <<'SH'
#!/usr/bin/env bash
echo "not ok - deliberate fail"
exit 1
SH
  chmod +x "$tmp/fail.test.sh"
  set +e
  "$runner" --jobs 2 "$a" "$tmp/fail.test.sh" >"$tmp/out3" 2>"$tmp/err3"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "jobs with non-proven fail fixture must refuse before run, got $rc"

  # Parallel failure propagation stays inside the private runner fixture.
  cat >"$repo/$b" <<'SH'
#!/usr/bin/env bash
echo "not ok - deliberate proven-set fail"
exit 1
SH
  chmod +x "$repo/$b"
  set +e
  SCHED_EVIDENCE="$evidence" "$runner" --jobs 2 "$a" "$b" >"$tmp/out4" 2>"$tmp/err4"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || { rm -rf "$tmp"; fail "jobs aggregate must be non-zero when a proven worker fails"; }
  grep -q 'FM_TEST_SUMMARY total=2 failed=1' "$tmp/out4" \
    || { rm -rf "$tmp"; fail "jobs failure summary wrong: $(grep FM_TEST_SUMMARY "$tmp/out4")"; }

  cat >"$repo/$d" <<'SH'
#!/usr/bin/env bash
echo "skip: herdr not found" >&2
exit 0
SH
  chmod +x "$repo/$d"
  set +e
  "$runner" --jobs 2 --fail-on-gate-skip 'herdr not found' "$d" >"$tmp/out5" 2>"$tmp/err5"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || { rm -rf "$tmp"; fail "parallel stderr gate skip must hard-fail"; }
  grep -q 'FM_TEST_SUMMARY total=1 failed=1' "$tmp/out5" \
    || { rm -rf "$tmp"; fail "parallel stderr hard-fail summary wrong: $(grep FM_TEST_SUMMARY "$tmp/out5")"; }

  "$runner" --jobs 2 "$d" >"$tmp/out6" 2>"$tmp/err6" \
    || { rm -rf "$tmp"; fail "ordinary parallel stderr gate skip must remain successful"; }
  grep -Eq '^FM_TEST_END .+ exit=0 duration_ms=[0-9]+ gate_skip=true$' "$tmp/out6" \
    || { rm -rf "$tmp"; fail "parallel stderr gate skip was not recorded"; }
  grep -q 'FM_TEST_SUMMARY total=1 failed=0 skipped_gate=1' "$tmp/out6" \
    || { rm -rf "$tmp"; fail "parallel stderr skip summary wrong: $(grep FM_TEST_SUMMARY "$tmp/out6")"; }

  rm -rf "$tmp"
  pass "jobs scheduler runs proven scripts; failure propagates; non-proven refused"
}

test_herdr_ci_family_run_has_a_step_timeout() {
  # The required Herdr lane's hang tripwire is the family-run *step* bound, not
  # the 75-minute job cap. Parse the workflow as YAML so nested `with.name`
  # artifact keys cannot masquerade as the step contract.
  command -v ruby >/dev/null 2>&1 \
    || fail "ruby is required to parse .github/workflows/ci.yml as YAML"
  local json job_timeout step_timeout
  json=$(ruby -ryaml -rjson -e '
doc = YAML.load_file(ARGV[0])
job = doc.fetch("jobs").fetch("tests-herdr")
step = job.fetch("steps").find { |s|
  s.is_a?(Hash) && s["name"] == "Run real-Herdr family (serial, required)"
}
raise "missing family-run step" if step.nil?
raise "family-run step has no timeout-minutes" unless step.key?("timeout-minutes")
puts JSON.generate(
  "job_timeout" => job.fetch("timeout-minutes"),
  "step_timeout" => step.fetch("timeout-minutes")
)
' "$ROOT/.github/workflows/ci.yml") \
    || fail "could not parse tests-herdr timeouts from ci.yml"
  job_timeout=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["job_timeout"])' <<<"$json") \
    || fail "could not read job timeout from parsed workflow"
  step_timeout=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["step_timeout"])' <<<"$json") \
    || fail "could not read step timeout from parsed workflow"
  [ "$job_timeout" = 75 ] \
    || fail "tests-herdr job backstop must stay 75 minutes, got $job_timeout"
  [ "$step_timeout" = 20 ] \
    || fail "family-run step timeout must be 20 minutes, got $step_timeout"
  [ "$step_timeout" -lt "$job_timeout" ] \
    || fail "family-run step timeout must be below the job backstop"
  pass "Herdr CI family-run step times out at 20 min under a 75 min job backstop"
}

test_aggregate_json() {
  local tmp a b
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-aggjson.XXXXXX")
  cat >"$tmp/a.json" <<'JSON'
{
  "run_id": "a",
  "selection": "lane=portable-parallel-1",
  "started_at": "2026-07-22T00:00:00Z",
  "finished_at": "2026-07-22T00:01:00Z",
  "summary": {"total": 1, "failed": 0, "skipped_gate": 0, "duration_ms": 1000},
  "scripts": [{"path": "tests/a.test.sh", "family": "pure-contract-unit", "duration_ms": 1000, "exit": 0, "gate_skip": false}]
}
JSON
  cat >"$tmp/b.json" <<'JSON'
{
  "run_id": "b",
  "selection": "lane=portable-serial",
  "started_at": "2026-07-22T00:00:00Z",
  "finished_at": "2026-07-22T00:02:00Z",
  "summary": {"total": 2, "failed": 1, "skipped_gate": 0, "duration_ms": 2000},
  "scripts": [
    {"path": "tests/b.test.sh", "family": "afk", "duration_ms": 1500, "exit": 1, "gate_skip": false},
    {"path": "tests/c.test.sh", "family": "afk", "duration_ms": 500, "exit": 0, "gate_skip": false}
  ]
}
JSON
  out=$("$RUNNER" --aggregate-json "$tmp/out.json" "$tmp/a.json" "$tmp/b.json")
  assert_contains "$out" "FM_TEST_AGGREGATE lanes=2 total=3 failed=1" "aggregate summary line"
  python3 -c '
import json,sys
doc=json.load(open(sys.argv[1]))
assert doc["kind"]=="aggregate"
assert doc["summary"]["lanes"]==2
assert doc["summary"]["total"]==3
assert doc["summary"]["failed"]==1
assert doc["summary"]["critical_path_duration_ms"]==2000
assert len(doc["scripts"])==3
' "$tmp/out.json" || { rm -rf "$tmp"; fail "aggregate JSON shape wrong"; }
  rm -rf "$tmp"
  pass "aggregate-json merges lane timing artifacts"
}

test_ci_budget_warn_annotates_over_budget_lanes_without_failing() {
  local tmp out rc
  tmp=$(fm_test_tmproot fm-ci-budget-warn)
  cat >"$tmp/aggregate.json" <<'JSON'
{
  "kind": "aggregate",
  "lanes": [
    {"selection": "lane=portable-serial-1of18;fail-on-gate-skip=1", "summary": {"duration_ms": 1200000}},
    {"selection": "lane=portable-parallel-1", "summary": {"duration_ms": 1199999}}
  ]
}
JSON
  mkdir -p "$tmp/lint"
  printf 'partition\t2\nwall_seconds\t1200\n' >"$tmp/lint/partition-2.tsv"
  printf 'partition\t1\nwall_seconds\t1199\n' >"$tmp/lint/partition-1.tsv"

  rc=0
  out=$(GITHUB_ACTIONS=true bash "$ROOT/bin/fm-ci-budget-warn.sh" \
    "$tmp/aggregate.json" "$tmp/lint" 2>"$tmp/err") || rc=$?
  [ "$rc" -eq 0 ] || fail "budget warn must not fail, got $rc"$'\n'"$out"$'\n'"$(cat "$tmp/err")"
  assert_contains "$out" "::warning title=CI budget::lane portable-serial-1of18 command time was 20.0 minutes, above the 20-minute healthy budget" \
    "over-budget lane did not emit a GitHub warning annotation"
  printf '%s\n' "$out" | grep -q 'fail-on-gate-skip' \
    && fail "budget warning printed runner flags instead of the lane name"$'\n'"$out"
  assert_contains "$out" "::warning title=CI budget::lint partition 2 command time was 20.0 minutes, above the 20-minute healthy budget" \
    "over-budget lint partition did not emit a GitHub warning annotation"
  printf '%s\n' "$out" | grep -q 'portable-parallel-1' \
    && fail "a lane one millisecond under budget was warned"
  printf '%s\n' "$out" | grep -q 'lint partition 1' \
    && fail "a lint partition under budget was warned"

  rc=0
  out=$(GITHUB_ACTIONS=true bash "$ROOT/bin/fm-ci-budget-warn.sh" \
    "$tmp/missing.json" 2>"$tmp/missing.err") || rc=$?
  [ "$rc" -eq 0 ] || fail "missing aggregate must still exit 0, got $rc"
  assert_contains "$out" "::warning title=CI budget::no aggregate timing JSON" \
    "missing aggregate did not warn"
  pass "budget warn annotates 20-minute overruns and never fails the job"
}

test_jobs_lists_a_portable_parallel_lane() {
  local tmp rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-jobs-parallel.XXXXXX")
  set +e
  "$RUNNER" --jobs 2 --lane portable-parallel-1 --list >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || fail "--jobs 2 --lane portable-parallel-1 --list must succeed, got $rc: $(cat "$tmp/err")"
  [ -s "$tmp/out" ] || fail "portable parallel 1 listed no scripts under --jobs 2"
  rm -rf "$tmp"
  pass "--jobs 2 is accepted on a portable parallel lane"
}
# Every case builds its own fixture repository under a private mktemp directory,
# so the cases share nothing and run in the concurrent lanes
# tests/case-lanes-helpers.sh owns.
FM_TEST_CASE_TEARDOWN=stop_worker_leak_case
trap 'stop_worker_leak_case; fm_test_cleanup' EXIT
# shellcheck source=tests/case-lanes-helpers.sh
. "$(dirname "${BASH_SOURCE[0]}")/case-lanes-helpers.sh"
fm_test_run_cases \
  test_runtime_selection \
  test_list_all_exact_suite_coverage \
  test_family_selection \
  test_single_script_selection \
  test_changed_file_selection_is_conservative \
  test_task_marker_refuses_the_primary_checkout \
  test_changed_runner_surfaces_select_their_family \
  test_changed_context_selects_documentation_and_guidance_checks \
  test_changed_root_prose_selects_documentation_audiences \
  test_shell_line_ending_policy_selects_runner_contract \
  test_changed_remote_inheritance_selects_generation_contract \
  test_changed_dependency_selection_and_unmapped_failure \
  test_changed_bin_reference_selects_per_script_not_per_family \
  test_changed_bound_scales_with_the_duration_hint \
  test_changed_uses_bounded_automatic_concurrency \
  test_windows_posix_mode_emulation_does_not_fail_parallel_runs \
  test_script_list_uses_bounded_automatic_concurrency \
  test_every_script_gets_a_private_tmpdir \
  test_non_herdr_scripts_cannot_reach_the_real_herdr \
  test_scripts_cannot_leave_a_code_root_home_behind \
  test_family_proofs_run_in_separate_concurrent_phases \
  test_empty_selection_emits_summary \
  test_timing_markers_and_json \
  test_aggregate_exit_behavior \
  test_gate_skip_accounting \
  test_gate_skip_reason_is_recorded \
  test_a_run_that_ran_records_no_skip_reason \
  test_live_guards_expect_a_capability_skip_class \
  test_fail_on_gate_skip_token \
  test_exclude_family \
  test_tern_family_selection \
  test_list_scheduled_proven_isolated_uses_serial_weights \
  test_list_scheduled_non_lane_selections_use_serial_weights \
  test_portable_shard_union_and_coverage_guard \
  test_portable_parallel_lanes_stay_duration_balanced \
  test_portable_serial_shards_partition_the_serial_lane \
  test_portable_serial_hint_coverage_is_reported_and_bounded \
  test_portable_serial_packing_budget_boundary \
  test_portable_serial_shard_lane_refusals \
  test_jobs_requires_proven_isolated \
  test_jobs_lists_a_portable_parallel_lane \
  test_jobs_admits_a_concurrent_safe_family \
  test_unmapped_new_test_never_inherits_family_concurrency \
  test_changed_shared_fixture_selects_its_readers \
  test_changed_t3_sources_select_their_readers \
  test_changed_test_support_files_select_their_readers \
  test_changed_selection_survives_a_low_open_file_limit \
  test_concurrent_runs_are_ordered_longest_first \
  test_per_script_timeout_bounds_a_hang \
  test_changed_bound_gives_slow_watcher_suites_headroom \
  test_script_can_trap_stop_signals_under_the_runner \
  test_interrupted_run_leaves_no_remote_job_worker \
  test_terminated_run_leaves_no_remote_job_worker \
  test_killed_script_leaves_no_remote_job_worker \
  test_aborted_run_leaves_no_remote_job_worker \
  test_killed_script_leaves_no_checkout_rooted_worker \
  test_killed_script_leaves_no_starting_checkout_rooted_worker \
  test_killed_script_leaves_no_restarting_checkout_rooted_worker \
  test_reap_spares_workers_outside_the_sandbox \
  test_worker_scan_ignores_processes_that_only_name_a_worker \
  test_progress_guard_bounds_silence_not_slowness \
  test_scripts_run_without_the_callers_firstmate_state \
  test_max_wall_ms_is_a_result_not_advice \
  test_jobs_parallel_scheduler_and_failure_propagation \
  test_herdr_ci_family_run_has_a_step_timeout \
  test_aggregate_json \
  test_ci_budget_warn_annotates_over_budget_lanes_without_failing
