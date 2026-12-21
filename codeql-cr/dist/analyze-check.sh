#!/usr/bin/env bash
# analyze-check.sh: runs analyze.sh the way the workflow calls it, with a
# stand-in for the CodeQL CLI, and requires it to finish and print its
# count. sarif-check.sh reads analyze.sh's text; this runs it, for the
# part after the CLI: the count of results in the SARIF the CLI wrote.
#
#   analyze-check.sh ANALYZE_SH
#
# The stand-in `codeql` makes the database directory and writes a SARIF
# with as many results as STUB_RESULTS says. Two runs, both must exit 0:
#   - no results, as the empty suite CI runs today gives: "0 result line(s)";
#   - two results, so that a count stuck at 0 is caught too.
# It needs bash, git and coreutils, and no CodeQL CLI.
#
# Exit 0 clean, 1 refused, 2 when ANALYZE_SH is not a file.
set -uo pipefail
az=${1:?usage: analyze-check.sh ANALYZE_SH}
[ -f "$az" ] || { echo "analyze-check: no such file $az" >&2; exit 2; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# A repository laid out as burl's: analyze.sh in codeql-cr/dist, a tree's
# src, the model pack, and git knowing every file.
repo=$work/repo
mkdir -p "$repo/codeql-cr/dist" "$repo/codeql-cr/ql/src/security" \
  "$repo/codeql-cr/burl-names" "$repo/backend/src"
cp "$az" "$repo/codeql-cr/dist/analyze.sh"
printf 'name: burl/crystal-burl-names\n' > "$repo/codeql-cr/burl-names/qlpack.yml"
printf -- '- queries: .\n' > "$repo/codeql-cr/ql/src/security/code-scanning.qls"
printf 'puts 1\n' > "$repo/backend/src/main.cr"
mkdir -p "$work/pack"
(cd "$repo" && HOME=$work git init -q && HOME=$work git add -A) || {
  echo "analyze-check: could not make the scratch repository" >&2; exit 2; }

mkdir -p "$work/bin"
# The nix sandbox has no /usr/bin/env, so the stand-in names this bash.
printf '#!%s\n' "$BASH" > "$work/bin/codeql"
cat >> "$work/bin/codeql" <<'STUB'
# Stand-in for the CodeQL CLI: `database create DB ...` makes DB, and
# `database analyze ... --output=FILE` writes STUB_RESULTS results.
case "$1 $2" in
  "database create") mkdir -p "$3" ;;
  "database analyze")
    for a in "$@"; do case "$a" in --output=*) out=${a#--output=} ;; esac; done
    {
      printf '{"runs":[{"tool":{"driver":{"name":"stub","rules":[]}},"results":['
      i=0
      while [ "$i" -lt "${STUB_RESULTS:-0}" ]; do
        [ "$i" = 0 ] || printf ','
        printf '\n{"ruleId":"crystal/security/stub","message":{"text":"x"}}'
        i=$((i + 1))
      done
      printf ']}]}\n'
    } > "$out" ;;
  *) echo "stub codeql: unexpected $*" >&2; exit 3 ;;
esac
STUB
chmod +x "$work/bin/codeql"

bad=0
for want in 0 2; do
  out=$(cd "$repo" && PATH="$work/bin:$PATH" STUB_RESULTS=$want HOME=$work \
    SARIF_PACK="$work/pack" TREE=backend \
    SARIF_MODEL_PACK_DIR=codeql-cr/burl-names SARIF_MODEL_PACK=burl/crystal-burl-names \
    bash codeql-cr/dist/analyze.sh backend "$work/sarif-$want" 2>&1)
  rc=$?
  if [ "$rc" != 0 ]; then
    echo "analyze-check: with $want result(s) in the SARIF, analyze.sh exited $rc; its output:" >&2
    printf '%s\n' "$out" | sed 's/^/  /' >&2
    bad=1
  elif ! printf '%s\n' "$out" | grep -qF "($want result line(s), category codeql-cr/backend)"; then
    echo "analyze-check: with $want result(s), analyze.sh did not print \"$want result line(s)\"; it printed:" >&2
    printf '%s\n' "$out" | sed 's/^/  /' >&2
    bad=1
  fi
done

[ "$bad" = 0 ] && echo "analyze-check: analyze.sh finishes as the workflow calls it, and counts 0 and 2 results in the SARIF the CLI writes"
exit $bad
