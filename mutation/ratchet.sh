#!/usr/bin/env bash
# The survivors file's three questions (#532).
#
#   mutation/ratchet.sh fresh   <survivors> <worktree>   -- is it about THIS tree?
#   mutation/ratchet.sh tag     <survivors> <notes> <worktree>
#                                  -- fresh, or declared unmeasured in the notes?
#   mutation/ratchet.sh audit   <survivors> <decisions>  -- is every survivor ruled?
#   mutation/ratchet.sh compare <old> <new>              -- what moved?
#
# `tag` is what the tag recipe calls, and it asks `fresh` first. The
# other two are for a person.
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
cmd="${1:?fresh|tag|audit|compare}"; shift

header() { sed -n "s/^# $1\t//p" "$2" | head -1; }
headers() { grep -c "^# $1	" "$2"; }   # how many lines carry this header

# Whether HEAD is the commit `rec` names plus the release's own files and
# nothing else, refusing with the paths when it is not. `fresh` asks it of
# a survivors file's commit, `tag` of the commit release notes declare the
# follow-up run will measure: either way the claim is about one tree, and
# this is what makes it the tree being tagged.
#   release_only <label> <recorded sha> <head sha> <worktree>
release_only() {
  local L="$1" rec="$2" want="$3" W="$4" changed gone extra
  [ "$rec" = "$want" ] && return 0
  if ! git -C "$W" merge-base --is-ancestor "$rec" "$want" 2>/dev/null; then
    echo "mutation: $L was recorded against $(printf '%.8s' "$rec")," >&2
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
    echo "mutation: $(printf '%.8s' "$want") has deleted files since $L was measured at $(printf '%.8s' "$rec"):" >&2
    printf '%s\n' "$gone" | sed 's/^/    /' >&2
    echo "  A release never deletes anything. The number is about a different tree." >&2
    exit 1
  fi
  extra="$(printf '%s\n' "$changed" | awk -F'\t' 'NF {print $2}' \
    | grep -vxE 'mutation/survivors\.tsv|VERSION|docs/release/v[0-9][0-9.]*\.md')"
  if [ -n "$extra" ]; then
    echo "mutation: $L was recorded against $(printf '%.8s' "$rec"), and since then" >&2
    echo "  $(printf '%.8s' "$want") has changed more than the release's own files:" >&2
    printf '%s\n' "$extra" | sed 's/^/    /' >&2
    echo "  Only mutation/survivors.tsv, VERSION and docs/release/v*.md may change" >&2
    echo "  after a measurement. The number is about a different tree." >&2
    exit 1
  fi
}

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
  release_only "$S" "$rec" "$want" "$W"
  if [ "$opset" != "$now" ]; then
    echo "mutation: $S was recorded under operator set '$opset' and mutation/OPERATOR_SET now says '$now'." >&2
    echo "  A different operator set is a different population; the survivors are not comparable." >&2
    exit 1
  fi
  echo "mutation: survivors file is about this tree ($(printf '%.8s' "$rec") measured, $(printf '%.8s' "$want") tagged), operator set $opset, population $p, $rows survivor(s)."
  ;;

tag)
  # What `just release` asks: may this tree be tagged? Yes when the
  # survivors file is fresh. Otherwise yes only when the release notes
  # DECLARE the release unmeasured, on exactly one line, exactly:
  #
  #   Mutation: unmeasured -- #532 run follows on <box> against <full sha>
  #
  # Paul, 2026-11-20 (question prompts, relayed by burl-coordinator):
  # v1.75.0 ships now, unmeasured, and #532 runs in parallel on its own
  # box, with any fixes going out as a patch release. The refusal stays;
  # what changes is that an unmeasured release can say so in the one
  # place a reader of the tag will see it, its message, instead of being
  # tagged by hand past the gate as every release before v1.74.0 was. A
  # missing file with no marker is still the silent skip, and refused.
  #
  # The declared commit is held to what `fresh` holds a measured one to:
  # a full sha, and HEAD is it plus the release's own files. The notes
  # cannot name HEAD, which carries them, so they name the commit the
  # release branch was cut from, and the run that follows measures that.
  S="${1:?survivors file}"; N="${2:?release notes}"; W="${3:?worktree}"
  export GIT_NO_REPLACE_OBJECTS=1
  if why="$(bash "$0" fresh "$S" "$W" 2>&1)"; then
    printf '%s\n' "$why"
    exit 0
  fi
  case "$N" in /*) rp="$(realpath -m --relative-to="$W" "$N")" ;; *) rp="$N" ;; esac
  # Read as committed: the tag's message is this file, and a marker only
  # in the working copy is a claim the tagged tree does not make.
  if ! notes="$(git -C "$W" show "HEAD:$rp" 2>/dev/null)" \
     || ! git -C "$W" diff --quiet HEAD -- "$rp" 2>/dev/null; then
    echo "mutation: $rp is not committed as it stands, so it cannot declare anything about the tag." >&2
    exit 1
  fi
  declared="$(printf '%s\n' "$notes" | grep '^Mutation:' || true)"
  n="$(printf '%s' "$declared" | grep -c . || true)"
  if [ "$n" = "0" ]; then
    echo "mutation: this tree is neither measured nor declared unmeasured." >&2
    printf '%s\n' "$why" | sed 's/^/  /' >&2
    echo "  Record a run against this commit, or declare the release unmeasured in" >&2
    echo "  $rp, on one line:" >&2
    echo "    Mutation: unmeasured -- #532 run follows on <box> against <full sha>" >&2
    exit 1
  fi
  if [ "$n" != "1" ]; then
    echo "mutation: $rp has $n Mutation: lines; it must have exactly one." >&2
    exit 1
  fi
  re='^Mutation: unmeasured -- #532 run follows on ([^ ]+) against ([0-9a-f]+)$'
  if ! [[ "$declared" =~ $re ]]; then
    echo "mutation: $rp's Mutation: line is not the exact marker:" >&2
    echo "    $declared" >&2
    echo "  It must read: Mutation: unmeasured -- #532 run follows on <box> against <full sha>" >&2
    exit 1
  fi
  box="${BASH_REMATCH[1]}"; sha="${BASH_REMATCH[2]}"
  if [ "$(git -C "$W" rev-parse -q --verify "$sha^{commit}" 2>/dev/null)" != "$sha" ]; then
    echo "mutation: $rp declares '$sha', which is not a full commit sha in this repository." >&2
    exit 1
  fi
  release_only "$rp's declared commit" "$sha" "$(git -C "$W" rev-parse HEAD)" "$W"
  echo "mutation: UNMEASURED, as $rp declares: #532 follows on $box against $(printf '%.8s' "$sha"); the tagged tree is that commit plus the release's own files."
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
