#!/usr/bin/env bash
# Tests for vault-check's unresolved-link handling, its run of the AI memory
# lint, the link checks' exemption of AI/specs and AI/plans, the unresolved-link
# check's exemption of Log, and its check of names Windows cannot hold.
#
# Why a stub harness rather than a run against the real vault: the check that
# matters here rides on the Obsidian CLI, which answers about whatever vault the
# desktop app has open and cannot be pointed elsewhere (vault-check says so
# itself and skips the check when the two disagree). So the CLI is stubbed, and
# with it the one thing that makes the date-dependent checks untestable by hand —
# the current date. Both stubs go on PATH; everything else is the real tool.
#
# The AI memory lint is a stand-in, fixtures/lint.py: the ai-memory skill that
# owns the real one is not part of ravnix. The stand-in has the three behaviors
# the cases need: an ERROR for a memory note over 6 KB, an ERROR for a domains
# file that is no JSON, and exit 1 when it found an ERROR. Its markdownlint is
# a silent stub, as the real lint's would otherwise add line-length findings to
# every fixture. Its domains file is one inside the sandbox.
#
# The script finds its baseline through VAULT_CHECK_BASELINE, which each
# sandbox sets to its own file, so a test can say what is accepted.
#
# The script is the package's, with its tools first on the PATH as
# writeShellApplication makes it. The stubs (obsidian, date) must come before
# those tools, so the check (tests/bin/vault-check.nix) makes a copy of the
# script whose PATH line starts with $STUB_PATH, and that copy is
# VAULT_CHECK_UNDER_TEST; nothing else of it differs.
#
# Run:  bash vault-check.test.sh          (exit 0 = all green)

# The setup functions are called by name, as the third argument of run.
# shellcheck disable=SC2329

set -uo pipefail

