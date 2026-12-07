#!/usr/bin/env bash
# Write the survivors file from a run's results.tsv (#532).
#
#   mutation/survivors.sh <results.tsv> <worktree> <commit-it-was-run-at> <population>
#
# ## Whole tree or sample: the header has to say which
#
# <population> is `whole`, or `sample <what was drawn, from what, and
# with which seed>`. It is written into the header as `# population`.
# There is no default, because nothing in the rows can tell the two
# apart: a sample's file simply lacks every key that was not drawn.
# `ratchet.sh compare` reads a missing key as killed, which it reports as
# progress, so a sample compared with a whole-tree file reports most of
# the tree as newly tested. `compare` refuses a sample for that reason,
# and it can only refuse what the header declares.
#
# ## The key is NOT a line number
#
# A survivor keyed by `file:line` churns on every edit above it: it
# vanishes when a line is inserted (which reads as PROGRESS) and
# reappears one line down (which reads as a NEW FINDING), with nothing
# having changed. Measured over `v1.49.1..v1.50.0`: `tools.cr` shifted
# 6784 of 6787 lines, `app_body.cr` 2085 of 3473.
#
# So the key is `file + operator + token + enclosing def + a hash of the
# line's own text`. A def that moves down its file is the same def; a
# line that moves is the same line; a line whose TEXT changes is a
# different site, which is correct -- the code it names is not the code
# that survived.
set -uo pipefail
R="${1:?results.tsv}"; W="${2:?worktree}"; AT="${3:?commit the results were produced at}"
POP="${4:-}"
case "$POP" in
  whole | 'sample '?*) ;;
  *)
    echo "survivors: REFUSING -- name the population: 'whole', or 'sample <what was drawn>' (got '$POP')." >&2
    echo "  A sample's file lacks every key that was not drawn, and compare reads a missing key as killed." >&2
    exit 2
    ;;
esac
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"
mut_require_stdin_hash md5sum d0a466a6cfbef830d2a96a10bf3e7993 || exit 2

[ -s "$R" ] || { echo "survivors: REFUSING -- $R is empty or missing" >&2; exit 2; }
[ "$(awk 'NR>1' "$R" | grep -c .)" -gt 0 ] || { echo "survivors: REFUSING -- $R has a header and no rows" >&2; exit 2; }

# **Exact equality, not a diff over `src`.** The first version compared
# `backend/src ui/src` and argued a spec moving in between changes no
# line this file names. True about the LINES and false about the RESULT:
# a spec added in between can KILL a survivor, so the file would record
# as surviving a mutant that no longer does.
#
# Caught on its first use. `122a8889..22737ece` changes no src at all --
# it adds two spec files written to kill two of the survivors in this
# very run. The src comparison passed and blessed a file wrong about two
# of its thirteen rows.
if [ "$(git -C "$W" rev-parse "$AT")" != "$(git -C "$W" rev-parse HEAD)" ]; then
  echo "survivors: REFUSING -- results produced at $(git -C "$W" rev-parse --short "$AT"), this tree is $(git -C "$W" rev-parse --short HEAD)." >&2
  echo "  A commit in between can add a spec that kills a survivor, so this file" >&2
  echo "  would record as surviving a mutant that no longer does." >&2
  git -C "$W" log --oneline "$AT"..HEAD 2>/dev/null | sed 's/^/    /' >&2
  exit 2
fi

commit="$(git -C "$W" rev-parse HEAD)"
opset="$(head -1 "$here/OPERATOR_SET")"
[ "$(git -C "$W" status --porcelain | grep -vE '(^\?\? mutation/|__mut_entry\.cr$)' | grep -c .)" = "0" ] \
  || { echo "survivors: REFUSING -- $W is dirty, so the commit this file records is not the tree that was measured" >&2; exit 2; }

enclosing() {
  awk -v want="$2" '
    NR<=want && /^[ \t]*(private +)?(def|macro) +/ {
      d=$0; sub(/^[ \t]*(private +)?(def|macro) +(self\.)?/,"",d); sub(/[^A-Za-z0-9_?!=<>[\]+*\/-].*$/,"",d); last=d }
    END { print (last=="" ? "(top-level)" : last) }' "$1"
}

