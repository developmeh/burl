#!/usr/bin/env bash
# checks.burl-paired-lists: every hand-kept list of shards, compared to
# the shards on disk and so to each other.
#
#   check.sh <repo-root> <exclusions.tsv>
#
# burl keeps the same list of shard names in a dozen places, in four
# languages (Nix, bash, YAML, a `find`), and a list that misses a shard
# does not fail -- it goes quiet, which reads exactly like a directory
# with nothing to report. #563 S1 added burl-otel to the formatter's
# detector and not its fixer, so `just format` said "clean after one
# pass" over a shard it never opened; `just lint`'s untracked refusal
# missed burl-otel for as long as it existed. Nothing compared the lists,
# and nothing compared any of them to the tree.
#
# So the truth here is the TREE: a shard is a directory at the root with
# a `shard.yml`, and the loose root `.cr` files are the extra members of
# the lists that take them. Each list is extracted from its file and must
# equal its truth minus its exclusions. An exclusion is one line in
# exclusions.tsv with its reason and where that decision is recorded; an
# exclusion for something the list does contain fails too, so a stale
# exclusion cannot outlive the decision it records.
#
# Every extraction must find something. An empty one fails rather than
# comparing nothing, because a pattern that stops matching is the
# quietest way for this check to pass.
#
# Every `flake-module.nix` in the tree is read for `<name>-spec` check
# derivations, and each must name a shard (a leading `burl-` is dropped
# unless the whole name is one, as `burl-otel` is). So a future module that
# defines `<x>-spec` for something that is not a shard fails here, as
# "names x, which the truth does not contain": name the check after the
# shard it runs, or do not end it in `-spec`.
#
# One blind spot, unreachable today: the Nix side finds shards with
# `builtins.readDir`, which types a symlink to a directory as "symlink",
# not "directory". A root shard that is a symlink would drop out of the
# truth and of the fileset together, and so pass silently. There are no
# depth-1 symlinks in the tree; one would need `pathExists` on its
# `shard.yml` instead of the type test.
#
# The grid it prints on success is the record of which shard is in which
# list; CONTRIBUTING.md's "Adding a shard" points here instead of
# keeping a copy that goes stale.
set -uo pipefail
root="${1:?usage: check.sh <repo-root> <exclusions.tsv>}"
excl="${2:?}"
cd "$root" || exit 2
failed=0
fail() { echo "FAIL: $*"; failed=1; }

shards=$(for f in */shard.yml; do [ -f "$f" ] && dirname "$f"; done | LC_ALL=C sort)
loose=$(for f in *.cr; do [ -f "$f" ] && echo "$f"; done | LC_ALL=C sort)
[ -n "$shards" ] || { echo "FAIL: no shard.yml found at depth 1"; exit 1; }
with_spec=$(for s in $shards; do [ -d "$s/spec" ] && echo "$s"; done)


# From the line containing $2 to the line that ENDS the block: a line that
# is exactly $3 once surrounding blanks are ignored. Whole-line, because
# `extra = [ ];` and `desc = [ ... ];` contain the end marker too and
# stopping at the first of them extracts half a list.
# And the start must match EXACTLY ONCE: a second match would be read as
# nothing (this stops at the first block), which is the same quiet class as
# a pattern that matches nothing. The refusal is written to a side file,
# not to stdout: each list pipes its extraction through filters, and a
# `grep -o` would drop an in-band marker as quietly as the bug it reports.
ambig="$(mktemp)"
trap 'rm -f "$ambig"' EXIT
between() {
  local n; n=$(awk -v a="$2" 'index($0, a) {c++} END {print c+0}' "$1")
  if [ "$n" -ne 1 ]; then echo "$1 has $n lines matching '$2', not exactly one" >>"$ambig"; return; fi
  awk -v a="$2" -v b="$3" '{ t = $0; gsub(/^[ \t]+|[ \t]+$/, "", t) } f && t == b {exit} f {print} index($0, a) {f=1}' "$1"
}
# The one-line lists: the pattern must match exactly one line, for the
# same reason.
one_line() {
  local n; n=$(grep -cE -- "$2" "$1")
  if [ "$n" -ne 1 ]; then echo "$1 has $n lines matching '$2', not exactly one" >>"$ambig"; return; fi
  grep -E -- "$2" "$1"
}
words() { tr -c 'A-Za-z0-9._-' '\n' | grep -v '^$'; }

