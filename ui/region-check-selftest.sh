#!/usr/bin/env bash
# Runs `region-promise-check.sh` and `region-drawn-check.sh` against
# **fixtures whose answers are known**, in both directions (#507 AC 13).
#
# ## Why a check needs a check
#
# This repo's own rule, learned the afternoon three probes in a row each
# measured nothing: **an absence-finding check that has never been run
# against a case producing a presence is measuring nothing.** Before
# this file, neither region check had ever been run against a region
# that was promised and undrawn. Both would have passed while being
# incapable of finding one, and there would have been no way to tell
# that from working.
#
# So every case below is paired with its opposite. A run that only ever
# saw green fixtures would prove the scripts can say yes; a run that
# only ever saw red ones would prove they can say no. Neither alone is
# the claim.
#
# The `--partial` cases below are where that stops being a principle and
# becomes the only thing that works. **"The flag suppresses a finding"
# and "the flag suppresses everything" look identical from a green
# run.** The only way to tell them apart is to run one tree twice, once
# with the flag and once without, and require different answers -- which
# is what those pairs do, in both directions.
#
# ## The case that is the whole point
#
# `emitted_through_a_constant` is drawn -- it is in the fixture's
# manifest -- and its declaration in the fixture's source is
# `record_region(A_NAME, ...)`, a spelling `region-promise-check.sh`
# cannot read. Three assertions in a row pin what that now means:
#
#   - the manifest check **accepts** it, because it never reads source;
#   - the grep check **also** accepts it, which is the repair -- it used
#     to refuse exactly this and that is how `context.filters.query`
#     got refused for sitting in a constant;
#   - and the manifest check **still refuses** the same name when no
#     frame draws it, which is what stops the second bullet from being
#     "the check was made quieter".
#
# That third one is the pair the first two need. Without it, "both
# scripts accept a constant" reads as two checks that stopped looking.
#
#   bash ui/region-check-selftest.sh <repo-root>
set -uo pipefail

root="${1:-.}"
promise_check="$root/ui/region-promise-check.sh"
drawn_check="$root/ui/region-drawn-check.sh"

for script in "$promise_check" "$drawn_check"; do
  if [ ! -f "$script" ]; then
    echo "region-check-selftest: no such file: $script" >&2
    exit 2
  fi
done

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The fixtures below carry names of their own, so both checks run with
# **empty** tables. An entry about this repo's `panel.shader_offer` has
# nothing to say about a fixture called `alpha`, and its own
# both-directions check would fail every case with "the entry names
# something that is not in PROMISED any more" -- a true statement about
# a fixture and a meaningless one.
empty_table="$work/empty-table"
: >"$empty_table"
export REGION_DRAWN_TABLE="$empty_table"
export REGION_EXEMPTIONS="$empty_table"
# ...and rule 5's minimum, for the same reason: almost every fixture here
# carries no covering panel, and "found none" is a true statement about
# a fixture and a meaningless one. The cases for rule 5 set it back to 1.
export REGION_DRAWN_MIN_PANELS=0

failures=0
checked=0

# A `regions.cr` holding exactly the names given.
write_regions() {
  local out="$1"
  shift
  {
    echo "module Burl"
    echo "  module UI"
    echo "    module Regions"
    echo "      PROMISED = %w["
    for name in "$@"; do echo "        $name"; done
    echo "      ]"
    echo "      RESERVED = [] of String"
    echo "    end"
    echo "  end"
    echo "end"
  } >"$out"
}

