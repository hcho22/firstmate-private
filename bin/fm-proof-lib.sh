#!/usr/bin/env bash
# fm-proof-lib.sh - single owner of a ship's visible-proof contract: what a
# ready report shows the reviewer in place of code, the one status line that
# declares it, and the check firstmate runs on that line before it presents or
# lands the work.
#
# A reviewer judges a user-visible change from a screenshot or screen recording
# of it working. Every ship Definition of done carries fm_proof_dod_block
# (bin/fm-dod-lib.sh's fm_dod_block renders it into a fresh brief and into a
# promoted scout's ship instructions alike), and the worker declares its proof
# in one status line appended before the `done:` report that ends its task:
#   note [at=<epoch>]: proof: <file> [<file> ...] [<url> ...]
#   note [at=<epoch>]: proof: none - <why no visual proof applies>
# The line precedes that report because a task's newest status line is its
# current state (bin/fm-classify-lib.sh), so a trailing note would hide the done.
# A <file> is an absolute path to a screenshot or recording inside the task's
# private data folder (bin/fm-task-data-lib.sh owns where that folder is). A
# <url> is the https address of a published copy, such as an attachment a
# no-mistakes PR description shows. Visual proof needs at least one <file>: the
# private original is what firstmate shows the captain, and it outlives any
# forge permission or pipeline evidence retention. Refs are whitespace-separated
# tokens, so a path may not contain whitespace, as with every other path a
# status line carries. `none` needs a reason, and firstmate judges that reason
# against the change.
#
# Privacy follows docs/prd-public-visual-evidence-with-private-outputs.md: the
# originals are Private Outputs in the gitignored data folder, captured from
# synthetic or anonymous state in an isolated browser, simulator, or emulator,
# never the captain's signed-in session. A worker never publishes a capture
# itself; the only media a PR description carries are the ones a no-mistakes
# pipeline's test step already attaches, and the worker blocks rather than
# reports ready when those expose private data. This contract does not build
# that PRD's Visual Evidence skill, import consent, or publication approval.
#
# fm_proof_dod_block <mode> [<forge>] [<pr>]
#     prints the Definition of done's `## Visible proof` subsection; the caller
#     has already validated the mode, forge, and PR-text posture.
# fm_proof_declaration <status-file>
#     prints the body after `proof:` of the newest proof note, or returns 1.
# fm_proof_check <declaration> <task-folder>
#     0 and prints `proof=visual` then one `file=<path>` or `url=<url>` line per
#     ref, or `proof=none` then `reason=<text>`; 1 and a one-line refusal on
#     stdout.
# bin/fm-proof.sh is the command firstmate runs, and
# .agents/skills/ship-landing/SKILL.md owns when it runs and what reaches the
# captain.

if ! declare -F status_line_note >/dev/null 2>&1; then
  # shellcheck source=bin/fm-classify-lib.sh
  . "$(d=${BASH_SOURCE[0]%/*}; [ "$d" != "${BASH_SOURCE[0]}" ] || d=.; cd "${d:-/}" && pwd)/fm-classify-lib.sh"
fi

# The capture formats a proof file may have, as lowercase extensions.
FM_PROOF_MEDIA_EXTENSIONS='png jpg jpeg gif webp mp4 mov webm'

fm_proof_dod_block() {  # <mode> [<forge>] [<pr>]
  local mode=$1 forge=${2:-none} pr=${3:-auto} publish refs
  case "$mode:$forge:$pr" in
    no-mistakes:none:auto|no-mistakes:forgejo:auto) publish=pipeline ;;
    no-mistakes:*:manual|direct-PR:none:*|direct-PR:forgejo:*) publish=worker ;;
    *) publish=none ;;
  esac
  cat <<'EOF'

## Visible proof
Your ready report carries visible proof, so the reviewer can judge the change by seeing it work instead of reading its code.
If anything about the change is visible to a user - a screen, page, rendered output, or app behavior someone can see or interact with - capture at least one screenshot or screen recording of it working; when the Firstmate spec names what the proof must show, capture that.
Capture in an isolated test browser, simulator, or emulator with synthetic or anonymous test data, never the captain's signed-in browser session, a real account, or real personal data.
Save each capture as a png, jpg, jpeg, gif, webp, mp4, mov, or webm file inside the task folder your rules name for proof, not in this worktree or a temporary directory, with no whitespace in its path.
Proof complements automated tests and never replaces one you could write, and it claims only what the capture shows.
If something stops you from capturing a change a user can see, such as a missing simulator or an operating-system permission, append `blocked [at=<epoch>]: {what stops the capture}` rather than reporting ready without proof.
EOF
  refs='<file> [<file> ...]'
  case "$publish" in
    pipeline)
      refs='<file> [<file> ...] [<url> ...]'
      cat <<'EOF'
The pipeline's test step takes its own screenshots and recordings and, where the forge supports it, attaches them to the PR description it writes; never edit that description yourself.
After CI is green, read the PR description back and add the https address of each image or recording it shows to your proof line; when it shows none, your own captures carry the proof alone.
If an image or recording the PR description shows exposes private data - a real name, email address, account detail, token, or personal content - append `blocked [at=<epoch>]: {which image or recording, without repeating the private data}` instead of reporting ready, because everyone who can read the repository can open it.
EOF
      ;;
    worker)
      cat <<'EOF'
In the PR description you write, say in one sentence what the proof shows and that the screenshot or recording is held privately for the reviewer.
Never upload a capture to any host, commit one to any branch, or put a local path, username, or private value in the PR description; firstmate presents your captures to the reviewer.
EOF
      ;;
    *)
      cat <<'EOF'
