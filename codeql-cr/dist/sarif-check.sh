#!/usr/bin/env bash
# sarif-check.sh: the SARIF path (plan 2459 slice 8) is spread over the
# alert queries, their suite, analyze.sh and the GitHub workflow, and this
# refuses them when they drift apart. It runs no CodeQL CLI, so
# checks.codeql-cr-sarif runs it; whether the SARIF is actually produced
# is `just codeql-sarif` and the workflow, which need the CLI.
#
#   sarif-check.sh [REPO] [CODEQL_VERSION]
#
# REPO defaults to the current directory. CODEQL_VERSION, when given, is
# the version of nixpkgs' codeql at burl's pin (the flake check passes
# it), and the workflow must fetch that same release.
#
# What must hold:
#   - each .ql under ql/src/security/code-scanning/ is @kind problem with
#     an @id, a @problem.severity, a numeric @security-severity, and the
#     tag `security` in its @tags; its @id is unique across ql/src;
#   - measured.qls lists exactly those @ids; code-scanning.qls, the suite
#     CI runs, lists only ids of them with no known-false row in their
#     family in truth/cases.tsv, and may list none;
#   - analyze.sh runs code-scanning.qls, writes <outdir>/<tree>.sarif and
#     names its category codeql-cr/<tree>;
#   - the workflow runs analyze.sh into one directory and uploads the
#     <tree>.sarif in that same directory, sets no category of its own,
#     and does not upload on a pull request;
#   - analyze.sh passes a model pack when SARIF_MODEL_PACK_DIR and
#     SARIF_MODEL_PACK are set, and the workflow sets both, to a
#     directory in REPO whose qlpack.yml has that name;
#   - every action is pinned by a full commit sha, with its tag in a
#     comment; security-events: write is held by the job, not the
#     workflow;
#   - the CLI is a release zip checked against a sha256, of the version
#     nixpkgs has;
#   - the Cachix cache is never written by a pull request, and the token
#     is the only secret the workflow reads.
#
# Exit 0 clean, 1 refused, 2 when the files are not where they should be.
set -uo pipefail
repo="${1:-.}"
nixpkgs_codeql="${2:-}"
cs="$repo/codeql-cr/ql/src/security/code-scanning"
qls="$repo/codeql-cr/ql/src/security/code-scanning.qls"
mqls="$repo/codeql-cr/ql/src/security/measured.qls"
cases="$repo/codeql-cr/truth/cases.tsv"
wf="$repo/.github/workflows/codeql-cr.yml"
az="$repo/codeql-cr/dist/analyze.sh"
for f in "$qls" "$mqls" "$cases" "$wf" "$az"; do
  [ -f "$f" ] || { echo "sarif-check: missing $f" >&2; exit 2; }
done
[ -d "$cs" ] || { echo "sarif-check: missing $cs" >&2; exit 2; }
bad=0
refuse() { echo "sarif-check: $*" >&2; bad=1; }

