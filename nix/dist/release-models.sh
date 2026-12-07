#!/usr/bin/env bash
# The models section of a release's notes, made from the ledger the
# coordinator keeps, and the check `just release` runs on it.
#
#   release-models.sh print [REPO]        print the section for HEAD
#   release-models.sh check NOTES [REPO]  exit 1 unless NOTES carries it
#
# Commits stopped naming their model on 2026-12-07, so a release cannot
# read its models from git log. The record is docs/release/models.tsv:
# each merged unit adds one row per model that wrote it, in the merge
# itself. A release's models are the rows HEAD has and the previous v*
# tag did not, so git works out "since the last release" and nobody
# copies a list by hand. A unit written without a model gets a row whose
# model is `none`.
#
# The section is a block in the plain-text style of docs/release/*.md:
#
#   MODELS THAT BUILT THIS RELEASE
#
#   - Claude Opus 5.5 -- 14 changes
#   - none -- 1 change
#
# `check` refuses, each with its fix printed:
#   - no ledger rows since the previous tag (every merge adds one, so an
#     empty list means the ledger was not kept, not that no model wrote);
#   - a model that CONTRIBUTING.md's "Models that built burl" table has no
#     row for (that table is the project's only list of every model);
#   - notes whose section is missing or differs from what `print` makes.
set -uo pipefail

ledger_path=docs/release/models.tsv
heading='MODELS THAT BUILT THIS RELEASE'

die() { echo "release-models: $*" >&2; exit 1; }

# Ledger rows with the header and comments dropped, one per line.
rows_of() { awk -F'\t' 'NR > 1 && !/^#/ && NF >= 3 { print }'; }

previous_tag() {
  git -C "$1" describe --tags --abbrev=0 --match 'v*' HEAD 2>/dev/null
}

# Rows in HEAD's ledger that the previous tag's ledger lacks. With no
# previous tag, or no ledger at it, every row is new.
new_rows() {
  local repo=$1 tag
  [ -f "$repo/$ledger_path" ] || die "no $ledger_path in $repo."
  # Line 1 is skipped as the header, so a file that lost it would drop
  # its first row without a word.
  [ "$(head -n 1 "$repo/$ledger_path")" = "$(printf 'merged\tunit\tmodel')" ] \
    || die "$ledger_path does not start with its header line, merged<TAB>unit<TAB>model; its first row would not be counted."
  tag=$(previous_tag "$repo")
  local now; now=$(rows_of < "$repo/$ledger_path" | sort -u)
  local then=""
  if [ -n "$tag" ]; then
    then=$(git -C "$repo" show "$tag:$ledger_path" 2>/dev/null | rows_of | sort -u)
  fi
  comm -23 <(printf '%s\n' "$now" | sed '/^$/d') <(printf '%s\n' "$then" | sed '/^$/d')
}

section() {
  local rows=$1
  printf '%s\n\n' "$heading"
  # One line per model, most changes first, then by name. A unit counts
  # once per model even if a row repeats.
  printf '%s\n' "$rows" | awk -F'\t' '!seen[$2 "\t" $3]++ { n[$3]++ }
    END { for (m in n) printf "%d\t%s\n", n[m], m }' \
    | sort -t"$(printf '\t')" -k1,1nr -k2,2 \
    | awk -F'\t' '{ printf "- %s -- %d change%s\n", $2, $1, ($1 == 1 ? "" : "s") }'
}

# The block as NOTES has it: the heading line, one blank line, then every
# line up to the next blank one.
section_in() {
  awk -v h="$heading" '
    !found && $0 == h { found = 1; print; state = 1; next }
    state == 1 { print; state = 2; next }
    state == 2 { if ($0 == "") exit; print }
  ' "$1"
}

cmd=${1:-}
case "$cmd" in
  print)
    repo=${2:-.}
    rows=$(new_rows "$repo") || exit 1
    tag=$(previous_tag "$repo")
    [ -n "$rows" ] || die "no rows in $ledger_path since ${tag:-the first commit}; every merged unit adds one per model."
    section "$rows"
    ;;
  check)
    notes=${2:-}; repo=${3:-.}
    [ -f "$notes" ] || die "no such notes file: $notes"
    rows=$(new_rows "$repo") || exit 1
    tag=$(previous_tag "$repo")
    if [ -z "$rows" ]; then
      die "$ledger_path has no rows since ${tag:-the first commit}. Every merged unit adds a row per model that wrote it (\`none\` for a unit no model wrote); add the missing ones and commit them before tagging."
    fi
    missing=$(printf '%s\n' "$rows" | awk -F'\t' '{ print $3 }' | sort -u | while IFS= read -r m; do
      [ "$m" = none ] && continue
      grep -qF "| $m |" "$repo/CONTRIBUTING.md" || printf '%s\n' "$m"
    done)
    if [ -n "$missing" ]; then
      echo "release-models: CONTRIBUTING.md's \"Models that built burl\" table has no row for:" >&2
      printf "%s\n" "$missing" | sed "s/^/  /" >&2
      echo "  Add each with the date it was first used, in a commit, before tagging." >&2
      exit 1
    fi
    want=$(section "$rows")
    have=$(section_in "$notes")
    if [ "$want" != "$have" ]; then
      echo "release-models: $notes does not carry this release's models section. It should read:" >&2
      echo >&2
      printf '%s\n' "$want" | sed 's/^/    /' >&2
      echo >&2
      if [ -n "$have" ]; then
        echo "  and it reads:" >&2
        printf '%s\n' "$have" | sed 's/^/    /' >&2
      else
        echo "  and it has no \"$heading\" line." >&2
      fi
      echo "  \`just release-models\` prints the section to paste." >&2
      exit 1
    fi
    echo "release-models: $notes names $(printf '%s\n' "$want" | grep -c '^- ') model(s), from $(printf '%s\n' "$rows" | wc -l) ledger row(s) since ${tag:-the first commit}."
    ;;
  *)
    echo "usage: $0 print [REPO] | check NOTES [REPO]" >&2
    exit 2
    ;;
esac
