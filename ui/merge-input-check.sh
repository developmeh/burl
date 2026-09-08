#!/usr/bin/env bash
# Verifies that the merge editor's Resolution pane is still *wired* to a
# keyboard (#455).
#
# The failure this closes is the one the ticket is: `Resolution::Edited`
# is a designed outcome all the way down -- the middle pane is a
# `TextEditor`, `#merge_editor_confirm!` sends its text, and `Conflicts`
# refuses the resolution without it -- and **nothing typed into it**,
# because no `GetCharPressed` drain ran in that mode. So `Edited` could
# only ever carry the `Diff3` seed the pane was opened with, and every
# gate the project has passed it: the code compiles, the specs pass, and
# the goldens photograph a pane that looks exactly like one that works.
#
# ## Why this is a text check and not a spec
#
# **The constraint is the spec derivation's, not the class's, and the
# difference cost this ticket a red check.** `Burl::UI::App` really can
# be constructed headless -- `ui.cr` builds it before
# `Raylib.init_window` and it only reads the default font, measured in
# `nix develop .#ui`. What cannot happen is a spec *requiring* it:
# `checks.burl-ui-spec`'s buildPhase is `vendorShardsHeadless`, which
# vendors backend, raylib-widgets, todotxt, db, sqlite3, cmark and
# clay-cr and deliberately **not raylib-cr** (#280 -- "the same list
# minus raylib-cr because neither links any raylib", and "the split is
# the fix rather than the tidying"). Its source filter is all of
# `spec/` minus `spec/render/`, so there is no exclusion to hide behind:
# a spec file that reaches `app.cr` fails to compile and takes the whole
# check down with it. `ui/spec/fonts_spec.cr`'s header records exactly
# that happening once already (#272), which is what makes this the
# second sighting rather than the first.
#
# So the dev shell answers "can an App be built" and the derivation
# answers "can a spec ask for one", and only the second question is the
# one that decides whether a guard exists. Re-deriving the first in the
# wrong environment gives a true answer to a different question.
#
# All five wirings below are `App` methods, so no `ui/spec` file can
# reach any of them.
#
# Nor can a render scenario. `BURL_UI_SCRIPT` dispatches into
# `App#build_actions` and never touches raylib's keyboard pipeline, so a
# scripted step cannot distinguish a pane that takes text from one that
# does not -- both photograph identically. **That is not incidental; it
# is why the gap survived from #215 to #455.**
#
# What is left is the same fallback `help-keys-check.sh` (#242) and
# `gl-primitive-check.sh` (#349) already are, and their headers carry the
# argument: the property is readable off the text, the dispatch is an
# `elsif` chain rather than a table, and reshaping it into one to make
# this assertable would be a much larger change than the bug. Read both
# sides as text and fail naming what drifted.
#
#
# One drift already caught, within the hour and by this script rather
# than by review: `#455`'s own fix pushed `#update_merge_editor` one
# point over `Metrics/CyclomaticComplexity`, the keyboard moved into
# `#merge_editor_keys`, and this check went red on the *name* it was
# asserting against. That is the failure mode a method-scoped assertion
# is supposed to have -- loud, and pointing at the line that moved --
# rather than a file-wide `grep` that would have stayed green through a
# refactor and also through a deletion.
# It was checked against a case that produces a presence, which is the
# rule this repo pays for whenever a probe's finding is an absence: run
# against `app_merge_editor.cr` and `app_text_field.cr` as they stood at
# d498d8d -- the commit before #455 -- every one of the five assertions
# below fails. A check that cannot fail is #205's bug, one directory
# over.
set -uo pipefail

editor_cr="${1:-src/burl_ui/app_merge_editor.cr}"
field_cr="${2:-src/burl_ui/app_text_field.cr}"
rc=0

# One method's body, by name. The terminator is a six-space `end`, which
# is the indentation every method in these two reopened classes sits at;
# `___END___` is printed when it is actually found, so a method that
# moved or was reindented fails loudly here rather than running to EOF
# and matching something further down the file.
block_of() {
  awk -v pat="$2" '
    !started && index($0, pat) { started = 1; next }
    started && $0 == "      end" { print "___END___"; exit 0 }
    started { print }
  ' "$1"
}

require_in() { # human name, file, def pattern, needle, why
  local label="$1" file="$2" pat="$3" needle="$4" why="$5" body
  body="$(block_of "$file" "$pat")"
  if ! printf '%s' "$body" | grep -q '___END___'; then
    echo "merge-input-check: could not find or delimit '$pat' in $file" >&2
    echo "  (it moved, was renamed, or the six-space 'end' terminator no longer applies)" >&2
    rc=1
    return
  fi
  if ! printf '%s' "$body" | grep -q -- "$needle"; then
    echo "merge-input-check: $label" >&2
    echo "  $file: '$pat' no longer contains $needle" >&2
    echo "  $why" >&2
    rc=1
  fi
}

require_in "the Resolution pane takes no typed characters" \
  "$editor_cr" "def merge_editor_keys" "get_char_pressed" \
  "Without this drain Resolution::Edited can only ever carry the Diff3 seed the pane was opened with, which makes it a third label on the same content rather than a third option. This is #455 itself."

require_in "characters typed over the conflict queue leak into the pane" \
  "$editor_cr" "def open_merge_editor!" "get_char_pressed" \
  "raylib holds typed characters until someone reads them and Mode::Conflicts never does, so without this discard drain a letter pressed over the queue lands in the Resolution pane on its first frame. #open_find! carries the same argument for the same bug."

for verb in copy_to_clipboard! cut_to_clipboard! select_all_in_focus!; do
  require_in "Ctrl+C / Ctrl+X / Ctrl+A do nothing in the merge editor" \
    "$field_cr" "def $verb" "Mode::MergeEditor" \
    "Without this arm the verb falls through to focused_field, which is nil in that mode, and the chord silently does nothing."
done

if [ "$rc" -eq 0 ]; then
  echo "ok: the merge editor's Resolution pane is still wired to a keyboard"
fi
exit "$rc"
