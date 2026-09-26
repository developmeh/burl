#!/usr/bin/env bash
# Run every example in the doc comments of src/**/*.cr and check its
# `# => ` expectation.
#
# Lifted wholesale from todotxt/doc-examples-check.sh (#281, #290),
# because the mechanism is the same one and a second implementation of
# it would be a second thing to get wrong.
#
# Crystal has no doctest runner. Examples are the first thing a reader
# trusts and the last thing anyone re-runs, so they are compiled and
# executed here rather than eyeballed -- and in a shard whose whole
# subject is what one implementation happens to do, a doc comment that
# states a behaviour is exactly as strong a claim as a row in
# CONFORMANCE.md. `Diagram#participants`' example is the one that
# matters most: it asserts the `order` rule that reads backwards.
#
# Every fenced block in a doc comment is extracted, de-commented and run
# in order. A line ending `# => value` becomes an assertion that the
# expression's `#inspect` is exactly that text -- whether the arrow
# trails the expression on the same line (`expr # => value`) or sits
# alone on the line after it, itself written as a Crystal comment
# (`expr` then `# => value`), which is how a multi-line example keeps
# the expected value from crowding a long expression. Any other line is
# run for its effect, which is what lets a block open with `line = ...`.
#
# A population guard backs this up: the number of expectations asserted
# is checked against the number of `# =>` occurrences in the source, and
# the script refuses (not warns) if the matcher silently skipped any --
# see #290, where a run that reported "27 checked" over 39 in the source
# looked exactly as healthy as a run that checked all of them.
set -uo pipefail
cd "$(dirname "$0")"

# Every source file under src/, walked rather than named: the parser is
# one file per spec area, and a file this list missed would be a file
# whose examples silently stopped running.
src="src/**/*.cr"
mapfile -t srcs < <(find src -name '*.cr' | LC_ALL=C sort)
[ "${#srcs[@]}" -gt 0 ] || { echo "doc-examples: no .cr files under src/" >&2; exit 1; }

gen=$(mktemp -d)
trap 'rm -rf "$gen"' EXIT
out="$gen/doc_examples.cr"

# `--` separates blocks so a `line = ...` in one cannot leak into the
# next; each becomes its own scope.
awk '
BEGIN { print "require \"./src/plantuml\""; print "failures = 0"; print "checks = 0" }

function flush_pending() {
  if (pending != "") {
    print "  " pending
    pending = ""
  }
}

function emit_assert(expr, want) {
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
}

/^[[:space:]]*#[[:space:]]*```$/ {
  flush_pending()
  infence = !infence
  if (infence) print "begin"; else print "end"
  next
}
!infence { next }
{
  line = $0
  sub(/^[[:space:]]*#[[:space:]]?/, "", line)
  if (line ~ /^[[:space:]]*$/) { flush_pending(); next }

  # A bare `# => value` line -- the de-commented form of a source line
  # written `# # => value`, i.e. the expectation for the PRECEDING
  # expression rather than a new statement. Attach it to whatever is
  # pending; nothing pending means no expression preceded it.
  if (line ~ /^#[[:space:]]*=>/) {
    if (pending != "") {
      want = line
      sub(/^#[[:space:]]*=>[[:space:]]*/, "", want)
      emit_assert(pending, want)
      pending = ""
    } else {
      print "  " line
    }
    next
  }

  # Split an `expr # => expected` line on its LAST ` # => `.
  idx = 0
  for (i = 1; i + 4 <= length(line); i++)
    if (substr(line, i, 5) == " # =>") idx = i
  if (idx > 0) {
    flush_pending()
    expr = substr(line, 1, idx - 1)
    want = substr(line, idx + 5)
    emit_assert(expr, want)
    next
  }

  # A plain statement: defer it in case the next line is a bare `# =>`
  # expectation for it; flushed verbatim otherwise.
  flush_pending()
  pending = line
}
END {
  flush_pending()
  print "puts \"doc-examples: #{checks} example expectation(s) checked\""
  print "exit(failures > 0 ? 1 : 0)"
}
' "${srcs[@]}" > "$out"

# Compiled from the shard root so `require "./src/plantuml"` resolves.
cp "$out" ./doc_examples_generated.cr
trap 'rm -rf "$gen"; rm -f ./doc_examples_generated.cr' EXIT

# Population guard: every `# =>` in the source must produce an asserted
# expectation. Read both the run's exit code and its stdout off a file,
# never a pipe -- see #233 and the "Nix's exit code off a file" note in
# CLAUDE.md for what a `producer | grep -q` can silently get wrong.
run_log="$gen/run.log"
crystal run --no-color ./doc_examples_generated.cr > "$run_log"
status=$?
cat "$run_log"

population=$(cat "${srcs[@]}" | grep -oF '# =>' | wc -l)
checked=$(grep -oE '^doc-examples: [0-9]+' "$run_log" | grep -oE '[0-9]+')

if [ -z "$checked" ]; then
  echo "doc-examples: could not read the checked count back from the run" >&2
  status=1
elif [ "$checked" -lt "$population" ]; then
  echo "doc-examples: only $checked of $population '# =>' occurrence(s) in $src were asserted -- the matcher is silently skipping some" >&2
  status=1
fi

exit "$status"
