#!/usr/bin/env bash
# `crystal tool unreachable` across every binary, intersected, against a
# file of named decisions (#518 phase 0, A items 1 and 2).
#
# **Not wired into the flake yet, and that is deliberate.** It waits on
# Paul's pass over the defs it lists, and `unreachable-decisions.tsv`
# ships holding only its own format documentation. This refuses rather
# than baselining what it finds: a machine-written baseline is a record
# of what was there, and that file is meant to hold decisions.
#
# Usage: bash unreachable-check.sh <repo-root>
#
# ## The list is the intersection, and that is a decision with a reason
#
# A def unreachable in `burl-ui` and live in `burl-mcp` is not dead code.
# It is shared code, and deleting it breaks the other binary. Handing a
# reviewer a per-binary list would put live code in front of them as a
# deletion candidate, which is the fastest way to make somebody stop
# trusting the list.
#
# `unreachable-rules.sh` argues the subtlety that makes the intersection
# honest: it is over the binaries that *compile* each def, not over all
# of them, because `ui/src` is compiled only by `burl-ui` and a naive
# intersection would drop every UI def.
#
# The binaries each row is unreachable in are carried as **context**
# rather than as separate decisions. "Unreachable in ui and backend, live
# in mcp" is a layering observation and belongs to the seam and layering
# instruments; it is not a delete-or-keep question.
#
# ## Which way it fails
#
# **Safe.** The producer is the compiler's own whole-program pass, so a
# def reached only through a proc table, a macro or `responds_to?` is
# genuinely unreachable *to this analysis* and gets reported. The error
# is toward calling a live def dead rather than missing a dead one, which
# is the right direction for a list a person rules on, and it is why the
# decisions file has a `keep` verb rather than only a `delete` one.
#
# Two things would make it fail confident, and both are refused rather
# than noted. A producer dying partway and its partial output being read
# -- `arch_capture` reads the status off a file. And **a binary this
# check does not know about**: add a fourth target and forget to join it,
# and every def that binary alone keeps alive drops into the dead list as
# a false positive, which is the very failure the intersection was chosen
# to avoid arriving through the back door. The entrypoints are read from
# the shard files and compared against the list below.
set -uo pipefail

root="${1:?usage: unreachable-check.sh <repo-root>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./arch-lib.sh
. "$here/arch-lib.sh"
# shellcheck source=./unreachable-rules.sh
. "$here/unreachable-rules.sh"

: "${ARCH_STORE:="$here/store"}"
export ARCH_STORE
arch_init

decisions="$here/unreachable-decisions.tsv"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cd "$root" || exit 2

# The binaries this check knows how to walk: `<name> <dir> <entrypoint>`.
KNOWN="burl-ui ui src/ui.cr
burl-backend backend src/backend.cr
burl-mcp backend src/mcp.cr
burl-router ui src/router.cr"

# ...checked against what the shards actually declare, rather than
# trusted. A target here and not in the shards is as wrong as the
# reverse: it means a binary was removed and this list did not notice.
{ shard_targets ui/shard.yml; shard_targets backend/shard.yml; } |
  awk '{ print $1 }' | sort -u >"$work/declared"
printf '%s\n' "$KNOWN" | awk '{ print $1 }' | sort -u >"$work/known"

if ! cmp -s "$work/declared" "$work/known"; then
  echo "unreachable-check: refusing -- the binaries the shards declare are not the" \
    "ones this check walks, so the intersection would be taken over the wrong set." \
    "A binary that is compiled but not joined turns every def it alone keeps alive" \
    "into a false deletion candidate." >&2
  echo "  shards declare:  $(tr '\n' ' ' <"$work/declared")" >&2
  echo "  this check walks: $(tr '\n' ' ' <"$work/known")" >&2
  echo "  Update KNOWN in $0 and re-run." >&2
  exit 2
fi

# Before walking anything: every vendored shard must resolve inside this
# tree. A worktree whose `lib/burl-backend` points at another checkout
# analyses that checkout's source and reports relative paths that look
# local, so deleted code reads as present. `unreachable-rules.sh` carries
# the measurement that made this a gate rather than a note.
shards_are_local "$root" ui backend || exit 2
vendored_backend_matches "$root" || exit 2

