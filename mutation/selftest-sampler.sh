#!/usr/bin/env bash
# Positive controls for `mutation/sample.sh` (#532).
#
#     bash mutation/selftest-sampler.sh [sampler]    # default: the sample.sh beside this file
#
# The first v1.77.0 run drew a "seeded" sample with a perl function whose
# `my($a,$n)` shadowed sort's `$a`: all 300 sites came from ui/, none
# from backend/ (8,481 of 12,320 sites), and the seed meant nothing. Each
# case below is a property that draw broke or could have broken. The
# sampler under test is an argument so the cases can be run against the
# old draw and seen to go red; that run is in the commit's message.
#
# It builds its own throwaway git repo, outside the tree it stands in.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
sampler="${1:-$here/sample.sh}"
fails=0
ok()   { printf '  ok   %-52s %s\n' "$1" "$2"; }
fail() { printf '  FAIL %-52s %s\n' "$1" "$2"; fails=$((fails+1)); }
check() { if [ "$2" = "$3" ]; then ok "$1" "$3"; else fail "$1" "expected $2, got $3"; fi; }

T="$(mktemp -d)"; X="$(mktemp -d)"; trap 'rm -rf "$T" "$X"' EXIT
git -C "$T" init -q
git -C "$T" config user.email t@t; git -C "$T" config user.name t
mkdir -p "$T/backend/src" "$T/ui/src"
# backend 700 sites over 7 files of 100 lines, ui 300 sites over 3 files:
# a 70/30 population, with backend sorting FIRST in path order and ui last,
# which is the order a tail-biased draw reads.
for i in 1 2 3 4 5 6 7; do seq 1 100 | sed "s/^/b$i line /" > "$T/backend/src/b$i.cr"; done
for i in 1 2 3; do seq 1 100 | sed "s/^/u$i line /" > "$T/ui/src/u$i.cr"; done
git -C "$T" add -A; git -C "$T" commit -qm base
BASE="$(git -C "$T" rev-parse HEAD)"
# Between the two commits: 20 lines of each of three backend files and one ui file change.
for f in backend/src/b1.cr backend/src/b2.cr backend/src/b3.cr ui/src/u1.cr; do
  sed -i '10,29s/$/ CHANGED/' "$T/$f"
