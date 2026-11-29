#!/usr/bin/env bash
# tmp-sweep.sh: `just tmp-sweep`. Lists what the dev loop has left behind,
# and deletes nothing (plan 281, TMPLEAK and CACHEGC). Two kinds:
#
#   - a directory directly under the temp root (TMPDIR, or /tmp) that is
#     yours, holds nothing newer than TMP_SWEEP_DAYS days (1), and is held
#     by no live process of yours: none has its working directory, its
#     root, or an open file under it. A harness killed before its EXIT
#     trap leaves one; on 2026-11-29 /tmp held 1,045, 1,043 a day old.
#   - a per-worktree Crystal cache under ~/.cache/burl-crystal whose
#     worktree no longer exists and that nothing has touched for
#     TMP_SWEEP_CACHE_MINUTES minutes (60). The justfile names each cache
#     after its worktree's path, with / written as %. Nothing removed them
#     when their worktree went: 58 of 72 on 2026-11-29, about 90 MB each.
#
# Each row is `<KB>\t<path>`, under a heading per kind, then a total. The
# person reading it deletes what they choose; `just worktree-remove`
# removes a worktree and its cache together.
#
# Which way it fails: a process of another user cannot be read, so a
# directory only another user's process holds would be listed; the
# temp-root half lists only directories you own, which another user's
# process rarely holds. A process that holds a directory through a file
# it has opened and deleted is still read, through /proc's link.
set -uo pipefail
# sort and comm must agree on one order.
export LC_ALL=C

root="${TMP_SWEEP_ROOT:-${TMPDIR:-/tmp}}"
cache="${TMP_SWEEP_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/burl-crystal}"
days="${TMP_SWEEP_DAYS:-1}"
minutes="${TMP_SWEEP_CACHE_MINUTES:-60}"
now="${TMP_SWEEP_NOW:-$(date +%s)}"

# Every path a live process of this user holds, one a line.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
for p in /proc/[0-9]*; do
  [ -O "$p" ] || continue
  for l in "$p/cwd" "$p/root" "$p"/fd/*; do
    readlink "$l" 2>/dev/null
  done
done | sed 's| (deleted)$||' | sort -u >"$work/held"

# left DIR CUTOFF OUT [OWNED]: the names of DIR's subdirectories (yours
# only, with OWNED) that hold nothing changed after CUTOFF and that no
# held path lies in, one a line. A fixed number of passes however many
# there are: /tmp held 36,074 directories on 2026-11-29, 32,522 of them
# `nix develop`'s own, and a find, an awk and a du for each took over
# five minutes.
left() {
  local dir="$1" cutoff="$2" out="$3" owned="${4:-}"
  if [ -n "$owned" ]; then
    find "$dir" -mindepth 1 -maxdepth 1 -type d -user "$(id -u)" -printf '%P\n' 2>/dev/null
  else
    find "$dir" -mindepth 1 -maxdepth 1 -type d -printf '%P\n' 2>/dev/null
  fi | sort -u >"$work/all"
  find "$dir" -mindepth 1 -newermt "@$cutoff" -printf '%P\n' 2>/dev/null | cut -d/ -f1 | sort -u >"$work/fresh"
  awk -v d="$dir/" 'index($0, d) == 1 { s = substr($0, length(d) + 1); sub(/\/.*/, "", s); print s }' "$work/held" |
    sort -u >"$work/heldnames"
  comm -23 "$work/all" "$work/fresh" | comm -23 - "$work/heldnames" >"$out"
}

total=0
listed=0
rows() { # dir namesfile: a `<KB>\t<path>` row for each, sizes from one du
  local kb
  [ -s "$2" ] || return 0
  sed "s|^|$1/|" "$2" | tr '\n' '\0' | xargs -0 du -sk 2>/dev/null >"$work/sizes"
  cat "$work/sizes"
  kb="$(awk '{ s += $1 } END { print s + 0 }' "$work/sizes")"
  total=$((total + kb))
  listed=$((listed + $(wc -l <"$work/sizes")))
}

echo "temp directories under $root, untouched for $days day(s), held by no process of yours:"
left "$root" $((now - days * 86400)) "$work/tmp" owned
rows "$root" "$work/tmp"

echo "Crystal caches under $cache whose worktree is gone, untouched for $minutes min:"
left "$cache" $((now - minutes * 60)) "$work/caches"
while IFS= read -r c; do
  [ -e "$(printf '%s' "$c" | tr '%' '/')" ] || printf '%s\n' "$c"
done <"$work/caches" >"$work/orphans"
rows "$cache" "$work/orphans"

echo "total: $listed path(s), $total KB. Nothing was deleted."
