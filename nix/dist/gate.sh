#!/usr/bin/env bash
# The portability gate for `burl-dist-linux` (plan 282 slice A, note 461
# fix 5): every ELF in a distributable tree must run on the HOST's
# loader at the glibc floor, and nothing may point back into /nix/store.
#
# usage: gate.sh FLOOR_MINOR DIR...
#   FLOOR_MINOR is glibc's minor version at the floor (39 for 2.39).
#
# Refuses, naming each file and what it needs, when any ELF:
#   - needs a GLIBC_2.N symbol version with N above the floor,
#   - needs any GLIBC_ABI_* marker (GLIBC_ABI_GNU2_TLS is glibc 2.42's,
#     stamped by nixpkgs' default -mtls-dialect=gnu2), or
#   - names /nix/store in its interpreter, RPATH or RUNPATH.
# and when any symlink in the tree resolves outside it: the gate reads
# the files it finds, so a link out to a store library would never be
# read, and would pass whatever glibc it needs (burl-3a, measured).
#
# **It must be able to fail.** Its first version (the scouting prototype)
# passed silently: `readelf` was missing from the builder, the pipeline
# swallowed the error, and an empty answer read as "nothing too new".
# So: readelf is checked for up front, every readelf call's status is
# checked rather than piped away, an ELF count of zero is a refusal, and
# `checks.burl-dist-gate-control` runs this script over the stock libs
# and requires it to refuse, naming both failure kinds.
set -euo pipefail

floor=${1:?usage: gate.sh FLOOR_MINOR DIR...}
shift
[ "$#" -gt 0 ] || { echo "gate: no directories given" >&2; exit 2; }

command -v readelf >/dev/null || { echo "gate: readelf is not on PATH; refusing rather than passing" >&2; exit 2; }

checked=0
bad=()
while IFS= read -r -d '' f; do
  # ELF magic, read directly: `file` is one more tool that could be absent.
  [ "$(head -c 4 "$f" | od -An -c | tr -d ' \n')" = "177ELF" ] || continue
  checked=$((checked + 1))
  name=${f#"$PWD"/}

  if ! versions=$(readelf -V --wide "$f" 2>&1); then
    echo "gate: readelf -V failed on $name: $versions" >&2
    exit 2
  fi
  while IFS= read -r v; do
    case "$v" in
      GLIBC_ABI_*) bad+=("$name: needs $v") ;;
      GLIBC_2.*)
        minor=${v#GLIBC_2.}
        minor=${minor%%.*}
        if [ "$minor" -gt "$floor" ]; then bad+=("$name: needs $v (floor is GLIBC_2.$floor)"); fi
        ;;
    esac
  done < <(grep -oE 'Name: GLIBC_[A-Z0-9_.]+' <<<"$versions" | sed 's/^Name: //' | sort -u)

  if ! dyn=$(readelf -d -l --wide "$f" 2>&1); then
    echo "gate: readelf -d -l failed on $name: $dyn" >&2
    exit 2
  fi
  while IFS= read -r line; do
    bad+=("$name: /nix/store in ${line}")
  done < <(grep -E 'RUNPATH|RPATH|interpreter' <<<"$dyn" | grep /nix/store | sed 's/^ *//' || true)
done < <(find "$@" -type f -print0)

roots=()
for d in "$@"; do roots+=("$(readlink -f "$d")"); done
while IFS= read -r -d '' l; do
  t=$(readlink -f "$l" || readlink "$l")
  inside=no
  for r in "${roots[@]}"; do case "$t" in "$r"/*) inside=yes ;; esac; done
  [ "$inside" = yes ] || bad+=("${l#"$PWD"/}: a symlink to $t, outside the tree, so never checked")
done < <(find "$@" -type l -print0)

if [ "$checked" -eq 0 ] && [ "${#bad[@]}" -eq 0 ]; then
  echo "gate: no ELF files found under $*; refusing rather than passing" >&2
  exit 2
fi

if [ "${#bad[@]}" -gt 0 ]; then
  echo "gate: REFUSED -- ${#bad[@]} problem(s) in $checked ELF file(s):" >&2
  printf '  %s\n' "${bad[@]}" >&2
  exit 1
fi
echo "gate: $checked ELF file(s) need at most GLIBC_2.$floor and name no /nix/store path"