done
git -C "$T" commit -qam change
REV="$(git -C "$T" rev-parse HEAD)"
{ echo "#rev $REV"
  for f in $(cd "$T" && ls backend/src/*.cr ui/src/*.cr); do seq 1 100 | sed "s|^|$f:|; s|\$|:BOOL_LITERAL:true|"; done
} > "$X/all-sites.txt"

draw() { bash "$sampler" "$T" "$X/all-sites.txt" "$BASE" "$@" 2>"$X/err"; }
body() { grep -v '^#' "$1"; }
inrange() { awk -v v="$1" -v lo="$2" -v hi="$3" 'BEGIN{print (v>=lo && v<=hi) ? "yes" : "no"}'; }

# 1. The same seed draws the same sample, byte for byte.
draw seedA 40 100 > "$X/a1"; draw seedA 40 100 > "$X/a2"
check "same seed, same draw" same "$(cmp -s "$X/a1" "$X/a2" && echo same || echo different)"

# 2. A different seed draws a different one (a seed that changes nothing is no seed).
draw seedB 40 100 > "$X/b1"
check "different seed, different draw" different "$(cmp -s "$X/a1" "$X/b1" && echo same || echo different)"

# 3. The count is exact, the first line names the tree, and no site repeats.
check "the first line is the tree's #rev" "#rev $REV" "$(head -1 "$X/a1")"
check "40 + 100 sites drawn" 140 "$(body "$X/a1" | grep -c .)"
check "no site drawn twice" 140 "$(body "$X/a1" | sort -u | grep -c .)"

# 4. The strata are what they say: the changed sites sit on changed lines,
#    the calibration sites do not. 80 lines changed; every changed site is
#    on lines 10-29 of b1 b2 b3 u1.
changed_hits="$(body "$X/a1" | awk -F: '($1 ~ /\/(b1|b2|b3|u1)\.cr$/) && $2>=10 && $2<=29' | wc -l | tr -d ' ')"
check "exactly the 40 changed sites sit on changed lines" 40 "$changed_hits"

# 5. THE ONE THAT WOULD HAVE CAUGHT IT: both halves of the tree get a
#    share of the unchanged stratum, in about the proportion they hold it.
#    Unchanged: backend 640 of 920 (70%), ui 280 of 920 (30%). Of 100
#    drawn, ~70 and ~30 (sd ~4.6), so 50-90 and 10-50 are wide bounds that
#    a draw taking ui only (0 backend) cannot meet.
draw seedC 0 100 > "$X/c1"
bk="$(body "$X/c1" | grep -c '^backend/')"; ui="$(body "$X/c1" | grep -c '^ui/')"
check "calibration draw has backend sites (50-90 of 100)" yes "$(inrange "$bk" 50 90)"
check "calibration draw has ui sites (10-50 of 100)" yes "$(inrange "$ui" 10 50)"
# ... and across many seeds, so one lucky seed cannot pass a biased draw.
low=0; for s in s1 s2 s3 s4 s5 s6; do
  draw $s 0 100 > "$X/m"; n="$(body "$X/m" | grep -c '^backend/')"
  [ "$n" -lt 50 ] || [ "$n" -gt 90 ] && low=$((low+1))
done
check "six more seeds all keep backend's share" 0 "$low"

# 6. No file position is preferred: the first and last files of each tree
#    are both drawn from across seeds.
early=0; late=0
for s in e1 e2 e3 e4 e5 e6 e7 e8; do
  draw $s 0 100 > "$X/m"
  body "$X/m" | grep -q '^backend/src/b4.cr' && early=$((early+1))
  body "$X/m" | grep -q '^ui/src/u3.cr' && late=$((late+1))
done
check "an early file (backend b4) is drawn in most seeds" yes "$([ "$early" -ge 6 ] && echo yes || echo no)"
check "a late file (ui u3) is drawn in most seeds" yes "$([ "$late" -ge 6 ] && echo yes || echo no)"

# 7. Refusals.
sed '1s/.*/#rev 0000000000000000000000000000000000000000/' "$X/all-sites.txt" > "$X/stale.txt"
if bash "$sampler" "$T" "$X/stale.txt" "$BASE" seedA 1 1 >/dev/null 2>&1; then fail "a stale #rev is refused" "was accepted"; else ok "a stale #rev is refused" refused; fi
if bash "$sampler" "$T" "$X/all-sites.txt" "$BASE" seedA 500 1 >/dev/null 2>&1; then fail "more changed sites than exist is refused" "was accepted"; else ok "more changed sites than exist is refused" refused; fi

# 8. A sha256sum that does not read stdin is refused, by its path. On the
#    desk, sourcing the nix profile put bazelisk's sha256sum first on PATH:
#    it takes only a file, so every key came back empty, the draw had no
#    order, and the sampler still exited 0 (plan 281, DESKHASH). The stub
#    hashes a file as the real one does and prints a usage line for stdin.
S="$X/filehash"; mkdir -p "$S"
printf '#!%s\n[ $# -gt 0 ] && exec %q "$@"\necho "Usage: sha256sum <file>"\n' "$BASH" "$(command -v sha256sum)" > "$S/sha256sum"
chmod +x "$S/sha256sum"
out="$(PATH="$S:$PATH" bash "$sampler" "$T" "$X/all-sites.txt" "$BASE" seedA 40 100 2>&1 >/dev/null)"; rc=$?
check "a sha256sum that reads no stdin is refused" refused "$([ "$rc" -ne 0 ] && echo refused || echo "accepted (rc 0)")"
check "the refusal names that sha256sum's path" yes "$(case "$out" in *"$S/sha256sum"*) echo yes ;; *) echo "no: $out" ;; esac)"

[ "$fails" -eq 0 ] && { echo "selftest-sampler: every case went the way it must"; exit 0; }
echo "selftest-sampler: $fails case(s) FAILED"; exit 1
