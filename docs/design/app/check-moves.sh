#!/usr/bin/env bash
# The comment pass's three proofs (plan note 251, "the comment pass's
# rule"), for a change that moves reasoning out of app.cr into this
# directory:
#
#   check-moves.sh <base-rev> [docs-dir]
#
#   1. SHAPE     every changed line of ui/src/burl_ui/app.cr, base to
#                working tree, is a comment line; no changed line
#                follows a line ending in `\` (a comment there would
#                swallow the continuation); the file holds no heredoc.
#   2. VERBATIM  every removed comment line, indentation and `# `
#                stripped, is a line of a doc in docs-dir -- or, for a
#                comment that was relocated rather than moved, one of
#                app.cr's added comment lines.
#   3. POINTERS  every `# Why: docs/design/app/<file>.md#<anchor>` in
#                app.cr names a file that exists and holds
#                `id="<anchor>"`.
#
# Prints one verdict line per proof and exits nonzero if any fails.
# docs-dir defaults to this directory; pass another to run the planted-
# deletion control against a copy with a line removed.
set -uo pipefail
base=${1:?usage: check-moves.sh <base-rev> [docs-dir]}
root=$(git rev-parse --show-toplevel)
cd "$root" || exit 2
docs=${2:-docs/design/app}
app=ui/src/burl_ui/app.cr
rc=0
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

git diff -U0 "$base" -- "$app" >"$work/diff"
grep -E '^[+-]' "$work/diff" | grep -vE '^(\+\+\+|---) ' >"$work/changed"
nonc=$(grep -vcE '^[+-][[:space:]]*#' "$work/changed")
cont=0
while read -r start; do
  [ "$start" -gt 1 ] || continue
  prev=$(sed -n "$((start - 1))p" "$app")
  case "$prev" in *\\) cont=$((cont + 1)) ;; esac
done < <(awk '/^@@/ { split($3, a, ","); sub(/\+/, "", a[1]); print a[1] }' "$work/diff")
heredocs=$(grep -cE '<<-?[~A-Z]' "$app")
echo "SHAPE: $(wc -l <"$work/changed") changed line(s), $nonc not a comment, $cont after a continuation, $heredocs heredoc marker(s) in $app"
[ "$nonc" -eq 0 ] && [ "$cont" -eq 0 ] && [ "$heredocs" -eq 0 ] || rc=1

strip() { sed -E 's/^[+-][[:space:]]*#[[:space:]]?//'; }
grep -E '^-[[:space:]]*#' "$work/changed" | strip | grep -v '^[[:space:]]*$' >"$work/removed"
grep -E '^\+[[:space:]]*#' "$work/changed" | strip >"$work/added"
cat "$docs"/*.md >"$work/docs" 2>/dev/null
missing=0 todoc=0 relocated=0
while IFS= read -r line; do
  if grep -qxF -- "$line" "$work/docs"; then
    todoc=$((todoc + 1))
  elif grep -qxF -- "$line" "$work/added"; then
    relocated=$((relocated + 1))
  else
    missing=$((missing + 1))
    echo "  NOT FOUND: $line"
  fi
done <"$work/removed"
echo "VERBATIM: $(wc -l <"$work/removed") removed comment line(s): $todoc in $docs, $relocated relocated within $app, $missing missing"
[ "$missing" -eq 0 ] || rc=1

pointers=0 broken=0
while IFS= read -r ref; do
  pointers=$((pointers + 1))
  file=${ref%%#*} anchor=${ref#*#}
  if [ ! -f "$file" ] || ! grep -qF "id=\"$anchor\"" "$file"; then
    broken=$((broken + 1))
    echo "  BROKEN: $ref"
  fi
done < <(grep -oE '# Why: docs/design/app/[^ ]+\.md#[A-Za-z0-9_-]+' "$app" | sed 's/^# Why: //')
echo "POINTERS: $pointers \`# Why:\` pointer(s) in $app, $broken broken"
[ "$broken" -eq 0 ] || rc=1

exit "$rc"
