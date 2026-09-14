#!/usr/bin/env bash
# The survivors file's three questions (#532).
#
#   mutation/ratchet.sh fresh   <survivors> <worktree>   -- is it about THIS tree?
#   mutation/ratchet.sh audit   <survivors> <decisions>  -- is every survivor ruled?
#   mutation/ratchet.sh compare <old> <new>              -- what moved?
#
# `fresh` is what the tag recipe calls. The other two are for a person.
#
# ## Why the loudness lives on the tag and not in `just check`
#
# Paul's stated risk: *the slow one stops being run and nobody notices*,
# and a number that silently stops updating is worse than no number
# because it keeps being quoted.
#
# The obvious answer -- red in `just check` on a stale file -- is wrong
# here twice. It reds every lane for a run no lane is allowed to do
# (Paul ruled the mutation gate PRE-RELEASE, not per-lane), and the fix
# everybody then reaches for is bumping the threshold. So the refusal
# goes where the run is supposed to have happened: **you cannot cut a
# tag without a survivors file recorded against the tree you are
# tagging.**
#
# That is one decision with two halves, and each is why the other is
# safe. **No `just` recipe** to run a mutation pass, because a
# lane-facing entry point invites it into the loop it was ruled out of
# -- and the absence is not silence, because the tag refuses. **A tag
# refusal**, because with no lane-facing entry point nothing else would
# ever notice the file had gone stale.
set -uo pipefail
cmd="${1:?fresh|audit|compare}"; shift

header() { sed -n "s/^# $1\t//p" "$2" | head -1; }

case "$cmd" in
fresh)
  S="${1:?survivors file}"; W="${2:?worktree}"
  here="$(cd "$(dirname "$0")" && pwd)"
  if [ ! -s "$S" ]; then
    echo "mutation: no survivors file at $S." >&2
    echo "  The mutation run is a PRE-RELEASE gate and there is no recipe for it;" >&2
    echo "  see mutation/README.md. A tag without one names a tree nobody measured." >&2
    exit 1
  fi
  rec="$(header commit "$S")"; want="$(git -C "$W" rev-parse HEAD)"
  opset="$(header operator-set "$S")"; now="$(head -1 "$here/OPERATOR_SET")"
  rows="$(grep -vc '^#' "$S")"
  # A file with a header and no rows is the shape a broken run produces,
  # and it is the flattering shape: zero survivors reads as a clean tree.
  if [ "$rows" = "0" ]; then
    echo "mutation: $S records ZERO survivors." >&2
    echo "  Every known failure mode of this oracle produces fewer survivors, so" >&2
    echo "  an empty file is the shape a broken run makes. Confirm the run's" >&2
    echo "  assert_ran counts and its baseline before tagging on it." >&2
    exit 1
  fi
  if [ "$rec" != "$want" ]; then
    echo "mutation: $S was recorded against $(printf '%.8s' "$rec")," >&2
    echo "  and you are tagging $(printf '%.8s' "$want"). The number is about a different tree." >&2
    exit 1
  fi
  if [ "$opset" != "$now" ]; then
    echo "mutation: $S was recorded under operator set '$opset' and mutation/OPERATOR_SET now says '$now'." >&2
    echo "  A different operator set is a different population; the survivors are not comparable." >&2
    exit 1
  fi
  echo "mutation: survivors file is about this tree ($(printf '%.8s' "$want")), operator set $opset, $rows survivor(s)."
  ;;

audit)
  S="${1:?survivors file}"; D="${2:?decisions file}"
  undecided=0
  while IFS=$'\t' read -r key rest; do
    case "$key" in ''|'#'*) continue ;; esac
    if ! awk -F'\t' -v k="$key" '!/^#/ && $2==k {found=1} END{exit !found}' "$D"; then
      printf '  ?  %s\n' "$key"; undecided=$((undecided+1))
    fi
  done < "$S"
  if [ "$undecided" -gt 0 ]; then
    echo "mutation: $undecided surviving mutant(s) nobody has ruled on." >&2
    echo "  A survivor with no verb is not a finding and not a decision -- it is" >&2
    echo "  an open question, and the list stops being readable once they" >&2
    echo "  accumulate. Verbs are in mutation/decisions.tsv's header." >&2
    exit 1
  fi
  echo "mutation: every surviving mutant is ruled."
  ;;

compare)
  O="${1:?old survivors}"; N="${2:?new survivors}"
  export LC_ALL=C
  grep -v '^#' "$O" | cut -f1 | sort -u > /tmp/.ratchet-old.$$
  grep -v '^#' "$N" | cut -f1 | sort -u > /tmp/.ratchet-new.$$
  echo "killed since the last record (progress):"
  comm -23 /tmp/.ratchet-old.$$ /tmp/.ratchet-new.$$ | sed 's/^/  - /' || true
  echo "new survivors (findings):"
  comm -13 /tmp/.ratchet-old.$$ /tmp/.ratchet-new.$$ | sed 's/^/  + /' || true
  printf 'unchanged: %s\n' "$(comm -12 /tmp/.ratchet-old.$$ /tmp/.ratchet-new.$$ | grep -c .)"
  rm -f /tmp/.ratchet-old.$$ /tmp/.ratchet-new.$$
  ;;
*) echo "unknown: $cmd" >&2; exit 2 ;;
esac
