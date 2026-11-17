#!/usr/bin/env bash
# Records the oracle's verdict on every corpus diagram in
# spec/fixtures/corpus/manifest.tsv (plan 318, lane-puml-metric 1b).
# HAND-RUN, once after gen.cr; the manifest is committed, so the check
# never runs a JVM for it.
#
# The verdict is the picture oracle's, the version `picture-oracle.pin`
# names (the flake's `packages.plantuml-oracle-picture`; 1.2026.8 from plan
# 318's version switch, 2026-10-15; 1.2026.3 before that), on `-tsvg -pipe`: `drawn`
# for exit 0, `refused` for exit 200, `error` for
# anything else (a JVM exception). The drawn share counts only `drawn`
# diagrams against the shard: a diagram the oracle refuses too is not
# work, and is printed on its own line.
#
# Each JVM goes through ~/.claude/burl-heavyslot.sh when it exists (one
# machine-wide pool of 4). -P sets how many wait on it at once.
#
#   plantuml/tools/corpus/oracle.sh [-P n]
set -uo pipefail
cd "$(dirname "$0")/../.."
P=4
[ "${1:-}" = -P ] && P="$2"
dir=spec/fixtures/corpus
# ORACLE= names the binary instead, which `just box-corpus-oracle`'s
# derivation does, having no nix to build one with.
oracle="${ORACLE:-$(nix build --no-link --print-out-paths ..#plantuml-oracle-picture)/bin/plantuml}" || { echo "corpus: no oracle" >&2; exit 2; }
SLOT=
[ -x "$HOME/.claude/burl-heavyslot.sh" ] && SLOT="$HOME/.claude/burl-heavyslot.sh"
# The manifest names no version, so a run under any other build would
# rewrite every verdict silently: refuse it (burl-ff, VS break pass).
read -r pin_version pin_build _ < picture-oracle.pin || { echo "corpus: cannot read picture-oracle.pin" >&2; exit 2; }
want="PlantUML version $pin_version / $pin_build"
version="$($SLOT "$oracle" -version 2>&1 | head -1)"
echo "corpus: oracle $oracle ($version)" >&2
case "$version" in "$want"*) ;; *) echo "corpus: refusing $version; the manifest is $want's" >&2; exit 2 ;; esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export oracle work SLOT dir
tail -n +2 "$dir/sources.tsv" | cut -f1 | xargs -P "$P" -I{} bash -c '
  $SLOT "$oracle" -tsvg -pipe < "$dir/{}.puml" > /dev/null 2>&1
  rc=$?
  case $rc in 0) v=drawn ;; 200) v=refused ;; *) v=error ;; esac
  echo "$v $rc" > "$work/{}"
'
{
  printf 'id\tfrom\toracle\n'
  tail -n +2 "$dir/sources.tsv" | while IFS=$'\t' read -r id from; do
    [ -s "$work/$id" ] || { echo "corpus: no verdict for $id" >&2; exit 2; }
    read -r v rc < "$work/$id"
    printf '%s\t%s\t%s\n' "$id" "$from" "$v"
  done
} > "$work/manifest.tsv" || exit 2
# Written aside and moved in whole, so a run that stops at a source with
# no verdict leaves the committed manifest as it was, not cut short.
mv "$work/manifest.tsv" "$dir/manifest.tsv" || exit 2
cut -f3 "$dir/manifest.tsv" | tail -n +2 | sort | uniq -c >&2
