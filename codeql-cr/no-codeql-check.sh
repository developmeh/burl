#!/usr/bin/env bash
# no-codeql-check.sh [<repo>]: no codeql-cr check or package needs the
# CodeQL CLI to build. The CLI is unfree and may not be redistributed, so
# it stays out of everything `nix flake check` builds and a cache push
# could carry.
#
# For every check named codeql-cr-* and every package named codeql-cr-*,
# this lists the build-time closure from its .drv (`nix-store -qR`, which
# instantiates and builds nothing) and refuses any path named like the
# CLI, `<hash>-codeql-<digit>...` (nixpkgs names it codeql-2.25.6). The
# extractor's own derivations are codeql-cr-*, where a letter follows
# `codeql-`, so they do not match.
#
# The control is devShells.codeql-cr, which does carry the CLI: the same
# match must find it there, or the match has stopped seeing the CLI.
#
# Exit 0 clean, 1 refused, 2 on a control or setup failure.
# `just codeql-cr-no-codeql` runs it.
set -uo pipefail
repo="${1:-.}"
cd "$repo" || exit 2
nixq=(--option warn-dirty false)
system="$(nix eval "${nixq[@]}" --raw --impure --expr builtins.currentSystem)" || exit 2

cli_re='/[a-z0-9]{32}-codeql-[0-9][^/]*$'
names() {
  nix eval "${nixq[@]}" --raw ".#$1.$system" --apply \
    'set: builtins.concatStringsSep "\n" (builtins.filter (n: builtins.match "codeql-cr.*" n != null) (builtins.attrNames set))'
}
closure() {
  local drv
  drv="$(nix path-info "${nixq[@]}" --derivation ".#$1" 2>/dev/null)" || return 2
  nix-store -qR "$drv"
}

attrs=()
for kind in checks packages; do
  list="$(names "$kind")" || exit 2
  while IFS= read -r n; do [ -n "$n" ] && attrs+=("$kind.$system.$n"); done <<<"$list"
done
[ "${#attrs[@]}" -gt 0 ] || { echo "no-codeql-check: no codeql-cr checks or packages found" >&2; exit 2; }

bad=0
for a in "${attrs[@]}"; do
  paths="$(closure "$a")" || { echo "no-codeql-check: could not read the closure of $a" >&2; exit 2; }
  hits="$(grep -E "$cli_re" <<<"$paths" || true)"
  if [ -n "$hits" ]; then
    printf 'no-codeql-check: %s needs %s\n' "$a" $hits >&2
    bad=1
  else
    echo "no-codeql-check: $a: $(grep -c . <<<"$paths") paths, none of them the CodeQL CLI"
  fi
done

control="devShells.$system.codeql-cr"
paths="$(closure "$control")" || { echo "no-codeql-check: could not read the closure of $control" >&2; exit 2; }
found="$(grep -E "$cli_re" <<<"$paths" || true)"
if [ -z "$found" ]; then
  echo "no-codeql-check: the control failed: no CodeQL CLI found in $control, which carries it" >&2
  exit 2
fi
echo "no-codeql-check: control $control: found $(basename "$found" | tr '\n' ' ')"

if [ "$bad" -ne 0 ]; then
  echo "no-codeql-check: REFUSED -- move the use of the CodeQL CLI to devShells.codeql-cr and just codeql-demo." >&2
  exit 1
fi
