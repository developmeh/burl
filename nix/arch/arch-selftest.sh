#!/usr/bin/env bash
# `checks.burl-arch-selftest`: the phase-0 architecture checks run against
# inputs whose answers are known, in both directions (#518 item 4).
#
# **This file is the reason the other two are allowed to exist.** #518's
# fourth A item asks that every phase-0 check be run red on a mutated
# copy before it is wired, and that its header say which way it fails
# confident. #528 is what that line bought elsewhere: two checks whose
# interesting branch had never executed with a subject in it, in a test
# or in a real run, and a selftest whose fixture writer made the case
# unconstructible.
#
# So the fixtures here are written to **make the failing case
# constructible**, which is the property #528's selftest lacked. Each
# rule is driven twice: once over input that must produce a violation,
# and once over input where the correct answer is silence. A rule that
# only ever sees its own tree has been shown nothing.
#
# The three refusals are asserted too, because each is a way a check can
# be unable to fail and none of them is visible from a green run:
# an empty population, a producer that exited non-zero, and a frozen rule
# with no baseline.
#
# Usage: bash arch-selftest.sh
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./layering-rules.sh
. "$here/layering-rules.sh"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

failures=0
checked=0

# `expect <want-lines> <name> -- <fn> <args...>`: run a rule function and
# assert how many violations it produced.
expect() {
  local want="$1" name="$2"
  shift 2
  [ "$1" = "--" ] && shift

  : >"$work/out"
  "$@" >/dev/null 2>&1
  local got
  got=$(wc -l <"$work/out")
  checked=$((checked + 1))

  if [ "$got" != "$want" ]; then
    echo "arch-selftest: FAIL -- $name: expected $want violation(s), got $got" >&2
    sed 's/^/    /' "$work/out" >&2
    failures=$((failures + 1))
  fi
}

# `expect_exit <want> <name> -- cmd...`
expect_exit() {
  local want="$1" name="$2"
  shift 2
  [ "$1" = "--" ] && shift

  "$@" >/dev/null 2>&1
  local got=$?
  checked=$((checked + 1))

  if [ "$got" != "$want" ]; then
    echo "arch-selftest: FAIL -- $name: expected exit $want, got $got" >&2
    failures=$((failures + 1))
  fi
}

# --- rule 1, both directions ---------------------------------------------
#
# A graph with neither layer in it. The correct answer is silence, and
# asserting it is what stops the two cases below from passing for the
# wrong reason -- a rule that fires on everything is as useless as one
# that fires on nothing.
cat >"$work/graph-clean" <<'EOF'
src/burl/version.cr
src/burl/notes.cr
lib/db/src/db.cr
lib/sqlite3/src/sqlite3.cr
EOF
expect 0 "rule 1 is silent on a graph that reaches neither layer" -- \
  layering_rule1_violations "$work/graph-clean" "$work/out"

cat >"$work/graph-ui" <<'EOF'
src/burl/version.cr
ui/src/burl_ui/layout.cr
EOF
expect 1 "rule 1 goes red on a graph reaching ui" -- \
  layering_rule1_violations "$work/graph-ui" "$work/out"

cat >"$work/graph-raylib" <<'EOF'
src/burl/version.cr
lib/raylib-cr/src/raylib-cr.cr
EOF
expect 1 "rule 1 goes red on a graph reaching raylib" -- \
  layering_rule1_violations "$work/graph-raylib" "$work/out"

# Both layers at once, so the count is not satisfied by a rule that stops
# at the first hit.
cat >"$work/graph-both" <<'EOF'
ui/src/burl_ui/layout.cr
lib/raylib-cr/src/raylib-cr.cr
EOF
expect 2 "rule 1 reports every violating file, not the first" -- \
  layering_rule1_violations "$work/graph-both" "$work/out"

# --- rule 2, both directions ---------------------------------------------
cat >"$work/req-clean" <<'EOF'
src/raylib-widgets/text_editor.cr:1:require "./word_boundary"
src/raylib-widgets/tree_view.cr:3:require "./scrollbar"
EOF
expect 0 "rule 2 is silent on requires that name no burl" -- \
  layering_rule2_violations "$work/req-clean" "$work/out"

# Arm A only: the shard named with no path after it. `burl/` and the
# other neighbours the first version of this rule carried would not
# catch this one, which is what makes it a test OF arm A rather than
# a test that happens to pass while arm A exists.
cat >"$work/req-shard" <<'EOF'
src/raylib-widgets/tree_view.cr:2:require "burl-backend"
EOF
expect 1 "rule 2 arm A: goes red on the backend shard named bare" -- \
  layering_rule2_violations "$work/req-shard" "$work/out"

# Arm B only: a relative path into the backend tree, naming no shard.
cat >"$work/req-rel" <<'EOF'
src/raylib-widgets/tree_view.cr:2:require "../../backend/src/burl"
EOF
expect 1 "rule 2 arm B: goes red on a relative path into the backend" -- \
  layering_rule2_violations "$work/req-rel" "$work/out"

cat >"$work/req-lookalike" <<'EOF'
src/raylib-widgets/tree_view.cr:2:require "./burlap_widget"
EOF
expect 0 "rule 2 does not fire on a filename that merely looks like burl" -- \
  layering_rule2_violations "$work/req-lookalike" "$work/out"

# --- rule 4: raylib-compose names raylib only in its adapter (#571) ------
#
# `grep -Hn ''` over the shard's source. What varies is which file names
# raylib and how; each arm has a fixture only it can catch.
cat >"$work/rc-clean" <<'EOF2'
raylib-compose/src/raylib-compose/panel.cr:1:module RaylibCompose
raylib-compose/src/raylib-compose/panel.cr:2:  include RaylibCompose::Panel
raylib-compose/src/raylib-compose/panel.cr:3:  @scroll = RaylibWidgets::Scrollbar.new
raylib-compose/src/raylib-compose/raylib_adapter.cr:1:require "raylib-cr"
raylib-compose/src/raylib-compose/raylib_adapter.cr:2:    Raylib.draw_rectangle(0, 0, 1, 1, c)
EOF2
expect 0 "rule 4 is silent on the adapter and on names that merely start with Raylib" -- \
  layering_rule4_violations "$work/rc-clean" "$work/out"

cat >"$work/rc-ident" <<'EOF2'
raylib-compose/src/raylib-compose/panel.cr:9:    colour : Raylib::Color = x
EOF2
expect 1 "rule 4 arm A: goes red on a raylib type outside the adapter" -- \
  layering_rule4_violations "$work/rc-ident" "$work/out"

# Arm A's raygui alternative (#571 slice 2): the adapter calls
# `Raygui.button` now, and raygui outside it is the same leak.
cat >"$work/rc-raygui" <<'EOF2'
raylib-compose/src/raylib-compose/canvas.cr:9:    Raygui.button(bounds, label)
EOF2
expect 1 "rule 4 arm A: goes red on raygui outside the adapter" -- \
  layering_rule4_violations "$work/rc-raygui" "$work/out"

cat >"$work/rc-require" <<'EOF2'
raylib-compose/src/raylib-compose/canvas.cr:1:require "raylib-cr"
EOF2
expect 1 "rule 4 arm B: goes red on requiring raylib-cr outside the adapter" -- \
  layering_rule4_violations "$work/rc-require" "$work/out"

cat >"$work/rc-comment" <<'EOF2'
raylib-compose/src/raylib-compose/canvas.cr:4:  # `Raylib.draw_rectangle` is what the adapter calls
EOF2
expect 0 "rule 4 does not fire on a raylib name in a comment" -- \
  layering_rule4_violations "$work/rc-comment" "$work/out"

# The standing check, both ways: the clean fixture carries the adapter
# naming raylib, and a population without it must be refused.
checked=$((checked + 1))
if ! layering_rule4_standing "$work/rc-clean" >/dev/null 2>&1; then
  echo "arch-selftest: FAIL -- rule 4 refused a population whose adapter names raylib" >&2
  failures=$((failures + 1))
fi
checked=$((checked + 1))
if layering_rule4_standing "$work/rc-ident" >/dev/null 2>&1; then
  echo "arch-selftest: FAIL -- rule 4 stood on a population with no adapter in it" >&2
  failures=$((failures + 1))
fi

# An adapter that names only the shard's own module is not standing:
# `RaylibCompose` starts with `Raylib`, and a pattern loosened to match
# it would stand on a file that names no raylib type at all.
cat >"$work/rc-nameonly" <<'EOF2'
raylib-compose/src/raylib-compose/raylib_adapter.cr:1:module RaylibCompose
EOF2
checked=$((checked + 1))
if layering_rule4_standing "$work/rc-nameonly" >/dev/null 2>&1; then
  echo "arch-selftest: FAIL -- rule 4 stood on an adapter naming only RaylibCompose" >&2
  failures=$((failures + 1))
fi

# The support seat's two findings on 1307f63e, each a fixture that went
# red against that commit's rule.
#
# An interpolation is not a comment: the first version cut every line at
# its first `#`, which is where `#{` starts.
cat >"$work/rc-interp" <<'EOF2'
raylib-compose/src/raylib-compose/panel.cr:3:    raise "bad #{Raylib.get_mouse_x} here"
EOF2
expect 1 "rule 4 reads through a #{} interpolation rather than cutting at it" -- \
  layering_rule4_violations "$work/rc-interp" "$work/out"

# The adapter is exempt by its one path. The first version exempted any
# path containing `/raylib_adapter.cr:`.
cat >"$work/rc-misplaced" <<'EOF2'
raylib-compose/src/raylib-compose/widgets/raylib_adapter.cr:1:    x = Raylib::Color.new
EOF2
expect 1 "rule 4 exempts only the adapter's own path, not its basename" -- \
  layering_rule4_violations "$work/rc-misplaced" "$work/out"

