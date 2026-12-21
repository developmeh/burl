#!/usr/bin/env bash
# Cross-check scenarios.tsv against expect/ and golden/ (#205).
#
# The one gap in the render suite that no run of the render suite can
# surface. The harness is loud about a scenario with no golden and about
# rules that fail; it is completely silent about the third case, because
# `rules.cr` reads an expectations file only `if File.exists?` -- so a
# scenario with no `.rules` at all is checked against the built-in
# invariants and nothing else, forever, and reports `ok` the entire
# time. That is not the same failure as a wrong expectation. A wrong one
# fails loudly and gets fixed; a missing one is indistinguishable from a
# passing check.
#
# This is coreutils and nothing else -- no Xvfb, no GL, no burl-ui,
# milliseconds -- which is what lets it run in three places that would
# otherwise each have their own idea of the rule:
#
#   just render / just goldens   before either spends three minutes
#   checks.burl-render-census    inside `nix flake check`, i.e. `just check`
#
# One script rather than a recipe and a reimplementation, on
# `nix/diagrams/flake-module.nix`'s reasoning: a check that can disagree
# with the local loop that told you it was safe to commit is worse than
# not having the local loop.
#
# ## Why every failure here is a refusal
#
# The no-`.rules` list used to be a warning, because seventeen of the
# then-170 scenarios were in that state and were assumed deliberate --
# "the theme and settings scenarios, whose whole assertion is the
# golden". #205 walked all seventeen and that assumption did not
# survive. Not one was a decision, and the two groups that sentence
# named were the worst of them rather than the exempt ones: the three
# `theme-*` scenarios never asserted which scheme was live, though the
# `theme` rule existed and the six theme-editor frames beside them all
# used it, and `settings-autosave-interval` differs from
# `settings-open` by eighty-seven pixels inside an 8x12 box -- one digit
# in a spinner -- with a golden as the only thing standing behind it.
#
# There is deliberately **no way to mark a scenario "expectations not
# needed"**. It was considered and rejected: an escape hatch is a thing
# the next scenario inherits by copying its neighbour, and nothing here
# can tell a considered waiver from a pasted one. The floor is low
# enough not to need one -- every frame has a mode, and `mode Settings`
# is a cheap, true, falsifiable statement -- so a frame with nothing
# else to say costs a line rather than an argument. If one ever really
# needs the argument, it should be an argument somebody has.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# A name on two lines is the one mistake `merge=union` (.gitattributes)
# makes without a conflict: two branches that edit the same row get both
# rows back. Both would render to one golden and one output file, so
# whichever finished last would win. The list is made unique after this,
# so every comparison below sees each name once and its message stays
# true.
awk -F'\t' '!/^#/ && $1 != "" { print $1 }' scenarios.tsv | sort > "$tmp/listed"
dups="$(uniq -d "$tmp/listed")"
sort -u "$tmp/listed" > "$tmp/scenarios"
ls expect | sed 's/\.rules$//' | sort > "$tmp/rules"
ls golden | sed 's/\.png$//'   | sort > "$tmp/goldens"

# #543 added a third per-scenario file type, so it gets the third orphan
# check. `external/<name>.write` names a frame and a statement to run
# through a second `Burl::Database`; one with no scenario line is a write
# nothing will ever perform.
#
# Guarded on the directory existing, unlike its two neighbours: those are
# load-bearing for every scenario and their absence is a broken checkout,
# while a tree that legitimately holds no external writes at all is an
# ordinary state this must not fail on.
if [ -d external ]; then
  # Open 360 put a second kind beside the writes, `<name>.hold` (the lock
  # hook), on the same terms: one with no scenario is a lock nothing takes.
  # And plan 285's untitled launch, `<name>.untitled`: one with no
  # scenario is a launch nothing makes.
  # Plan 411 ID1-ROOT's `<name>.identity` (an identity.json),
  # `<name>.ssh` (a ~/.ssh directory) and `<name>.agent` (a throwaway
  # ssh-agent): one with no scenario is a fixture nothing reads.
  # Plan 2542 ATREST L3's `<name>.ssh-wide` (its keys left as they came), the same.
  # Plan 430 RECIPE-TIMERS T2's `<name>.recipe-timer` (the timer stand-in)
  # and `<name>.recipe-timer-checks` (the timer's last-check file), the same.
  # Its `<name>.recipe-timer-program` (the program the timer would run), the same.
  # T4's `<name>.recipe-timer-list` (its list of notebooks), the same.
  # Plan 2623 slice 4's `<name>.queue` (a queue file the seed writes), the same.
  ls external | sed -E 's/\.(write|hold|untitled|identity|ssh|ssh-wide|agent|recipe-timer|recipe-timer-checks|recipe-timer-program|recipe-timer-list|queue)$//' | sort -u > "$tmp/externals"
