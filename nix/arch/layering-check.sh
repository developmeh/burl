#!/usr/bin/env bash
# `checks.burl-layering`: the layering rules #518 phase 0 names, over
# named-violation baselines rather than counts.
#
#   1. backend never requires ui or raylib
#   2. raylib-widgets never requires burl
#   3. no mcp tool section reaches into another section
#   4. raylib-compose names raylib only in its adapter (#571)
#   5. raylib-compose names no burl module (Open line 321)
#   6. burl-md names no burl, ui or raylib module (plan 308)
#   7. ui never asks for the guidance cascade (plan 281 item 133, #525)
#   8. burl-recipe names no burl, ui or raylib module (ADR-0064)
#   9. note_hashes is read by SQL only where named (BATCH-TREE)
#   10. a SAVEPOINT is opened only where named (BATCH-TREE)
#
# Rule 3 arrived with the `tools.cr` split, and it is the rule that makes
# that split a layering rather than a filing system: the eight sections
# are reopenings of one class, so nothing stops one of them calling
# another's private def, and nothing but this would notice.
#
# The rule on the backlog that is still deliberately absent is "burl_ui
# only via app.cr". All three readings of that sentence are false on this
# tree, and which rule was meant is a decision its author owns, not one a
# check should settle by picking the reading it can implement.
#
# Usage: bash layering-check.sh <repo-root>
#
# ## Which way each rule fails, because the three are not equally strong
#
# **Rule 1 fails safe.** Its producer is `crystal tool dependencies`,
# which resolves requires the way the compiler does, so it sees a require
# a grep would miss and it reports the *transitive* graph rather than one
# file's own lines. A backend file reaching a ui file through four hops
# is a violation here and would not be one to a lexical scan. What it
# cannot see is a require that exists only under a compile-time flag this
# invocation did not set.
#
# **Rule 2 fails confident, and that is the honest label.** raylib-widgets
# has eighteen source files under `src/raylib-widgets/` and no root file
# aggregating them, so there is no single entrypoint to hand the
# dependency tool. Its producer is a lexical scan of `require` lines.
# **A require inside a macro, or behind a conditional, is invisible to
# it**, so rule 2 can report green over a tree that violates it. That is
# the admission note 121 makes for the syntax importer, and phase 2 is
# what closes it. Rule 2's green is not as strong as rule 1's.
#
#
# **Rule 3 fails confident too, and for a third reason: it is lexical.**
# It reads the eight section files as text, so a name reached through a
# macro, or through a method whose definition it did not match, is
# invisible and it reports green over a tree that crosses. What it cannot
# do is go red on prose -- `layering-rules.sh` blanks string bodies and
# reads `#{...}` separately, and `arch-selftest.sh` carries a fixture for
# each half that only that half can pass. So a red here is always real
# and a green is weaker than it looks.
# ## The trap this check is built around, measured on this tree
#
# `crystal tool dependencies` **does not traverse `lib` for output unless
# `-i lib` is passed.** The default graph for the UI entrypoint is 111
# files with zero library entries; with `-i lib` it is 250 files of which
# 58 are backend, and `--verbose` names `lib/burl-backend/src/burl.cr` as
# filtered.
#
# So a layering rule over the default output is evaluated against a
# population **from which every cross-shard edge has already been
# removed**. It would pass forever, over a graph in which the violation
# it looks for cannot appear, and nothing about running it would say so.
# That is #528's shape, and it is why `-i lib` below is not a detail.
# `arch-selftest.sh` asserts the graph still contains shard entries
# for exactly this reason: if that instrument goes blind again, the
# assertion is what says so rather than a quiet green.
#
# The inverse trap has its guard in `arch-lib.sh`: the same tool exits 1
# on a missing shard and still prints a partial graph, so its status is
# read off a file and a non-zero exit is a refusal, never a smaller
# population.
set -uo pipefail

root="${1:?usage: layering-check.sh <repo-root>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./arch-lib.sh
. "$here/arch-lib.sh"
# shellcheck source=./layering-rules.sh
. "$here/layering-rules.sh"

: "${ARCH_STORE:="$here/store"}"
export ARCH_STORE
arch_init

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# --- rule 1: backend never requires ui or raylib -------------------------
#
# `-i lib` for the reason in the header. `-f flat` because the tree
# format indents by depth and the rule is about membership, not shape.
echo "rule: backend never requires ui or raylib"
(
  cd "$root/backend" || exit 2
  arch_capture "$work/backend-graph" "the backend's require graph" -- \
    crystal tool dependencies -i lib -f flat src/burl.cr
) || exit 2