# name | file | how the members are pulled out | what the truth is
declare -A text truth
text[flake]=$(grep -oE '\./[a-z0-9-]+/flake-module\.nix' flake.nix | cut -d/ -f2)
truth[flake]=shards  # extra modules (nix/*, db) are allowed; see below
text[fmt]=$(between nix/format/flake-module.nix 'formatPaths = [' '];' | grep -oE '"[^"]+"' | tr -d '"')
truth[fmt]=shards+loose
text[just-format]=$(one_line justfile '^ *paths=\(' | sed 's/.*paths=(//; s/).*//' | words)
truth[just-format]=shards+loose
text[ameba]=$(awk '/^Globs:/{f=1; next} f && /^[^ ]/{exit} f' .ameba.yml | grep -E '^ *- ' | sed 's/^ *- *//; s#/.*##')
truth[ameba]=shards+loose
text[lint-set]=$(between nix/lint/flake-module.nix 'fileset = lib.fileset.unions [' '];' | grep -oE '\.\./\.\./[^ ]+' | sed 's#\.\./\.\./##; s#/.*##' | grep -v '^\.ameba\.yml$')
truth[lint-set]=shards+loose
text[just-lint]=$(awk 'index($0, "git ls-files --others --exclude-standard --") {f=1; next} f && index($0, "if [ -n") {exit} f' justfile | tr -s ' \\)"' '\n' | grep -v '^$' | grep -vxF .ameba.yml | sed 's#/src$##')
truth[just-lint]=shards+loose
text[arch-set]=$(between nix/arch/flake-module.nix 'fileset = lib.fileset.unions [' '];' | grep -oE '\.\./\.\./[a-z0-9-]+/src' | sed 's#\.\./\.\./##; s#/src##')
truth[arch-set]=shards
text[arch-find]=$(one_line nix/arch/shape-check.sh '^find [a-z]' | grep -oE '[a-z0-9-]+/src' | sed 's#/src##')
truth[arch-find]=shards
text[gl-prim]=$(one_line ui/flake-module.nix 'bash gl-primitive-check\.sh ' | grep -oE '[a-z0-9-]+/src' | sed 's#/src##')
truth[gl-prim]=shards
text[just-spec]=$(one_line justfile '^ *all_shards=\(' | sed 's/.*(//; s/).*//' | words)
truth[just-spec]=with_spec
text[spec-check]=$(grep -rhoE '(^|[^A-Za-z0-9-])(checks\.)?[a-z0-9-]+-spec *=' --include=flake-module.nix . | sed -E 's/^[^a-z]*//; s/^checks\.//; s/-spec *=$//' |
  while read -r n; do
    # `burl-otel-spec` names the burl-otel shard; `burl-backend-spec`
    # names backend. Keep a name that is a shard, else drop `burl-`.
    if printf '%s\n' "$shards" | grep -qxF -- "$n"; then echo "$n"; else echo "${n#burl-}"; fi
  done)
truth[spec-check]=with_spec
text[coverage]=$(between nix/coverage/flake-module.nix 'suites = [' '];' | grep -oE 'name = "[^"]+"' | cut -d'"' -f2)
truth[coverage]=shards
text[docs]=$(between nix/docs/flake-module.nix 'siteShards = [' '];' | grep -oE 'dir = "[^"]+"' | cut -d'"' -f2 | sed 's/^burl-backend$/backend/; s/^burl-ui$/ui/')
truth[docs]=shards

while IFS= read -r a; do fail "extraction is ambiguous: $a"; done <"$ambig"

lists="flake fmt just-format ameba lint-set just-lint arch-set arch-find gl-prim just-spec spec-check coverage docs"
declare -A where=(
  [flake]="flake.nix imports"
  [fmt]="nix/format formatPaths"
  [just-format]="justfile format paths=()"
  [ameba]=".ameba.yml Globs"
  [lint-set]="nix/lint fileset"
  [just-lint]="justfile lint untracked refusal"
  [arch-set]="nix/arch fileset"
  [arch-find]="nix/arch/shape-check.sh find"
  [gl-prim]="ui/flake-module.nix gl-primitive-check args"
  [just-spec]="justfile spec all_shards"
  [spec-check]="a <shard>-spec check derivation"
  [coverage]="nix/coverage suites"
  [docs]="nix/docs siteShards"
)