# Does the line this row names still hold the token the row claims?
#
# **`assert_landed` in the runner is a SHAPE check where the question is
# IDENTITY**, and a1 established the difference the hard way: the runner
# takes the sites file and the worktree as independent arguments and
# never checks they agree. A site that drifted -- #519 moved
# `smart_view.cr:748` by nineteen lines -- lands the edit on the WRONG
# line, which builds, scores, and is recorded under the intended line's
# name. One file dirty, no `MUTATE-FAILED`, one added and one deleted:
# **a drifted site satisfies every condition `assert_landed` tests.**
#
# In that run it was caught by luck, because line 748 happened to be a
# comment. This asks the question luck answered: at record time, the last
# moment before a number becomes durable, does the named line actually
# contain the operator's token.
#
# It cannot catch a drift that lands on a line carrying the same token --
# nothing at this layer can, and that is the runner's to fix. It converts
# the common case from silent to loud.
#
# A token `tok#k` is the k-th occurrence on its line (`sites.awk`): the
# line is checked for `tok`, and the `#k` stays in the key, so two
# survivors of one token on one line are two rows, not one.
token_present() {                  # token_present <file> <line> <op> <tok>
  local t tok="${4%#*}"; t="$(sed -n "${2}p" "$1" | sed 's/^[ \t]*//; s/[ \t]*$//')"
  case "$3" in
    EARLY_EXIT)   printf '%s' "$t" | grep -qE '^(return|next|break)([ \t]|$)' ;;
    NUM_LITERAL)  printf '%s' "$t" | grep -qE '^[A-Z][A-Z0-9_]*[ \t]*=[ \t]*-?[0-9]' ;;
    COND_INVERT|BOOL_LITERAL)
                  printf '%s' "$t" | grep -qE "(^|[^A-Za-z0-9_])$tok([^A-Za-z0-9_?!]|$)" ;;
    *)            printf '%s' "$t" | grep -qF -- "$tok" ;;
  esac
}

linehash() { sed -n "${2}p" "$1" | sed 's/^[ \t]*//; s/[ \t]*$//' | md5sum | cut -c1-8; }

printf '# burl mutation survivors -- #532\n#\n'
printf '# commit\t%s\n# operator-set\t%s\n# population\t%s\n# recorded\t%s\n#\n' \
  "$commit" "$opset" "$POP" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '# A SHORT SURVIVORS FILE IS NEVER SELF-EVIDENTLY GOOD NEWS.\n'
printf '# Every known failure mode of this oracle produces FEWER survivors --\n'
printf '# an unrestored tree, a baseline whose run never happened, a baseline\n'
printf '# missing a failure it should hold. Three mechanisms, one direction,\n'
printf '# exit status 0 in all three. A run with suspiciously few survivors is\n'
printf '# a SUSPECT run, not a good result. The reverse needs no such\n'
printf '# suspicion: nothing here is known to invent a survivor.\n#\n'
printf '# EVERY ROW IS AN ADDRESS, AND AN ADDRESS IS A PROMISE.\n'
printf '# A rate over strata survives a drifted site -- a mutant applied to a\n'
printf '# different line of the same file with the same operator is still a\n'
printf '# legitimate member of that stratum. A SURVIVORS FILE DOES NOT: its\n'
printf '# whole content is a file:line pointing a reader at code to go and\n'
printf '# look at, and a drifted one is internally consistent, sums correctly,\n'
printf '# and sends every reader to the wrong line.\n#\n'
printf '# So this file rests on TWO guarantees and names both:\n'
printf '#   1. the runner asserting the sites file and the worktree agree --\n'
printf '#      identity, not shape. Shape is one-file-dirty plus one-added\n'
printf '#      one-deleted, and a DRIFTED SITE SATISFIES ALL OF IT.\n'
printf '#   2. this writer checking, at record time, that each named line\n'
printf '#      still holds its operator token.\n#\n'
printf '# (2) is a BACKSTOP and not a substitute: it cannot catch a drift that\n'
printf '# lands on a line carrying the same token. A survivors file produced by\n'
printf '# a runner without (1) is not recoverable afterwards, which is why the\n'
printf '# dependency is written here rather than assumed.\n#\n'

awk -F'\t' -f "$here/chain.awk" "$R" || exit 3

printf '# key\tfile\toperator\ttoken\tdef\tline-hash\tstage\tlast-seen-line\n'
awk -F'\t' 'NR>1 && ($9=="SURVIVED" || $9=="AFFINE-SURVIVOR") {print $2"\t"$3"\t"$4"\t"$5"\t"$9}' "$R" \
  | sort -t"$(printf '\t')" -k1,1 -k2,2n \
  | while IFS="$(printf '\t')" read -r f ln op tok verdict; do
      if ! token_present "$W/$f" "$ln" "$op" "$tok"; then
        echo "survivors: REFUSING -- $f:$ln does not hold a $op token '$tok'." >&2
        echo "  The results name a site this tree does not have. A sites file and a" >&2
        echo "  worktree that disagree put the edit on the wrong line, and the row is" >&2
        echo "  then recorded under the intended line's name." >&2
        echo "  line reads: $(sed -n "${ln}p" "$W/$f" | sed 's/^[ \t]*//')" >&2
        exit 4
      fi
      d="$(enclosing "$W/$f" "$ln")"
      h="$(linehash "$W/$f" "$ln")"
      case "$verdict" in SURVIVED) stage=both-suites ;; *) stage=affine-only ;; esac
      printf '%s|%s|%s|%s|%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$f" "$op" "$tok" "$d" "$h" "$f" "$op" "$tok" "$d" "$h" "$stage" "$ln"
    done