arch_population "files in the backend's require graph" "$work/backend-graph"

# The instrument's own sensitivity, asserted rather than assumed. If the
# graph carries no `lib/` entry at all then the traversal has stopped
# reaching across shards, and every green this rule reports afterwards is
# worthless. Cheap, and it is the assertion #528 did not have.
if ! grep -q 'lib/' "$work/backend-graph"; then
  echo "layering-check: refusing -- the backend's require graph names no" \
    "shard at all, so the traversal is not crossing into lib and this rule" \
    "could not see a cross-shard require if one existed. Check that -i lib" \
    "is still passed and that the shards are present." >&2
  exit 2
fi

layering_rule1_violations "$work/backend-graph" "$work/rule1"
arch_rule "backend never requires ui or raylib" "$work/rule1"

# --- rule 2: raylib-widgets never requires burl --------------------------
echo "rule: raylib-widgets never requires burl"

# The population is the require statements themselves, not the ones
# naming burl. Over the latter this rule would run on an empty list every
# time it passed, which is the vacuity `arch-lib.sh` opens by refusing.
find "$root/raylib-widgets/src" -name '*.cr' -print0 |
  xargs -0 grep -Hn '^[[:space:]]*require[[:space:]]' >"$work/rw-requires" || true

arch_population "require statements in raylib-widgets/src" "$work/rw-requires"

layering_rule2_violations "$work/rw-requires" "$work/rule2" "$root"
arch_rule "raylib-widgets never requires burl" "$work/rule2"


# --- rule 3: no mcp tool section reaches into another section ------------
#
# #518 split `backend/src/burl/mcp/tools.cr` along its eight markers.
# The cut is worth nothing on its own -- eight files that reach into each
# other are one file with more entries in the build graph -- so this is
# the rule that makes it a layering rather than a filing system.
echo "rule: no mcp tool section reaches into another section"

mcp_root="$root/backend/src/burl/mcp"
grep -Hn '' "$mcp_root/tools.cr" "$mcp_root"/tools/*.cr "$mcp_root"/tools/*/*.cr \
  >"$work/mcp-lines" || true

arch_population "lines in the mcp tool sections" "$work/mcp-lines"

# The instrument's own standing, the same assertion rule 1 makes about
# `lib/` in its graph. The function and its argument live in
# `layering-rules.sh` so that `arch-selftest.sh` can drive them with
# fixtures -- including a MISSING directory, which is the shape a nix
# fileset produces and which no test aimed at the rule's finding can see.
#
# 11 since ADR-0052 added `tools/annotations.cr` (burl_annotation_list),
# a deliberate new section; Paul approved the count on 2026-10-06.
# 12 since plan 1009's TABLE-MCP added `tools/tables.cr` (burl_table_read,
# burl_table_set_cell, burl_table_add_row); Paul approved the count on
# 2026-10-31 (question prompt, relayed by burl-coordinator): "Raise to 12".
# 13 since BOARD-MCP added `tools/boards.cr` (burl_board_read,
# burl_board_move); Paul approved the count on 2026-10-31 (question
# prompt, relayed by burl-coordinator): "Raise to 13".
# 14 since PAGESTITCH (plan 409) gave `burl_note_read` and its page
# cursor `tools/note_read.cr`, which no other section uses; Paul approved
# the count on 2026-10-31 (question prompt, relayed by burl-coordinator):
# "Raise to 14: note_read.cr".
# 15 since plan 430 slice 0 added `tools/verbs.cr`, the verb registry's
# adapter (each verb's tool, and burl_verb_search); Paul approved the
# count on 2026-11-18 (question prompt, relayed by burl-coordinator):
# "Raise to 15".
# 16 since plan 284's vocabulary offset moved burl_search_vocabulary out of
# `tools/reads.cr` into `tools/vocabulary.cr`, so reads.cr stays under
# burl-shape's 500 non-comment lines rather than raising that baseline.
# Paul approved it on 2026-11-22 (question prompt on plan 284: "Raise the
# section pin to 16 for tools/vocabulary.cr, as built").
# 17 since plan 430 added `tools/recipe_run.cr`, the tools `--recipes` turns
# on; its own folder `tools/recipe_run/` is the same section.
layering_rule3_standing "$mcp_root/tools" "$work/mcp-lines" 17 || exit 2


layering_rule3_violations "$work/mcp-lines" "$work/rule3" "$root"
arch_rule "no mcp tool section reaches into another section" "$work/rule3"