# Exclusions: list <TAB> member <TAB> reason. Comments and blanks skipped.
# Exclusions: list <TAB> member <TAB> status <TAB> reason <TAB> trigger.
# Prints the row's status (decided | pending), or nothing.
exclusion_status() { awk -F'\t' -v l="$1" -v m="$2" '!/^#/ && $1==l && $2==m {print $3; exit}' "$excl"; }
while IFS=$'\t' read -r l m st r tr; do
  case "$l" in ''|'#'*) continue ;; esac
  [ -n "${where[$l]:-}" ] || fail "exclusions.tsv names an unknown list '$l'"
  [ -n "${r:-}" ] || fail "exclusions.tsv: '$l $m' has no reason"
  case "${st:-}" in
    decided) ;;
    # "Not yet" must say what ends it, or it reads as "never" and has no
    # one to answer for it.
    pending) [ -n "${tr:-}" ] || fail "exclusions.tsv: '$l $m' is pending and names no trigger or owner" ;;
    *) fail "exclusions.tsv: '$l $m' has status '${st:-}', not decided or pending" ;;
  esac
done < "$excl"

declare -A cell
n_decided=0
n_pending=0
for l in $lists; do
  members=$(printf '%s\n' "${text[$l]}" | grep -v '^$' | LC_ALL=C sort -u)
  if [ -z "$members" ]; then
    fail "${where[$l]}: extraction found nothing (the pattern no longer matches the file, or matched more than once -- see above)"
    continue
  fi
  case "${truth[$l]}" in
    shards) want="$shards" ;;
    shards+loose) want=$(printf '%s\n%s\n' "$shards" "$loose") ;;
    with_spec) want="$with_spec" ;;
  esac
  for m in $(printf '%s\n' "$want" | grep -v '^$' | LC_ALL=C sort -u); do
    present=0; printf '%s\n' "$members" | grep -qxF -- "$m" && present=1
    st=$(exclusion_status "$l" "$m")
    if [ -n "$st" ]; then
      if [ "$present" = 1 ]; then fail "${where[$l]}: $m is excluded ($st) in exclusions.tsv but present; drop the exclusion"; cell[$l,$m]="!"
      elif [ "$st" = pending ]; then cell[$l,$m]="?"; n_pending=$((n_pending + 1))
      else cell[$l,$m]="x"; n_decided=$((n_decided + 1)); fi
    elif [ "$present" = 1 ]; then cell[$l,$m]="Y"
    else fail "${where[$l]}: $m is missing"; cell[$l,$m]="MISS"; fi
  done
  # A member that is not in the truth at all: a renamed or deleted shard,
  # or one this list claims that the rule does not.
  for m in $members; do
    [ "$l" = flake ] && continue  # flake.nix also imports non-shard modules
    printf '%s\n' "$want" | grep -qxF -- "$m" || fail "${where[$l]}: names $m, which the truth ($(echo "${truth[$l]}")) does not contain"
  done
done

# The grid, printed pass or fail: it is the record.
printf '\n%-19s' ''; for l in $lists; do printf ' %-5s' "${l:0:5}"; done; echo
for m in $shards $loose; do
  printf '%-19s' "$m"
  for l in $lists; do printf ' %-5s' "${cell[$l,$m]:--}"; done; echo
done
echo
echo "Y present   x decided out   ? pending (not yet; see its trigger)   - not in this list's truth   MISS/! failure"
echo "Lists: $(for l in $lists; do printf '%s = %s; ' "$l" "${where[$l]}"; done)"
echo
echo "Exclusions:"
grep -v '^#' "$excl" | grep -v '^$' | awk -F'\t' '{printf "  %-12s %-15s %-8s %s\n", $1, $2, $3, $4; if ($5 != "") printf "  %-12s %-15s %-8s -> %s\n", "", "", "", $5}'
echo
if [ "$failed" -eq 0 ]; then
  echo "paired lists: $(echo $lists | wc -w) lists agree with the tree ($(echo $shards | wc -w) shards, $(echo $loose | wc -w) loose files); $n_decided decided out, $n_pending pending"
fi
exit "$failed"