Nothing you publish here carries media, so your proof line is how the reviewer sees the work; never upload a capture to any host or commit one to any branch.
EOF
      ;;
  esac
  cat <<EOF
Before the \`done:\` report that ends your task, after any other line it requires, append one line naming the proof:
\`note [at=<epoch>]: proof: $refs\`
EOF
  if [ "$publish" = pipeline ]; then
    printf '%s\n' "Each <file> is an absolute path inside the task folder, and each <url> is the https address of a copy the PR description shows."
  else
    printf '%s\n' "Each <file> is an absolute path inside the task folder."
  fi
  cat <<'EOF'
When nothing about the change is visible to a user, such as pure tooling or a backend change with no observable surface, append instead:
`note [at=<epoch>]: proof: none - <why no visual proof applies>`
Firstmate checks that line with `bin/fm-proof.sh` before it presents or lands your work, and sends the ready report back when the proof is missing, names a file it cannot open, or claims none for a change a user can see.
A proof line written after the ready report hides that report, so when firstmate sends it back, append the corrected proof line and then the same ready report again.
EOF
}

# The newest proof declaration in <status-file>: the text after `proof:` on its
# last `note` line whose note opens with `proof:`. A proof token inside any
# other verb's prose is never a declaration.
fm_proof_declaration() {  # <status-file>
  local file=$1 line verb note found=''
  [ -f "$file" ] && [ -r "$file" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    status_line_verb "$line" verb
    [ "$verb" = note ] || continue
    status_line_note "$line" note
    case "$note" in
      proof:*) found=${note#proof:} ;;
    esac
  done < <(grep -F 'proof:' "$file" 2>/dev/null || true)
  [ -n "$found" ] || return 1
  found=${found#"${found%%[![:space:]]*}"}
  printf '%s\n' "$found"
}

# 0 when <path>'s extension is one of FM_PROOF_MEDIA_EXTENSIONS, in any case.
fm_proof_media_path() {  # <path>
  local base=${1##*/} ext known
  case "$base" in *.*) ;; *) return 1 ;; esac
  ext=$(printf '%s' "${base##*.}" | tr '[:upper:]' '[:lower:]')
  for known in $FM_PROOF_MEDIA_EXTENSIONS; do
    [ "$ext" = "$known" ] && return 0
  done
  return 1
}

# 0 when <path> resolves, without following a link at its last component,
# inside the physical <folder>.
fm_proof_path_inside() {  # <path> <folder>
  local dir folder
  folder=$(cd "$2" 2>/dev/null && pwd -P) || return 1
  dir=$(cd "${1%/*}/" 2>/dev/null && pwd -P) || return 1
  case "$dir/" in
    "$folder"/*) return 0 ;;
  esac
  return 1
}

fm_proof_check() {  # <declaration> <task-folder>
  local decl=$1 folder=$2 reason ref refs=() files=() urls=() out
  decl=${decl#"${decl%%[![:space:]]*}"}
  decl=${decl%"${decl##*[![:space:]]}"}
  if [ -z "$decl" ]; then
    printf '%s\n' "the proof line names nothing: give each screenshot or recording, or 'none - <why no visual proof applies>'"
    return 1
  fi
  case "$decl" in
    none|none[[:space:]:-]*)
      reason=${decl#none}
      reason=${reason#"${reason%%[![:space:]]*}"}
      case "$reason" in -*|:*) reason=${reason#?} ;; esac
      reason=${reason#"${reason%%[![:space:]]*}"}
      if [ -z "$reason" ]; then
        printf '%s\n' "the proof line claims no visual proof without saying why: write 'none - <why no visual proof applies>'"
        return 1
      fi
      printf 'proof=none\nreason=%s\n' "$reason"
      return 0
      ;;
  esac
  if [ -z "$folder" ] || [ ! -d "$folder" ]; then
    printf '%s\n' "the task folder that must hold the proof files does not exist"
    return 1
  fi
  # read -a splits on whitespace without pathname expansion, so a ref such as
  # `/x/*.png` stays one literal ref instead of globbing.
  read -r -a refs <<< "$decl"
  for ref in "${refs[@]}"; do
    case "$ref" in
      https://?*)
        urls+=("$ref")
        ;;
      /*)
        if [ -L "$ref" ]; then
          printf '%s\n' "proof file $ref is a link; save the capture itself in the task folder"
          return 1
        fi
        if [ ! -f "$ref" ] || [ ! -r "$ref" ] || [ ! -s "$ref" ]; then
          printf '%s\n' "proof file $ref is missing, empty, or unreadable"
          return 1
        fi
        if ! fm_proof_media_path "$ref"; then
          printf '%s\n' "proof file $ref is not a screenshot or recording (one of: $FM_PROOF_MEDIA_EXTENSIONS)"
          return 1
        fi
        if ! fm_proof_path_inside "$ref" "$folder"; then
          printf '%s\n' "proof file $ref is outside the task folder $folder; save captures there so they stay private and outlive the worktree"
          return 1
        fi
        files+=("$ref")
        ;;
      *)
        printf '%s\n' "proof ref '$ref' is neither an absolute file path nor an https URL"
        return 1
        ;;
    esac
  done
  if [ "${#files[@]}" -eq 0 ]; then
    printf '%s\n' "the proof line names no screenshot or recording file; published URLs only add to a capture kept in the task folder"
    return 1
  fi
  out='proof=visual'
  for ref in "${files[@]}"; do out="$out"$'\n'"file=$ref"; done
  for ref in ${urls[@]+"${urls[@]}"}; do out="$out"$'\n'"url=$ref"; done
  printf '%s\n' "$out"
}