# A `regions.cr` whose RESERVED list is written in a chosen shape (#528).
#
# **The old writer hard-coded `RESERVED = [] of String` into every
# fixture**, so no case could put a name in that list and branch 3 of
# either check had never executed with a subject. That is the finding as
# much as the awk was: a selftest whose fixture writer cannot express
# the state under test is a selftest that reports clean about it
# forever.
#
# The three shapes are the three `crystal tool format` preserves -- it
# does not choose between them, so which one an author picks is not
# something this tree controls. `unparsed` and `missing` are the two
# states that must be refusals rather than empty passes.
write_regions_shaped() {
  local out="$1"
  local shape="$2"
  local promised="$3"
  local reserved="$4"
  {
    echo "module Burl"
    echo "  module UI"
    echo "    module Regions"
    echo "      PROMISED = %w["
    for name in $promised; do echo "        $name"; done
    echo "      ]"
    case "$shape" in
      multiline)
        echo "      RESERVED = %w["
        for name in $reserved; do echo "        $name"; done
        echo "      ]"
        ;;
      oneline)
        echo "      RESERVED = %w[$reserved]"
        ;;
      array)
        local list="" sep=""
        for name in $reserved; do list="$list$sep\"$name\""; sep=", "; done
        echo "      RESERVED = [$list]"
        ;;
      empty)
        echo "      RESERVED = [] of String"
        ;;
      unparsed)
        echo "      RESERVED = SOME_OTHER_CONSTANT"
        ;;
      missing)
        :
        ;;
      *)
        echo "write_regions_shaped: unknown shape: $shape" >&2
        exit 2
        ;;
    esac
    echo "    end"
    echo "  end"
    echo "end"
  } >"$out"
}

# A manifest directory holding one frame that drew exactly the names
# given -- in the shape `App#write_manifest` produces, `overlay` and
# `images` included, because those are what a naive read gets wrong.
write_manifest_dir() {
  local dir="$1"
  shift
  mkdir -p "$dir"
  {
    echo "{"
    echo '  "regions": ['
    local first=1
    for name in "$@"; do
      [ "$first" -eq 0 ] && echo "    },"
      first=0
      echo "    {"
      echo "      \"name\": \"$name\","
      echo '      "bbox": ['
      echo "        0,"
      echo "        0,"
      echo "        10,"
      echo "        10"
      echo "      ]"
    done
    [ "$first" -eq 0 ] && echo "    }"
    echo "  ],"
    # The two keys a naive `grep '"name"'` reads as regions. They are
    # here so that reading them would *fail* a case, rather than being
    # absent so that nobody finds out.
    echo '  "overlay": {'
    echo '    "name": "a_menu_that_is_not_a_region",'
    echo '    "bbox": ['
    echo "      0,"
    echo "      0,"
    echo "      1,"
    echo "      1"
    echo "    ]"
    echo "  },"
    echo '  "images": ['
    echo "    {"
    echo '      "name": "nowhere.png"'
    echo "    }"
    echo "  ]"
    echo "}"
  } >"$dir/frame.json"
}

# A source tree declaring names, each in a chosen spelling.
#   literal:NAME   -> record_region("NAME", ...)
#   constant:NAME  -> record_region(SOME_NAME, ...) with no literal
#   serveband:NAME -> record_in_serve_band("NAME", ...), Pull's and Send's helper
write_source() {
  local dir="$1"
  shift
  mkdir -p "$dir"
  {
    echo "module Burl"
    echo "  module UI"
    echo "    class App"
    for spec in "$@"; do
      case "$spec" in
        literal:*)
          echo "      def draw_${spec#literal:} : Nil"
          echo "        record_region(\"${spec#literal:}\", 0, 0, 10, 10)"
          echo "      end"
          ;;
        serveband:*)
          echo "      def draw_${spec#serveband:} : Nil"
          echo "        record_in_serve_band(\"${spec#serveband:}\", 0, 0, 10)"
          echo "      end"
          ;;
        constant:*)
          echo "      A_NAME = \"${spec#constant:}\""
          echo "      def draw_it : Nil"
          echo "        record_region(A_NAME, 0, 0, 10, 10)"
          echo "      end"
          ;;
      esac
    done
    echo "    end"
    echo "  end"
    echo "end"
  } >"$dir/app_fixture.cr"
}

