#!/usr/bin/env bash
# `checks.burl-shape`: how big the files and the defs are, ratcheted on
# named violations (#518 phase 0, B item).
#
# Usage: bash shape-check.sh <repo-root>
#
# ## What is here and what is deliberately not
#
# The backlog item asks for three measurements: non-comment lines per
# file, code lines per def, and **ivars and constants per type**. The
# first two are here. The third is not, and the reason is the one this
# directory keeps running into.
#
# `App` is one type reopened across 53 files. A per-file count of ivars
# is not a count per type, and calling it one would be naming a proxy
# after its subject -- the error `arch-lib.sh`'s header ends on. The
# honest per-type answer needs to know which reopening belongs to which
# type, which is a parser's job and phase 1's.
#
# What the item was reaching for is already measured, better, one file
# over: `checks.burl-seams` counts which files write each piece of App's
# state, which is the coupling question a raw ivar count is a proxy for.
# So this omission is a decision rather than a gap, and duplicating it
# badly here would have produced a second number that disagreed with the
# first.
#
# ## Which way it fails
#
# Confident in one way and safe in the other, both argued in
# `shape-rules.sh`: def extents come from indent-matched `end`s, so a
# tree the formatter has not normalised would measure defs wrongly and
# nothing would say so; and a `#` inside a string makes a file measure
# slightly smaller than it is, which can only keep a file out of a
# baseline rather than put one in.
set -uo pipefail

root="${1:?usage: shape-check.sh <repo-root>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./arch-lib.sh
. "$here/arch-lib.sh"
# shellcheck source=./shape-rules.sh
. "$here/shape-rules.sh"

: "${ARCH_STORE:="$here/store"}"
export ARCH_STORE
arch_init

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cd "$root" || exit 2

# **LISTED, not found, and this comment used to claim the opposite.** It
# read "Found rather than listed, so a new source directory is covered
# the day it is written" -- directly above a `find` naming five
# directories one at a time. A new shard's `src/` is covered the day
# somebody adds it *here*, and until then this rule reports green about
# a tree it has never opened.
#
# That is worse than a wrong word, because this is one of the files
# whose job is to catch drift and the sentence promised a property it
# does not have. It was found by noticing `burl-otel/src` was missing
# from the line below -- a shard that had been in the tree for a
# release, and that this check had never opened. Adding it took the
# populations from 251 files and 3668 defs to **263 and 3793**, with no
# new violations: no burl-otel file is over 500 non-comment lines (the
# largest is `transport.cr` at 306) and no def is over 60. So the
# silence had been harmless, and that is luck rather than design.
#
# **It is also the SECOND place `nix/arch` names its shards**, the first
# being the fileset in `flake-module.nix`. A directory in one and not
# the other is silent in both directions: absent from the fileset, this
# `find` matches nothing; absent here, the sandbox carries source that
# nothing walks. See CONTRIBUTING.md's "Adding a shard".
#
# Repo-relative, because a baseline keyed by an absolute path is
# unusable anywhere but the machine that recorded it.
find backend/src ui/src raylib-widgets/src todotxt/src plantuml/src burl-otel/src raylib-compose/src burl-md/src burl-mount/src burl-recipe/src muta-cr/src codeql-cr/src \
  -name '*.cr' 2>/dev/null | sort >"$work/files"
arch_population "Crystal source files" "$work/files"

# The Claude Code mod's sources, held to the same file limit as a `.cr`
# file. Its specs in `claude-mod/tests` are left out, as `spec/` is for
# Crystal. It has no def rule: that needs a TypeScript parser, and plan
# 836 records why it was not taken. `checks.burl-paired-lists` reads only
# the `find` line above as arch's shard list, so this one names no
# `<shard>/src`.
find claude-mod/hooks \( -name '*.ts' -o -name '*.tsx' \) 2>/dev/null | sort >"$work/tsfiles"
arch_population "TypeScript source files in claude-mod/hooks" "$work/tsfiles"

shape_file_lines "$work/files" "$work/crlines"
shape_file_lines "$work/tsfiles" "$work/tslines" '//'
sort -rn "$work/crlines" "$work/tslines" >"$work/lines"
shape_defs "$work/files" "$work/defs"

# The instrument's own sensitivity, and it is not decoration. If the def
# scanner stops matching -- a Crystal syntax change, a formatter change,
# a broken regex -- it returns nothing, every "over the limit" list is
# empty, and every rule here reports green forever. Zero defs in a tree
# this size is an instrument failure, never a clean result.
arch_population "defs found across those files" "$work/defs"

