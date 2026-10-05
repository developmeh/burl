#!/usr/bin/env bash
# CONFORMANCE.md's citations, checked in both directions.
#
# #205's shape, two shards over: a conformance table nothing runs is a
# claim about the day it was written, and the way it rots is not that
# somebody edits it wrongly -- it is that somebody renames an example,
# or deletes one, and the table still reads perfectly.
#
# This is stricter than todotxt/conformance-check.sh in one way that
# #339 asked for explicitly: it also refuses a row that cites nothing.
# A PlantUML rule is either **asserted by a named example** or written
# `not yet` in the table, and a third state -- a rule with prose in the
# last column and no example behind it -- is exactly the claim this
# document exists to make impossible. todotxt could leave that open
# because its table was written against a published format; this one is
# the format, so an unbacked row is not a gap, it is a fabrication.
#
# A citation is a spec example's name, or a Gherkin scenario as
# `features/NN-<area>.feature: <exact title>`, tagged @parser or
# @renderer (plan 193, 2026-10-04).
#
# It does NOT check that every example is cited. A spec example with no
# row is fine and common: the suite covers parser structure, element
# identity and the corpus, none of which are rules in a format that has
# no document.
set -uo pipefail
cd "$(dirname "$0")"

doc=CONFORMANCE.md
# Every spec file, walked rather than named: the examples are one file
# per spec area (`spec/skinparam_spec.cr`, `spec/unsupported_spec.cr`,
# ...) as well as `spec/plantuml_spec.cr`, and a citation of an example
# in a file this list missed would read as missing. plantuml_spec.cr is
# still required by name, so a glob that silently matched nothing
# cannot pass as "no citations to check".
mapfile -t specs < <(find spec -maxdepth 1 -name '*_spec.cr' | LC_ALL=C sort)

for f in "$doc" spec/plantuml_spec.cr; do
  [ -f "$f" ] || { echo "conformance: $f is missing" >&2; exit 1; }
done

# Written to files rather than piped into loops for the reason the
# justfile gives at length (#233): a `producer | consumer` that stops
# reading early reports the producer's death as the pipeline's verdict.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The last cell of every row of every table whose header ends in
# `Asserted by`, and of no other table.
#
# The scoping matters. CONFORMANCE.md also holds an oracle table, a
# scope table, an oracle-transcript table and a deliberate-difference
# table, none of which cite examples and all of which are the same
# markdown shape. An earlier version of this script read every table and
# demanded an example for "Refutes"; a check that cannot tell a
# conformance claim from a heading is a check nobody will keep.
awk '
  /^\|/ {
    last = $0
    sub(/[[:space:]]*\|[[:space:]]*$/, "", last)
    sub(/^.*\|[[:space:]]*/, "", last)
    if (last == "Asserted by") { intable = 1; next }
    if (intable && last ~ /^-+$/) next
    if (intable) print last
    next
  }
  { intable = 0 }
' "$doc" > "$work/cells"

cited=0
rows=0
missing=0
unbacked=0
notyet=0