echo "rule: every dead def has been ruled on"

: >"$work/specs"
while read -r name dir entry; do
  [ -n "${name:-}" ] || continue
  echo "  walking $name ($dir/$entry)"
  (
    cd "$dir" || exit 2
    arch_capture "$work/tallies.$name" "$name's whole-program reachability pass" -- \
      crystal tool unreachable --tallies -f csv -i lib "$entry"
  ) || exit 2
  unreachable_population "$work/tallies.$name" "$work/pop.$name"
  arch_population "defs examined in $name" "$work/pop.$name"
  printf '%s %s\n' "$name" "$work/tallies.$name" >>"$work/specs"
done <<<"$KNOWN"

unreachable_intersection "$work/specs" "$work/found" "$work/live"
echo "  $(wc -l <"$work/found") def(s) unreachable in every binary that compiles them"
echo "  $(wc -l <"$work/live") def(s) unreachable somewhere but live somewhere else -- NOT deletion candidates"

# --- the second pass: which of those a spec reaches ----------------------
#
# One walk per tree that has a spec suite, not one per binary: the
# spec-reachable set is a union, and `burl-backend` and `burl-mcp` share
# `backend/spec`, so a third walk would type-check the same suite twice
# for the same answer. Five type-checks in total, three binaries and two
# suites.
: >"$work/spec-tallies"
for tree in backend ui; do
  probe="$tree/zz_arch_spec_probe.cr"
  spec_probe_write "$tree" "$probe" || exit 2
  echo "  walking $tree's spec suite"
  (
    cd "$tree" || exit 2
    arch_capture "$work/spec.$tree" "$tree's spec-reachability pass" -- \
      crystal tool unreachable --tallies -f csv -i lib "zz_arch_spec_probe.cr"
  ) || { rm -f "$probe"; exit 2; }
  rm -f "$probe"
  echo "$work/spec.$tree" >>"$work/spec-tallies"
done

unreachable_classify "$work/found" "$work/spec-tallies" "$work/speconly" "$work/residue"
echo "  $(wc -l <"$work/speconly") of those are reached by a spec -- kept, and not asked about"
echo "  $(wc -l <"$work/residue") reached by nothing at all -- these are the question"

# Only the residue is a decision. The spec-only number is reported and
# never ruled: it is computed from the tree on every run, so freezing it
# as a ruling would replace a live measurement with a memory of one.
cp "$work/residue" "$work/found"

if [ ! -s "$work/found" ]; then
  echo "  nothing is unreachable to both the binaries and the specs."
  exit "$arch_rc"
fi

if [ "$(unreachable_row_count "$decisions")" -eq 0 ]; then
  echo "unreachable-check: refusing -- $decisions holds no rows at all, so there is nothing to review and this" \
    "check will not baseline what it found. Each dead def is a delete or a" \
    "keep-with-reason, and that is a person's call rather than a machine's" \
    "record of what happened to be there. The list is below." >&2
  sed 's/^/    /' "$work/found" >&2
  exit 1
fi

unreachable_decide "$work/found" "$decisions" \
  "$work/undecided" "$work/stale" "$work/pending"

if [ -s "$work/undecided" ]; then
  echo "unreachable-check: $(wc -l <"$work/undecided") dead def(s) nobody has ruled on:" >&2
  sed 's/^/    /' "$work/undecided" >&2
  echo "    Add a line to $decisions: delete or keep, with a reason." >&2
  arch_rc=1
fi

if [ -s "$work/stale" ]; then
  echo "unreachable-check: $(wc -l <"$work/stale") decision(s) whose def is reachable again -- delete the line(s):"
  sed 's/^/    /' "$work/stale"
fi

if [ -s "$work/pending" ]; then
  # Loud and green, on purpose. Agreed deletions that have not landed are
  # outstanding work; making them red would paint the tree red the moment
  # the decisions were made and block every unrelated merge until they
  # were done, which is how a decision gets reverted rather than acted on.
  echo "unreachable-check: $(wc -l <"$work/pending") def(s) agreed for deletion and still present:"
  sed 's/^/    /' "$work/pending"
fi

exit "$arch_rc"