# --- rule 4: raylib-compose names raylib only in its adapter -------------
#
# #571: "no raylib type is named in the shard outside its renderer
# adapter". The population is every line of the shard's source, the
# adapter included, because the adapter is this rule's presence control
# (`layering_rule4_standing`).
echo "rule: raylib-compose names raylib only in its adapter"

find "$root/raylib-compose/src" -name '*.cr' -print0 |
  xargs -0 grep -Hn '' >"$work/rc-lines" || true

arch_population "lines in raylib-compose/src" "$work/rc-lines"
layering_rule4_standing "$work/rc-lines" "$root" || exit 2

layering_rule4_violations "$work/rc-lines" "$work/rule4" "$root"
arch_rule "raylib-compose names raylib only in its adapter" "$work/rule4"

# --- rule 5: raylib-compose names no burl module (Open line 321) ---------
#
# The same population as rule 4. The kit names no burl legitimately, so
# the standing check supplies its own presence; see
# `layering_rule5_standing`.
echo "rule: raylib-compose names no burl module"

layering_rule5_standing "$work" || exit 2

layering_rule5_violations "$work/rc-lines" "$work/rule5" "$root"
arch_rule "raylib-compose names no burl module" "$work/rule5"

# --- rule 6: burl-md names no burl, ui or raylib module (plan 308) -------
#
# The reverse of rule 1 for backend's one grammar dependency. burl-md
# names none of it legitimately, so the standing check supplies its own
# presence; see `layering_rule6_standing`.
echo "rule: burl-md names no burl, ui or raylib module"

find "$root/burl-md/src" -name '*.cr' -print0 |
  xargs -0 grep -Hn '' >"$work/md-lines" || true

arch_population "lines in burl-md/src" "$work/md-lines"
layering_rule6_standing "$work" || exit 2

layering_rule6_violations "$work/md-lines" "$work/rule6" "$root"
arch_rule "burl-md names no burl, ui or raylib module" "$work/rule6"

# --- rule 7: ui never asks for the guidance cascade (plan 281, 133) ------
#
# Paul, 2026-09-23 (#525): "the MCP sees the cascade but the user does
# not". app.cr and app_guidance.cr say that holds because ui/ never calls
# `Guidance#cascade`; this is what checks it. ui/src names neither arm
# legitimately, so the standing check supplies its own presence; see
# `layering_rule7_standing`.
echo "rule: ui never asks for the guidance cascade"

find "$root/ui/src" -name '*.cr' -print0 |
  xargs -0 grep -Hn '' >"$work/ui-lines" || true

arch_population "lines in ui/src" "$work/ui-lines"
layering_rule7_standing "$work" || exit 2

layering_rule7_violations "$work/ui-lines" "$work/rule7" "$root"
arch_rule "ui never asks for the guidance cascade" "$work/rule7"

# --- rule 8: burl-recipe names no burl, ui or raylib module (ADR-0064) --
#
# Rule 6 for the recipe language: the backend uses burl-recipe, and
# burl-recipe reaches the notebook only through the host interface the
# backend implements. Its requires of itself and of burl-md are allowed;
# see `layering_rule8_violations`.
echo "rule: burl-recipe names no burl, ui or raylib module"

find "$root/burl-recipe/src" -name '*.cr' -print0 |
  xargs -0 grep -Hn '' >"$work/recipe-lines" || true

arch_population "lines in burl-recipe/src" "$work/recipe-lines"
layering_rule8_standing "$work" || exit 2

layering_rule8_violations "$work/recipe-lines" "$work/rule8" "$root"
arch_rule "burl-recipe names no burl, ui or raylib module" "$work/rule8"

# --- rule 9: note_hashes is read by SQL only where named (BATCH-TREE) ------
#
# See `layering_rule9_violations`.
echo "rule: note_hashes is read by SQL only where named"

find "$root/backend/src" -name '*.cr' -print0 |
  xargs -0 grep -Hn '' >"$work/backend-lines" || true

arch_population "lines in backend/src" "$work/backend-lines"
layering_rule9_violations "$work/backend-lines" "$work/rule9" "$root"
arch_rule "note_hashes is read by SQL only where named" "$work/rule9"

# --- rule 10: a SAVEPOINT is opened only where named (BATCH-TREE) ----------
#
# See `layering_rule10_violations`.
echo "rule: a SAVEPOINT is opened only where named"
layering_rule10_violations "$work/backend-lines" "$work/rule10" "$root"
arch_rule "a SAVEPOINT is opened only where named" "$work/rule10"

exit "$arch_rc"
