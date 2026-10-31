#!/usr/bin/env bash
# `checks.burl-spec-clash`: no two spec files of one suite define the same
# method (plan 281's backlog, lane-openbad's `us_select!`).
#
# Usage: SPECCLASH=<producer binary> bash specclash-check.sh <repo-root>
#
# Every suite compiles all of its spec files into one binary -- through
# `nix/spec-binary.nix` or a bare `crystal spec`, which does the same --
# and Crystal keeps only the last def of a reopened method with the same
# name and parameter list. Each file's own run is green, and the suite
# runs one file's examples against another file's helper. The rule is in
# `specclash-rules.sh` and the signature, as measured, in `specclash.cr`.
#
# ## The population is found, not listed
#
# A suite is any directory holding a `spec/**/*_spec.cr`, outside a
# vendored `lib/`. A new shard is covered the day its first spec lands,
# and there is no list here to forget it from.
#
# ## Which way it fails
#
# Toward missing a clash: a def a macro writes, an alias naming one type
# two ways, and a spec def replacing one in `src/` are invisible. It can
# invent one only where two types share a last name, which refuses rather
# than passes. `specclash.cr` lists each case, and every exemption has a
# selftest case (`specclash-selftest.sh`).
#
# Two ways it could go quiet are refused instead. A producer that exits
# non-zero is read as broken, never as a short list (`arch_capture`).
# And the spec files it reports must be the spec files `find` sees, per
# suite: a producer that skipped one would otherwise look clean.
set -uo pipefail

root="${1:?usage: SPECCLASH=<producer> specclash-check.sh <repo-root>}"
: "${SPECCLASH:?SPECCLASH must name the producer binary built from specclash.cr}"

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./arch-lib.sh
. "$here/arch-lib.sh"
# shellcheck source=./specclash-rules.sh
. "$here/specclash-rules.sh"

: "${ARCH_STORE:="$here/store"}"
export ARCH_STORE
arch_init

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Repo-relative throughout, so the store's lines name the same files in
# the sandbox and in a worktree.
cd "$root" || exit 2

find . -name '*_spec.cr' -not -path '*/lib/*' -not -path './.git/*' |
  sed 's|^\./||' | sort >"$work/specs"
sed 's|/spec/.*||' "$work/specs" | sort -u >"$work/suites"
arch_population "suites holding a spec/**/*_spec.cr" "$work/suites"

# shellcheck disable=SC2046 # one argument per suite; no suite has a space
arch_capture "$work/rows" "the specclash producer" -- \
  "$SPECCLASH" . $(cat "$work/suites")

awk -F'\t' '$1 == "F" { print $3 }' "$work/rows" | sort >"$work/files"
arch_population "files the suites compile out of spec/" "$work/files"
awk -F'\t' '$1 == "D"' "$work/rows" >"$work/defs"
arch_population "defs in those files" "$work/defs"

# Every spec file `find` saw, the producer read. The reverse need not
# hold: the producer also reads the helpers those specs require.
comm -23 "$work/specs" "$work/files" >"$work/unread"
if [ -s "$work/unread" ]; then
  echo "specclash-check: refusing -- the producer did not read $(wc -l <"$work/unread")" \
    "spec file(s) find sees, so its clean answer would not cover them:" >&2
  sed 's/^/    /' "$work/unread" >&2
  exit 2
fi

specclash_violations "$work/rows" "$work/clashes" "$work/where"
echo "  $(wc -l <"$work/clashes") method(s) defined in more than one spec file of a suite"

arch_rule "no method is defined in two spec files of one suite" "$work/clashes"
if [ "$arch_rc" -ne 0 ]; then
  echo "  Where, file:line (suite:scope#signature, then every definition):" >&2
  sed 's/^/    /' "$work/where" >&2
  echo "  Move a helper several files share into one file they all require" \
    "(ui/spec/support/app_helpers.cr), or give each file's helper its own name." >&2
fi

exit "$arch_rc"