checked=$((checked + 1))
if layering_rule4_standing "$work/rc-misplaced" >/dev/null 2>&1; then
  echo "arch-selftest: FAIL -- rule 4 stood on a raylib_adapter.cr that is not the adapter" >&2
  failures=$((failures + 1))
fi


# --- rule 5: raylib-compose names no burl module (Open line 321) ---------
#
# The same `grep -Hn ''` population as rule 4. Each arm has a fixture
# only it can catch, and the adapter is NOT exempt here.
cat >"$work/rb-clean" <<'EOF2'
raylib-compose/src/raylib-compose/panel.cr:1:module RaylibCompose
raylib-compose/src/raylib-compose/panel.cr:2:  @scroll = RaylibWidgets::Scrollbar.new
raylib-compose/src/raylib-compose/panel.cr:3:  @cloth = Burlap.new
raylib-compose/src/raylib-compose/raylib_adapter.cr:1:require "raylib-cr"
EOF2
expect 0 "rule 5 is silent on the kit's own names and on a word that merely starts with Burl" -- \
  layering_rule5_violations "$work/rb-clean" "$work/out"

# Arm A: a burl shard by name. Arm B cannot catch this -- it names no
# `Burl::` -- so this is a test OF arm A.
cat >"$work/rb-shard" <<'EOF2'
raylib-compose/src/raylib-compose/canvas.cr:1:require "burl-backend"
EOF2
expect 1 "rule 5 arm A: goes red on requiring a burl shard" -- \
  layering_rule5_violations "$work/rb-shard" "$work/out"

# Arm A: a relative path into burl-ui's source, naming no shard.
cat >"$work/rb-rel" <<'EOF2'
raylib-compose/src/raylib-compose/canvas.cr:1:require "../../../ui/src/burl_ui/fonts"
EOF2
expect 1 "rule 5 arm A: goes red on a relative path into burl's source" -- \
  layering_rule5_violations "$work/rb-rel" "$work/out"

# Arm B, and the reason the rule exists: inside burl-ui's program the kit
# can name `Burl::UI::Fonts` with no require and still compile. The
# adapter is where a face set would land (plan note 251 slice 3), so the
# fixture puts it there.
cat >"$work/rb-name" <<'EOF2'
raylib-compose/src/raylib-compose/raylib_adapter.cr:40:    Burl::UI::Fonts::TEXT_SPACING
EOF2
expect 1 "rule 5 arm B: goes red on the Burl namespace, in the adapter too" -- \
  layering_rule5_violations "$work/rb-name" "$work/out"

cat >"$work/rb-interp" <<'EOF2'
raylib-compose/src/raylib-compose/panel.cr:3:    raise "bad #{Burl.version} here"
EOF2
expect 1 "rule 5 reads through a #{} interpolation rather than cutting at it" -- \
  layering_rule5_violations "$work/rb-interp" "$work/out"

cat >"$work/rb-comment" <<'EOF2'
raylib-compose/src/raylib-compose/canvas.cr:4:  # burl answers this with `Burl::UI::App#kit_font`
EOF2
expect 0 "rule 5 does not fire on a burl name in a comment" -- \
  layering_rule5_violations "$work/rb-comment" "$work/out"

# The standing check has to stand in the environment it runs in.
expect_exit 0 "rule 5's canned presence lines match with this grep" -- \
  layering_rule5_standing "$work"
# --- rule 6: burl-md names no burl, ui or raylib module (plan 308) -------
#
# Rule 5's two arms plus one for drawing, over burl-md's own lines. Each
# arm has a fixture only it can catch.
cat >"$work/md-clean" <<'EOF2'
burl-md/src/burl-md.cr:1:require "./burl-md/doc"
burl-md/src/burl-md/doc.cr:1:require "cmark"
burl-md/src/burl-md/doc.cr:2:require "burl-md/question"
burl-md/src/burl-md/reader.cr:3:  kind = BurlMd::Kind::Single
burl-md/src/burl-md/reader.cr:4:  @cloth = Burlap.new
EOF2
expect 0 "rule 6 is silent on burl-md's own names, its own require, and a word that merely starts with Burl" -- \
  layering_rule6_violations "$work/md-clean" "$work/out"

# Arm A: a burl shard by name. Arms B and C cannot catch this.
cat >"$work/md-shard" <<'EOF2'
burl-md/src/burl-md/doc.cr:1:require "burl-backend"
EOF2
expect 1 "rule 6 arm A: goes red on requiring a burl shard" -- \
  layering_rule6_violations "$work/md-shard" "$work/out"

# Arm A: a relative path into backend's source, naming no shard.
cat >"$work/md-rel" <<'EOF2'
burl-md/src/burl-md/doc.cr:1:require "../../../backend/src/burl/blocks"
EOF2
expect 1 "rule 6 arm A: goes red on a relative path into burl's source" -- \
  layering_rule6_violations "$work/md-rel" "$work/out"

# Arm B: inside burl-mcp's program burl-md could name `Burl::Blocks`
# with no require and still compile.
cat >"$work/md-name" <<'EOF2'
burl-md/src/burl-md/reader.cr:30:      lines = Burl::Blocks.split(body)
EOF2
expect 1 "rule 6 arm B: goes red on the Burl namespace" -- \
  layering_rule6_violations "$work/md-name" "$work/out"

# Arm C, by require and by name: burl-md owns no drawing.
cat >"$work/md-raylib-req" <<'EOF2'
burl-md/src/burl-md/answer.cr:1:require "raylib-cr"
EOF2
expect 1 "rule 6 arm C: goes red on requiring raylib" -- \
  layering_rule6_violations "$work/md-raylib-req" "$work/out"

cat >"$work/md-raylib-name" <<'EOF2'
burl-md/src/burl-md/answer.cr:9:    @editor = RaylibWidgets::TextEditor.new
EOF2
expect 1 "rule 6 arm C: goes red on a raylib widget named with no require" -- \
  layering_rule6_violations "$work/md-raylib-name" "$work/out"

cat >"$work/md-comment" <<'EOF2'
burl-md/src/burl-md/answer.cr:4:  # burl writes this through `Burl::Notes#append_body`
EOF2
expect 0 "rule 6 does not fire on a burl name in a comment" -- \
  layering_rule6_violations "$work/md-comment" "$work/out"

# The standing check has to stand in the environment it runs in.
expect_exit 0 "rule 6's canned presence lines match with this grep" -- \
  layering_rule6_standing "$work"

# --- rule 8: burl-recipe names no burl, ui or raylib module (ADR-0064) --
#
# Rule 6's three arms through rule 8's allowance. The clean fixture holds
# a require of burl-recipe's own, which only rule 8 allows; the last
# fixture proves rule 6 itself still refuses it, so the allowance is
# rule 8's alone.
cat >"$work/rc8-clean" <<'EOF'
burl-recipe/src/burl-recipe.cr:1:require "burl-md"
burl-recipe/src/burl-recipe/ir.cr:1:require "burl-recipe/parser"
burl-recipe/src/burl-recipe/ir.cr:2:  refs = BurlMd::WikiLinks.extract(line)
burl-recipe/src/burl-recipe/ir.cr:3:  node = BurlRecipe::Step.new
EOF
expect 0 "rule 8 is silent on burl-recipe's own names and requires, and burl-md's" -- \
  layering_rule8_violations "$work/rc8-clean" "$work/out"

cat >"$work/rc8-shard" <<'EOF'
burl-recipe/src/burl-recipe/run.cr:1:require "burl-backend"
EOF
expect 1 "rule 8 arm A: goes red on requiring a burl shard" -- \
  layering_rule8_violations "$work/rc8-shard" "$work/out"

cat >"$work/rc8-rel" <<'EOF'
burl-recipe/src/burl-recipe/run.cr:1:require "../../../backend/src/burl/notes"
EOF
expect 1 "rule 8 arm A: goes red on a relative path into burl's source" -- \
  layering_rule8_violations "$work/rc8-rel" "$work/out"

cat >"$work/rc8-name" <<'EOF'
burl-recipe/src/burl-recipe/run.cr:9:      note = Burl::Notes.new(db)
EOF
expect 1 "rule 8 arm B: goes red on the Burl namespace" -- \
  layering_rule8_violations "$work/rc8-name" "$work/out"

cat >"$work/rc8-raylib" <<'EOF'
burl-recipe/src/burl-recipe/run.cr:1:require "raylib-cr"
EOF
expect 1 "rule 8 arm C: goes red on requiring raylib" -- \
  layering_rule8_violations "$work/rc8-raylib" "$work/out"

cat >"$work/rc8-comment" <<'EOF'
burl-recipe/src/burl-recipe/host.cr:4:  # the backend implements this over `Burl::Notes`
EOF
expect 0 "rule 8 does not fire on a burl name in a comment" -- \
  layering_rule8_violations "$work/rc8-comment" "$work/out"

cat >"$work/md-recipe-req" <<'EOF'
burl-md/src/burl-md/doc.cr:1:require "burl-recipe"
EOF
expect 1 "rule 6 still refuses burl-recipe: the allowance is rule 8's" -- \
  layering_rule6_violations "$work/md-recipe-req" "$work/out"

expect_exit 0 "rule 8's canned presence lines match with this grep" -- \
  layering_rule8_standing "$work"

# --- rule 9: note_hashes is read by SQL only where named (BATCH-TREE) ------
cat >"$work/r9-clean" <<'EOF'
backend/src/burl/note_log.cr:1:  FROM notes n LEFT JOIN note_hashes h ON h.note_id = n.id
backend/src/burl/note_log.cr:2:  "SELECT hash FROM note_hashes WHERE note_id = ?"
backend/src/burl/notes.cr:3:  # read FROM note_hashes elsewhere
backend/src/burl/migrate.cr:4:  SELECT 1 FROM note_hashes
EOF
expect 0 "rule 9 is silent on named reads, a comment and migrate.cr" -- \
  layering_rule9_violations "$work/r9-clean" "$work/out"