# expect <want-rc> <label> -- <command...>
expect() {
  local want="$1"
  local label="$2"
  shift 3
  checked=$((checked + 1))
  local out
  out="$("$@" 2>&1)"
  local got=$?
  if [ "$got" -ne "$want" ]; then
    echo "region-check-selftest: FAIL $label -- expected exit $want, got $got" >&2
    printf '%s\n' "$out" | sed 's/^/    /' >&2
    failures=$((failures + 1))
    return
  fi
  echo "region-check-selftest: ok ($want) $label"
}

# `expect` with a phrase the output has to contain (#528).
#
# **An exit code is not enough for branch 3 and that is the point.** A
# reserved name that a frame draws is also a name that is drawn and not
# promised, so branch 1 and branch 3 both exit 1 -- and a code-only case
# passes whichever fired. Branch 3 has never executed with a subject in
# it, so "the exit code is 1" is exactly the evidence that cannot tell
# the new state from the old one.
expect_saying() {
  local want="$1"
  local phrase="$2"
  local label="$3"
  shift 4
  checked=$((checked + 1))
  local out
  out="$("$@" 2>&1)"
  local got=$?
  if [ "$got" -ne "$want" ]; then
    echo "region-check-selftest: FAIL $label -- expected exit $want, got $got" >&2
    printf '%s\n' "$out" | sed 's/^/    /' >&2
    failures=$((failures + 1))
    return
  fi
  case "$out" in
    *"$phrase"*) ;;
    *)
      echo "region-check-selftest: FAIL $label -- exit $want as expected," \
        "but nothing said \"$phrase\"" >&2
      printf '%s\n' "$out" | sed 's/^/    /' >&2
      failures=$((failures + 1))
      return
      ;;
  esac
  echo "region-check-selftest: ok ($want) $label"
}

# --- the manifest check, both directions ---------------------------------

write_regions "$work/agree.cr" alpha beta
write_manifest_dir "$work/agree" alpha beta
expect 0 "drawn set equals promised set" -- \
  bash "$drawn_check" "$work/agree.cr" "$work/agree"

# The case neither check had ever been run against.
write_regions "$work/undrawn.cr" alpha beta gamma
expect 1 "a promised region no frame draws is refused" -- \
  bash "$drawn_check" "$work/undrawn.cr" "$work/agree"

write_regions "$work/unpromised.cr" alpha
expect 1 "a drawn region that is not promised is refused" -- \
  bash "$drawn_check" "$work/unpromised.cr" "$work/agree"

# The two decoy keys: a manifest whose `overlay` and `images` names are
# not promised still passes, because they are not regions.
expect 0 "overlay and image names are not read as regions" -- \
  bash "$drawn_check" "$work/agree.cr" "$work/agree"

# An empty manifest directory is a refusal, not a pass: a check that
# reports "nothing wrong" over no evidence is the failure this file
# exists to make impossible.
mkdir -p "$work/empty"
expect 2 "no manifests at all is an error, never a pass" -- \
  bash "$drawn_check" "$work/agree.cr" "$work/empty"

# --- spelling: where the two checks must disagree ------------------------

write_regions "$work/constant.cr" emitted_through_a_constant
write_manifest_dir "$work/constant" emitted_through_a_constant
write_source "$work/constant-src" constant:emitted_through_a_constant

expect 0 "the manifest check accepts a name declared through a constant" -- \
  bash "$drawn_check" "$work/constant.cr" "$work/constant"
expect 0 "...and the grep check no longer refuses it for being unreadable" -- \
  bash "$promise_check" "$work/constant.cr" "$work/constant-src"

# The pair that makes the one above mean something. The grep is blind to
# that declaration either way, so its silence is not evidence the region
# is drawn -- and with the same name promised and **nothing** drawing
# it, the manifest check is what says so. Two scripts, one authority.
write_manifest_dir "$work/constant-undrawn" something_else
write_regions "$work/constant-undrawn.cr" emitted_through_a_constant something_else
expect 1 "...while the manifest check still refuses it when no frame draws it" -- \
  bash "$drawn_check" "$work/constant-undrawn.cr" "$work/constant-undrawn"

