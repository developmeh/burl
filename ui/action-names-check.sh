#!/usr/bin/env bash
# Verifies that every action name the UI *names as a string literal* is a
# key `App#build_actions` actually defines (#561).
#
# The failure this closes: a drawn control whose `action:` is a typo. The
# chip or the menu row draws, it is lit and hit-testable, the click does
# nothing useful, `crystal build --no-codegen` exits 0, and every render
# scenario stays green on its rules -- because no scenario clicks it and
# nothing anywhere reads the two sides together. It surfaced only
# because somebody grepped for their own action name and found `0`
# occurrences in `app_actions.cr` beside `1` in `app_search.cr`.
#
# Same shape as `help-keys-check.sh` (#242), `docs/adr/status-check.sh`
# (#234) and `docs/diagrams/manifest.sh` (#228), and the same shape as
# the render corpus before #205: a declaration that reports ok forever
# because the thing it declares is never crossed against the thing that
# would honour it.
#
# ## The reported severity was too mild, and the correction matters
#
# #561 describes the miss as "a silent no-op", reasoning that dispatch is
# a `Hash` lookup. It is not. Every dispatch site uses either
# `@actions[name]` -- `Hash#[]`, which **raises `KeyError`** -- or
# `@actions[name]?` behind an explicit `raise "... has no matching
# action"` (`#dispatch_context_menu_action` and six more like it).
# Measured, not read: a two-line Crystal program over a literal `Hash`
# prints `RAISES: Missing hash key: "missing"`.
#
# So a **lit** control naming a missing action does not do nothing; it
# takes the app down at the moment somebody clicks it. The one genuinely
# silent case is a **greyed** control, because `#resolve_search_find_row_click`
# spells it `@actions[name].call unless greyed` and never looks the name
# up at all.
#
# That makes this check more worth having rather than less. A crash is
# loud, but only for whoever clicks, only in that state, and only after
# shipping -- and the greyed case is loud to nobody ever.
#
# ## What it reads, and what it cannot
#
# Deliberately narrow, and the boundary is stated because a check that
# does not say what it skips gets trusted for the part it never read.
#
# It compares **string literals only**, on both sides, plus constants
# whose definition is a plain string literal (`FOO_ACTION = "foo"`),
# which it resolves. Both sides get the same treatment, so a constant
# used as a key and as a reference cancels out either way.
#
# It does NOT see a name a method builds -- `App.search_kind_action(kind)`
# in `#each_search_toggle_x` is the live example, and there is no honest
# way for a text read to enumerate `Search::Query::ALL_KINDS`. Those
# names are covered by the render corpus instead, which dispatches the
# kind toggles by name; this check is the half that corpus cannot be.
set -uo pipefail

cd "$(dirname "$0")" || exit 1
actions_cr="src/burl_ui/app_actions.cr"
# The key table's rows name actions too, and the table lives in the
# backend (plan 1501 slice 2m). The nix check copies the three files
# beside the script and points here at them.
keymap_dir="${BURL_KEYMAP_DIR:-../backend/src/burl}"
rc=0

# Refused rather than skipped: with the table missing, every row's action
# would go unread and the check would pass over nothing.
for f in "$actions_cr" "$keymap_dir/keymap.cr" "$keymap_dir/keymap_dialogs.cr"; do
  if [ ! -f "$f" ]; then
    echo "action-names-check: $f not found (run me from ui/ or by path)" >&2
    exit 1
  fi
done

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# --- constants whose value is a plain string literal ------------------
# `FOO_ACTION = "foo"` anywhere under src/. Written as `name<TAB>value`.
grep -rhoP '^\s*\K[A-Z_][A-Z0-9_]*(?=\s*=\s*"[a-z0-9-]+"\s*$)' src/ 2>/dev/null \
  | sort -u > "$work/const-names"
: > "$work/consts"
while read -r cname; do
  [ -z "$cname" ] && continue
  cval="$(grep -rhoP "^\s*${cname}\s*=\s*\"\K[a-z0-9-]+(?=\")" src/ 2>/dev/null | head -1)"
  [ -n "$cval" ] && printf '%s\t%s\n' "$cname" "$cval" >> "$work/consts"
done < "$work/const-names"

resolve() { # stdin: one name per line, possibly a CONSTANT -> stdout: literals
  awk -F'\t' 'NR==FNR{m[$1]=$2; next} {print ($0 in m) ? m[$0] : $0}' \
    "$work/consts" -
}

