#!/usr/bin/env bash
# `checks.burl-layering`: the two layering rules #518 phase 0 names, over
# named-violation baselines rather than counts.
#
#   1. backend never requires ui or raylib
#   2. raylib-widgets never requires burl
#
# The third rule on the backlog -- "burl_ui only via app.cr" -- is
# deliberately absent. All three readings of that sentence are false on
# this tree, and which rule was meant is a decision its author owns, not
# one a check should settle by picking the reading it can implement.
#
# Usage: bash layering-check.sh <repo-root>
#
# ## Which way each rule fails, because the two are not equally strong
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

exit "$arch_rc"