# The mirror: a literal, which the grep can see and accepts.
write_regions "$work/literal.cr" emitted_as_a_literal
write_source "$work/literal-src" literal:emitted_as_a_literal
expect 0 "the grep check accepts the same name spelled as a literal" -- \
  bash "$promise_check" "$work/literal.cr" "$work/literal-src"

# --- the grep check's own direction, both ways ---------------------------

write_regions "$work/nothing.cr"
expect 2 "an empty PROMISED is an error, not an empty pass" -- \
  bash "$promise_check" "$work/nothing.cr" "$work/literal-src"

write_regions "$work/other.cr" some_other_name
expect 1 "a literal that is not promised is refused" -- \
  bash "$promise_check" "$work/other.cr" "$work/literal-src"

# --- a region recorded through `record_in_serve_band` ---------------------
#
# Pull's field, its text, its selection and its caret, and Send's line,
# are recorded through that helper, so the grep above saw none of them
# and an unpromised one was caught only by the runtime sweep after a full
# recording (plan 283 backlog, lane-sendui, 2026-11-16). The pair: the
# helper's name, unpromised, is refused; the same fixture promised passes.
write_regions "$work/band-unpromised.cr" some_other_name
write_source "$work/band-src" serveband:recorded_in_a_band
expect 1 "a region recorded through record_in_serve_band and not promised is refused" -- \
  bash "$promise_check" "$work/band-unpromised.cr" "$work/band-src"

write_regions "$work/band-promised.cr" recorded_in_a_band
expect 0 "...and the same region promised is accepted" -- \
  bash "$promise_check" "$work/band-promised.cr" "$work/band-src"

# --- `--partial`: which half survives an incomplete corpus ---------------
#
# The rules here do not all need the same evidence, and that is the
# whole of this section. A rule that asserts a **presence** -- this name
# really is in a manifest, this name really is in `PROMISED` -- stays
# sound however many scenarios failed around it. A rule that asserts an
# **absence** does not: a failed scenario may have written no manifest,
# so a name only that frame draws reads as drawn by nothing.
#
# `harness.sh` passes `--partial` on a red run for exactly that reason,
# and every case below is paired with its opposite, because "the flag
# suppresses a finding" and "the flag suppresses everything" look
# identical from a green run.

expect 0 "--partial holds back a promised name no frame drew" -- \
  bash "$drawn_check" "$work/undrawn.cr" "$work/agree" --partial
expect 1 "...and the identical tree without the flag still refuses it" -- \
  bash "$drawn_check" "$work/undrawn.cr" "$work/agree"

expect 1 "--partial still refuses a drawn region that is not promised" -- \
  bash "$drawn_check" "$work/unpromised.cr" "$work/agree" --partial
expect 0 "...and passes the tree where that presence is absent" -- \
  bash "$drawn_check" "$work/agree.cr" "$work/agree" --partial

# The table has both polarities in it too, and the absence half is
# gated with the rest. A `unpromised` entry naming something no frame
# draws any more is "this entry outlived what it covered" -- true only
# over a complete corpus.
partial_table="$work/table-unpromised"
printf 'zeta|unpromised|a fixture entry, covering a name this fixture never draws\n' \
  >"$partial_table"
expect 1 "a table entry whose name no frame draws any more is refused" -- \
  env REGION_DRAWN_TABLE="$partial_table" \
  bash "$drawn_check" "$work/agree.cr" "$work/agree"
expect 0 "...and --partial holds that back too, being the same absence" -- \
  env REGION_DRAWN_TABLE="$partial_table" \
  bash "$drawn_check" "$work/agree.cr" "$work/agree" --partial