# --- side A: the keys `build_actions` defines -------------------------
# `build_actions` holds no literal of its own since the 2026-09-23
# split: it merges one table per surface (`editing_actions`,
# `mode_actions`, ... in `app_actions_*.cr`) with `actions.merge!(...)`
# and then registers the indexed families. Its own text is still read,
# to EOF, for any entry written there directly.
{
  awk '/private def build_actions/{f=1} f' "$actions_cr" > "$work/build-actions"
  cat "$work/build-actions"
  # Every table read below defines keys ONLY because something merges it
  # into `@actions`: `build_actions`' own `actions.merge!(...)` lines, or
  # `App#initialize`'s chain for a table beside its feature (#520 S3's
  # `import_pick_actions`). A table nothing merges is a table no dispatch
  # can reach, and reading it as defined would let exactly the typo this
  # check exists for pass. Each runs from its `def` to the first line
  # that is only `end` at the def's own indentation.
  for table in $(grep -oP '^\s*actions\.merge!\(\K[a-z_]+_actions(?=\)\s*$)' "$work/build-actions") \
               $(grep -oP '@actions = build_actions(\.merge!?\([a-z_]+_actions\))+' src/burl_ui/app.cr \
                 | grep -oP '\.merge!?\(\K[a-z_]+_actions(?=\))'); do
    file="$(grep -rlP "^\s*private def ${table} : Hash\(String, Proc\(Nil\)\)" src/burl_ui/ | head -1)"
    if [ -z "$file" ]; then
      echo "action-names-check: ${table} is merged into @actions and nothing under src/burl_ui defines it" >&2
      rc=1
      continue
    fi
    awk -v t="$table" '
      $0 ~ "private def " t " : Hash" { f=1; ind=match($0, /[^ ]/) - 1; next }
      f && $0 ~ "^ {" ind "}end$" { f=0 }
      f' "$file"
  done
} | grep -oP '^\s*\K("[a-z0-9-]+"|[A-Z_][A-Z0-9_]*)(?=\s*=>\s*->)' \
  | tr -d '"' | resolve | sort -u > "$work/defined"

# --- side B: every name the UI uses as an action ----------------------
#
# Read off a COMMENT-STRIPPED copy of the tree, which is not fussiness.
# The first run of this check failed on `A`, extracted from the prose
# `action: App ...` inside a comment: a grep over source counts
# mentions, and a comment naming an action reads exactly like a call
# site that names one. Stripping `#` lines is the narrowest fix that
# removes the whole class rather than that one word.
grep -rhv '^[[:space:]]*#' src/ --include='*.cr' > "$work/src.cr" 2>/dev/null
grep -hv '^[[:space:]]*#' "$keymap_dir"/keymap*.cr >> "$work/src.cr"
{
  # Direct dispatches, tolerant or not: @actions["x"] and @actions["x"]?
  grep -hoP '@actions\[\s*"\K[a-z0-9-]+(?=")' "$work/src.cr"
  # Menu-entry tables and anything else spelling `action: "x"`.
  grep -hoP '\baction:\s*"\K[a-z0-9-]+(?=")' "$work/src.cr"
  # Menu-entry tables naming a constant: `action: FOO_ACTION`. Only
  # constants this script actually resolved -- an unresolved one is a
  # name it cannot check, and reporting it as missing would be
  # reporting the limits of the extractor as a defect in the code.
  grep -hoP '\baction:\s*\K[A-Z_][A-Z0-9_]*' "$work/src.cr" \
    | grep -Fxf <(cut -f1 "$work/consts") || true
  # The search toggle walk's own tuples: `toggles << {"x", ...`.
  grep -hoP 'toggles\s*<<\s*\{\s*"\K[a-z0-9-]+(?=")' "$work/src.cr"
  # The keymap's rows: `row rows, c, 0, Key::Z, "undo", ...` (plan 1501
  # slices 2a and 2b). Rows named `editor-*` and `direct-*` call a method
  # directly and are not actions until slice 2c names them
  # (`Keys::Binding#direct?`), so they are left out here. The minted
  # `line-conflict-take:N` names do not match the pattern either.
  grep -hoP '^\s*row rows, [\w:]+, \d+, Key::\w+, "\K[a-z0-9-]+(?=")' "$work/src.cr" \
    | grep -vE '^(editor|direct)-' || true
} | resolve | sort -u > "$work/used"

# --- the verdict, off a FILE and never off a pipe ---------------------
# #247: `producer | grep -q` under `pipefail` can report failure BECAUSE
# it succeeded -- grep exits on the match, the producer takes SIGPIPE,
# and the 141 becomes the branch's answer. Every comparison here writes
# a file and every test reads that file's size.
comm -23 "$work/used" "$work/defined" > "$work/missing"

if [ -s "$work/missing" ]; then
  while read -r name; do
    [ -z "$name" ] && continue
    echo "action-names-check: $name is named as an action and no table merged into @actions defines it" >&2
    # Say where, so the message is a repair rather than a riddle.
    grep -rn "\"$name\"" src/ 2>/dev/null | head -3 | sed 's/^/    /' >&2
  done < "$work/missing"
  rc=1
fi

defined_n=$(wc -l < "$work/defined")
used_n=$(wc -l < "$work/used")
missing_n=$(wc -l < "$work/missing")

# A population that could not vary is a check that cannot fail, so the
# counts are printed on success as well: a run reporting `0 used` has
# stopped reading its own inputs and would pass forever.
echo "action-names-check: $used_n literal action name(s) used, $defined_n key(s) defined, $missing_n missing"
if [ "$used_n" -eq 0 ] || [ "$defined_n" -eq 0 ]; then
  echo "action-names-check: read nothing from one side -- the extractor has stopped matching" >&2
  rc=1
fi

exit "$rc"