cat >"$work/r9-new" <<'EOF'
backend/src/burl/notes.cr:1:  SELECT hash FROM note_hashes
EOF
expect 1 "rule 9 goes red on a read in a file that names none" -- \
  layering_rule9_violations "$work/r9-new" "$work/out"

cat >"$work/r9-more" <<'EOF'
backend/src/burl/bell.cr:1:  SELECT hash FROM note_hashes
backend/src/burl/bell.cr:2:  JOIN note_hashes h ON 1
backend/src/burl/bell.cr:3:  JOIN note_hashes h ON 2
EOF
expect 1 "rule 9 goes red on one read more than named" -- \
  layering_rule9_violations "$work/r9-more" "$work/out"

# --- rule 10: a SAVEPOINT is opened only where named (BATCH-TREE) ----------
cat >"$work/r10-clean" <<'EOF'
backend/src/burl/notes.cr:1:  # a SAVEPOINT answer would go here
backend/src/burl/notes.cr:2:  conn.exec("RELEASE SAVEPOINT answer")
EOF
expect 0 "rule 10 is silent on a comment and a release" -- \
  layering_rule10_violations "$work/r10-clean" "$work/out"

cat >"$work/r10-open" <<'EOF'
backend/src/burl/import_reverse.cr:1:  conn.exec("SAVEPOINT answer")
EOF
expect 1 "rule 10 goes red on a savepoint no file is named for" -- \
  layering_rule10_violations "$work/r10-open" "$work/out"

# --- rule 7: ui never asks for the guidance cascade (plan 281, 133) ------
#
# Two arms, each with a fixture only it catches, and the silent cases
# the UI's own lines are full of: the word in comments, SQL's
# `ON DELETE CASCADE`, and names that merely start with it.
cat >"$work/ui-clean" <<'EOF2'
ui/src/burl_ui/app.cr:3151:      # data: `ui/` never calls `Guidance#cascade`, so it cannot show
ui/src/burl_ui/app_guidance.cr:12:    # carry the Cascade's verdict
ui/src/burl_ui/edit_controller.cr:9:  SQL = "DELETE FROM notes -- ON DELETE CASCADE"
ui/src/burl_ui/app.cr:40:  own = guidance.of(id).map(&.text)
ui/src/burl_ui/x.cr:1:  a.cascades; b.cascade_width; CascadeView.new; MyCascade.new
EOF2
expect 0 "rule 7 is silent on comments, SQL, own-guidance reads and look-alike names" -- \
  layering_rule7_violations "$work/ui-clean" "$work/out"

# Arm A: the call, plain and through `&.`. Arm B cannot catch these.
cat >"$work/ui-call" <<'EOF2'
ui/src/burl_ui/app_guidance.cr:791:        c = Burl::Guidance.new(@db.db).cascade(id)
EOF2
expect 1 "rule 7 arm A: goes red on a call to cascade" -- \
  layering_rule7_violations "$work/ui-call" "$work/out"

cat >"$work/ui-call-amp" <<'EOF2'
ui/src/burl_ui/app_guidance.cr:791:        texts = ids.map(&.cascade)
EOF2
expect 1 "rule 7 arm A: goes red on &.cascade" -- \
  layering_rule7_violations "$work/ui-call-amp" "$work/out"

# Arm B: the type held or built with no call in the UI's own lines.
cat >"$work/ui-type" <<'EOF2'
ui/src/burl_ui/app.cr:200:    @guidance_view : Burl::Guidance::Cascade? = nil
EOF2
expect 1 "rule 7 arm B: goes red on the Cascade type" -- \
  layering_rule7_violations "$work/ui-type" "$work/out"

# A call inside an interpolation is code, not a comment.
cat >"$work/ui-interp" <<'EOF2'
ui/src/burl_ui/app.cr:300:    label = "#{guidance.cascade(id).text}"
EOF2
expect 1 "rule 7 reads a call inside an interpolation" -- \
  layering_rule7_violations "$work/ui-interp" "$work/out"

expect_exit 0 "rule 7's canned presence lines match with this grep" -- \
  layering_rule7_standing "$work"

# --- rule 3: no MCP section reaches into another section (#518) ----------
#
# Every fixture below is `grep -Hn ''` output over the split files:
# `<path>:<line>:<text>`, with the source indentation kept, because that
# is what the def and constant patterns key off.
#
# The shared shape: `tasks.cr` defines `task_offset`, and what varies is
# how `reads.cr` names it.

mcp_defs() {
  cat <<'EOF'
backend/src/burl/mcp/tools/tasks.cr:10:      private def task_offset(args : JSON::Any) : Int32
backend/src/burl/mcp/tools/tasks.cr:11:        arg_i32?(args, "offset") || 0
backend/src/burl/mcp/tools/tasks.cr:12:      end
backend/src/burl/mcp/tools/shared.cr:20:      private def fetch(id : Int64) : Note
backend/src/burl/mcp/tools/shared.cr:21:        @notes.find(id)
backend/src/burl/mcp/tools/shared.cr:22:      end
backend/src/burl/mcp/tools.cr:30:      UNBOUNDED_DEPTH = -1
EOF
}

{ mcp_defs; cat <<'EOF'
backend/src/burl/mcp/tools/reads.cr:40:        note = fetch(id)
backend/src/burl/mcp/tools/reads.cr:41:        depth = UNBOUNDED_DEPTH
EOF
} >"$work/mcp-clean"
expect 0 "rule 3 is silent on a section naming only shared.cr and tools.cr" -- \
  layering_rule3_violations "$work/mcp-clean" "$work/out"

{ mcp_defs; cat <<'EOF'
backend/src/burl/mcp/tools/reads.cr:40:        offset = task_offset(args)
EOF
} >"$work/mcp-plain"
expect 1 "rule 3 goes red on a plain call into another section" -- \
  layering_rule3_violations "$work/mcp-plain" "$work/out"

# The interpolation half, on its own. A version of this rule that blanks
# string literals and stops there passes every other fixture here and
# fails only this one -- which is the whole reason it exists. The scan
# written first for #518 did exactly that and came back one def short.
{ mcp_defs; cat <<'EOF'
backend/src/burl/mcp/tools/reads.cr:40:        raise ToolFailure.new("offset #{task_offset(args)} is past the end")
EOF
} >"$work/mcp-interp"
expect 1 "rule 3 arm: a call that exists ONLY inside a #{} interpolation" -- \
  layering_rule3_violations "$work/mcp-interp" "$work/out"

# The blanking half, on its own, and it is the same name on the same
# kind of line. A rule that scans raw text without blanking prose passes
# every other fixture here and fails only this one.
{ mcp_defs; cat <<'EOF'
backend/src/burl/mcp/tools/reads.cr:40:        raise ToolFailure.new("call task_offset yourself, then search again")
EOF
} >"$work/mcp-prose"
expect 0 "rule 3 arm: the same name as PROSE inside a string is not a call" -- \
  layering_rule3_violations "$work/mcp-prose" "$work/out"

# A def line is not a use of itself: the section that defines a name may
# obviously write it down. Without this the rule would report every
# section as reaching into whichever section it is.
{ mcp_defs; cat <<'EOF'
backend/src/burl/mcp/tools/tasks.cr:50:      private def task_offset(args : JSON::Any) : Int32
EOF
} >"$work/mcp-own-def"
expect 0 "rule 3 does not read a def line as a call to itself" -- \
  layering_rule3_violations "$work/mcp-own-def" "$work/out"

{ mcp_defs; cat <<'EOF'
backend/src/burl/mcp/tools/reads.cr:40:        offset = task_offset(args)
backend/src/burl/mcp/tools/writes.cr:60:        offset = task_offset(args)
EOF
} >"$work/mcp-two"
expect 2 "rule 3 reports every crossing, not the first" -- \
  layering_rule3_violations "$work/mcp-two" "$work/out"

# A section's own folder is that section: its files and the section's file may
# name each other's defs, and the folder is held to the rule like any other.
mcp_folder() {
  mcp_defs
  cat <<'EOF'
backend/src/burl/mcp/tools/recipe_run/undo.cr:5:    class Tools
backend/src/burl/mcp/tools/recipe_run/undo.cr:10:      private def take_back(id : String) : String
backend/src/burl/mcp/tools/recipe_run/undo.cr:11:        id
backend/src/burl/mcp/tools/recipe_run/undo.cr:12:      end
backend/src/burl/mcp/tools/recipe_run/answer.cr:4:    class RecipeAnswer
backend/src/burl/mcp/tools/recipe_run/answer.cr:25:      def status_line(id : String) : String
backend/src/burl/mcp/tools/recipe_run/answer.cr:27:      end
EOF
}

{ mcp_folder; cat <<'EOF'
backend/src/burl/mcp/tools/recipe_run.cr:40:        take_back(id)
backend/src/burl/mcp/tools/recipe_run/answer.cr:41:        take_back(id)
EOF
} >"$work/mcp-folder-own"
expect 0 "rule 3 takes a section's folder for that section" -- \
  layering_rule3_violations "$work/mcp-folder-own" "$work/out"

{ mcp_folder; cat <<'EOF'
backend/src/burl/mcp/tools/recipe_run/answer.cr:40:        offset = task_offset(args)
EOF
} >"$work/mcp-folder-out"
expect 1 "rule 3 goes red on a reach out of a section's folder" -- \
  layering_rule3_violations "$work/mcp-folder-out" "$work/out"

