#!/usr/bin/env bash
# Shape check for the Gherkin features in this directory. The parser
# scenarios run under `crystal spec` (../spec/features_spec.cr); the
# renderer and oracle ones cannot run yet, so this is what keeps every
# file honest:
#
#   - every Scenario carries at least one of the tags README.md
#     defines, on the line above it;
#   - every `Given the diagram:` is followed by a docstring;
#   - every Given/When/Then/And/But step matches one of the step
#     patterns README.md lists in its fenced blocks -- a step nobody
#     defined is an error, not a new step;
#   - every file has exactly one Feature.
#
# Reads its verdict off files, prints counts, exits non-zero on any
# finding. Run from anywhere: `plantuml/features/check.sh`.
#
# How a README step line becomes a pattern is in pat.pl beside this
# script: `a | b` alternatives become a group, `<placeholder>` matches
# any non-empty run, and a list written `<x>, <x>, ...` matches any
# tail. A trailing `  # comment` on the README line is stripped first,
# at any padding width.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readme="$here/README.md"
tags='parser|renderer|oracle|unmeasured|differs|defect'
tags_re="^[[:space:]]*@($tags)([[:space:]]+@($tags))*[[:space:]]*$"

patterns=()
in_fence=0
while IFS= read -r line; do
  if [[ "$line" =~ ^\`\`\` ]]; then in_fence=$((1 - in_fence)); continue; fi
  [ "$in_fence" = 1 ] || continue
  [[ "$line" =~ ^(Given|When|Then)[[:space:]] ]] || continue
  line="$(printf '%s' "$line" | sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//')"
  pat="$(printf '%s' "$line" | perl -p "$here/pat.pl")"
  patterns+=("^[[:space:]]*${pat}[[:space:]]*(:)?[[:space:]]*$")
done < "$readme"

# A step keyword is interchangeable for matching: And/But continue the
# previous step, and a Then pattern may be written as Given/When in the
# README's grouping. Try the line under each keyword.
step_ok() {
  local s="$1" p k body
  body="$(printf '%s' "$s" | sed -E 's/^[[:space:]]*(Given|When|Then|And|But)[[:space:]]+//')"
  for k in Given When Then; do
    for p in "${patterns[@]}"; do
      [[ "$k $body" =~ $p ]] && return 0
    done
  done
  return 1
}

findings=0
files=0
scenarios=0
steps=0
for f in "$here"/*.feature; do
  [ -e "$f" ] || continue
  files=$((files + 1))
  nfeat="$(grep -cE '^[[:space:]]*Feature:' "$f" || true)"
  if [ "$nfeat" != 1 ]; then echo "$f: expected exactly one Feature, found $nfeat"; findings=$((findings + 1)); fi
  prev=""
  in_doc=0
  expect_doc=0
  lineno=0
  while IFS= read -r line || [ -n "$line" ]; do
    lineno=$((lineno + 1))
    if [[ "$line" =~ ^[[:space:]]*\"\"\" ]]; then
      in_doc=$((1 - in_doc)); expect_doc=0; prev="$line"; continue
    fi
    if [ "$in_doc" = 1 ]; then continue; fi
    if [ "$expect_doc" = 1 ] && [[ ! "$line" =~ ^[[:space:]]*$ ]]; then
      echo "$f:$lineno: 'Given the diagram:' must be followed by a docstring"; findings=$((findings + 1)); expect_doc=0
    fi
    if [[ "$line" =~ ^[[:space:]]*(Scenario|Scenario\ Outline): ]]; then
      scenarios=$((scenarios + 1))
      if [[ ! "$prev" =~ $tags_re ]]; then echo "$f:$lineno: scenario has no tag line above it (need one of @parser @renderer @oracle @unmeasured @differs @defect)"; findings=$((findings + 1)); fi
    elif [[ "$line" =~ ^[[:space:]]*(Given|When|Then|And|But)[[:space:]] ]]; then
      steps=$((steps + 1))
      if [[ "$line" =~ ^[[:space:]]*Given[[:space:]]+the[[:space:]]+diagram:[[:space:]]*$ ]]; then expect_doc=1
      elif ! step_ok "$line"; then echo "$f:$lineno: step not in README.md's vocabulary: $(printf '%s' "$line" | sed -E 's/^[[:space:]]+//')"; findings=$((findings + 1)); fi
    fi
    [[ "$line" =~ ^[[:space:]]*# ]] || prev="$line"
  done < "$f"
done
echo "features: $files files, $scenarios scenarios, $steps steps, $findings findings"
[ "$findings" = 0 ]
