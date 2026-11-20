#!/usr/bin/env bash
# check.sh CLI PAGE: burl-backend(1) and the burl-backend CLI name the
# same verbs, and each verb the same options. Run by
# checks.burl-man-verbs.
#
# CLI is backend/src/burl/cli.cr, PAGE is docs/man/burl-backend.1.scd.
#
# From the source: a verb is a string in a `when "..."` arm of the two
# dispatch methods, `.run` and `.rest_verb`. Only those two are read,
# because `when "` also opens the guidance sub-verbs and the boolean
# parser. A verb's options are the names in the `options(argv, %w[...])`
# call of the method its arm calls; a verb whose arm calls no such
# method takes none.
#
# From the page: a verb is a bold word after `*burl-backend*` on a
# SYNOPSIS line, `(a|b)` groups split, and its options are the `--name`
# words on that line. A verb that shares its arm with one the SYNOPSIS
# has, as export-html shares publish-html's, is an old name: it needs
# no line of its own, and passes when the page names it in bold
# anywhere.
#
# It fails when a verb or an option is on one side only, and when either
# side yields no verbs or the source yields no options: a moved method
# or a reworded page must not read as agreement.
set -uo pipefail
cli=${1:?usage: check.sh CLI PAGE}
page=${2:?usage: check.sh CLI PAGE}
fails=0
fail() { echo "burl-man-verbs: $*"; fails=$((fails + 1)); }

# ---- the source: "verb<TAB>method<TAB>arm" per verb. The method is
# empty when the arm calls none on its own line; the arm is its line
# number, the same for two verbs that share one.
arms=$(awk '
  /def self\.(run|rest_verb)\(/ { on = 1; next }
  on && /^    (private )?def / { on = 0 }
  on && /^ *when "/ {
    method = ""
    if (match($0, /then [a-z_]+\(/)) method = substr($0, RSTART + 5, RLENGTH - 6)
    line = $0
    while (match(line, /"[a-z-]+"/)) {
      print substr(line, RSTART + 1, RLENGTH - 2) "\t" method "\t" NR
      line = substr(line, RSTART + RLENGTH)
    }
  }' "$cli")

# "method<TAB>option" for every option a method allows.
allowed=$(awk '
  /^    (private )?def self\.[a-z_]+/ {
    match($0, /def self\.[a-z_]+/); method = substr($0, RSTART + 9, RLENGTH - 9)
  }
  /options\(argv, %w\[/ {
    match($0, /%w\[[^]]*\]/); list = substr($0, RSTART + 3, RLENGTH - 4)
    n = split(list, names, " ")
    for (i = 1; i <= n; i++) print method "\t" names[i]
  }' "$cli")

src_verbs=$(printf '%s\n' "$arms" | cut -f1 | grep . | sort -u)
src_options=$(printf '%s\n' "$arms" | while IFS=$'\t' read -r verb method _; do
  [ -n "$method" ] || continue
  printf '%s\n' "$allowed" | awk -F'\t' -v m="$method" -v v="$verb" '$1 == m { print v "\t" $2 }'
done | sort -u)

# ---- the page: its SYNOPSIS lines, then "verb<TAB>option".
synopsis=$(awk '/^# SYNOPSIS/ { on = 1; next } /^# / { on = 0 } on' "$page" | grep -F '*burl-backend*')
page_pairs=$(printf '%s\n' "$synopsis" | while IFS= read -r line; do
  rest=${line#*\*burl-backend\* }
  head=${rest%% _*}                       # up to the first argument
  head=${head%% \[*}
  verbs=$(printf '%s\n' "$head" | grep -o '\*[a-z][a-z-]*\*' | tr -d '*')
  options=$(printf '%s\n' "$rest" | grep -o -- '--[a-z][a-z-]*' | sed 's/^--//' | sort -u)
  for verb in $verbs; do
    printf '%s\t\n' "$verb"
    for option in $options; do printf '%s\t%s\n' "$verb" "$option"; done
  done
done)
page_verbs=$(printf '%s\n' "$page_pairs" | cut -f1 | grep . | sort -u)
page_options=$(printf '%s\n' "$page_pairs" | awk -F'\t' '$2 != ""' | sort -u)

[ -n "$src_verbs" ] || fail "no verbs found in $cli: are .run and .rest_verb still its dispatch?"
[ -n "$src_options" ] || fail "no options found in $cli: is options(argv, %w[...]) still how a verb names them?"
[ -n "$page_verbs" ] || fail "no verbs found in the SYNOPSIS of $page"

# ---- verbs, both ways.
for verb in $src_verbs; do
  printf '%s\n' "$page_verbs" | grep -qx -- "$verb" && continue
  # An old name for a verb the SYNOPSIS has: same arm, named in bold.
  arm=$(printf '%s\n' "$arms" | awk -F'\t' -v v="$verb" '$1 == v { print $3; exit }')
  twin=$(printf '%s\n' "$arms" | awk -F'\t' -v a="$arm" -v v="$verb" '$3 == a && $1 != v { print $1 }' |
    grep -xFf <(printf '%s\n' "$page_verbs") | head -1)
  [ -n "$twin" ] && grep -qF -- "*$verb*" "$page" && continue
  fail "the CLI has the verb '$verb' and burl-backend(1) does not name it"
done
for verb in $page_verbs; do
  printf '%s\n' "$src_verbs" | grep -qx -- "$verb" ||
    fail "burl-backend(1) has the verb '$verb' in its SYNOPSIS and the CLI does not dispatch it"
done

# ---- options, both ways, for the verbs the SYNOPSIS has a line for.
while IFS=$'\t' read -r verb option; do
  [ -n "$verb" ] || continue
  printf '%s\n' "$page_verbs" | grep -qx -- "$verb" || continue
  printf '%s\n' "$page_options" | grep -qxF -- "$verb"$'\t'"$option" ||
    fail "'$verb' takes --$option and its SYNOPSIS line in burl-backend(1) does not show it"
done <<<"$src_options"
while IFS=$'\t' read -r verb option; do
  [ -n "$verb" ] || continue
  printf '%s\n' "$src_options" | grep -qxF -- "$verb"$'\t'"$option" ||
    fail "burl-backend(1) shows --$option on '$verb' and the CLI does not take it there"
done <<<"$page_options"

if [ "$fails" -gt 0 ]; then
  echo "burl-man-verbs: $fails difference(s) between $cli and $page"
  exit 1
fi
echo "burl-man-verbs: $(printf '%s\n' "$src_verbs" | wc -l) verbs and $(printf '%s\n' "$src_options" | wc -l) verb options, the same in the CLI and in burl-backend(1)"
