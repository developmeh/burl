#!/usr/bin/env bash
# The sample a #532 run measures, drawn the same way every time.
#
#   mutation/sample.sh <worktree> <all-sites.txt> <since-commit> <seed> <n-changed> <n-calibration> > sites.txt
#
# <all-sites.txt> is the whole population in the form run.sh's header
# describes: a `#rev <sha>` first line, then one `path:line:OPERATOR:token`
# per site. <worktree> must be at that sha. The sample is two strata:
#
#   changed      sites on a line that differs between <since-commit> and
#                the worktree's HEAD: what the code has done since the
#                last measurement
#   calibration  every other site: what has stood since, which says
#                whether the tests have got weaker or stronger over it
#
# Within a stratum the order is sha256("<seed>|<site line>"), smallest
# first, and the first N are taken. So the same seed always draws the
# same sites, a different seed draws different ones, and no site is
# preferred for being early or late in the file, or in backend or ui.
#
# **Why this is a script with a selftest.** The first v1.77.0 run drew
# its sample in an ad hoc perl function whose `my($a,$n)` shadowed the
# `$a` that `sort` compares, so the hash never ordered anything: all 300
# sites came from ui/ and none from backend/, which holds 8,481 of the
# 12,320. A header saying "seed v1.77.0" described a draw nobody could
# repeat. `selftest-sampler.sh` is what would have said so.
#
# Output: the sample on stdout, `#rev` first, sorted. A summary on stderr.
set -uo pipefail
export LC_ALL=C

W="${1:?worktree}"; ALL="${2:?all-sites.txt}"; SINCE="${3:?since-commit}"
SEED="${4:?seed}"; NCH="${5:?n-changed}"; NCAL="${6:?n-calibration}"
die() { echo "sample: REFUSING -- $*" >&2; exit 2; }
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"
mut_require_stdin_hash sha256sum 3cda7a72f9c0effbdbe29f4682bddb028e314a238d3efabd6a184d166f056e61 || exit 2

[ -f "$ALL" ] || die "no such sites file: $ALL"
rev="$(sed -n '1s/^#rev  *//p' "$ALL")"
[ -n "$rev" ] || die "$ALL has no '#rev <sha>' first line, so nothing says which tree its line numbers describe"
head="$(git -C "$W" rev-parse HEAD)" || die "$W is not a git worktree"
[ "$rev" = "$head" ] || die "$ALL describes $rev and $W is at $head; every site below a changed line has moved"
git -C "$W" rev-parse --verify -q "$SINCE^{commit}" >/dev/null || die "no commit '$SINCE' in $W"
case "$NCH$NCAL" in *[!0-9]*|'') die "the counts must be numbers" ;; esac

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
grep -v '^#' "$ALL" > "$tmp/sites"
cut -d: -f1 "$tmp/sites" | sort -u > "$tmp/files"
[ -s "$tmp/sites" ] || die "$ALL holds no site"

# The lines that differ, as `path:line`, in the new file. A pure deletion
# adds no line, so it makes no site "changed".
git -C "$W" diff -U0 --no-renames "$SINCE" "$head" -- $(cat "$tmp/files") \
  | awk '/^\+\+\+ b\//{f=substr($0,7)} /^@@/{split($3,a,/[+,]/); s=a[2]; n=(a[3]==""?1:a[3]); for(i=0;i<n;i++) print f":"s+i}' \
  | sort -u > "$tmp/changed-lines"

# Every site, tagged by stratum.
awk -F: 'NR==FNR{c[$0]=1; next} {print ((($1":"$2) in c) ? "C" : "K") "\t" $0}' "$tmp/changed-lines" "$tmp/sites" > "$tmp/tagged"
nc="$(grep -c '^C' "$tmp/tagged")"; nk="$(grep -c '^K' "$tmp/tagged")"
[ "$NCH" -le "$nc" ] || die "asked for $NCH changed sites and only $nc exist"
[ "$NCAL" -le "$nk" ] || die "asked for $NCAL calibration sites and only $nk exist"

# The draw. The hash is of the seed and the whole site line, so two sites
# never share a key, and nothing about a site's position matters.
draw() { # <tag> <n>
  grep "^$1	" "$tmp/tagged" | cut -f2 | while IFS= read -r site; do
    printf '%s\t%s\n' "$(printf '%s|%s' "$SEED" "$site" | sha256sum | cut -d' ' -f1)" "$site"
  done | sort -k1,1 | head -n "$2" | cut -f2
}
{ draw C "$NCH"; draw K "$NCAL"; } | sort > "$tmp/drawn"
[ "$(grep -c . "$tmp/drawn")" -eq $((NCH + NCAL)) ] || die "the draw came back short"
[ "$(sort -u "$tmp/drawn" | grep -c .)" -eq $((NCH + NCAL)) ] || die "a site was drawn twice"

{ echo "#rev $rev"; cat "$tmp/drawn"; }
bk="$(grep -c '^backend/' "$tmp/drawn")"; ui="$(grep -c '^ui/' "$tmp/drawn")"
echo "sample: $((NCH + NCAL)) sites at $rev, seed $SEED: $NCH changed of $nc since $SINCE, $NCAL calibration of $nk; $bk backend, $ui ui" >&2