meta() { sed -n 's#.*@'"$2"' \{1,\}\([^ ].*\)#\1#p' "$1" | head -1; }
# The words of the @tags block: its own line, and the comment lines after
# it up to the next @ key or the end of the comment. @security-severity
# and an @id holding "security" are not tags, so they cannot stand in.
tags() {
  awk '/^[[:space:]]*\*\// { exit }
       /@tags/ { on = 1; sub(/.*@tags/, ""); print; next }
       on && /^[[:space:]]*\*[[:space:]]*@/ { exit }
       on { sub(/^[[:space:]]*\*/, ""); print }' "$1" | tr -s ' \t' '\n\n' | grep -v '^$'
}
ids=""
shopt -s nullglob
qfiles=("$cs"/*.ql)
[ "${#qfiles[@]}" -ge 1 ] || refuse "no .ql files under code-scanning/"
for q in "${qfiles[@]}"; do
  name=$(basename "$q")
  grep -q '@kind problem' "$q" || refuse "$name is not @kind problem"
  id=$(meta "$q" id)
  sev=$(meta "$q" problem.severity)
  ssev=$(meta "$q" security-severity)
  [ -n "$id" ]  || refuse "$name has no @id"
  [ -n "$sev" ] || refuse "$name has no @problem.severity"
  printf '%s' "$ssev" | grep -Eq '^[0-9]+(\.[0-9]+)?$' || refuse "$name has no numeric @security-severity"
  tags "$q" | grep -qx 'security' || refuse "$name has no security tag in @tags"
  ids="$ids$id"$'\n'
done

# Every @id across ql/src is unique (the table queries share no id with
# these).
dup=$(grep -rhoE '@id [A-Za-z0-9/_-]+' "$repo/codeql-cr/ql/src" | awk '{print $2}' | sort | uniq -d)
[ -z "$dup" ] || refuse "duplicate @id across ql/src: $(echo $dup)"

# measured.qls lists exactly the code-scanning @ids. code-scanning.qls,
# the suite CI runs, lists only those of them that the ground-truth bench
# finds no safe line for: no row of truth/cases.tsv is known-false in the
# query's family. It may list none.
want=$(printf '%s' "$ids" | grep -v '^$' | sort -u)
have=$(grep -oE 'crystal/security/[A-Za-z0-9/_-]+' "$mqls" | sort -u)
if [ "$want" != "$have" ]; then
  refuse "measured.qls does not list exactly the code-scanning query ids"
  echo "  in queries: $(echo $want)" >&2
  echo "  in suite:   $(echo $have)" >&2
fi
ci=$(grep -oE 'crystal/security/[A-Za-z0-9/_-]+' "$qls" | sort -u)
for id in $ci; do
  printf '%s\n' "$want" | grep -qx "$id" || refuse "code-scanning.qls lists $id, which no code-scanning query has"
  # The rows run.sh counts against this query: the syntax column for the
  # syntax query of the row's class; the taint column for the taint query
  # of the row's source kind, or for either while the kind is none or
  # pending.
  n=$(awk -F'\t' -v id="$id" '
    function syntax_id(cl) { return cl == "tls" ? "crystal/security/tls-validation-off-alert" : cl == "hash" ? "crystal/security/weak-secret-hash-alert" : cl == "sql" ? "crystal/security/sql-interpolation-alert" : cl == "shell" ? "crystal/security/shell-interpolation-alert" : "crystal/security/unchecked-path-join-alert" }
    function taint_of(cl, kind) {
      if (cl == "url") return id == "crystal/security/request-forgery-alert"
      if (kind == "remote") return id == "crystal/security/remote-taint-alert"
      if (kind == "local") return id == "crystal/security/local-taint-alert"
      return id ~ /-taint-alert$/
    }
    NR > 1 && (($7 == "known-false" && id == syntax_id($5)) || ($8 == "known-false" && taint_of($5, $6))) { c++ }
    END { print c + 0 }' "$cases")
  [ "$n" = 0 ] || refuse "code-scanning.qls lists $id, and truth/cases.tsv has $n known-false row(s) in its family"
done

# analyze.sh runs the suite, writes <outdir>/<tree>.sarif, and owns the
# category.
grep -q 'code-scanning.qls' "$az" || refuse "analyze.sh does not run code-scanning.qls"
grep -qx 'sarif=$outdir/$tree.sarif' "$az" || refuse "analyze.sh does not write \$outdir/\$tree.sarif"
grep -qx 'category="codeql-cr/$tree"' "$az" && grep -q -- '--sarif-category="$category"' "$az" ||
  refuse "analyze.sh does not name its SARIF category codeql-cr/\$tree"

# The workflow runs analyze.sh into SARIF_DIR and uploads that file.
grep -qF 'bash codeql-cr/dist/analyze.sh "$TREE" "$SARIF_DIR"' "$wf" || refuse "the workflow does not run analyze.sh \"\$TREE\" \"\$SARIF_DIR\""
grep -qE '^ +TREE: \$\{\{ matrix\.tree \}\}$' "$wf" || refuse "the workflow's TREE is not the matrix tree"
sarif_dir=$(sed -n 's/^ \{1,\}SARIF_DIR: \{1,\}\(.*\)$/\1/p' "$wf")
upload=$(sed -n 's/^ \{1,\}sarif_file: \{1,\}\(.*\)$/\1/p' "$wf")
if [ "$(printf '%s\n' "$sarif_dir" | grep -c .)" != 1 ]; then
  refuse "the workflow sets SARIF_DIR $(printf '%s\n' "$sarif_dir" | grep -c .) times, not once"
elif [ "$upload" != "$sarif_dir/\${{ matrix.tree }}.sarif" ]; then
  refuse "the workflow uploads sarif_file '$upload', and analyze.sh writes '$sarif_dir/\${{ matrix.tree }}.sarif'"
fi

# The upload step: upload-sarif, no category of its own, not on a pull
# request. A step runs from its "- " line, two columns in from `steps:`,
# to the next.
step_of() {
  awk -v pat="$1" '
    /^ *steps:/ { dash = sprintf("%*s- ", match($0, /[^ ]/) + 1, "") }
    dash && index($0, dash) == 1 { if (hit) exit; buf = "" }
    { buf = buf $0 "\n" }
    index($0, pat) { hit = 1 }
    END { if (hit) printf "%s", buf }' "$wf"
}
up=$(step_of 'github/codeql-action/upload-sarif@')
if [ -z "$up" ]; then
  refuse "the workflow does not upload SARIF with github/codeql-action/upload-sarif"
else
  printf '%s' "$up" | grep -qE "^ +if: github\.event_name != 'pull_request'$" || refuse "the upload step runs on a pull request"
fi
grep -qE '^ +category:' "$wf" && refuse "the workflow sets a category; analyze.sh names it in the SARIF"

# burl's own model pack: analyze.sh takes it, and the workflow names one
# that is there.
grep -qF -- '--model-packs="$SARIF_MODEL_PACK"' "$az" || refuse "analyze.sh does not pass SARIF_MODEL_PACK as --model-packs"
model_dir=$(sed -n 's/^ \{1,\}SARIF_MODEL_PACK_DIR: \{1,\}\([^ ]*\)$/\1/p' "$wf")
model=$(sed -n 's/^ \{1,\}SARIF_MODEL_PACK: \{1,\}\([^ ]*\)$/\1/p' "$wf")
if [ -z "$model_dir" ] || [ -z "$model" ]; then
  refuse "the workflow does not set SARIF_MODEL_PACK_DIR and SARIF_MODEL_PACK"
elif ! grep -qx "name: $model" "$repo/$model_dir/qlpack.yml" 2>/dev/null; then
  refuse "the workflow names model pack $model in $model_dir, and $model_dir/qlpack.yml is not there or names another pack"
fi

# Actions pinned by full commit sha, with the tag beside it.
grep -E '^ *(- )?uses: ' "$wf" | grep -vE 'uses: [A-Za-z0-9._/-]+@[0-9a-f]{40} # v[0-9][0-9.]*$' |
  while IFS= read -r l; do echo "sarif-check: not pinned by a full sha with its tag: $(echo $l)" >&2; done
grep -E '^ *(- )?uses: ' "$wf" | grep -vqE 'uses: [A-Za-z0-9._/-]+@[0-9a-f]{40} # v[0-9][0-9.]*$' && bad=1

# Permissions: none for the workflow, security-events: write for the job.
grep -qx 'permissions: {}' "$wf" || refuse "the workflow's top-level permissions are not {}"
grep -qE '^ {6,}security-events: *write' "$wf" || refuse "the job lacks security-events: write"

# The CLI: the release zip, checked, at nixpkgs' version.
ver=$(sed -n 's/^ \{1,\}CODEQL_VERSION: \{1,\}\([^ ]*\)$/\1/p' "$wf")
sha=$(sed -n 's/^ \{1,\}CODEQL_SHA256: \{1,\}\([^ ]*\)$/\1/p' "$wf")
[ -n "$ver" ] || refuse "the workflow names no CODEQL_VERSION"
printf '%s' "$sha" | grep -Eqx '[0-9a-f]{64}' || refuse "the workflow's CODEQL_SHA256 is not a sha256"
grep -qF 'sha256sum -c' "$wf" || refuse "the workflow does not check the CLI zip's sha256"
grep -qF 'codeql-cli-binaries/releases/download/v$CODEQL_VERSION/' "$wf" || refuse "the workflow does not fetch the CLI release of CODEQL_VERSION"
if [ -n "$nixpkgs_codeql" ] && [ "$ver" != "$nixpkgs_codeql" ]; then
  refuse "the workflow fetches CodeQL $ver, and nixpkgs at burl's pin has $nixpkgs_codeql"
fi

# Cachix: never written by a pull request; the token is the one secret.
grep -qF "skipPush: \${{ github.event_name == 'pull_request' }}" "$wf" || refuse "Cachix may push on a pull request"
grep -qF "authToken: \${{ github.event_name != 'pull_request' && secrets.CACHIX_AUTH_TOKEN || '' }}" "$wf" ||
  refuse "the Cachix token is not withheld from a pull request"
other=$(grep -n 'secrets\.' "$wf" | grep -v 'secrets\.CACHIX_AUTH_TOKEN' || true)
[ -z "$other" ] || refuse "the workflow reads another secret: $other"

[ "$bad" = 0 ] && echo "sarif-check: ${#qfiles[@]} problem quer$([ ${#qfiles[@]} = 1 ] && echo y || echo ies), each with an id, a severity and the security tag; measured.qls lists them, and code-scanning.qls lists $(printf "%s\n" "$ci" | grep -c .) of them, none with a known-false row on the bench; the workflow runs analyze.sh with its model pack, uploads its <tree>.sarif off pull requests, pins its actions, and fetches CodeQL ${ver} by sha256"
exit $bad