SELF=$(readlink -f "$0")
TESTDIR=${SELF%/*}
SCRIPT=$(readlink -f "${VAULT_CHECK_UNDER_TEST:-$(type -P vault-check)}")
[ -f "$SCRIPT" ] || { echo "no vault-check at $SCRIPT" >&2; exit 2; }
LINT=$(readlink -f "$TESTDIR/fixtures/lint.py")
[ -f "$LINT" ] || { echo "no lint.py at $LINT" >&2; exit 2; }
BASH_BIN=$(type -P bash)
REAL_DATE=$(type -P date)

pass=0
fail=0
CASE=""

ok()   { pass=$((pass+1)); printf '  \033[32m✓\033[0m %s\n' "$1"; }
bad()  { fail=$((fail+1)); printf '  \033[31m✗\033[0m %s\n     %s\n' "$CASE" "$1"
         printf '%s\n' "$OUT" | sed 's/^/       | /' ; }

# --- the sandbox -----------------------------------------------------------
# One vault, two notes, no dot-directories: every check other than the one
# under test has to stay quiet, or the assertions below measure noise.
make_sandbox() {
  SB=$(mktemp -d)
  mkdir -p "$SB/vault" "$SB/bin"
  printf '# One\n\nlinks to [[Two]]\n' > "$SB/vault/One.md"
  printf '# Two\n\nlinks back to [[One]]\n' > "$SB/vault/Two.md"

  # 2026-W29 is in this baseline as permanently dead, and it is a past week,
  # so it is exactly the case where the baseline and the pattern rule disagree.
  cat > "$SB/vault-check.baseline" <<'EOF'
unresolved Some Server
unresolved 2026-W29
notes 1
EOF

  # STUB_UNRESOLVED holds one link per line, in the CLI's verbose shape:
  # link<TAB>count<TAB>sources, the sources joined by ", ". A bare link gets
  # the one source One.md, an ordinary note. Without `verbose` the stub prints
  # the link alone, as the real CLI does. A line that starts with `raw:` loses
  # the marker and is printed as it stands in either form, the way the CLI
  # prints an "Error:" line with exit 0.
  cat > "$SB/bin/obsidian" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  vault)      printf '%s\n' "$STUB_VAULT" ;;
  orphans|deadends|aliases) echo 0 ;;
  unresolved) if [ -n "${STUB_UNRESOLVED:-}" ]; then
                while IFS= read -r l; do
                  [[ "$l" == raw:* ]] && { printf '%s\n' "${l#raw:}"; continue; }
                  [[ "$l" == *$'\t'* ]] || l="$l"$'\t1\tOne.md'
                  case " $* " in
                    *" verbose "*) printf '%s\n' "$l" ;;
                    *)             printf '%s\n' "${l%%$'\t'*}" ;;
                  esac
                done <<< "$STUB_UNRESOLVED"
              fi
              exit "${STUB_UNRESOLVED_RC:-0}" ;;
  base:query) case "$*" in *Broken*) echo "Error: broken base" ;; esac ;;
esac
exit 0
EOF

  # Only the ISO-week format is answered; anything else is the real date, so a
  # future use of date(1) in vault-check cannot be silently faked by this stub.
  cat > "$SB/bin/date" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = "+%G-W%V" ] && { printf '%s\n' "$STUB_WEEK"; exit 0; }
exec "${REAL_DATE:?}" "$@"
EOF

  printf '#!/bin/sh\nexit 0\n' > "$SB/bin/markdownlint-cli2"

  # The build sandbox has no /usr/bin/env, so the stubs name the bash that
  # runs the tests.
  sed -i "1s|.*|#!$BASH_BIN|" "$SB/bin/obsidian" "$SB/bin/date"
  chmod +x "$SB/bin/obsidian" "$SB/bin/date" \
           "$SB/bin/markdownlint-cli2"

  # A setup function may point these elsewhere. The domains file does not
  # exist, which the lint reads as "no domains". SB_APP_VAULT is the vault
  # the stubbed app claims to have open.
  SB_LINT="$LINT"
  SB_MIMIR="$SB/nowhere/check.py"
  SB_DOMAINS="$SB/domains.json"
  SB_APP_VAULT="$SB/vault"
}

# run <week> <unresolved-links> [setup]: captures OUT and RC. The setup
# function runs once the sandbox exists, to add notes or set SB_LINT,
# SB_DOMAINS and SB_APP_VAULT.
run() {
  make_sandbox
  [ -n "${3:-}" ] && "$3"
  OUT=$(STUB_PATH="$SB/bin" \
        REAL_DATE="$REAL_DATE" \
        VAULT_CHECK_BASELINE="$SB/vault-check.baseline" \
        VAULT_DIR="$SB/vault" \
        STUB_VAULT="$SB_APP_VAULT" \
        STUB_WEEK="$1" \
        STUB_UNRESOLVED="$2" \
        AI_MEMORY_LINT="$SB_LINT" \
        MIMIR_CHECK="$SB_MIMIR" \
        AI_MEMORY_MDLINT="$SB/bin/markdownlint-cli2" \
        AI_MEMORY_DOMAINS="$SB_DOMAINS" \
        "$BASH_BIN" "$SCRIPT" 2>&1)
  RC=$?
  rm -rf "$SB"
}

# --- setups for the AI memory lint -----------------------------------------

# A memory note that breaks nothing but the hard cap: valid frontmatter, one
# kind tag, an H1, and a body of about 8 KB.
oversized_note() {
  mkdir -p "$SB/vault/AI/memory"
  {
    printf -- '---\ntype: memory\nstatus: active\ndomain: [vault]\n'
    printf 'updated: 2026-10-17\ndescription: A note grown past the hard cap\n'
    printf 'tags: [reference]\n---\n\n# Oversized\n\n'
    for _ in $(seq 100); do
      printf 'Filler for the size test, repeated until the note is past six kilobytes.\n'
    done
  } > "$SB/vault/AI/memory/Oversized.md"
}

# A domains file the lint rejects whenever it runs, notes or not, so its
# ERROR shows whether the lint ran at all.
broken_domains() {
  printf 'not json\n' > "$SB_DOMAINS"
}

empty_ai_folder() { broken_domains; mkdir -p "$SB/vault/AI"; }

# The app has another vault open, so vault-check skips every graph check.
oversized_note_app_elsewhere() { oversized_note; SB_APP_VAULT="$SB/other"; }

crashing_lint() {
  mkdir -p "$SB/vault/AI"
  SB_LINT="$SB/crash.py"
  printf 'raise RuntimeError("stub lint crashed")\n' > "$SB_LINT"
}

missing_lint() {
  mkdir -p "$SB/vault/AI"
  SB_LINT="$SB/nowhere/lint.py"
}

# --- setups for the AI/specs and AI/plans exemption ------------------------

# A note that quotes both forbidden forms once, the way a plan does: a
# path-qualified wikilink and a Markdown link to a note.
forbidden_forms() {
  mkdir -p "$SB/vault/${1%/*}"
  printf '# Example\n\nwrite [[notes/Two]] bare, never [Two](Two.md)\n' > "$SB/vault/$1"
}

forms_in_specs_and_plans() {
  forbidden_forms AI/specs/x.md
  forbidden_forms AI/plans/y.md
}
forms_in_notes()        { forbidden_forms notes/x.md; }
forms_in_nested_specs() { forbidden_forms notes/AI/specs/x.md; }
forms_in_specsheet()    { forbidden_forms AI/specsheet.md; }
forms_in_log()          { forbidden_forms Log/x.md; }

# A plan named like an ordinary note: the exemption must not reach the
# duplicate-basename check.
plan_shares_a_basename() {
  mkdir -p "$SB/vault/AI/plans"
  printf '# One\n\nA plan that happens to share a name.\n' > "$SB/vault/AI/plans/One.md"
}

# An empty note that one link points at, from a plan or from an ordinary note.
stub_linked_from() {
  : > "$SB/vault/Stub.md"
  mkdir -p "$SB/vault/${1%/*}"
  printf '# Example\n\nsee [[Stub]]\n' > "$SB/vault/$1"
}
stub_linked_from_plan() { stub_linked_from AI/plans/y.md; }
stub_linked_from_note() { stub_linked_from notes/x.md; }

has()    { printf '%s\n' "$OUT" | grep -q -- "$1"; }
has_not() { ! has "$1"; }

# --- cases -----------------------------------------------------------------

CASE="a dangling week link is an ERROR unless baselined"
run 2026-W33 "2026-W40"
if   [ "$RC" -ne 1 ];                       then bad "expected exit 1, got $RC"
elif has_not "not in baseline: 2026-W40";   then bad "the week link has to be named in an ERROR"
else ok "$CASE"; fi

CASE="an unrelated dangling link still gates"
run 2026-W33 "Some Note"
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif has_not ERROR;   then bad "an ordinary dangling link must gate"
else ok "$CASE"; fi

CASE="the baseline still wins over the pattern"
run 2026-W33 "2026-W29"
if   [ "$RC" -ne 0 ]; then bad "expected exit 0, got $RC"
elif has ERROR;       then bad "2026-W29 is accepted in the baseline"
elif has WARN;        then bad "a baseline entry is a decision already made, so it must be silent"
else ok "$CASE"; fi

CASE="a week link and another dangler are both reported"
run 2026-W33 "$(printf '2026-W33\nSome Note')"
if   [ "$RC" -ne 1 ];          then bad "expected exit 1, got $RC"
elif has_not "not in baseline: Some Note"; then bad "the dangling link has to be named"
elif has_not "not in baseline: 2026-W33";  then bad "the week link has to be named too"
else ok "$CASE"; fi

CASE="a memory note over the hard cap gates the vault"
run 2026-W33 "" oversized_note
if   [ "$RC" -ne 1 ];        then bad "expected exit 1, got $RC"
elif has_not "over 6 KB";    then bad "the lint's size ERROR has to be printed"
elif has_not "^ERROR  *AI/memory/Oversized.md: "; then bad "the finding needs vault-check's ERROR prefix and the note's path"
elif has_not "^SUMMARY 1 error(s)"; then bad "the one lint ERROR has to count once, and nothing else may fire"
else ok "$CASE"; fi

CASE="the lint gates even when the app has another vault open"
run 2026-W33 "" oversized_note_app_elsewhere
if   [ "$RC" -ne 1 ];        then bad "the lint reads files only, so it must not ride on the CLI, got $RC"
elif has_not "graph checks"; then bad "the CLI branch has to be skipped, or this case proves nothing"
elif has_not "over 6 KB";    then bad "the lint's size ERROR has to be printed"
else ok "$CASE"; fi

CASE="without an AI folder the lint stays silent"
run 2026-W33 "" broken_domains
if   [ "$RC" -ne 0 ];        then bad "expected exit 0, got $RC"
elif has "domains.json";     then bad "the lint ran, although the vault has no AI folder"
elif has ERROR;              then bad "nothing in this vault is broken"
elif has WARN;               then bad "nothing in this vault is worth a look"
else ok "$CASE"; fi

# The control for the case above: the same broken domains file, and the lint
# speaks as soon as AI/ exists. Without it, silence would prove nothing.
CASE="an AI folder runs the lint even before it holds notes"
run 2026-W33 "" empty_ai_folder
if   [ "$RC" -ne 1 ];        then bad "expected exit 1, got $RC"
elif has_not "^ERROR  *domains.json: "; then bad "the lint's domains ERROR has to be printed"
else ok "$CASE"; fi

CASE="a lint that crashes gates the vault"
run 2026-W33 "" crashing_lint
if   [ "$RC" -ne 1 ];        then bad "expected exit 1, got $RC"
elif has_not "^ERROR  *AI memory lint failed (exit 1)"; then bad "a crash must not read as a clean AI folder"
elif has_not "stub lint crashed"; then bad "the end of the traceback has to be shown"
else ok "$CASE"; fi

CASE="a missing lint warns when there is an AI folder"
run 2026-W33 "" missing_lint
if   [ "$RC" -ne 0 ];        then bad "an absent skill is an environment problem, not a vault defect, got $RC"
elif has_not "^WARN  *AI memory lint not found"; then bad "the skipped lint has to be named"
else ok "$CASE"; fi

# --- the mimir check, the gate -----------------------------------------------

stub_mimir() {
  SB_MIMIR="$SB/mimir-check.py"
  printf 'print("ERROR root: Foo.md is not allowed at the root")\nprint("WARN Foo.md: no description")\nraise SystemExit(1)\n' > "$SB_MIMIR"
}

stub_mimir_clean() {
  SB_MIMIR="$SB/mimir-check.py"
  printf 'print("WARN Foo.md: no description")\nraise SystemExit(0)\n' > "$SB_MIMIR"
}

stub_mimir_crash() {
  SB_MIMIR="$SB/mimir-check.py"
  printf 'import sys\nprint("Traceback (most recent call last):")\nsys.exit(2)\n' > "$SB_MIMIR"
}

CASE="a mimir ERROR counts and fails the gate"
run 2026-W33 "" stub_mimir
if   [ "$RC" -ne 1 ]; then bad "a mimir ERROR must fail the gate, got $RC"
elif has_not "^ERROR  *root: Foo.md is not allowed"; then bad "the stub's ERROR line has to be printed"
elif has_not "^WARN  *Foo.md: no description"; then bad "the stub's WARN line has to be printed"
elif has_not "^SUMMARY 1 error(s)"; then bad "the ERROR must count, once"
else ok "$CASE"; fi

CASE="mimir WARNs count as warnings and leave the gate at 0"
run 2026-W33 "" stub_mimir_clean
if   [ "$RC" -ne 0 ]; then bad "a WARN must not fail the gate, got $RC"
elif has_not "^SUMMARY 0 error(s)"; then bad "no error expected"
else ok "$CASE"; fi

CASE="a mimir check that fails without an ERROR line is an error"
run 2026-W33 "" stub_mimir_crash
if   [ "$RC" -ne 1 ]; then bad "a crashed check must fail the gate, got $RC"
elif has_not "^ERROR  mimir check failed (exit 2)"; then bad "the failure has to be named"
elif has_not "Traceback"; then bad "its last lines have to be shown"
else ok "$CASE"; fi

CASE="an absent mimir check is one INFO line"
run 2026-W33 ""
if   [ "$RC" -ne 0 ]; then bad "expected exit 0, got $RC"
elif [ "$(printf '%s\n' "$OUT" | grep -c 'mimir check not found')" -ne 1 ]; then bad "expected exactly one INFO line"
else ok "$CASE"; fi

# --- the AI/specs and AI/plans exemption -----------------------------------

CASE="a spec or a plan may quote the forbidden forms"
run 2026-W33 "" forms_in_specs_and_plans
if   [ "$RC" -ne 0 ]; then bad "expected exit 0, got $RC"
elif has ERROR;       then bad "a dated record quoting an example must not gate the vault"
elif has WARN;        then bad "nothing else in this vault is worth a look"
else ok "$CASE"; fi

# The control for the case above: the same note outside the two folders. It
# proves that both checks scan the fixture, so the silence above is earned.
CASE="the same forms in an ordinary note still gate"
run 2026-W33 "" forms_in_notes
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif has_not "^ERROR  *path-qualified wikilinks: 1 "; then bad "the path-qualified link has to be reported"
elif has_not "^ERROR  *legacy markdown links to .md: 1 "; then bad "the Markdown link has to be reported"
else ok "$CASE"; fi

CASE="AI/specs deeper in the tree is not exempt"
run 2026-W33 "" forms_in_nested_specs
if   [ "$RC" -ne 1 ]; then bad "notes/AI/specs/ is not the vault's AI/specs/, got $RC"
elif has_not "^ERROR  *path-qualified wikilinks: 1 "; then bad "the path-qualified link has to be reported"
elif has_not "^ERROR  *legacy markdown links to .md: 1 "; then bad "the Markdown link has to be reported"
else ok "$CASE"; fi

CASE="a name that only starts like AI/specs is not exempt"
run 2026-W33 "" forms_in_specsheet
if   [ "$RC" -ne 1 ]; then bad "AI/specsheet.md is not inside AI/specs/, got $RC"
elif has_not "^ERROR  *path-qualified wikilinks: 1 "; then bad "the path-qualified link has to be reported"
elif has_not "^ERROR  *legacy markdown links to .md: 1 "; then bad "the Markdown link has to be reported"
else ok "$CASE"; fi

CASE="a plan still counts for duplicate basenames"
run 2026-W33 "" plan_shares_a_basename
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif has_not "^ERROR  *duplicate basename: One.md"; then bad "a bare link to One is ambiguous whatever folder the second note is in"
else ok "$CASE"; fi

CASE="an unresolved link from a spec or a plan does not gate"
run 2026-W33 "$(printf 'Placeholder\t2\tAI/plans/y.md, AI/specs/2026-10-17-design.md')"
if   [ "$RC" -ne 0 ]; then bad "expected exit 0, got $RC"
elif has ERROR;       then bad "a placeholder link in a dated record must not gate the vault"
elif has WARN;        then bad "a skipped link is not worth a look"
elif has_not "1 only from AI/specs or AI/plans or Log"; then bad "the INFO line has to count the skipped link"
else ok "$CASE"; fi

CASE="an unresolved link from an ordinary note still gates, whatever its name"
run 2026-W33 "$(printf 'AI/plans/Missing Plan\t1\tnotes/x.md')"
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif has_not "not in baseline: AI/plans/Missing Plan"; then bad "the exemption goes by the source, never by the target"
else ok "$CASE"; fi

CASE="one ordinary source is enough to gate"
run 2026-W33 "$(printf 'Shared\t2\tAI/plans/y.md, notes/x.md')"
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif has_not "not in baseline: Shared"; then bad "a link from notes/x.md counts, even when a plan links it too"
else ok "$CASE"; fi

CASE="a source that only looks like AI/specs still gates"
run 2026-W33 "$(printf 'Nested\t1\tnotes/AI/specs/x.md\nSheet\t1\tAI/specsheet.md')"
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif has_not "not in baseline: Nested"; then bad "notes/AI/specs/ is not the vault's AI/specs/"
elif has_not "not in baseline: Sheet";  then bad "AI/specsheet.md is not inside AI/specs/"
else ok "$CASE"; fi

# A log line names what was moved or deleted that day, so its links go stale.
CASE="an unresolved link from the log does not gate"
run 2026-W33 "$(printf 'Gone\t2\tLog/Log 2026-12-19 – muninn.md, AI/plans/y.md')"
if   [ "$RC" -ne 0 ]; then bad "expected exit 0, got $RC"
elif has ERROR;       then bad "a stale link in a dated log note must not gate the vault"
else ok "$CASE"; fi

CASE="a link from the log and from an ordinary note gates"
run 2026-W33 "$(printf 'Shared\t2\tLog/Log 2026-12-19 – muninn.md, notes/x.md')"
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif has_not "not in baseline: Shared"; then bad "the link from notes/x.md has to be checked"
else ok "$CASE"; fi

CASE="a source that only looks like Log still gates"
run 2026-W33 "$(printf 'Nested\t1\tnotes/Log/x.md\nName\t1\tLogbook.md')"
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif has_not "not in baseline: Nested"; then bad "notes/Log/ is not the vault's Log/"
elif has_not "not in baseline: Name";   then bad "Logbook.md is not inside Log/"
else ok "$CASE"; fi

# Only stale links are forgiven in the log, not the forbidden link forms.
CASE="the forbidden forms still gate in the log"
run 2026-W33 "" forms_in_log
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif has_not "^ERROR  *path-qualified wikilinks: 1 "; then bad "the path-qualified link has to be reported"
elif has_not "^ERROR  *legacy markdown links to .md: 1 "; then bad "the Markdown link has to be reported"
else ok "$CASE"; fi

# The split falls after ".md", so a source with another extension stays glued
# to the next one and the piece starts with the exempt folder.
CASE="a non-.md source in a plan cannot hide an ordinary one"
run 2026-W33 "$(printf 'Glued\t2\tAI/plans/board.canvas, notes/real.md')"
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif has_not "not in baseline: Glued"; then bad "the link from notes/real.md has to be checked"
else ok "$CASE"; fi

# The real CLI exits 0 on an error, so the exit-code WARN never fires and this
# line is the only trace of a list that was never read.
CASE="a CLI error line in place of the list still gates"
run 2026-W33 "raw:Error: Vault not found."
if   [ "$RC" -ne 1 ]; then bad "an unread list must not pass for a clean one, got $RC"
elif has_not "^ERROR  *unresolved link not in baseline: Error: Vault not found"; then bad "the CLI's error has to be shown as an ERROR"
else ok "$CASE"; fi

# A plan quotes a link to show its shape, not because the stub is wanted.
CASE="a link from a plan does not make a stub wanted"
run 2026-W33 "" stub_linked_from_plan
if   [ "$RC" -ne 0 ]; then bad "expected exit 0, got $RC"
elif has "stub note with inbound links"; then bad "only a link from a plan points at Stub.md"
else ok "$CASE"; fi

# The control: the same link from an ordinary note still warns.
CASE="a link from an ordinary note still flags a stub"
run 2026-W33 "" stub_linked_from_note
if   has_not "^WARN  *stub note with inbound links: ./Stub.md"; then bad "the stub has to be reported"
else ok "$CASE"; fi

# --- names Windows cannot hold ----------------------------------------------
# The vault syncs to Windows, and a name Windows refuses breaks the sync for
# that file. Every file and folder counts, dot-folders too, .git alone aside.

note_at() {
  mkdir -p "$SB/vault/$(dirname -- "$1")"
  printf '# Note\n\nlinks to [[One]]\n' > "$SB/vault/$1"
}

name_with_a_colon() { note_at 'Git: Cheat Sheet.md'; }

# The other seven, one note each, and one folder.
names_with_each_character() {
  local c
  for c in '<' '>' '"' "\\" '|' '?' '*'; do note_at "Note ${c} here.md"; done
  note_at 'Draft|old/Inside.md'
}

# A newline and a tab: the report must stay one line per name.
names_with_control_characters() {
  note_at $'Line\nbreak.md'
  note_at $'Tab\there.md'
}

names_ending_in_a_space_or_a_dot() {
  note_at 'Folder /Inside.md'
  note_at 'Trailing.md '
  note_at 'Version 1./Inside.md'
  note_at 'Ends in a dot.'
}

reserved_device_names() {
  note_at 'con.md'
  note_at 'AUX'
  note_at 'Lpt9.tar.gz'
  mkdir -p "$SB/vault/.obsidian/nul"
}

# Names that look close and are fine: an en dash and umlauts, device names
# with a suffix, a dot inside. Bad names under .git are git's own business.
names_windows_accepts() {
  note_at 'Git – Cheat Sheet.md'
  note_at 'Übungen für die Prüfung – Größe.md'
  note_at 'CONSOLE.md'
  note_at 'COM10.md'
  note_at 'COM0.md'
  note_at 'v1.2 notes.md'
  note_at '.obsidian/plugins/a.b/main.js'
  mkdir -p "$SB/vault/.git/refs/heads/a:b" "$SB/vault/sub/.git/con"
  : > "$SB/vault/.git/refs/heads/a:b/x "
}

windows_errors() { printf '%s\n' "$OUT" | grep -c '^ERROR  *name Windows cannot hold: '; }
has_f() { printf '%s\n' "$OUT" | grep -qF -- "$1"; }

CASE="a colon in a note name is an ERROR that names the note and how to rename it"
run 2026-W33 "" name_with_a_colon
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif ! has_f "ERROR  name Windows cannot hold: 'Git: Cheat Sheet.md' (holds ':'); rename a note with obsidian rename, never with mv"; then bad "the note, the character and the way to rename it have to be named"
elif [ "$(windows_errors)" -ne 1 ]; then bad "expected one such ERROR, got $(windows_errors)"
elif ! has_f "1 error(s)"; then bad "the name has to count as one error"
else ok "$CASE"; fi

CASE="each of < > \" \\ | ? * is an ERROR, in a file or a folder name"
run 2026-W33 "" names_with_each_character
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif [ "$(windows_errors)" -ne 8 ]; then bad "expected 8 such ERRORs, got $(windows_errors)"
elif ! has_f "'Note \\ here.md' (holds '\\')"; then bad "the backslash has to be named"
elif ! has_f "'Note \" here.md' (holds '\"')"; then bad "the quote has to be named"
elif ! has_f "'Draft|old' (holds '|')"; then bad "the folder has to be named"
elif has_f "'Draft|old/Inside.md'"; then bad "only the folder is at fault, not the note inside it"
else ok "$CASE"; fi

CASE="a control character is an ERROR, shown escaped on one line"
run 2026-W33 "" names_with_control_characters
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif [ "$(windows_errors)" -ne 2 ]; then bad "expected 2 such ERRORs, got $(windows_errors)"
elif ! has_f "'Line\\x0abreak.md' (holds a control character)"; then bad "the newline has to be shown as \\x0a"
elif ! has_f "'Tab\\x09here.md' (holds a control character)"; then bad "the tab has to be shown as \\x09"
else ok "$CASE"; fi

CASE="a name that ends in a space or a dot is an ERROR"
run 2026-W33 "" names_ending_in_a_space_or_a_dot
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif [ "$(windows_errors)" -ne 4 ]; then bad "expected 4 such ERRORs, got $(windows_errors)"
elif ! has_f "'Folder ' (ends in a space)"; then bad "the folder has to be named"
elif ! has_f "'Trailing.md ' (ends in a space)"; then bad "the file has to be named"
elif ! has_f "'Version 1.' (ends in a dot)"; then bad "the folder has to be named"
elif ! has_f "'Ends in a dot.' (ends in a dot)"; then bad "the file has to be named"
else ok "$CASE"; fi

CASE="a reserved device name is an ERROR, in any case, with or without an extension"
run 2026-W33 "" reserved_device_names
if   [ "$RC" -ne 1 ]; then bad "expected exit 1, got $RC"
elif [ "$(windows_errors)" -ne 4 ]; then bad "expected 4 such ERRORs, got $(windows_errors)"
elif ! has_f "'con.md' (is the device name CON)"; then bad "con.md has to be named"
elif ! has_f "'AUX' (is the device name AUX)"; then bad "AUX has to be named"
elif ! has_f "'Lpt9.tar.gz' (is the device name LPT9)"; then bad "Lpt9.tar.gz has to be named"
elif ! has_f "'.obsidian/nul' (is the device name NUL)"; then bad "a dot-folder syncs too"
else ok "$CASE"; fi

CASE="an en dash, umlauts and names close to a device name pass, and .git is not read"
run 2026-W33 "" names_windows_accepts
if   [ "$RC" -ne 0 ]; then bad "expected exit 0, got $RC"
elif has "Windows cannot hold"; then bad "none of these names is refused by Windows"
else ok "$CASE"; fi

# --- where the vault and the baseline come from -----------------------------
# Nothing is built in: VAULT_DIR, else the skill value vault.root; and
# VAULT_CHECK_BASELINE, else ravnix/vault-check.baseline under
# XDG_CONFIG_HOME (or ~/.config). bare runs the script with only the variables
# it is given; @SB@ in an argument stands for the sandbox.
bare() {
  make_sandbox
  mkdir -p "$SB/xdg/ravnix" "$SB/home"
  printf '{"vault":{"root":"%s"}}\n' "$SB/vault" > "$SB/skill-values.json"
  printf '{"vault":{"root":"%s"}}\n' "$SB/nowhere" > "$SB/dead-values.json"
  cp "$SB/skill-values.json" "$SB/xdg/ravnix/skill-values.json"
  cp "$SB/vault-check.baseline" "$SB/xdg/ravnix/vault-check.baseline"
  OUT=$(env -i PATH="$SB/bin" STUB_PATH="$SB/bin" REAL_DATE="$REAL_DATE" HOME="$SB/home" \
        STUB_VAULT="$SB/vault" STUB_WEEK=2026-W33 STUB_UNRESOLVED="" \
        VAULT_CHECK_BASELINE="$SB/vault-check.baseline" \
        "${@//@SB@/$SB}" "$BASH_BIN" "$SCRIPT" 2>&1)
  RC=$?
  rm -rf "$SB"
}

CASE="VAULT_DIR names the vault"
bare VAULT_DIR=@SB@/vault
if   [ "$RC" -ne 0 ];          then bad "expected exit 0, got $RC"
elif has_not "^SUMMARY 0 error"; then bad "the run has to reach the end"
else ok "$CASE"; fi

CASE="without VAULT_DIR the skill value vault.root names it"
bare RAVNIX_SKILL_VALUES=@SB@/skill-values.json
if   [ "$RC" -ne 0 ];          then bad "expected exit 0, got $RC"
elif has_not "^SUMMARY 0 error"; then bad "the run has to reach the end"
else ok "$CASE"; fi

CASE="VAULT_DIR wins over the skill value"
bare VAULT_DIR=@SB@/vault RAVNIX_SKILL_VALUES=@SB@/dead-values.json
if   [ "$RC" -ne 0 ];          then bad "expected exit 0, got $RC"
elif has "no vault at";        then bad "the skill value was used although VAULT_DIR was set"
else ok "$CASE"; fi

CASE="without RAVNIX_SKILL_VALUES the file under XDG_CONFIG_HOME is read"
bare XDG_CONFIG_HOME=@SB@/xdg
if   [ "$RC" -ne 0 ];          then bad "expected exit 0, got $RC"
elif has_not "^SUMMARY 0 error"; then bad "the run has to reach the end"
else ok "$CASE"; fi

CASE="no vault is set anywhere: exit 2, and both settings are named"
bare
if   [ "$RC" -ne 2 ];          then bad "expected exit 2, got $RC"
elif has_not "VAULT_DIR";      then bad "the message has to name VAULT_DIR"
elif has_not "vault.root";     then bad "the message has to name the skill value"
else ok "$CASE"; fi

CASE="a skill value that is no vault path is no vault"
bare RAVNIX_SKILL_VALUES=@SB@/dead-values.json
if   [ "$RC" -ne 2 ];          then bad "expected exit 2, got $RC"
elif has_not "no vault at";    then bad "the missing directory has to be named"
else ok "$CASE"; fi

CASE="a VAULT_DIR that does not exist: exit 2"
bare VAULT_DIR=@SB@/nowhere
if   [ "$RC" -ne 2 ];          then bad "expected exit 2, got $RC"
elif has_not "no vault at";    then bad "the missing directory has to be named"
else ok "$CASE"; fi

CASE="without VAULT_CHECK_BASELINE the baseline under XDG_CONFIG_HOME is read"
bare VAULT_DIR=@SB@/vault VAULT_CHECK_BASELINE= XDG_CONFIG_HOME=@SB@/xdg
if   has "baseline missing"; then bad "the baseline in XDG_CONFIG_HOME was not found"
elif [ "$RC" -ne 0 ];        then bad "expected exit 0, got $RC"
else ok "$CASE"; fi

CASE="with no baseline anywhere the WARN names the path that was looked at"
bare VAULT_DIR=@SB@/vault VAULT_CHECK_BASELINE= XDG_CONFIG_HOME=@SB@/nowhere
if   has_not "^WARN  *baseline missing: .*/nowhere/ravnix/vault-check.baseline"; then bad "the missing baseline has to be named with its path"
else ok "$CASE"; fi

# --- bases that filter on the note showing them ------------------------------
# base:query has no note to show a base in, so a filter on this.file matches
# nothing from the command line, and zero rows says nothing about the base.

base_with() {
  mkdir -p "$SB/vault"
  printf 'filters:\n  and:\n    - %s\n' "$2" > "$SB/vault/$1"
}

hub_base()        { base_with Members.base 'list(project).contains(this.file)'; }
plain_base()      { base_with Stale.base 'status == "stale"'; }
broken_hub_base() { base_with Broken.base 'file.inFolder(this.file.folder)'; }

CASE="a base that filters on this.file may return zero rows"
run 2026-W33 "" hub_base
if   has "base returns zero rows"; then bad "the hub base must not be reported"
else ok "$CASE"; fi

CASE="any other base with zero rows is still reported"
run 2026-W33 "" plain_base
if   has_not "^WARN  *base returns zero rows: ./Stale.base"; then bad "the empty base has to be named"
else ok "$CASE"; fi

accepted_empty_base() { plain_base; echo 'empty-base Stale.base' >> "$SB/vault-check.baseline"; }
accepted_broken_base() {
  broken_hub_base; echo 'empty-base Broken.base' >> "$SB/vault-check.baseline"
}

CASE="a base the baseline accepts as empty is not reported"
run 2026-W33 "" accepted_empty_base
if   has "base returns zero rows"; then bad "the baseline accepts Stale.base as empty"
else ok "$CASE"; fi

CASE="a base the baseline accepts as empty is still reported when it breaks"
run 2026-W33 "" accepted_broken_base
if   has_not "^WARN  *base:query failed for ./Broken.base"; then bad "accepting zero rows must not hide an error"
else ok "$CASE"; fi

CASE="a broken base that filters on this.file is still reported"
run 2026-W33 "" broken_hub_base
if   has_not "^WARN  *base:query failed for ./Broken.base"; then bad "the CLI's error has to be shown"
else ok "$CASE"; fi

# --- summary ---------------------------------------------------------------
echo
printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
exit 0