{ mcp_folder; cat <<'EOF'
backend/src/burl/mcp/tools/reads.cr:40:        take_back(id)
EOF
} >"$work/mcp-folder-in"
expect 1 "rule 3 goes red on a reach into a section's folder" -- \
  layering_rule3_violations "$work/mcp-folder-in" "$work/out"

{ mcp_folder; cat <<'EOF'
backend/src/burl/mcp/tools/reads.cr:40:        line = status_line(id)
EOF
} >"$work/mcp-folder-helper"
expect 0 "rule 3 does not read a helper type's own def as a name others reach" -- \
  layering_rule3_violations "$work/mcp-folder-helper" "$work/out"

{ mcp_folder; cat <<'EOF'
backend/src/burl/mcp/tools/reads.cr:40:        answer = RecipeAnswer.new(id)
EOF
} >"$work/mcp-folder-type"
expect 1 "rule 3 goes red on a helper type of another section's folder" -- \
  layering_rule3_violations "$work/mcp-folder-type" "$work/out"


# --- rule 3's STANDING, which is the half no finding-fixture can see ----
#
# `layering_rule3_violations` returning nothing means the sections are
# clean **or** the sections are gone, and those are the same empty file.
# Every case above asks the first question; these ask the second.
#
# The missing-directory case is the one that matters in the sandbox: a
# fileset that stops carrying `tools/` must refuse, not pass.

mkdir -p "$work/sections"
i=1
while [ "$i" -le 8 ]; do : >"$work/sections/s$i.cr"; i=$((i + 1)); done
cat >"$work/stand-lines" <<'EOF'
backend/src/burl/mcp/tools/tasks.cr:10:      private def task_offset(args : JSON::Any) : Int32
EOF

expect_exit 0 "rule 3 standing: eight sections and a def is standing" -- \
  layering_rule3_standing "$work/sections" "$work/stand-lines" 8

rm -f "$work/sections/s8.cr"
expect_exit 2 "rule 3 standing: seven sections refuses" -- \
  layering_rule3_standing "$work/sections" "$work/stand-lines" 8

: >"$work/sections/s8.cr"
: >"$work/sections/s9.cr"
expect_exit 2 "rule 3 standing: nine sections refuses -- a section added by accident" -- \
  layering_rule3_standing "$work/sections" "$work/stand-lines" 8
rm -f "$work/sections/s9.cr"

# The sandbox shape. `find` on a path that is not there prints nothing
# and exits non-zero, so without the guard this reads as zero sections
# and the rule would go on to report a clean green over no files at all.
expect_exit 2 "rule 3 standing: a MISSING sections directory refuses, it does not pass" -- \
  layering_rule3_standing "$work/no-such-dir" "$work/stand-lines" 8

# Eight files present and not one of them carrying a def: the symbol
# table is empty, so no name can resolve and no crossing can be found.
cat >"$work/stand-nodefs" <<'EOF'
backend/src/burl/mcp/tools/tasks.cr:10:        offset = task_offset(args)
EOF
expect_exit 2 "rule 3 standing: sections with no def lines refuses" -- \
  layering_rule3_standing "$work/sections" "$work/stand-nodefs" 8

# --- the three refusals --------------------------------------------------
#
# Each is asserted through a throwaway script that sources the library,
# because each must exit rather than return -- a refusal that a caller
# can ignore is a warning, and #205's whole point is that it must not be.
export ARCH_STORE="$work/store"

cat >"$work/empty.sh" <<'EOF'
set -uo pipefail
. "$LIB/arch-lib.sh"
arch_init
: >"$WORK/nothing"
arch_population "a population that is empty" "$WORK/nothing"
EOF
expect_exit 2 "an empty population is refused, not passed" -- \
  env LIB="$here" WORK="$work" bash "$work/empty.sh"

cat >"$work/truncated.sh" <<'EOF'
set -uo pipefail
. "$LIB/arch-lib.sh"
arch_init
# A producer that prints part of an answer and then fails -- exactly what
# `crystal tool dependencies` does on a missing shard.
arch_capture "$WORK/partial" "a producer that dies partway" -- \
  bash -c 'echo one; echo two; exit 1'
EOF
expect_exit 2 "a producer that exits non-zero is refused, not read" -- \
  env LIB="$here" WORK="$work" bash "$work/truncated.sh"

cat >"$work/nobaseline.sh" <<'EOF'
set -uo pipefail
. "$LIB/arch-lib.sh"
arch_init
: >"$WORK/none"
arch_rule "a rule nobody has frozen" "$WORK/none"
exit "$arch_rc"
EOF
expect_exit 1 "a frozen rule with no baseline is red, not green" -- \
  env LIB="$here" WORK="$work" bash "$work/nobaseline.sh"

# ...and the same rule passes once its baseline exists, so the refusal
# above is about the missing file and not about the rule always failing.
expect_exit 0 "...and passes once the baseline has been created" -- \
  env LIB="$here" WORK="$work" ARCH_STORE_CREATE=1 bash "$work/nobaseline.sh"


# --- the unreachable rule, both directions -------------------------------
#
# The pairing that matters here is different from the layering one. For
# layering, an empty population means the instrument is blind. Here zero
# findings is a legitimate clean tree, so the case below asserts that a
# tallies file with rows and no zeroes yields **no violations and a
# non-empty population** -- the two facts that together say "looked, and
# found nothing" rather than "did not look".
. "$here/unreachable-rules.sh"

cat >"$work/tallies-mixed" <<'EOF'
count,name,file,line,column,length,annotations
1,Widget#used,widget.cr,2,3,3,
0,Widget#never_called,widget.cr,6,3,3,
0,Widget#also_dead,widget.cr,10,11,3,
EOF
expect 3 "unreachable: the population is every def examined, not the dead ones" -- \
  unreachable_population "$work/tallies-mixed" "$work/out"
expect 2 "unreachable: the violations are the defs with no callers" -- \
  unreachable_violations "$work/tallies-mixed" "$work/out"

cat >"$work/tallies-clean" <<'EOF'
count,name,file,line,column,length,annotations
1,Widget#used,widget.cr,2,3,3,
4,Widget#also_used,widget.cr,6,3,3,
EOF
expect 2 "unreachable: a clean tree still has a population" -- \
  unreachable_population "$work/tallies-clean" "$work/out"
expect 0 "...and no violations, which is a real answer rather than a blind one" -- \
  unreachable_violations "$work/tallies-clean" "$work/out"

# A def that moved down its file is the same violation. If the key ever
# starts carrying the line, this case goes red -- which is the point of
# having it, since a churning baseline looks like activity rather than
# like a bug.
cat >"$work/tallies-moved" <<'EOF'
count,name,file,line,column,length,annotations
0,Widget#never_called,widget.cr,99,3,3,
EOF
: >"$work/v1"; : >"$work/v2"
unreachable_violations "$work/tallies-mixed" "$work/v1" >/dev/null 2>&1
unreachable_violations "$work/tallies-moved" "$work/v2" >/dev/null 2>&1
checked=$((checked + 1))
if ! grep -qxF "$(head -1 "$work/v2")" "$work/v1"; then
  echo "arch-selftest: FAIL -- unreachable: a def that moved lines is not the same violation" >&2
  failures=$((failures + 1))
fi

# --- the decision join, all three answers --------------------------------
printf '%s\n' \
  '# verb	key	reason' \
  'keep	widget.cr Widget#never_called	called through the action table' \
  'delete	widget.cr Widget#gone_already	agreed removal' \
  >"$work/decisions"

unreachable_violations "$work/tallies-mixed" "$work/found" >/dev/null 2>&1
unreachable_decide "$work/found" "$work/decisions" \
  "$work/undecided" "$work/stale" "$work/pending" >/dev/null 2>&1

checked=$((checked + 1))
if [ "$(wc -l <"$work/undecided")" != "1" ]; then
  echo "arch-selftest: FAIL -- decision join: expected 1 undecided, got $(wc -l <"$work/undecided")" >&2
  sed 's/^/    /' "$work/undecided" >&2
  failures=$((failures + 1))
fi

checked=$((checked + 1))
if [ "$(wc -l <"$work/stale")" != "1" ]; then
  echo "arch-selftest: FAIL -- decision join: expected 1 stale decision, got $(wc -l <"$work/stale")" >&2
  failures=$((failures + 1))
fi

# `keep` is not pending and `delete` for a def that is no longer
# unreachable is not pending either -- pending is the intersection, and
# asserting it is zero here is what stops the two cases above from
# passing over a join that simply returns everything.
checked=$((checked + 1))
if [ "$(wc -l <"$work/pending")" != "0" ]; then
  echo "arch-selftest: FAIL -- decision join: expected 0 pending, got $(wc -l <"$work/pending")" >&2
  failures=$((failures + 1))
fi

# A decisions file that is all header and no decisions. This is the real
# shipped state of `unreachable-decisions.tsv`, and the first version of
# the check tested it with `[ -s ]` -- which answers "has content", not
# "has decisions", and the file has a header explaining its own format.
# The refusal would never have fired.
checked=$((checked + 1))
printf '%s\n' '# only a header' '# and another comment line' >"$work/dec-empty"
if [ "$(unreachable_decision_count "$work/dec-empty")" != "0" ]; then
  echo "arch-selftest: FAIL -- a comments-only decisions file must count zero decisions" >&2
  failures=$((failures + 1))
fi

checked=$((checked + 1))
if [ "$(unreachable_decision_count "$work/decisions")" != "2" ]; then
  echo "arch-selftest: FAIL -- a decisions file with two rulings must count two" >&2
  failures=$((failures + 1))
fi

# --- the seam rules, both directions -------------------------------------
. "$here/seam-rules.sh"