# A typo'd flag must be an error rather than a quiet full run -- the
# failure this whole file exists to make impossible, one argument over.
expect 2 "an unknown third argument is an error, not a silent full run" -- \
  bash "$drawn_check" "$work/agree.cr" "$work/agree" --partal


# --- rule 5: a panel's region and the frame's overlay must agree (#514) --
#
# The rule that was missing when `Mode::MergePreview` was declared a
# region and left out of `App#modal_overlay`. Since #571 slice 3 it reads
# no list: a region drawn together with its `.border` ring is a covering
# panel, and must be the frame's overlay. Each case below writes its own
# frame: the panel's region, optionally its ring, and an overlay or null.
write_manifest_with_overlay() {
  local dir="$1" overlay="$2"
  shift 2
  mkdir -p "$dir"
  {
    echo "{"
    echo '  "regions": ['
    local first=1
    for name in "$@"; do
      [ "$first" -eq 0 ] && echo "    },"
      first=0
      echo "    {"
      echo "      \"name\": \"$name\","
      echo '      "bbox": ['
      echo "        0,"
      echo "        0,"
      echo "        10,"
      echo "        10"
      echo "      ]"
    done
    [ "$first" -eq 0 ] && echo "    }"
    echo "  ],"
    if [ "$overlay" = "null" ]; then
      echo '  "overlay": null,'
    else
      echo '  "overlay": {'
      echo "    \"name\": \"$overlay\","
      echo '    "bbox": ['
      echo "      0,"
      echo "      0,"
      echo "      1,"
      echo "      1"
      echo "    ]"
      echo "  },"
    fi
    echo '  "images": []'
    echo "}"
  } >"$dir/frame.json"
}

write_regions "$work/panel.cr" panel.alpha panel.alpha.border
write_regions "$work/card.cr" body.card body.card.border
write_regions "$work/strip.cr" strip

# The defect itself, and the positive control for the rewrite: a panel's
# region and ring are drawn and the frame says nothing covers it. Both
# of this tree's unlisted panels, `panel.import_pick` and
# `panel.tracing`, are drawn correctly today, so no real frame can show
# the rule going red; this one can.
write_manifest_with_overlay "$work/panel-null" null panel.alpha panel.alpha.border
expect_saying 1 "reports no overlay" \
  "a covering panel (region + ring) with no overlay is refused (#514)" -- \
  bash "$drawn_check" "$work/panel.cr" "$work/panel-null"

# ...and its opposite, which is the case that makes the one above mean
# something: the identical frame with the overlay named.
write_manifest_with_overlay "$work/panel-named" panel.alpha panel.alpha panel.alpha.border
expect 0 "...and the same frame naming it as the overlay passes" -- \
  bash "$drawn_check" "$work/panel.cr" "$work/panel-named"

# A frame that names a *different* panel as its overlay: two covering
# panels in one frame, or the wrong one named.
write_manifest_with_overlay "$work/panel-wrong" some_other_panel panel.alpha panel.alpha.border
expect_saying 1 "names its overlay 'some_other_panel'" \
  "a covering panel with a different overlay named is refused" -- \
  bash "$drawn_check" "$work/panel.cr" "$work/panel-wrong"

# **No standing where there is no ring.** A strip -- burl's guidance and
# shader offers -- is a region with no border and no overlay, and must
# not be read as a covering panel. This is the case the umbrella `panel`
# region could not pass, which is why the rule keys off the ring.
write_manifest_with_overlay "$work/strip" null strip
expect 0 "a region with no border ring is not a covering panel" -- \
  bash "$drawn_check" "$work/strip.cr" "$work/strip"

# ...and a ring outside the `panel.` namespace. burl's write-conflict
# hover card draws `body.conflict_hover` and its ring and covers
# nothing; the first version of this rule read it as a covering panel
# and went red on the real corpus.
write_manifest_with_overlay "$work/card" null body.card body.card.border
expect 0 "a ring outside the panel. namespace is not a covering panel" -- \
  bash "$drawn_check" "$work/card.cr" "$work/card"

