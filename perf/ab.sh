#!/usr/bin/env bash
# perf/ab.sh -- an A/B of the perf gate's own harness between two
# revisions, on whichever builder the build slot routes to (the desk,
# while the AWS box is reserved). Plan 281, PERF-QUIET-A.
#
#   perf/ab.sh [--parts "mcp ..."] [--measures "read.large ..."] REV_A REV_B [N]
#
# N rounds (default 3) of A then B, one build at a time, each a fresh run
# (perf/ab.nix with a stamp of its own), so the two revisions take turns
# under whatever else the builder is doing. --parts is PERF_PARTS (the
# default: every part); `--parts mcp` takes the MCP latencies alone, about
# 3 minutes a run against about 9. Each run's 1-minute load is printed
# beside its numbers, because on a shared builder load moves them more
# than most changes do (PERF-READLARGE, 2026-12-08): compare runs at like
# loads, not in order.
#
# Prints a row per run: its revision, its load, and each measure's
# median/p10 (the gate fails a budget only when both are over). Exit 0
# when every run built, 1 when one failed (named), 2 for bad arguments.
#
# A slot refusal (the builder busy, over its budget, or a wait that ran
# out) is retried every AB_RETRY_SLEEP s (120) until AB_DEADLINE s (5400)
# have passed; any other failure ends the A/B. BURL_BUILDSLOT is the
# wrapper (~/.claude/burl-buildslot.sh).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/.." && pwd)
slot=${BURL_BUILDSLOT:-$HOME/.claude/burl-buildslot.sh}
usage='usage: perf/ab.sh [--parts "mcp ..."] [--measures "read.large ..."] REV_A REV_B [N]'
die() { echo "ab: $*" >&2; exit 2; }

parts="" measures="read.large read.small grep.large tools_list start.warm tree pickup.frame open.frame.table"
while [ $# -gt 0 ]; do
  case $1 in
    --parts) [ $# -ge 2 ] || die "$usage"; parts=$2; shift 2 ;;
    --measures) [ $# -ge 2 ] || die "$usage"; measures=$2; shift 2 ;;
    -*) die "$usage" ;;
    *) break ;;
  esac
done
[ $# -ge 2 ] && [ $# -le 3 ] || die "$usage"
n=${3:-3}
case $n in '' | *[!0-9]* | 0) die "N is a whole number of rounds, 1 or more: $n" ;; esac
for p in $parts; do
  case $p in mcp | startup | pickup | frames | complexity) ;; *) die "--parts: no part \"$p\" (mcp, startup, pickup, frames, complexity)" ;; esac
done
a=$(git -C "$repo" rev-parse --verify --quiet "$1^{commit}") || die "no commit $1 in $repo"
b=$(git -C "$repo" rev-parse --verify --quiet "$2^{commit}") || die "no commit $2 in $repo"
# The repository itself, not this worktree: nix reads a rev from its objects.
flake=$(cd "$(git -C "$repo" rev-parse --git-common-dir)/.." && pwd)
[ -x "$slot" ] || die "the build-slot wrapper $slot is missing; it is what sends this to a builder"
# shellcheck source=../nix/boxrun/box-fetch.sh
. "$repo/nix/boxrun/box-fetch.sh" || exit 2

tmp=$(mktemp -d -t burl-perf-ab-XXXXXXXX) || exit 2
trap 'rm -rf "$tmp"' EXIT
deadline=$(($(date +%s) + ${AB_DEADLINE:-5400}))

build() { # LABEL REV: prints the output path, or fails naming why
  local label=$1 rev=$2 log="$tmp/build.log" rc stamp
  stamp="$label-$(date +%s)-$$-$RANDOM"
  while :; do
    rc=0
    BURL_BUILD_KIND=boxbuild "$slot" nix build --no-link --print-out-paths --impure --expr \
      "import $here/ab.nix { ref = \"git+file://$flake?rev=$rev\"; stamp = \"$stamp\"; parts = \"$parts\"; }" \
      > "$log" 2>&1 || rc=$?
    if [ "$rc" = 2 ] && grep -qE 'over its ceiling|lock\(s\) are busy|no builder took the run|its wait_timeout' "$log" &&
      [ "$(date +%s)" -lt "$deadline" ]; then
      echo "ab: $label: the slot refused; again in ${AB_RETRY_SLEEP:-120} s" >&2
      sleep "${AB_RETRY_SLEEP:-120}"
      continue
    fi
    break
  done
  if [ "$rc" != 0 ]; then
    echo "ab: $label (${rev:0:9}) failed (exit $rc):" >&2
    tail -15 "$log" >&2
    return 1
  fi
  # The output path: the last line that is one (nix prints nothing else
  # that starts with a slash).
  grep -E "^/" "$log" | tail -1
}

printf '%-4s %-9s %-6s' run rev load
for m in $measures; do printf ' %-18s' "$m"; done
echo
i=0
for _ in $(seq "$n"); do
  for side in A B; do
    i=$((i + 1))
    rev=$a; [ "$side" = B ] && rev=$b
    out=$(build "$side$i" "$rev") || exit 1
    dir=$(box_fetch_out "$out" "") || { echo "ab: $side$i: built $out, and its files cannot be read" >&2; exit 1; }
    s="$dir/summary.txt"
    [ -s "$s" ] || { echo "ab: $side$i: $out has no summary.txt" >&2; exit 1; }
    load=$(sed -n 's/^# machine: .*, load \([0-9.]*\) .*/\1/p' "$s")
    printf '%-4s %-9s %-6s' "$side$i" "${rev:0:9}" "${load:-?}"
    for m in $measures; do
      printf ' %-18s' "$(awk -v m="$m" '$1 == m { md = p = "?"; for (j = 2; j <= NF; j++) { if ($j ~ /^median=/) md = substr($j, 8); if ($j ~ /^p10=/) p = substr($j, 5) } print md "/" p; f = 1 } END { if (!f) print "-" }' "$s")"
    done
    echo
    [ "$dir" = "$out" ] || rm -rf "$dir"
  done
done
echo "ab: A=${a:0:9} B=${b:0:9}, $n round(s); each cell is median/p10 in the summary's units; compare like loads"