mkdir -p "$work/seam"
cat >"$work/seam/one.cr" <<'EOF'
class App
  def go
    @mode = :tree
    @count += 1
    @cache ||= build
    return if @readonly == :locked
    puts @readonly
  end
end
EOF
cat >"$work/seam/two.cr" <<'EOF'
class App
  def stop
    @mode = :body
    # @commented = :out
    puts @readonly
  end
end
EOF
printf '%s\n' "$work/seam/one.cr" "$work/seam/two.cr" >"$work/seam/files"

seam_writes "$work/seam/files" "$work/seam/writes" >/dev/null 2>&1

# `@mode` in both, `@count` and `@cache` in one. `@readonly` is read and
# never written, and `@commented` is on a full comment line. Four writes
# in the first file and one in the second.
checked=$((checked + 1))
if [ "$(wc -l <"$work/seam/writes")" != "4" ]; then
  echo "arch-selftest: FAIL -- seam writes: expected 4 pairs, got $(wc -l <"$work/seam/writes")" >&2
  sed 's/^/    /' "$work/seam/writes" >&2
  failures=$((failures + 1))
fi

# The one that matters most: `@mode == :body` is a comparison, and if it
# were counted the multi-writer list would be nearly every ivar and the
# whole instrument would be noise.
checked=$((checked + 1))
if grep -q '@readonly' "$work/seam/writes"; then
  echo "arch-selftest: FAIL -- seam writes: a read-only ivar was counted as written" >&2
  failures=$((failures + 1))
fi
checked=$((checked + 1))
if grep -q '@commented' "$work/seam/writes"; then
  echo "arch-selftest: FAIL -- seam writes: a full-line comment was counted as a write" >&2
  failures=$((failures + 1))
fi

seam_multi_writers "$work/seam/writes" "$work/seam/multi" >/dev/null 2>&1

# One line per writing file, never one line per ivar with a count -- a
# count in the key would make this a count baseline wearing a violation's
# clothes, which is the correction note 115 made to this ticket's first
# draft.
checked=$((checked + 1))
if [ "$(wc -l <"$work/seam/multi")" != "2" ]; then
  echo "arch-selftest: FAIL -- multi-writers: expected 2 lines for one shared ivar, got $(wc -l <"$work/seam/multi")" >&2
  sed 's/^/    /' "$work/seam/multi" >&2
  failures=$((failures + 1))
fi

# Silence when nothing is shared, so the case above is not passing over a
# function that simply returns its input.
cat >"$work/seam/solo.cr" <<'EOF'
class App
  def alone
    @only_here = 1
  end
end
EOF
printf '%s\n' "$work/seam/solo.cr" >"$work/seam/solofiles"
seam_writes "$work/seam/solofiles" "$work/seam/solowrites" >/dev/null 2>&1
expect 0 "multi-writers: silent when every ivar has exactly one writer" -- \
  seam_multi_writers "$work/seam/solowrites" "$work/out"

# **The over-inclusion, as a fixture rather than as a sentence.** The
# population is ivars in the files that reopen App, so a nested type's
# ivar is counted as App's. That is harmless while no name is shared
# across two files' nested types -- measured true on this tree today --
# and this case is what will fail if it ever stops being true, because it
# demonstrates that the rule cannot tell the two apart.
cat >"$work/seam/nestA.cr" <<'EOF'
class App
  struct Key
    def set
      @name = "a"
    end
  end
end
EOF
cat >"$work/seam/nestB.cr" <<'EOF'
class App
  struct OtherKey
    def set
      @name = "b"
    end
  end
end
EOF
printf '%s\n' "$work/seam/nestA.cr" "$work/seam/nestB.cr" >"$work/seam/nestfiles"
seam_writes "$work/seam/nestfiles" "$work/seam/nestwrites" >/dev/null 2>&1
seam_multi_writers "$work/seam/nestwrites" "$work/seam/nestmulti" >/dev/null 2>&1
checked=$((checked + 1))
if [ "$(wc -l <"$work/seam/nestmulti")" != "2" ]; then
  echo "arch-selftest: FAIL -- the nested-type over-inclusion case no longer behaves as documented" >&2
  failures=$((failures + 1))
fi

# --- shape, both directions ----------------------------------------------
. "$here/shape-rules.sh"

mkdir -p "$work/shape"
cat >"$work/shape/defs.cr" <<'EOF'
class Thing
  def branching(x)
    if x > 1
      1
    else
      2
    end
  end

  def table
    {
      "a" => 1,
      "b" => 2,
    }
  end

  def ternary(x)
    x > 1 ? 1 : 2
  end
end
EOF
printf '%s\n' "$work/shape/defs.cr" >"$work/shape/files"
shape_defs "$work/shape/files" "$work/shape/defs" >/dev/null 2>&1

checked=$((checked + 1))
if [ "$(wc -l <"$work/shape/defs")" != "3" ]; then
  echo "arch-selftest: FAIL -- shape: expected 3 defs, got $(wc -l <"$work/shape/defs")" >&2
  sed 's/^/    /' "$work/shape/defs" >&2
  failures=$((failures + 1))
fi

# The exemption's own classification. `table` has no branch and must be
# excused; `ternary` has no if/case at all and must still be branching,
# because `?` is a branch and a rule that missed it would excuse every
# conditional written the short way.
checked=$((checked + 1))
if ! grep -q 'branching .*:2 branching$' "$work/shape/defs" && ! grep -q . <<<"$(awk '$4 == "branching" && $2 == "branching"' "$work/shape/defs")"; then
  echo "arch-selftest: FAIL -- shape: the if/else def was not classified branching" >&2
  failures=$((failures + 1))
fi
checked=$((checked + 1))
if ! grep -q . <<<"$(awk '$4 == "table" && $2 == "table"' "$work/shape/defs")"; then
  echo "arch-selftest: FAIL -- shape: the branchless def was not classified a table" >&2
  sed 's/^/    /' "$work/shape/defs" >&2
  failures=$((failures + 1))
fi
checked=$((checked + 1))
if ! grep -q . <<<"$(awk '$4 == "ternary" && $2 == "branching"' "$work/shape/defs")"; then
  echo "arch-selftest: FAIL -- shape: a ternary is a branch and was not counted as one" >&2
  failures=$((failures + 1))
fi

# The exemption applied: with the limit at 1, the table is over it and
# must still not be a violation, while the branching defs must be.
shape_big_defs "$work/shape/defs" "$work/shape/big" 0 >/dev/null 2>&1
checked=$((checked + 1))
if grep -q ' table ' "$work/shape/big"; then
  echo "arch-selftest: FAIL -- shape: a table was reported as an oversized def" >&2
  failures=$((failures + 1))
fi
checked=$((checked + 1))
if [ "$(wc -l <"$work/shape/big")" != "2" ]; then
  echo "arch-selftest: FAIL -- shape: expected 2 oversized branching defs at limit 0, got $(wc -l <"$work/shape/big")" >&2
  failures=$((failures + 1))
fi

# **The key carries no count**, so a file that grows while staying over
# the limit produces the identical violation line rather than a new one
# and a resolved one. That is the difference between a named-violation
# baseline and a count baseline with extra steps.
printf '%s\n' "600 a.cr" >"$work/shape/lines1"
printf '%s\n' "900 a.cr" >"$work/shape/lines2"
shape_big_files "$work/shape/lines1" "$work/shape/b1" 500 >/dev/null 2>&1
shape_big_files "$work/shape/lines2" "$work/shape/b2" 500 >/dev/null 2>&1
checked=$((checked + 1))
if ! cmp -s "$work/shape/b1" "$work/shape/b2"; then
  echo "arch-selftest: FAIL -- shape: a file growing while still over the limit changed its violation key" >&2
  failures=$((failures + 1))
fi

# ...and silence under the limit, so the case above is not passing over a
# function that reports everything.
printf '%s\n' "10 a.cr" >"$work/shape/lines3"
expect 0 "shape: a file under the limit is not a violation" -- \
  shape_big_files "$work/shape/lines3" "$work/out" 500

# --- schema.sql: no comment inside a CREATE statement (plan 281, 178) ----
#
# Each place SQLite was measured to keep a comment, and each place it was
# measured not to.
cat >"$work/shape/schema-out.sql" <<'EOF'
-- above the statement: not stored
CREATE TABLE t (
  a INTEGER,
  b TEXT CHECK (b IN ('x', 'y'))
); -- after the semicolon: not stored
-- CREATE TABLE in a comment: not a statement
CREATE INDEX t_a ON t(a);
CREATE TRIGGER t_ai AFTER INSERT ON t BEGIN
  UPDATE t SET a = 1;
END;
-- after a trigger whose body holds a ;
EOF
expect 0 "schema: comments above a CREATE, after its ;, and after a trigger's END are not rows" -- \
  shape_schema_comments "$work/shape/schema-out.sql" "$work/out"

cat >"$work/shape/schema-in.sql" <<'EOF'
CREATE TABLE t ( -- on the CREATE line
  -- inside the parens
  a INTEGER -- trailing a column
);
CREATE INDEX t_a -- inside an index
  ON t(a);
CREATE TRIGGER t_ai AFTER INSERT ON t BEGIN
  UPDATE t SET a = 1;
  -- inside a trigger, after a ; in its body
END;
EOF
expect 5 "schema: each comment SQLite stores is a row, a trigger's past its first ;" -- \
  shape_schema_comments "$work/shape/schema-in.sql" "$work/out"

# A second identical comment in one statement is a new row, not the same
# key twice; the same text in another statement is that statement's own.
cat >"$work/shape/schema-dup.sql" <<'EOF'
CREATE TABLE t (
  --
  a INTEGER,
  --
  b INTEGER
);
CREATE TABLE u (
  --
  a INTEGER
);
EOF
expect 3 "schema: a repeated comment counts per statement" -- \
  shape_schema_comments "$work/shape/schema-dup.sql" "$work/out"