# Rule 5's absence half (the support seat, on d6f5be84): a corpus with
# no covering panel is refused, because it means the ring or the prefix
# changed shape and the rule has stopped looking. The positive control
# is the seat's own scenario: the same frame as `panel-named`, its ring
# renamed. With the minimum at its real value of 1 it goes red...
write_regions "$work/ring.cr" panel.alpha panel.alpha.ring
write_manifest_with_overlay "$work/ring-renamed" panel.alpha panel.alpha panel.alpha.ring
expect_saying 1 "rule 5 found 0 covering-panel" \
  "a corpus whose rings were renamed is refused, not passed with 0 checked" -- \
  env REGION_DRAWN_MIN_PANELS=1 \
  bash "$drawn_check" "$work/ring.cr" "$work/ring-renamed"

# ...while the frame with its ring intact passes at the same minimum...
expect 0 "...and the same frame with its ring intact passes at a minimum of 1" -- \
  env REGION_DRAWN_MIN_PANELS=1 \
  bash "$drawn_check" "$work/panel.cr" "$work/panel-named"

# ...and --partial holds the refusal back: a holed corpus may just be
# missing every panel frame. The absence control, on a subset with no
# panel in it at all.
expect 0 "...and --partial holds the zero back, being an absence" -- \
  env REGION_DRAWN_MIN_PANELS=1 \
  bash "$drawn_check" "$work/strip.cr" "$work/strip" --partial

# ...and PER PANEL (the support seat, on slice 4): the zero refusal
# counts (frame, panel) pairs, so one panel slipping out passes it. The
# shape only this can catch is a panel whose region and ring are both
# still drawn -- so rules 1 and 2 are satisfied -- but never in the same
# frame, so rule 5 never checks it. Measured on a real corpus copy with
# panel.serve's region moved off its frame: HEAD's script said ok with
# 59 covering-panel frames; this names panel.serve.
write_regions "$work/apart.cr" panel.alpha panel.alpha.border panel.beta panel.beta.border
write_manifest_with_overlay "$work/apart-a" panel.alpha panel.alpha panel.alpha.border
write_manifest_with_overlay "$work/apart-b" null panel.beta
write_manifest_with_overlay "$work/apart-c" null panel.beta.border
mkdir -p "$work/apart"
cp "$work/apart-a/frame.json" "$work/apart/a.json"
cp "$work/apart-b/frame.json" "$work/apart/b.json"
cp "$work/apart-c/frame.json" "$work/apart/c.json"
expect_saying 1 "panel.beta is promised with its" \
  "a covering panel whose region and ring never share a frame is named" -- \
  bash "$drawn_check" "$work/apart.cr" "$work/apart"

# ...and --partial holds it back, being an absence.
expect 0 "...and --partial holds the per-panel absence back" -- \
  bash "$drawn_check" "$work/apart.cr" "$work/apart" --partial

# The count on the ok line is how a green run says it looked: one
# covering-panel frame in this corpus of one.
expect_saying 0 "1 covering-panel frame(s) checked" \
  "the ok line counts the covering-panel frames it checked" -- \
  bash "$drawn_check" "$work/panel.cr" "$work/panel-named"


