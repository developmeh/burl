#!/usr/bin/env bash
# Run the security queries as @kind problem over one of burl's source
# trees and write a SARIF file for GitHub code scanning (plan 2459 slice
# 8). The GitHub Actions workflow (.github/workflows/codeql-cr.yml) calls
# this once per tree and uploads each SARIF with upload-sarif.
#
#   just codeql-sarif                       # backend and ui, into ./codeql-cr-sarif
#   codeql-cr/dist/analyze.sh backend OUT   # one tree, SARIF at OUT/backend.sarif
#
# It needs the CodeQL CLI, so it is a recipe and the workflow, never a
# flake check (the CLI stays out of every check). The queries it runs are
# ql/src/security/code-scanning.qls, the alert queries clean on burl and
# on the ground-truth bench, which may be none; measured.qls and the
# table queries are left alone.
#
# Where the CLI comes from:
#   - SARIF_PACK unset: devShells.codeql-cr gives the CLI, and the flake
#     builds codeql-cr-pack.
#   - SARIF_PACK set to a built pack: `codeql` must already be on PATH.
#     The workflow puts it there from the release zip, checked by sha256.
#
# The database's source root is the top of the repository, and the
# extractor option `paths` limits it to <tree>/src. So each SARIF location
# reads backend/src/... or ui/src/..., the path GitHub shows the file at.
#
# The SARIF's category, codeql-cr/<tree>, is set here and nowhere else:
# upload-sarif reads it from the file. One category per tree keeps one
# tree's upload from closing the other's alerts.
#
# SARIF_MODEL_PACK_DIR and SARIF_MODEL_PACK, set together, add a model
# pack of the project's own names (burl's workflow: codeql-cr/burl-names).
#
# Exit 1 if a database cannot be made or a query fails; 2 for a setup
# problem (unknown files, no dev shell, no CLI, no such tree, no such
# model pack).
set -euo pipefail

tree=${1:?usage: analyze.sh TREE OUTDIR}
outdir=${2:?usage: analyze.sh TREE OUTDIR}
dist=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$dist")
repo=$(dirname "$root")

src=$repo/$tree/src
[ -d "$src" ] || { echo "analyze.sh: no such tree: $src" >&2; exit 2; }

packs=(--additional-packs="$root/ql")
if [ -n "${SARIF_MODEL_PACK_DIR:-}${SARIF_MODEL_PACK:-}" ]; then
  grep -qx "name: ${SARIF_MODEL_PACK:-}" "${SARIF_MODEL_PACK_DIR:-}/qlpack.yml" 2>/dev/null || {
    echo "analyze.sh: no model pack ${SARIF_MODEL_PACK:-} in ${SARIF_MODEL_PACK_DIR:-}/qlpack.yml" >&2
    exit 2
  }
  packs=(--additional-packs="$root/ql:$(cd "$SARIF_MODEL_PACK_DIR" && pwd)" --model-packs="$SARIF_MODEL_PACK")
fi

mkdir -p "$outdir"

# nix reads git's tracked set, so an untracked source file would be left
# out of the pack build silently -- security.sh's check, same reason.
unknown=$(git -C "$root" ls-files --others --exclude-standard .)
if [ -n "$unknown" ]; then
  echo "analyze.sh: git does not know these files, so nix would leave them out; git add them first:" >&2
  echo "$unknown" >&2
  exit 2
fi

nixq=(--option warn-dirty false)
if [ -z "${SARIF_PACK:-}" ]; then
  shell_path=$(nix develop "${nixq[@]}" "$repo#codeql-cr" -c sh -c 'printf %s "$PATH"' 2>/dev/null) || {
    echo "analyze.sh: could not enter devShells.codeql-cr; run: nix develop .#codeql-cr" >&2
    exit 2
  }
  export PATH=$shell_path
  nix build "${nixq[@]}" "$repo#codeql-cr-pack" --out-link "$outdir/pack" >/dev/null 2>&1
  pack=$(readlink -f "$outdir/pack")
else
  pack=$(readlink -f "$SARIF_PACK")
fi

command -v codeql >/dev/null || { echo "analyze.sh: codeql is not on PATH" >&2; exit 2; }

db=$outdir/db-$tree
codeql database create "$db" --overwrite --language=crystal --search-path="$pack" \
  --source-root="$repo" --extractor-option="crystal.paths=$tree/src" \
  >"$outdir/create-$tree.log" 2>&1 || {
  echo "analyze.sh: database create failed for $tree (see $outdir/create-$tree.log)" >&2
  exit 1
}

category="codeql-cr/$tree"
sarif=$outdir/$tree.sarif
codeql database analyze "$db" "$root/ql/src/security/code-scanning.qls" \
  --search-path="$pack" "${packs[@]}" \
  --format=sarif-latest --sarif-category="$category" \
  --no-group-results --output="$sarif" >"$outdir/analyze-$tree.log" 2>&1 || {
  echo "analyze.sh: analyze failed for $tree (see $outdir/analyze-$tree.log)" >&2
  exit 1
}

# A SARIF with no results is a clean run, and grep exits 1 on it; only
# grep's 2, an unreadable file, stops the script.
n=$( { grep -o '"ruleId"' "$sarif" || [ $? = 1 ]; } | wc -l | tr -d ' ')
echo "analyze.sh: $tree -> $sarif ($n result line(s), category $category)"