# Plan 281, ENVSHEBANG: a `#!/usr/bin/env` line a .nix file writes into a
# script is a row, wherever on the line it is written; a Nix comment that
# only mentions one, and a shebang naming the store's bash, are not.
cat >"$work/shape/env.nix" <<'EOF'
{ pkgs }:
{
  # A stub that began `#!/usr/bin/env bash` failed: a sandbox has none.
  a = pkgs.writeText "a.sh" ''
    #!/usr/bin/env bash
    echo a
  '';
  b = pkgs.runCommand "b" { } ''
    printf '%s\n' '#!/usr/bin/env bash' 'echo b' > b.sh
    printf '#!${pkgs.bash}/bin/bash\n' > c.sh
  '';
}
EOF
echo "$work/shape/env.nix" >"$work/shape/env.list"
expect 2 "env shebang: a written shebang is a row, in a string or mid-line; a comment and the store's bash are not" -- \
  shape_env_shebangs "$work/shape/env.list" "$work/out"

# The dropped open modes: an address on one line, one carried on by a
# backslash, and an immutable one are rows. A comment, a `file:` address,
# the list of modes note_locator.cr tries and an address with neither are not.
cat >"$work/shape/open.cr" <<'EOF'
DB.open("sqlite3://#{path}?mode=ro") do |db|
raw = DB.open("sqlite3://#{encoded}" \
              "?max_pool_size=1&mode=ro")
uri = URI.parse("sqlite3://#{encoded}?immutable=1")
# `DB.open("sqlite3://#{path}?mode=ro")` opens read-write.
LibSQLite3.open_v2("file:#{encoded}?immutable=1", out @db, flags, nil)
moved ? ["immutable=1"] : ["mode=ro", "immutable=1"]
DB.open("sqlite3://#{encoded}?max_pool_size=1") do |db|
EOF
echo "$work/shape/open.cr" >"$work/shape/open.list"
expect 3 "dropped open modes: mode=ro and immutable=1 in a sqlite3 address are rows, carried lines too; a comment and a file: address are not" -- \
  shape_dropped_open_modes "$work/shape/open.list" "$work/out"

# Whole numbers read as 32 bits: both names, through `try` and at a line's
# end, are rows. `as_i64`, the bounded reader and a comment are not.
cat >"$work/shape/whole.cr" <<'EOF'
count = parsed["count"].as_i
from = object["from"]?.try(&.as_i?)
at = {run["line"].as_i, 2}
size = parsed["size"].as_i64
left = JsonWhole.of(result["left"]?)
# `as_i?` raises, and so does value.as_i here.
EOF
echo "$work/shape/whole.cr" >"$work/shape/whole.list"
expect 3 "whole numbers read as 32 bits: as_i and as_i? are rows; as_i64, the bounded reader and a comment are not" -- \
  shape_narrow_whole_numbers "$work/shape/whole.list" "$work/out"

# The levels last seen in Identity: named under backend/src by their own
# file only, and in the two Identity files of ui/src for the stamp only.
mkdir -p "$work/shape/seen/backend/src/burl" "$work/shape/seen/ui/src/burl_ui"
cat >"$work/shape/seen/backend/src/burl/identity_trust_seen.cr" <<'EOF'
class TrustSeen
end
EOF
cat >"$work/shape/seen/backend/src/burl/identity_trust.cr" <<'EOF'
require "./identity_trust_seen"
# TrustSeen is named in this comment.
level = TrustSeen.new(notebook, file).read(home)
EOF
cat >"$work/shape/seen/ui/src/burl_ui/app_identity_people.cr" <<'EOF'
require "burl-backend/burl/identity_trust_seen"
key = {home, Burl::Identity::TrustSeen.stamp(@db.db)}
kept = Burl::Identity::TrustSeen.new(id, path).read(home)
EOF
cat >"$work/shape/seen/ui/src/burl_ui/app_trust_since.cr" <<'EOF'
store = Burl::Identity::TrustSeen.new(id, path)
EOF
printf '%s\n' "$work/shape/seen/backend/src/burl/identity_trust_seen.cr" "$work/shape/seen/ui/src/burl_ui/app_trust_since.cr" >"$work/shape/seen/own.list"
expect 0 "levels last seen: their own file and the window's file may name them" -- \
  shape_trust_seen_readers "$work/shape/seen/own.list" "$work/out"
echo "$work/shape/seen/backend/src/burl/identity_trust.cr" >"$work/shape/seen/backend.list"
expect 2 "levels last seen: another backend file that requires and reads them is two rows, its comment none" -- \
  shape_trust_seen_readers "$work/shape/seen/backend.list" "$work/out"
echo "$work/shape/seen/ui/src/burl_ui/app_identity_people.cr" >"$work/shape/seen/people.list"
expect 1 "levels last seen: an Identity file may name the stamp and its require, and a read is a row" -- \
  shape_trust_seen_readers "$work/shape/seen/people.list" "$work/out"

