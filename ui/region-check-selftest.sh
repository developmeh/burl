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
# ## Every case is paired with its opposite, and that is not symmetry
# ## for its own sake
#
# A run that only ever saw green fixtures would prove the scripts can
# say yes; a run that only ever saw red ones would prove they can say
# no. Neither alone is the claim.
#
# The `--partial` cases below are where this stops being a principle
# and starts being the only thing that works. **"The flag suppresses a
# finding" and "the flag suppresses everything" look identical from a
# green run.** The only way to tell them apart is to run the same tree
# twice, once with the flag and once without, and require different
# answers -- which is what those pairs do, in both directions.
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
# **empty** tables. An entry about this repo's `shader_offer` has
# nothing to say about a fixture called `alpha`, and its own
# both-directions check would fail every case with "the entry names
# something that is not in PROMISED any more" -- a true statement about
# a fixture and a meaningless one.
empty_table="$work/empty-table"
: >"$empty_table"
export REGION_DRAWN_TABLE="$empty_table"
export REGION_EXEMPTIONS="$empty_table"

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

if [ "$failures" -ne 0 ]; then
  echo "region-check-selftest: $failures of $checked case(s) failed" >&2
  exit 1
fi
echo "region-check-selftest: ok -- $checked case(s), each against its opposite"