else
  : > "$tmp/externals"
fi

# #538 added a fourth, on exactly #543's terms one line up.
# `seed/<name>.sql` holds the statements that build a scenario's world
# **before `App.new`**, on the app's own connection; one with no scenario
# line is a fixture nothing will ever open. Guarded on the directory
# existing for the same reason its neighbour is.
if [ -d seed ]; then
  ls seed | sed 's/\.sql$//' | sort > "$tmp/seeds"
else
  : > "$tmp/seeds"
fi

# Phrased to match the count grep in the root justfile's `check` recipe,
# which reads each check's numbers back out of `nix log` rather than
# trusting anybody's memory of them. Without the words "render
# scenario(s)" in it this check reports "its log has no counts", which
# is true and useless.
echo "$(wc -l < "$tmp/scenarios") render scenario(s) surveyed -- $(wc -l < "$tmp/rules") .rules, $(wc -l < "$tmp/goldens") goldens"

rc=0
if [ -n "$dups" ]; then
  echo "  scenario name(s) on more than one line of scenarios.tsv -- usually a" >&2
  echo "  union merge that kept both sides of an edited row; keep one:" >&2
  printf '    %s\n' $dups >&2
  rc=1
fi
norules="$(comm -23 "$tmp/scenarios" "$tmp/rules")"
if [ -n "$norules" ]; then
  echo "  $(printf '%s\n' "$norules" | wc -l) scenario(s) have no expect/*.rules and would be checked by" >&2
  echo "  the built-in invariants alone -- which reports ok forever (#205):" >&2
  printf '    %s\n' $norules >&2
  echo "  Write expect/<name>.rules.  There is deliberately no way to mark one as" >&2
  echo "  needing none; the floor is one line, and every frame has a mode." >&2
  rc=1
fi

# A `.rules` holding nothing but comments satisfies the check above and
# asserts exactly what no file asserts -- the same gap, one file later.
# `backend/spec/playground/harness.cr` refuses a scenario that asserts
# nothing for this reason (`Playground.judge`); this is that rule on the
# render side.
empty_rules=""
for f in expect/*.rules; do
  grep -qE '^[[:space:]]*[^[:space:]#]' "$f" || empty_rules="$empty_rules ${f#expect/}"
done
if [ -n "$empty_rules" ]; then
  echo "  expect/*.rules with no rule line in them -- comments only, which is the" >&2
  echo "  same as having no file at all:" >&2
  printf '    %s\n' $empty_rules >&2
  rc=1
fi

# Orphans in the other direction, and these have always been refusals: a
# `.rules` or a golden with no scenario line is dead weight that nothing
# will ever read again.
orphan_rules="$(comm -13 "$tmp/scenarios" "$tmp/rules")"
if [ -n "$orphan_rules" ]; then
  echo "  expect/*.rules with no scenario -- nothing will ever read these:" >&2
  printf '    %s\n' $orphan_rules >&2
  rc=1
fi
orphan_goldens="$(comm -13 "$tmp/scenarios" "$tmp/goldens")"
if [ -n "$orphan_goldens" ]; then
  echo "  golden/*.png with no scenario -- nothing will ever compare these:" >&2
  printf '    %s\n' $orphan_goldens >&2
  rc=1
fi
orphan_externals="$(comm -13 "$tmp/scenarios" "$tmp/externals")"
if [ -n "$orphan_externals" ]; then
  echo "  external/*.write, *.hold, *.untitled, *.identity, *.ssh, *.ssh-wide, *.agent, *.recipe-timer, *.recipe-timer-checks, *.recipe-timer-program, *.recipe-timer-list or *.queue with no scenario -- nothing will ever run these:" >&2
  printf '    %s\n' $orphan_externals >&2
  rc=1
fi
orphan_seeds="$(comm -13 "$tmp/scenarios" "$tmp/seeds")"
if [ -n "$orphan_seeds" ]; then
  echo "  seed/*.sql with no scenario -- nothing will ever open these:" >&2
  printf '    %s\n' $orphan_seeds >&2
  rc=1
fi
exit "$rc"