# Counting by comment marker. Both fixtures have 4 code lines and 2
# comment lines, so a limit of 4 passes them and a limit of 3 fails them.
# The TypeScript one has a `#private` field, which is code there: counted
# with `#` as the marker it measures 5, and the limit-4 case goes red.
cat >"$work/shape/mod.ts" <<'EOF'
// The mod's own comment.
export class A {
  #count = 0
  // why
  get() { return this.#count }

}
EOF
cat >"$work/shape/lib.cr" <<'EOF'
# A Crystal comment.
class A
  # why
  def get
    1
  end
EOF
printf '%s\n' "$work/shape/mod.ts" >"$work/shape/tsfiles"
printf '%s\n' "$work/shape/lib.cr" >"$work/shape/crfiles"
shape_file_lines "$work/shape/tsfiles" "$work/shape/tslines" '//' >/dev/null 2>&1
shape_file_lines "$work/shape/crfiles" "$work/shape/crlines" >/dev/null 2>&1
expect 0 "shape: a TypeScript file at the limit, its // lines not counted" -- \
  shape_big_files "$work/shape/tslines" "$work/out" 4
expect 1 "shape: a TypeScript file over the limit, its #private field counted" -- \
  shape_big_files "$work/shape/tslines" "$work/out" 3
expect 0 "shape: a Crystal file at the limit, its # lines not counted" -- \
  shape_big_files "$work/shape/crlines" "$work/out" 4
expect 1 "shape: a Crystal file over the limit" -- \
  shape_big_files "$work/shape/crlines" "$work/out" 3

# --- the intersection across binaries ------------------------------------
#
# Three fixtures standing for three binaries. `shared.cr` is compiled by
# all of them; `uionly.cr` by one, the way `ui/src` is compiled only by
# burl-ui.
mkdir -p "$work/inter"
cat >"$work/inter/ui.csv" <<'EOF'
count,name,file,line,column,length,annotations
0,Thing#dead_everywhere,shared.cr,1,1,3,
0,Thing#live_in_mcp,shared.cr,5,1,3,
0,Widget#ui_only_dead,uionly.cr,1,1,3,
2,Widget#ui_only_live,uionly.cr,5,1,3,
EOF
cat >"$work/inter/backend.csv" <<'EOF'
count,name,file,line,column,length,annotations
0,Thing#dead_everywhere,shared.cr,1,1,3,
0,Thing#live_in_mcp,shared.cr,5,1,3,
EOF
cat >"$work/inter/mcp.csv" <<'EOF'
count,name,file,line,column,length,annotations
0,Thing#dead_everywhere,shared.cr,1,1,3,
7,Thing#live_in_mcp,shared.cr,5,1,3,
EOF
printf '%s\n' "ui $work/inter/ui.csv" "backend $work/inter/backend.csv" "mcp $work/inter/mcp.csv" >"$work/inter/specs"

unreachable_intersection "$work/inter/specs" "$work/inter/dead" "$work/inter/live" >/dev/null 2>&1

# Two rows and exactly two: the def dead in all three, and the UI-only
# def dead in the only binary that compiles it.
checked=$((checked + 1))
if [ "$(wc -l <"$work/inter/dead")" != "2" ]; then
  echo "arch-selftest: FAIL -- intersection: expected 2 dead defs, got $(wc -l <"$work/inter/dead")" >&2
  sed 's/^/    /' "$work/inter/dead" >&2
  failures=$((failures + 1))
fi

# **The whole reason this is an intersection.** Live in one binary means
# not dead, however many others never call it.
checked=$((checked + 1))
if grep -q 'live_in_mcp' "$work/inter/dead"; then
  echo "arch-selftest: FAIL -- intersection: a def live in one binary was listed as dead" >&2
  failures=$((failures + 1))
fi

# **And the reason it is not a naive intersection.** A def only one
# binary compiles must still be dead when that binary does not call it --
# a naive set intersection would require it to be unreachable in binaries
# that have never heard of it, and every UI def would fall out.
checked=$((checked + 1))
if ! grep -q 'ui_only_dead' "$work/inter/dead"; then
  echo "arch-selftest: FAIL -- intersection: a def compiled by one binary and dead there was dropped" >&2
  sed 's/^/    /' "$work/inter/dead" >&2
  failures=$((failures + 1))
fi

checked=$((checked + 1))
if grep -q 'ui_only_live' "$work/inter/dead"; then
  echo "arch-selftest: FAIL -- intersection: a called def was listed as dead" >&2
  failures=$((failures + 1))
fi

# The context a row carries: which binaries compile it. "unreachable in
# ui and backend, live in mcp" is a layering observation, so the names
# have to survive into the row rather than being collapsed to a count.
checked=$((checked + 1))
if ! grep -q 'dead_everywhere unreachable-in backend mcp ui' "$work/inter/dead"; then
  echo "arch-selftest: FAIL -- intersection: a row lost the names of the binaries that compile it" >&2
  sed 's/^/    /' "$work/inter/dead" >&2
  failures=$((failures + 1))
fi

# Entrypoint discovery, so a fourth binary cannot silently narrow the
# intersection into false positives.
cat >"$work/inter/shard.yml" <<'EOF'
name: thing
targets:
  alpha:
    main: src/alpha.cr
  beta:
    main: src/beta.cr
dependencies:
  db:
    github: x/y
EOF
checked=$((checked + 1))
if [ "$(shard_targets "$work/inter/shard.yml" | wc -l)" != "2" ]; then
  echo "arch-selftest: FAIL -- shard_targets: expected 2 binaries, got $(shard_targets "$work/inter/shard.yml" | wc -l)" >&2
  shard_targets "$work/inter/shard.yml" | sed 's/^/    /' >&2
  failures=$((failures + 1))
fi
checked=$((checked + 1))
if ! grep -qx 'beta src/beta.cr' <<<"$(shard_targets "$work/inter/shard.yml")"; then
  echo "arch-selftest: FAIL -- shard_targets: did not read the second target correctly" >&2
  failures=$((failures + 1))
fi

# The `-i lib` consequences: path normalisation and third-party exclusion.
# Without the first, a backend def named two ways is two keys and the
# join silently fails; without the second, a raylib def nothing calls
# becomes a deletion candidate for code burl does not own.
cat >"$work/inter/ui2.csv" <<'EOF'
count,name,file,line,column,length,annotations
3,Thing#used_only_by_ui,lib/burl-backend/src/burl/notes.cr,1,1,3,
0,Raylib#never,lib/raylib-cr/src/raylib.cr,1,1,3,
EOF
cat >"$work/inter/backend2.csv" <<'EOF'
count,name,file,line,column,length,annotations
0,Thing#used_only_by_ui,src/burl/notes.cr,1,1,3,
EOF
printf '%s\n' "ui $work/inter/ui2.csv" "backend $work/inter/backend2.csv" >"$work/inter/specs2"
unreachable_intersection "$work/inter/specs2" "$work/inter/dead2" "$work/inter/live2" >/dev/null 2>&1

# **The measured failure, as a case.** The UI calls this def and the
# backend does not. Unnormalised the two names never join, the def looks
# unreachable in the only binary that reported it by that name, and it
# goes in front of a reviewer as a deletion candidate. 186 of 331 rows
# were this, measured 2026-09-12.
checked=$((checked + 1))
if grep -q 'used_only_by_ui' "$work/inter/dead2"; then
  echo "arch-selftest: FAIL -- a def the UI calls under its shard path was listed dead" >&2
  sed 's/^/    /' "$work/inter/dead2" >&2
  failures=$((failures + 1))
fi

# ...and a third-party def nothing calls is still not ours to delete.
checked=$((checked + 1))
if grep -q 'raylib' "$work/inter/dead2"; then
  echo "arch-selftest: FAIL -- a third-party shard def was listed as a deletion candidate" >&2
  failures=$((failures + 1))
fi

# A generic type's name carries commas and the CSV quotes it. Split on
# every comma and the file column shifts, the row is attributed to a path
# that does not exist, and it lands in the findings garbled. Four such
# rows reached a list before this was fixed.
#
# **This case is also the guard on the awk.** The parse needs FPAT; an
# awk without it fails here loudly rather than misparsing in the check.
cat >"$work/inter/generic.csv" <<'EOF'
count,name,file,line,column,length,annotations
0,"Memo(T, K)#forget!",widgets.cr,1,1,3,
0,Plain#dead,widgets.cr,5,1,3,
EOF
printf '%s\n' "solo $work/inter/generic.csv" >"$work/inter/specs3"
unreachable_intersection "$work/inter/specs3" "$work/inter/dead3" "$work/inter/live3" >/dev/null 2>&1

checked=$((checked + 1))
if ! grep -qx 'widgets.cr Memo(T, K)#forget! unreachable-in solo' "$work/inter/dead3"; then
  echo "arch-selftest: FAIL -- a generic def's quoted name was misparsed; the file column shifted" >&2
  sed 's/^/    /' "$work/inter/dead3" >&2
  failures=$((failures + 1))
fi
checked=$((checked + 1))
if [ "$(wc -l <"$work/inter/dead3")" != "2" ]; then
  echo "arch-selftest: FAIL -- quoted-name CSV: expected 2 rows, got $(wc -l <"$work/inter/dead3")" >&2
  failures=$((failures + 1))
fi

# A def appearing twice in one binary's tallies -- overloads share the
# key, which is file plus name and carries no signature. The context must
# name each binary once; without the de-duplication it read
# "unreachable-in burl-ui burl-ui", noise that looks like a bug in the
# analysis rather than in the string.
cat >"$work/inter/dup.csv" <<'EOF'
count,name,file,line,column,length,annotations
0,Thing#over,shared.cr,1,1,3,
0,Thing#over,shared.cr,9,1,3,
EOF
printf '%s\n' "solo $work/inter/dup.csv" >"$work/inter/specs4"
unreachable_intersection "$work/inter/specs4" "$work/inter/dead4" "$work/inter/live4" >/dev/null 2>&1
checked=$((checked + 1))
if ! grep -qx 'shared.cr Thing#over unreachable-in solo' "$work/inter/dead4"; then
  echo "arch-selftest: FAIL -- a binary was named more than once in a row's context" >&2
  sed 's/^/    /' "$work/inter/dead4" >&2
  failures=$((failures + 1))
fi

# ...and the overload direction: if either copy is called, the row is
# live. Errs toward keeping code rather than listing a live overload as
# dead, which is the right way round for a list somebody deletes from.
cat >"$work/inter/dup2.csv" <<'EOF'
count,name,file,line,column,length,annotations
0,Thing#over,shared.cr,1,1,3,
4,Thing#over,shared.cr,9,1,3,
EOF
printf '%s\n' "solo $work/inter/dup2.csv" >"$work/inter/specs5"
unreachable_intersection "$work/inter/specs5" "$work/inter/dead5" "$work/inter/live5" >/dev/null 2>&1
checked=$((checked + 1))
if [ -s "$work/inter/dead5" ]; then
  echo "arch-selftest: FAIL -- an overload with a live sibling was listed dead" >&2
  failures=$((failures + 1))
fi

# **`?` is not a decision, and this is the case that stops a
# pre-populated file from silently opening the gate.** The decisions file
# ships with one row per dead def so the pass is an edit rather than a
# transcription. If an unruled row counted as a ruling, committing that
# file would turn the check green with nothing actually decided -- the
# exact shape of a baseline recorded by a machine and read as a set of
# decisions.
printf '%s\n' \
  '# header' \
  '?	a.cr Thing#unruled	' \
  'keep	b.cr Thing#kept	reason here' \
  >"$work/dec-mixed"
checked=$((checked + 1))
if [ "$(unreachable_decision_count "$work/dec-mixed")" != "1" ]; then
  echo "arch-selftest: FAIL -- an unruled '?' row was counted as a decision" >&2
  failures=$((failures + 1))
fi

printf '%s\n' 'a.cr Thing#unruled unreachable-in x' 'b.cr Thing#kept unreachable-in x' >"$work/found-mixed"
unreachable_decide "$work/found-mixed" "$work/dec-mixed" \
  "$work/und-mixed" "$work/stale-mixed" "$work/pend-mixed" >/dev/null 2>&1
checked=$((checked + 1))
if ! grep -qx 'a.cr Thing#unruled' "$work/und-mixed"; then
  echo "arch-selftest: FAIL -- a '?' row did not leave its def undecided" >&2
  sed 's/^/    /' "$work/und-mixed" >&2
  failures=$((failures + 1))
fi
checked=$((checked + 1))
if [ "$(wc -l <"$work/und-mixed")" != "1" ]; then
  echo "arch-selftest: FAIL -- expected exactly the unruled def undecided, got $(wc -l <"$work/und-mixed")" >&2
  failures=$((failures + 1))
fi

# **A generic type's name carries a space, and the key must survive it.**
# `LruBudget(K, V)#size` and `LruBudget(K, V)#includes?` differ only
# after the space, so extracting the key with `cut -d" " -f1,2` truncates
# both to `lru_budget.cr Burl::UI::LruBudget(K,` and collapses them into
# one row. Measured on the real tree: it turned 145 unruled defs into 144
# and silently merged two distinct methods.
printf '%s\n' \
  'lru.cr Burl::LruBudget(K, V)#size unreachable-in ui' \
  'lru.cr Burl::LruBudget(K, V)#includes? unreachable-in ui' \
  >"$work/found-generic"
printf '%s\n' '# header' >"$work/dec-generic"
unreachable_decide "$work/found-generic" "$work/dec-generic" \
  "$work/und-g" "$work/stale-g" "$work/pend-g" >/dev/null 2>&1
checked=$((checked + 1))
if [ "$(wc -l <"$work/und-g")" != "2" ]; then
  echo "arch-selftest: FAIL -- two generic methods collapsed into one key; got $(wc -l <"$work/und-g")" >&2
  sed 's/^/    /' "$work/und-g" >&2
  failures=$((failures + 1))
fi
checked=$((checked + 1))
if ! grep -qx 'lru.cr Burl::LruBudget(K, V)#includes?' "$work/und-g"; then
  echo "arch-selftest: FAIL -- a key with a space in the def name was truncated" >&2
  failures=$((failures + 1))
fi

# --- spec-only versus residue, both directions ---------------------------
#
# The classification decides which defs a person is ever asked about, so
# it needs a case each way: reachable only from a spec must be kept and
# not asked about, reachable from nothing must be the question.
cat >"$work/inter/spectally.csv" <<'EOF'
count,name,file,line,column,length,annotations
3,Thing#used_by_spec,shared.cr,1,1,3,
0,Thing#used_by_nothing,shared.cr,5,1,3,
EOF
printf '%s\n' 'shared.cr Thing#used_by_spec unreachable-in be' 'shared.cr Thing#used_by_nothing unreachable-in be' >"$work/inter/dead6"
printf '%s\n' "$work/inter/spectally.csv" >"$work/inter/spectallies"
unreachable_classify "$work/inter/dead6" "$work/inter/spectallies" \
  "$work/inter/so" "$work/inter/res" >/dev/null 2>&1

checked=$((checked + 1))
if ! grep -qx 'shared.cr Thing#used_by_spec' "$work/inter/so"; then
  echo "arch-selftest: FAIL -- a def reached only by a spec was not classified spec-only" >&2
  failures=$((failures + 1))
fi
checked=$((checked + 1))
if ! grep -qx 'shared.cr Thing#used_by_nothing' "$work/inter/res"; then
  echo "arch-selftest: FAIL -- a def reached by nothing was not left in the residue" >&2
  failures=$((failures + 1))
fi
# ...and neither bucket may hold the other's row, which is what stops a
# classifier that simply copies its input into both from passing.
checked=$((checked + 1))
if grep -q 'used_by_spec' "$work/inter/res" || grep -q 'used_by_nothing' "$work/inter/so"; then
  echo "arch-selftest: FAIL -- the two buckets are not disjoint" >&2
  failures=$((failures + 1))
fi

# The aggregator refusal. It is load-bearing rather than tidy: a partial
# aggregator files genuinely dead code as spec-only, where it stops being
# asked about, silently and for good.
mkdir -p "$work/probe/spec"
checked=$((checked + 1))
if spec_probe_write "$work/probe" "$work/probe/p.cr" >/dev/null 2>&1; then
  echo "arch-selftest: FAIL -- an empty spec directory did not refuse" >&2
  failures=$((failures + 1))
fi
: >"$work/probe/spec/a_spec.cr"; : >"$work/probe/spec/b_spec.cr"; : >"$work/probe/spec/helper.cr"
checked=$((checked + 1))
if ! spec_probe_write "$work/probe" "$work/probe/p.cr" >/dev/null 2>&1; then
  echo "arch-selftest: FAIL -- a populated spec directory refused" >&2
  failures=$((failures + 1))
fi
# One require per *_spec.cr and nothing else -- a helper is not a spec.
checked=$((checked + 1))
if [ "$(grep -c '^require ' "$work/probe/p.cr")" != "2" ]; then
  echo "arch-selftest: FAIL -- aggregator wrote $(grep -c '^require ' "$work/probe/p.cr") requires for 2 spec files" >&2
  sed 's/^/    /' "$work/probe/p.cr" >&2
  failures=$((failures + 1))
fi

# A vendored shard resolving outside the tree. Measured consequence: a
# worktree whose `ui/lib/burl-backend` points at another checkout
# analysed that checkout's backend, so 38 defs deleted here still read as
# present and the dead count went UP after a deletion.
mkdir -p "$work/link/inside/lib" "$work/link/outside"
ln -sfn "$work/link/inside/real" "$work/link/inside/lib/ok"
mkdir -p "$work/link/inside/real"
checked=$((checked + 1))
if ! shards_are_local "$work/link/inside" . >/dev/null 2>&1; then
  echo "arch-selftest: FAIL -- a shard resolving inside the tree was refused" >&2
  failures=$((failures + 1))
fi
ln -sfn "$work/link/outside" "$work/link/inside/lib/escapes"
checked=$((checked + 1))
if shards_are_local "$work/link/inside" . >/dev/null 2>&1; then
  echo "arch-selftest: FAIL -- a shard resolving OUTSIDE the tree was not refused" >&2
  failures=$((failures + 1))
fi

# The vendored backend must be the backend being analysed. A symlink test
# cannot see the sandbox's form of this -- nix *copies* the backend into
# `ui/lib/burl-backend`, and a stale copy is a real directory inside the
# tree that passes every check a link test can make. So the bytes are
# compared.
mkdir -p "$work/vb/backend/src" "$work/vb/ui/lib/burl-backend/src"
printf 'def a; end\n' >"$work/vb/backend/src/x.cr"
printf 'def a; end\n' >"$work/vb/ui/lib/burl-backend/src/x.cr"
checked=$((checked + 1))
if ! vendored_backend_matches "$work/vb" >/dev/null 2>&1; then
  echo "arch-selftest: FAIL -- identical backend copies were refused" >&2
  failures=$((failures + 1))
fi
printf 'def a; end\ndef b; end\n' >"$work/vb/ui/lib/burl-backend/src/x.cr"
checked=$((checked + 1))
if vendored_backend_matches "$work/vb" >/dev/null 2>&1; then
  echo "arch-selftest: FAIL -- a DIFFERENT vendored backend was not refused" >&2
  failures=$((failures + 1))
fi
# No vendored copy at all is not a failure -- the backend's own passes do
# not go through one.
rm -rf "$work/vb/ui/lib/burl-backend"
checked=$((checked + 1))
if ! vendored_backend_matches "$work/vb" >/dev/null 2>&1; then
  echo "arch-selftest: FAIL -- an absent vendored backend was treated as a mismatch" >&2
  failures=$((failures + 1))
fi

# --- the part rule: which part of App a file belongs to -------------------
#
# Each failing case has a fixture of its own, so it fails for its own
# reason. The whole fault line is compared, file and line included.
parts_case() {
  local name="$1" want="$2" got
  shift 2
  checked=$((checked + 1))
  printf '%s\n' "$@" >"$work/part/files"
  (cd "$work/part" && seam_parts files faults owned)
  got=$(tr '\t' ' ' <"$work/part/faults")
  if [ "$got" != "$want" ]; then
    echo "arch-selftest: FAIL -- parts: $name: expected '$want', got '$got'" >&2
    failures=$((failures + 1))
  fi
}

mkdir -p "$work/part"
cat >"$work/part/identity.cr" <<'CR'
module Burl
  @[Part("identity")]
  class App
    @trust : String = "verified"

