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
headers() { grep -c "^# $1	" "$2"; }   # how many lines carry this header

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
  # Read the real objects. A `git replace` of the measured commit with one
  # whose tree already holds a later change made that change vanish from
  # the diff, while rev-parse still returned the real sha (burl-support2's
  # break pass of 4160a6e9).
  export GIT_NO_REPLACE_OBJECTS=1
  rec="$(header commit "$S")"; want="$(git -C "$W" rev-parse HEAD)"
  opset="$(header operator-set "$S")"; now="$(head -1 "$here/OPERATOR_SET")"
  rows="$(grep -c -v -e '^#' -e '^$' "$S")"   # a blank line is not a survivor
  # A file with a header and no rows is the shape a broken run produces,
  # and it is the flattering shape: zero survivors reads as a clean tree.
  if [ "$rows" = "0" ]; then
    echo "mutation: $S records ZERO survivors." >&2
    echo "  Every known failure mode of this oracle produces fewer survivors, so" >&2
    echo "  an empty file is the shape a broken run makes. Confirm the run's" >&2
    echo "  assert_ran counts and its baseline before tagging on it." >&2
    exit 1
  fi
  # The header must be ONE full sha that names a commit. A name is not a
  # measurement: `HEAD`, a tag or a branch resolves to whatever is being
  # tagged, so it is its own ancestor with an empty diff and passed every
  # check below (burl-support's break pass of 0e308b2d). An abbreviation
  # can become ambiguous, and `HEAD~1` moves.
  if [ "$(headers commit "$S")" != "1" ]; then
    echo "mutation: $S has $(headers commit "$S") commit lines; it must have exactly one." >&2
    exit 1
  fi
  # One comparison does all of it: a commit resolves to its full lowercase
  # sha, so the header equals what it resolves to only when it IS that sha.
  # A name, an abbreviation, `HEAD~1` or a sha naming nothing all differ.
  if [ "$(git -C "$W" rev-parse -q --verify "$rec^{commit}" 2>/dev/null)" != "$rec" ]; then
    echo "mutation: $S names '$rec' as its commit, which is not a full commit sha in this repository." >&2
    echo "  A name or an abbreviation resolves to whatever is there now, not to what was measured." >&2
    exit 1
  fi
  # Exactly one population, and only the two shapes survivors.sh writes.
  # A sample may gate a release (Paul ruled v1.74.0 measured by a sample);
  # the line below prints which it was, and the notes must say so too.
  p="$(header population "$S")"
  if [ "$(headers population "$S")" != "1" ] || ! [[ "$p" == whole || "$p" =~ ^sample\ .+ ]]; then
    echo "mutation: $S must carry exactly one population line, 'whole' or 'sample ...'; it has $(headers population "$S") ('$p')." >&2
    echo "  A file that does not say what it measured cannot say what its number is about." >&2
    exit 1
  fi
  # The file names the commit it MEASURED, and that cannot be the commit
  # that carries it: committing the file makes a new HEAD, and a commit
  # cannot contain its own hash. Requiring the two to be equal made a
  # committed file impossible to tag on. Every release from a6d5c8b1 (the
  # gate) to v1.73.0 was tagged by hand past this check, each one's notes
  # saying UNMEASURED, so the measured path had never once worked.
  #
  # So HEAD may be the measured commit plus the release's own bookkeeping,
  # and nothing else: this file, VERSION, and the release notes. An
  # allowlist, not a list of source directories. Any other change since
  # the measurement -- a spec that kills a survivor, a source edit that
  # moves a site, a compiler bump -- makes the number about another tree,
  # and the refusal names the paths.
  if [ "$rec" != "$want" ]; then
    if ! git -C "$W" merge-base --is-ancestor "$rec" "$want" 2>/dev/null; then
      echo "mutation: $S was recorded against $(printf '%.8s' "$rec")," >&2
      echo "  and you are tagging $(printf '%.8s' "$want"), which does not descend from it." >&2
      echo "  The number is about a different tree." >&2
      exit 1
    fi
    # One diff, read twice. Captured and checked before anything filters
    # it: a diff that fails prints nothing, and nothing filtered is an
    # empty list, which passed (burl-support2, reading 0e308b2d).
    # --ignore-submodules=none: with diff.ignoreSubmodules=all in the
    # repo's config, a gitlink added outside the allowlist did not show
    # (burl-support2's break pass of 4160a6e9).
    if ! changed="$(git -C "$W" diff --no-renames --ignore-submodules=none --name-status "$rec" "$want")"; then
      echo "mutation: could not diff $(printf '%.8s' "$rec")..$(printf '%.8s' "$want"), so what changed since the measurement is unknown." >&2
      exit 1
    fi
    # Nothing is deleted after a measurement: the release adds notes and
    # rewrites VERSION and this file. A spec RENAMED into the allowlist is
    # a deletion, and with git's default rename detection it was reported
    # by its new path alone and passed (burl-support's break pass of
    # 0e308b2d). --no-renames above is what makes it show as one.
    gone="$(printf '%s\n' "$changed" | awk -F'\t' '$1 == "D" {print $2}')"
    if [ -n "$gone" ]; then
      echo "mutation: $(printf '%.8s' "$want") has deleted files since $S was measured at $(printf '%.8s' "$rec"):" >&2
      printf '%s\n' "$gone" | sed 's/^/    /' >&2
      echo "  A release never deletes anything. The number is about a different tree." >&2
      exit 1
    fi
    extra="$(printf '%s\n' "$changed" | awk -F'\t' 'NF {print $2}' \
      | grep -vxE 'mutation/survivors\.tsv|VERSION|docs/release/v[0-9][0-9.]*\.md')"
    if [ -n "$extra" ]; then
      echo "mutation: $S was recorded against $(printf '%.8s' "$rec"), and since then" >&2
      echo "  $(printf '%.8s' "$want") has changed more than the release's own files:" >&2
      printf '%s\n' "$extra" | sed 's/^/    /' >&2
      echo "  Only mutation/survivors.tsv, VERSION and docs/release/v*.md may change" >&2
      echo "  after a measurement. The number is about a different tree." >&2
      exit 1
    fi
  fi
  if [ "$opset" != "$now" ]; then
    echo "mutation: $S was recorded under operator set '$opset' and mutation/OPERATOR_SET now says '$now'." >&2
    echo "  A different operator set is a different population; the survivors are not comparable." >&2
    exit 1
  fi
  echo "mutation: survivors file is about this tree ($(printf '%.8s' "$rec") measured, $(printf '%.8s' "$want") tagged), operator set $opset, population $p, $rows survivor(s)."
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
  # A sample's file lacks every key that was not drawn, and the set
  # difference below reads a missing key as killed. Comparing a sample
  # with the whole tree reports nearly every undrawn survivor as progress.
  # So each file must say, once, that it is `whole`, exactly. That is an
  # allowlist: a denylist of `sample*` passed `Sample`, ` sample`, a file
  # with no line and a file with two (burl-support's break pass of
  # 0e308b2d).
  for f in "$O" "$N"; do
    if [ "$(headers population "$f")" != "1" ]; then
      echo "mutation: $f has $(headers population "$f") population lines; compare needs exactly one, saying whole." >&2
      echo "  A file that does not say what it measured may be a sample, and compare would" >&2
      echo "  read every key a sample did not draw as killed." >&2
      exit 1
    fi
    if [ "$(header population "$f")" != "whole" ]; then
      echo "mutation: $f is not a whole-tree run ($(header population "$f"))." >&2
      echo "  compare reads every key a sample did not draw as killed, so it would" >&2
      echo "  report progress nobody made. Compare a sample per key, over the sites it drew." >&2
      exit 1
    fi
  done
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
