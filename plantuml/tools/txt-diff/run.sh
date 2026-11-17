#!/usr/bin/env bash
# txt-diff: the shard's text art against the oracle's, byte for byte, on
# random diagrams (plan 318, slice 11's differential).
#
# HAND-RUN, NOT A NIX CHECK, and no check reads what it writes. It is
# how a text-art lane finds the pictures the transcripts do not record;
# the verdict that counts is still `just check`'s. A JVM starts per
# diagram, so 100 diagrams take about a minute at -P 8; each oracle
# run waits for a slot of ~/.claude/burl-heavyslot.sh when it exists.
#
#   plantuml/tools/txt-diff/run.sh <construct> [seed] [count] [workdir]
#   plantuml/tools/txt-diff/run.sh --dir <dir-of-.puml> [workdir]
#
# The first form writes `count` (default 100) diagrams with gen.cr
# (`crystal run gen.cr -- constructs` lists the constructs); the second
# runs every `.puml` already in a directory, e.g. a shrunk repro set.
# Each diagram goes through both sides with `-tutxt -pipe`, and each is
# classified once:
#
#   equal            both drew, and stdout is byte-identical
#   DIFFER           both drew, and stdout differs
#   by-name <what>   the oracle drew; the shard refused, naming <what>
#   both-refused     the oracle refused ([From string banner, exit 200)
#                    and so did the shard
#   ORACLE-REFUSED   the oracle refused and the shard drew
#   CRASH            the shard exited other than 0 or a named 200
#   oracle-error     the oracle exited other than 0, or 200 without its
#                    banner (a JVM exception: 1.2026.3 crashes on some
#                    shapes, "Infinite Loop?"); not a shard difference,
#                    but every one is listed so it can be read
#
# It prints one line of counts and one line per refusal name, and lists
# every DIFFER, ORACLE-REFUSED, CRASH and oracle-error in
# <workdir>/differences.txt with its diff. Exit 0 when nothing differs,
# 1 when something does, 2 when the instrument failed (no binary, no
# diagrams, a side that wrote nothing at all).
#
# THE ORACLE is the flake's `packages.plantuml-oracle` (1.2026.3 /
# 208af3a, with the check's fonts.conf), by store path; PLANTUML=
# overrides it. THE SHARD is this checkout's `packages.plantuml`, built
# from git's tracked set (an untracked source file is not in it); SHARD=
# overrides it. Both paths, and the oracle's version line, are printed,
# so a result names what produced it.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../../.." && pwd)"

# One diagram: `run.sh --one <file.puml>` writes <file>.o / .s (stdout),
# and prints "<file> TAB <class> TAB <name>".
if [ "${1:-}" = "--one" ]; then
  f="$2"
  # The oracle is a JVM: through the machine-wide heavy pool when there is
  # one (Paul, 2026-10-11: "we have to be careful with concurrent java"),
  # which passes the exit status through; a plain run when there is not.
  slot=()
  [ -x "$HOME/.claude/burl-heavyslot.sh" ] && slot=("$HOME/.claude/burl-heavyslot.sh")
  "${slot[@]}" "$PLANTUML" -tutxt -pipe < "$f" > "$f.o" 2> "$f.oerr"; orc=$?
  "$SHARD" -tutxt -pipe < "$f" > "$f.s" 2> "$f.serr"; src=$?
  if [ "$orc" -eq 0 ]; then
    o=drew
  elif [ "$orc" -eq 200 ] && grep -qF '[From string' "$f.o"; then
    o=refused
  else
    o=error
  fi
  name=
  if [ "$src" -eq 0 ]; then
    s=drew
  elif [ "$src" -eq 200 ] && [ "$(head -1 "$f.s")" = "burl's plantuml refused this diagram" ]; then
    s=refused
    # Line 3 is the refusal's message: "not drawn in text art yet: X"
    # or the parser's reason.
    name="$(sed -n 3p "$f.s")"
  else
    s=crash
  fi
  case "$o/$s" in
    error/*)         c=oracle-error ;;
    */crash)         c=CRASH ;;
    drew/drew)       if cmp -s "$f.o" "$f.s"; then c=equal; else c=DIFFER; fi ;;
    drew/refused)    c=by-name ;;
    refused/refused) c=both-refused ;;
    refused/drew)    c=ORACLE-REFUSED ;;
  esac
  printf '%s\t%s\t%s\n' "$f" "$c" "$name"
  exit 0
fi

if [ -z "${PLANTUML:-}" ]; then
  PLANTUML="$(nix build --no-link --print-out-paths "$root#plantuml-oracle")/bin/plantuml" || { echo "txt-diff: no oracle" >&2; exit 2; }