# --- #528: the reserved list, in every shape the formatter keeps -------
#
# Branch 3 of both checks -- *this name is reserved and a frame draws it
# after all* -- had **never executed with a name in it**, in either
# script, because the awk required `%w[` and the constant is declared
# `RESERVED = [] of String`. It failed safe while the list was empty and
# would have failed silent the moment somebody promoted the first name:
# the one-line form made the old awk swallow 44 following lines of
# comment and code as "names", which then matched nothing and reported
# clean.
#
# Each shape gets its red *and* its green, and the red asserts the
# sentence rather than the exit code -- see `expect_saying` for why an
# exit code cannot tell branch 3 from branch 1 here.
for shape in multiline oneline array; do
  write_regions_shaped "$work/res-$shape.cr" "$shape" "alpha" "future_name"

  write_manifest_dir "$work/res-$shape-drawn" alpha future_name
  expect_saying 1 "is in RESERVED and a frame draws it" \
    "a reserved name a frame draws is refused ($shape)" -- \
    bash "$drawn_check" "$work/res-$shape.cr" "$work/res-$shape-drawn"

  # ...and the green, which is the state the tree is actually in: the
  # name is reserved, nothing draws it, and that is not a finding.
  write_manifest_dir "$work/res-$shape-undrawn" alpha
  expect 0 "a reserved name nothing draws is not a finding ($shape)" -- \
    bash "$drawn_check" "$work/res-$shape.cr" "$work/res-$shape-undrawn"
done

# The two states that are not "empty" and must not be reported as it.
write_regions_shaped "$work/res-unparsed.cr" unparsed "alpha" ""
expect_saying 2 "could not read its shape" \
  "a RESERVED whose opener is new is refused, not read as empty" -- \
  bash "$drawn_check" "$work/res-unparsed.cr" "$work/res-multiline-undrawn"

write_regions_shaped "$work/res-missing.cr" missing "alpha" ""
expect_saying 2 "could not locate the RESERVED declaration" \
  "a RESERVED that is not there is refused, not read as empty" -- \
  bash "$drawn_check" "$work/res-missing.cr" "$work/res-multiline-undrawn"

# And the state the real tree is in, which must stay a pass: located,
# and holding nothing.
write_regions_shaped "$work/res-empty.cr" empty "alpha" ""
expect 0 "an empty RESERVED that IS located is a pass" -- \
  bash "$drawn_check" "$work/res-empty.cr" "$work/res-multiline-undrawn"

# The same three shapes through the other script, which shares the block.
write_source "$work/res-src" literal:alpha
for shape in multiline oneline array; do
  expect 0 "the promise check reads a reserved name too ($shape)" -- \
    bash "$promise_check" "$work/res-$shape.cr" "$work/res-src"
done
expect_saying 2 "could not locate the RESERVED declaration" \
  "...and refuses a missing RESERVED as well" -- \
  bash "$promise_check" "$work/res-missing.cr" "$work/res-src"

# --- #533: a path whose relative form carries an `=` --------------------
#
# **An awk file operand that looks like `name=value` before its first
# `/` is a variable assignment, not a filename**, so awk fell back to
# reading stdin and extracted nothing -- while the message blamed the
# manifest's shape and sent its reader to inspect well-formed JSON.
#
# The case has to use a **relative** path and that is not a detail: a
# leading `/` disqualifies the operand from being an assignment, so an
# absolute path containing an `=` reads correctly on the unfixed code
# and the case cannot fail. Measured both ways before this was written.
run_in() {
  local dir="$1"
  shift
  (cd "$dir" && "$@")
}

# The script's own path has to be absolute here, because the point of
# the case is that the *manifest directory* is relative -- `$drawn_check`
# is built off a `$root` that may be relative too, and a `cd` would take
# it with it. Only one path in this case is allowed to be relative.
drawn_check_abs="$(cd "$(dirname "$drawn_check")" && pwd)/$(basename "$drawn_check")"

mkdir -p "$work/out=/eq"
cp "$work/res-multiline-undrawn"/*.json "$work/out=/eq/"
expect 0 "a manifest dir whose relative path holds an = is read, not stdin" -- \
  run_in "$work" bash "$drawn_check_abs" "$work/res-multiline.cr" "out=/eq"

if [ "$failures" -ne 0 ]; then
  echo "region-check-selftest: $failures of $checked case(s) failed" >&2
  exit 1
fi
echo "region-check-selftest: ok -- $checked case(s), each against its opposite"