while IFS= read -r cell; do
  case "$cell" in
    # The header separator and the header itself.
    ---*|"Asserted by"|"") continue ;;
  esac

  # `not yet` -- an honest gap, and the only cell allowed to name no
  # example. Anything after it is prose explaining what is missing.
  if printf '%s' "$cell" | grep -qi '^not yet'; then
    notyet=$((notyet + 1))
    continue
  fi

  rows=$((rows + 1))
  names=$(printf '%s' "$cell" | grep -o '`[^`]*`' | sed 's/^`//; s/`$//')
  if [ -z "$names" ]; then
    echo "conformance: a row's last cell neither cites an example nor says 'not yet':" >&2
    echo "    $cell" >&2
    unbacked=$((unbacked + 1))
    continue
  fi

  while IFS= read -r name; do
    [ -n "$name" ] || continue
    cited=$((cited + 1))
    # A Gherkin scenario, cited as `features/NN-<area>.feature: <exact
    # title>` (plan 193 decision B: the features are the point). The
    # title is compared whole and as a fixed string, and the scenario
    # must carry @parser or @renderer -- a tag the runner executes under
    # `crystal spec` -- so an @oracle-only scenario nothing runs cannot
    # back a row. Whether a running @renderer scenario pends at runtime
    # is not visible here; that is the spec suite's to report.
    #
    # The file part is exactly `features/NN-<area>.feature` -- no `./`,
    # `//` or `..`, which would name the same file by another spelling
    # that spec/conformance_citations_spec.cr would not recognise -- and
    # anything that mentions `.feature` without that shape is refused
    # rather than read as an `it` name. A title two scenarios of one
    # file share (an @oracle scenario and its @parser twin, say) is
    # refused as ambiguous: which of them backs the row is not decidable
    # from the citation.
    feature_re='^features/[0-9][0-9]-[a-z0-9-]+\.feature: (.+)$'
    if [[ "$name" =~ $feature_re ]]; then
      file=${name%%: *}
      title=${BASH_REMATCH[1]}
      if [ ! -f "$file" ]; then
        echo "conformance: CONFORMANCE.md cites a feature file that does not exist:" >&2
        echo "    $file" >&2
        missing=$((missing + 1))
        continue
      fi
      TITLE="$title" awk '
        /^[[:space:]]*@/ { tags = tags " " $0; next }
        /^[[:space:]]*#/ { next }
        /^[[:space:]]*Scenario:/ {
          s = $0
          sub(/^[[:space:]]*Scenario:[[:space:]]*/, "", s)
          sub(/[[:space:]]+$/, "", s)
          if (s == ENVIRON["TITLE"]) {
            found++
            if (tags ~ /@(parser|renderer)([[:space:]]|$)/) runs = 1
          }
          tags = ""
          next
        }
        { tags = "" }
        END { exit found == 0 ? 1 : (found > 1 ? 3 : (runs ? 0 : 2)) }
      ' "$file"
      verdict=$?
      if [ "$verdict" -ne 0 ]; then
        case $verdict in
          1) echo "conformance: CONFORMANCE.md cites a scenario that does not exist:" >&2 ;;
          2) echo "conformance: CONFORMANCE.md cites a scenario nothing runs (no @parser or @renderer):" >&2 ;;
          3) echo "conformance: CONFORMANCE.md cites an ambiguous title (more than one scenario in the file has it):" >&2 ;;
          *) echo "conformance: reading a cited scenario failed (awk exit $verdict):" >&2 ;;
        esac
        echo "    $file: Scenario: $title" >&2
        missing=$((missing + 1))
      fi
      continue
    fi
    case "$name" in
      *.feature*|features/*)
        echo "conformance: CONFORMANCE.md has a feature citation not of the form features/NN-<area>.feature: <title>:" >&2
        echo "    $name" >&2
        missing=$((missing + 1))
        continue
        ;;
    esac
    # Fixed-string match against the example's own quoted name, so a
    # regex metacharacter in a description (`+`, `(`, `?`, `[` -- all of
    # which are in there) cannot make a missing example look present.
    if ! grep -qF "it \"$name\" do" "${specs[@]}"; then
      echo "conformance: CONFORMANCE.md cites an example that does not exist:" >&2
      echo "    it \"$name\" do" >&2
      missing=$((missing + 1))
    fi
  done <<EOF
$names
EOF
done < "$work/cells"

if [ "$cited" -eq 0 ]; then
  echo "conformance: CONFORMANCE.md cites no examples at all." >&2
  echo "  Either the table lost its Asserted-by column or this script" >&2
  echo "  stopped matching its shape.  Both are failures; neither is a" >&2
  echo "  green run." >&2
  exit 1
fi

status=0
if [ "$missing" -gt 0 ]; then
  echo "conformance: $missing of $cited citations have no example." >&2
  status=1
fi
if [ "$unbacked" -gt 0 ]; then
  echo "conformance: $unbacked row(s) claim conformance with nothing behind them." >&2
  echo "  Write 'not yet' in the last cell instead -- an honest gap is" >&2
  echo "  the point of this document." >&2
  status=1
fi

# The version the claims were checked against has to be stated, because
# it is the thing that will drift. PlantUML has no specification; a
# conformance table with no oracle version names nothing at all.
if ! grep -qE '^\| *Oracle *\|' "$doc"; then
  echo "conformance: CONFORMANCE.md has no Oracle row naming the version" >&2
  echo "  every claim here was checked against.  Without it the table is" >&2
  echo "  a set of assertions about an implementation nobody can name." >&2
  status=1
fi

[ "$status" -eq 0 ] && \
  echo "conformance: $rows rule(s) asserted by $cited citation(s), all present in ${#specs[@]} spec file(s); $notyet marked 'not yet'"
exit "$status"