echo "  $(awk '$2 == "branching"' "$work/defs" | wc -l) branching, $(awk '$2 == "table"' "$work/defs" | wc -l) tables (no branch, excused)"

shape_big_files "$work/lines" "$work/bigfiles"
arch_rule "a source file is under $SHAPE_MAX_FILE_LINES non-comment lines" "$work/bigfiles"

shape_big_defs "$work/defs" "$work/bigdefs"
arch_rule "a branching def is under $SHAPE_MAX_DEF_LINES code lines" "$work/bigdefs"

# The exemption's cost, printed every run and never a violation. An
# exemption nobody can see the size of is one nobody can argue with.
shape_excused_tables "$work/defs" "$work/tables"
if [ -s "$work/tables" ]; then
  echo "  tables over the def limit, excused for having no branch:"
  sed 's/^/    /' "$work/tables"
fi

# Plan 281 item 178: no new comment inside a CREATE statement in
# schema.sql, because SQLite stores each one in every new .burl (see
# `shape_schema_comments`). Not a source-shape rule like the two above,
# but the same kind of instrument: a scan of text, ratcheted on named
# rows, and it costs milliseconds here rather than a red golden later.
echo "rule: schema.sql keeps no comment inside a CREATE statement"
[ -f backend/db/schema.sql ] || { echo "shape-check: refusing -- backend/db/schema.sql is not in the tree, so this rule would read nothing" >&2; exit 2; }
grep -E '^[[:space:]]*CREATE[[:space:]]' backend/db/schema.sql >"$work/creates" || true
arch_population "CREATE statements in backend/db/schema.sql" "$work/creates"
shape_schema_comments backend/db/schema.sql "$work/schemacomments"
arch_rule "schema.sql keeps no comment inside a CREATE statement" "$work/schemacomments"

# Plan 281, ENVSHEBANG: no .nix file writes a `#!/usr/bin/env` shebang
# into a script, because the build sandbox has no /usr/bin/env (see
# `shape_env_shebangs`). The baseline's one row,
# nix/claude-skill/flake-module.nix's `unquoted.sh`, is a file handed to
# shellcheck, which reads its shebang and never runs it.
find . -name '*.nix' -not -path './.git/*' | sed 's|^\./||' | sort >"$work/nixfiles"
arch_population "Nix files" "$work/nixfiles"
shape_env_shebangs "$work/nixfiles" "$work/envshebangs"
arch_rule "no nix file writes a usr-bin-env shebang into a script" "$work/envshebangs"

# A `DB.open` address that asks for a read-only open does not get one (see
# `shape_dropped_open_modes`). Specs open their own scratch files so, and
# are not asked.
echo "rule: no DB.open address asks for a mode the driver drops"
grep -E '^(backend|ui)/src/' "$work/files" >"$work/openfiles"
while IFS= read -r f; do grep -Hn 'sqlite3://' "$f"; done <"$work/openfiles" >"$work/addresses"
arch_population "sqlite3 addresses in backend/src and ui/src" "$work/addresses"
shape_dropped_open_modes "$work/openfiles" "$work/openmodes"
arch_rule "no DB.open address asks for a mode the driver drops" "$work/openmodes"

# A whole number read out of JSON as 32 bits raises for one that is larger
# (see `shape_narrow_whole_numbers`). Specs read what burl itself wrote, and
# are not asked.
echo "rule: no source file reads a whole number from JSON as 32 bits"
grep -E '^(backend|ui|burl-recipe)/src/' "$work/files" >"$work/wholefiles"
while IFS= read -r f; do grep -Hn 'JsonWhole\.of' "$f"; done <"$work/wholefiles" >"$work/wholes"
arch_population "bounded reads of a whole number" "$work/wholes"
shape_narrow_whole_numbers "$work/wholefiles" "$work/narrow"
arch_rule "no source file reads a whole number from JSON as 32 bits" "$work/narrow"

# The levels last seen in Identity record a look, and nothing that decides
# a level reads them (see `shape_trust_seen_readers`). Specs are not asked.
echo "rule: nothing that decides a trust level names the levels last seen"
grep -E '^(backend|ui)/src/' "$work/files" >"$work/seenfiles"
while IFS= read -r f; do grep -Hn 'TrustSeen' "$f"; done <"$work/seenfiles" >"$work/seennames"
arch_population "lines naming the levels last seen in backend/src and ui/src" "$work/seennames"
shape_trust_seen_readers "$work/seenfiles" "$work/seenreaders"
arch_rule "nothing that decides a trust level names the levels last seen" "$work/seenreaders"

exit "$arch_rc"