fi
if [ -z "${SHARD:-}" ]; then
  SHARD="$(nix build --no-link --print-out-paths "$root#plantuml")/bin/plantuml" || { echo "txt-diff: the shard did not build" >&2; exit 2; }
fi
for b in "$PLANTUML" "$SHARD"; do
  [ -x "$b" ] || { echo "txt-diff: not executable: $b" >&2; exit 2; }
done
export PLANTUML SHARD

if [ "${1:-}" = "--dir" ]; then
  src="${2:?run.sh --dir <dir> [workdir]}"
  work="${3:-$(mktemp -d)}"
  mkdir -p "$work/d" || exit 2
  cp "$src"/*.puml "$work/d/" || { echo "txt-diff: no .puml in $src" >&2; exit 2; }
  what="dir $src"
else
  construct="${1:?run.sh <construct> [seed] [count] [workdir]}"
  seed="${2:-1}"; count="${3:-100}"
  work="${4:-$(mktemp -d)}"
  mkdir -p "$work/d" || exit 2
  CRYSTAL_CACHE_DIR="${CRYSTAL_CACHE_DIR:-$work/.cache}" crystal build -o "$work/gen" "$here/gen.cr" || { echo "txt-diff: gen.cr did not build" >&2; exit 2; }
  "$work/gen" "$construct" "$seed" "$count" "$work/d" || exit 2
  what="construct $construct seed $seed count $count"
fi

n="$(find "$work/d" -name '*.puml' | wc -l)"
[ "$n" -gt 0 ] || { echo "txt-diff: no diagrams" >&2; exit 2; }

# Every diagram is named from here on by its path inside the workdir
# (`d/x.puml`), so classes.tsv and differences.txt are the same files
# wherever the run was made: on this machine, or on the build box
# (`just box-txt-diff`), whose verdicts are compared with a local run's.
work="$(cd "$work" && pwd)" || exit 2
cd "$work" || exit 2
# Sorted, because the workers finish in no fixed order, and two runs of
# one population must write one file.
find d -name '*.puml' | sort -V | xargs -P "${JOBS:-8}" -n 1 "$here/run.sh" --one \
  | sort -t$'\t' -k1,1V > "$work/classes.tsv"
# Every diagram classified exactly once, or the counts describe some
# other population.
if [ "$(wc -l < "$work/classes.tsv")" -ne "$n" ]; then
  echo "txt-diff: classified $(wc -l < "$work/classes.tsv") of $n diagrams; see $work" >&2
  exit 2
fi
# A side that wrote nothing for every diagram is a broken instrument,
# not a population of refusals.
for side in o s; do
  # A test of a captured string, not `find | grep -q`: under pipefail,
  # grep quitting early kills find with SIGPIPE and the pipeline fails.
  if [ -z "$(find "$work/d" -name "*.puml.$side" -size +0 -print -quit)" ]; then
    echo "txt-diff: every .$side output is empty; see $work" >&2
    exit 2
  fi
done

echo "txt-diff: $what"
heavy=()
[ -x "$HOME/.claude/burl-heavyslot.sh" ] && heavy=("$HOME/.claude/burl-heavyslot.sh")
echo "txt-diff: oracle $PLANTUML ($("${heavy[@]}" "$PLANTUML" -version 2>&1 | head -1))"
echo "txt-diff: shard  $SHARD"
: > "$work/differences.txt"
sort -t$'\t' -k1,1V "$work/classes.tsv" | while IFS=$'\t' read -r f c name; do
  case "$c" in
    DIFFER|ORACLE-REFUSED|CRASH|oracle-error)
      {
        echo "=== $c $f"
        cat "$f"
        [ "$c" = DIFFER ] && diff "$f.o" "$f.s"
        [ "$c" = oracle-error ] && head -3 "$f.oerr"
        [ "$c" = CRASH ] && head -5 "$f.serr"
      } >> "$work/differences.txt" ;;
  esac
done
awk -F'\t' '
  { n++; c[$2]++; if ($2 == "by-name") by[$3]++ }
  END {
    printf "txt-diff: diagrams=%d equal=%d DIFFER=%d by-name=%d both-refused=%d ORACLE-REFUSED=%d CRASH=%d oracle-error=%d\n",
      n, c["equal"], c["DIFFER"], c["by-name"], c["both-refused"], c["ORACLE-REFUSED"], c["CRASH"], c["oracle-error"]
    for (k in by) printf "  by-name %4d  %s\n", by[k], k
    exit (c["DIFFER"] + c["ORACLE-REFUSED"] + c["CRASH"] > 0) ? 1 : 0
  }' "$work/classes.tsv"
status=$?
echo "txt-diff: files in $work"
exit "$status"