    def trust_word : String
      @trust
    end
  end
end
CR
cat >"$work/part/window.cr" <<'CR'
module Burl
  @[Part("window")]
  class App
    @mode : Int32 = 0

    def redraw : Nil
      @mode += 1
    end
  end
end
CR
parts_case "two files that keep to themselves pass" "" identity.cr window.cr

printf '  class App\n  end\n' >"$work/part/bare.cr"
parts_case "a file with no mark" "unmarked bare.cr 1" bare.cr

printf '  @[Part("identty")]\n  class App\n  end\n' >"$work/part/typo.cr"
parts_case "a name nobody knows" "unknown typo.cr 1 identty" typo.cr

printf '  @[Part("window")]\n  class App\n  end\n\n  class App\n  end\n' >"$work/part/twice.cr"
parts_case "the second opening has no mark" "unmarked twice.cr 5" twice.cr

printf '  @[Part("window")]\n  class App\n    def word\n      @trust\n    end\n  end\n' >"$work/part/reads.cr"
parts_case "a window file reads a part's state" "outside reads.cr 4 @trust identity" identity.cr reads.cr

printf '  @[Part("window")]\n  class App\n    def drop\n      @trust = ""\n    end\n  end\n' >"$work/part/writes.cr"
parts_case "a window file writes a part's state" "outside writes.cr 4 @trust identity" identity.cr writes.cr

printf '  @[Part("identity")]\n  class App\n    def word\n      @trust\n    end\n  end\n' >"$work/part/sibling.cr"
parts_case "another file of the same part may use it" "" identity.cr sibling.cr

printf '  @[Part("identity")]\n  class App\n    def leave\n      @mode = 1\n    end\n  end\n' >"$work/part/uses.cr"
parts_case "a part may use the window's state" "" window.cr uses.cr

printf '  @[Part("window")]\n  class App\n    # @trust is identity'\''s.\n  end\n' >"$work/part/comment.cr"
parts_case "a comment line may name a part's state" "" identity.cr comment.cr

printf '  @[Part("identity")]\n  class App\n    def keep\n      @fresh = 1\n    end\n  end\n' >"$work/part/fresh.cr"
parts_case "new state no file of the part declares" "undeclared fresh.cr 4 @fresh identity" window.cr fresh.cr

# One part using another's, with a second part named for the case.
printf '  @[Part("remarks")]\n  class App\n    def word\n      @trust\n    end\n  end\n' >"$work/part/other.cr"
SEAM_PARTS="window identity remarks" parts_case "another part reads a part's state" "outside other.cr 4 @trust identity" identity.cr other.cr

# What the check prints for an unmarked file: the command it offers mends it.
checked=$((checked + 1))
cp "$work/part/bare.cr" "$work/part/mend.cr"
printf 'mend.cr\n' >"$work/part/files"
mend=$(cd "$work/part" && seam_parts files faults owned && seam_parts_report faults | sed -n 's/^    \(sed -i .*\)$/\1/p')
(cd "$work/part" && eval "$mend" && seam_parts files faults owned)
if [ -z "$mend" ] || [ -s "$work/part/faults" ]; then
  echo "arch-selftest: FAIL -- parts: the printed command did not mend an unmarked file: '$mend'" >&2
  failures=$((failures + 1))
fi

echo "arch-selftest: $checked case(s), $failures failure(s)"
[ "$failures" -eq 0 ] || exit 1
