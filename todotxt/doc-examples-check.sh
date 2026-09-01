#!/usr/bin/env bash
# Run every example in src/todotxt.cr's doc comments and check its
# `# => ` expectation.
#
# Crystal has no doctest runner, and a README example in this shard was
# wrong on the day it was written -- it claimed `#completed` produces
# `x <date> (A) <date> ...`, which is the one non-conforming shape this
# library exists to avoid emitting. Examples are the first thing a
# reader trusts and the last thing anyone re-runs, so they are compiled
# and executed here rather than eyeballed.
#
# Every fenced block in a doc comment is extracted, de-commented and run
# in order. A line ending `# => value` becomes an assertion that the
# expression's `#inspect` is exactly that text; any other line is run
# for its effect, which is what lets a block open with `line = ...`.
set -uo pipefail
cd "$(dirname "$0")"

src=src/todotxt.cr
[ -f "$src" ] || { echo "doc-examples: $src is missing" >&2; exit 1; }

gen=$(mktemp -d)
trap 'rm -rf "$gen"' EXIT
out="$gen/doc_examples.cr"

# `--` separates blocks so a `line = ...` in one cannot leak into the
# next; each becomes its own scope.
awk '
BEGIN { print "require \"./src/todotxt\""; print "failures = 0"; print "checks = 0" }
/^[[:space:]]*#[[:space:]]*```$/ { infence = !infence; if (infence) print "begin"; else print "end"; next }
!infence { next }
{
  line = $0
  sub(/^[[:space:]]*#[[:space:]]?/, "", line)
  if (line ~ /^[[:space:]]*$/) next
  # Split an `expr # => expected` line on its LAST ` # => `.
  idx = 0
  for (i = 1; i + 4 <= length(line); i++)
    if (substr(line, i, 5) == " # =>") idx = i
  if (idx > 0) {
    expr = substr(line, 1, idx - 1)
    want = substr(line, idx + 5)
    sub(/^[[:space:]]+/, "", want)
    gsub(/\\/, "\\\\", want)
    gsub(/"/, "\\\"", want)
    print "  checks += 1"
    print "  __got = (" expr ").inspect"
    print "  if __got != \"" want "\""
    print "    failures += 1"
    print "    STDERR.puts \"  expected: " want "\""
    print "    STDERR.puts \"       got: #{__got}\""
    print "    STDERR.puts \"        in: " gensub(/"/, "\\\\\"", "g", expr) "\""
    print "  end"
  } else {
    print "  " line
  }
}
END {
  print "puts \"doc-examples: #{checks} example expectation(s) checked\""
  print "exit(failures > 0 ? 1 : 0)"
}
' "$src" > "$out"

# Compiled from the shard root so `require "./src/todotxt"` resolves.
cp "$out" ./doc_examples_generated.cr
trap 'rm -rf "$gen"; rm -f ./doc_examples_generated.cr' EXIT
crystal run --no-color ./doc_examples_generated.cr
