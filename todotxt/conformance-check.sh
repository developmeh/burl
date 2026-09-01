#!/usr/bin/env bash
# Every example CONFORMANCE.md names has to exist in the spec suite.
#
# #205's shape, one shard over: a conformance table nothing runs is a
# claim about the day it was written, and the way it rots is not that
# somebody edits it wrongly -- it is that somebody renames an example,
# or deletes one, and the table still reads perfectly. So the table
# cites examples by their exact `it` string and this refuses when a
# citation has no example behind it.
#
# It does *not* check the reverse. A spec example with no row here is
# fine and common: the suite covers the edit path, the whitespace
# record and the writer's fixpoint, none of which are rules in the
# format. This asserts that the document is honest, not that the suite
# is only conformance.
set -uo pipefail
cd "$(dirname "$0")"

doc=CONFORMANCE.md
spec=spec/todotxt_spec.cr

for f in "$doc" "$spec"; do
  [ -f "$f" ] || { echo "conformance: $f is missing" >&2; exit 1; }
done

# The cited names: every `backtick`-quoted run inside a table row's last
# cell. Rows are matched on the trailing `| ... |` shape rather than on
# a column count, because the three tables here have different widths.
#
# Written to a file rather than piped into a loop for the reason the
# justfile gives at length: a `producer | consumer` that stops reading
# early reports the producer's death as the pipeline's verdict. Nothing
# here is big enough to fill a pipe buffer, which is exactly the
# property nobody chose and nothing checks (#247).
cited=$(mktemp)
trap 'rm -f "$cited"' EXIT
grep -o '| `[^`]*` |$' "$doc" | sed 's/^| `//; s/` |$//' | sort -u > "$cited"

count=0
missing=0
while IFS= read -r name; do
  [ -n "$name" ] || continue
  count=$((count + 1))
  # Fixed-string match against the example's own quoted name, so a
  # regex metacharacter in a description (`+`, `(`, `?` -- all of which
  # are in there) cannot make a missing example look present.
  if ! grep -qF "it \"$name\" do" "$spec"; then
    echo "conformance: CONFORMANCE.md cites an example that does not exist:" >&2
    echo "    it \"$name\" do" >&2
    missing=$((missing + 1))
  fi
done < "$cited"

if [ "$count" -eq 0 ]; then
  echo "conformance: CONFORMANCE.md cites no examples at all." >&2
  echo "  Either the table lost its Asserted-by column or this script" >&2
  echo "  stopped matching its shape.  Both are failures; neither is a" >&2
  echo "  green run." >&2
  exit 1
fi

if [ "$missing" -gt 0 ]; then
  echo "conformance: $missing of $count citations have no example." >&2
  exit 1
fi

echo "conformance: $count cited example(s), all present"
