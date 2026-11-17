#!/usr/bin/env bash
# What a recording did, read off its log: the last WROTE/SKIP/FAIL lines,
# the renderer fingerprint it wrote, the counts, the scenarios it refused
# and why, and what moved in the golden directory.
#
#   bash ui/spec/render/goldens-summary.sh <recording log>
#
# Run from the repository root, after the goldens are where they will be
# committed from. `just goldens` and `just box-goldens` both end with it,
# so a recording reads the same wherever it ran. It prints and exits 0;
# the recording's own status is the caller's to return.
set -uo pipefail
log="$1"

# A refused scenario reports *twice*: once as `FAIL <name>: region
# rules` when the rules are judged, and again as `SKIP <name>` when the
# recorder declines it. Counting both says "1 skipped, 1 failed" about
# one scenario, which reads as two problems and sends you looking for a
# second one. So the FAIL list below is only the names a SKIP does not
# already account for -- a scenario that never got as far as the rules,
# because the binary exited nonzero or the frame came out blank. That is
# a different thing to go and look at, and no `.rules` edit fixes it.
skipped_names="$(sed -n 's/^SKIP \([^:]*\):.*/\1/p' "$log" | sort -u)"
other_fails=""
while IFS= read -r line; do
  [ -n "$line" ] || continue
  name="${line#FAIL }"; name="${name%%:*}"
  # A here-string, not `printf | grep -q` (#372): under `pipefail` an
  # early-exiting `grep -q` can kill the still-writing `printf` with
  # SIGPIPE, and that exit status then reads as no match.
  if [ -n "$skipped_names" ] && grep -qxF "$name" <<<"$skipped_names"; then
    continue
  fi
  other_fails+="$line"$'\n'
done < <(grep '^FAIL' "$log")

grep -E '^(WROTE|SKIP|FAIL)' "$log" | tail -n 20
awk '/^RENDERER fingerprint written/ { p = 1; print; next } p && /^    / { print; next } { p = 0 }' "$log"
grep '^REGION sweep:' "$log"
echo
echo "  wrote:   $(grep -c '^WROTE' "$log")"
echo "  skipped: $(printf '%s' "$skipped_names" | grep -c . || true)"
echo "  failed:  $(printf '%s' "$other_fails"   | grep -c . || true)"

if [ -n "$skipped_names" ]; then
  echo
  echo "NOT RECORDED -- their .rules reject the frame, and a golden that"
  echo "contradicts its own rules is not a reference.  Fix the rules in"
  echo "ui/spec/render/expect/ first, then run this again:"
  echo
  grep '^SKIP' "$log" | sed 's/^/    /'
fi

if [ -n "$other_fails" ]; then
  echo
  echo "FAILED before the rules were judged -- no usable frame at all, so"
  echo "there is nothing here that editing a .rules file would fix:"
  printf '%s' "$other_fails" | sed 's/^/    /'
fi

echo
echo "what moved in the golden directory and its renderer fingerprint:"
git status --short ui/spec/render/golden ui/spec/render/golden.renderer | sed 's/^/  /'
if [ -z "$(git status --porcelain ui/spec/render/golden ui/spec/render/golden.renderer)" ]; then
  echo "  (nothing -- every golden re-recorded byte-identical)"
fi
echo
echo "Review the images before committing.  Full log: $log"
