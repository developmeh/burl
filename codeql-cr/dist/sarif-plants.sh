#!/usr/bin/env bash
# sarif-plants.sh CHECK ROOT VERSION: the controls of checks.codeql-cr-sarif.
# ROOT is a copy of the files sarif-check.sh reads, laid out as in the
# repository. Each fault below is planted in a fresh copy of ROOT, and
# sarif-check.sh must refuse it with the words given beside it. A plant
# that changes nothing fails here too, so a fault that drifts out of date
# cannot pass silently.
#
# Exit 0 when every fault is refused by name, 1 otherwise.
set -uo pipefail
check=${1:?usage: sarif-plants.sh CHECK ROOT VERSION}
root=${2:?usage: sarif-plants.sh CHECK ROOT VERSION}
version=${3:?usage: sarif-plants.sh CHECK ROOT VERSION}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
q=codeql-cr/ql/src/security/code-scanning
wf=.github/workflows/codeql-cr.yml
az=codeql-cr/dist/analyze.sh
fail=0

# plant LABEL FILE SED-EXPR WORDS
plant() {
  local label=$1 file=$2 expr=$3 words=$4 p=$work/planted
  rm -rf "$p"
  cp -r "$root" "$p"
  chmod -R u+w "$p"
  sed -i -e "$expr" "$p/$file"
  if cmp -s "$root/$file" "$p/$file"; then
    echo "codeql-cr-sarif: the planted $label changed nothing in $file" >&2
    fail=1
    return
  fi
  if bash "$check" "$p" "$version" >/dev/null 2>"$work/err"; then
    echo "codeql-cr-sarif: the planted $label was not refused" >&2
    fail=1
  elif ! grep -qF -- "$words" "$work/err"; then
    echo "codeql-cr-sarif: the planted $label was refused without saying: $words" >&2
    cat "$work/err" >&2
    fail=1
  else
    echo "planted $label: refused"
  fi
}

plant "query that is not @kind problem" "$q/SqlInterpolation.ql" \
  's/@kind problem/@kind table/' 'SqlInterpolation.ql is not @kind problem'
plant "query with no security tag" "$q/SqlInterpolation.ql" \
  's/@tags security$/@tags/' 'SqlInterpolation.ql has no security tag in @tags'
plant "query whose security severity is not a number" "$q/ShellInterpolation.ql" \
  's/@security-severity 9.8/@security-severity high/' 'ShellInterpolation.ql has no numeric @security-severity'
plant "measured suite missing a query id" codeql-cr/ql/src/security/measured.qls \
  '/local-taint-alert/d' 'measured.qls does not list exactly'
plant "CI suite naming a query that is not there" codeql-cr/ql/src/security/code-scanning.qls \
  's#^    id: \[\]$#    id:\n      - crystal/security/no-such-alert#' 'which no code-scanning query has'
plant "CI suite naming a query the bench finds a safe line for" codeql-cr/ql/src/security/code-scanning.qls \
  's#^    id: \[\]$#    id:\n      - crystal/security/shell-interpolation-alert#' 'known-false row(s) in its family'
plant "analyze.sh with another category" "$az" \
  's#^category="codeql-cr/$tree"$#category="codeql-cr/x/$tree"#' 'SARIF category codeql-cr/$tree'
plant "workflow with no upload-sarif" "$wf" \
  's/upload-sarif@/upload-nothing@/' 'does not upload SARIF'
plant "workflow uploading another file" "$wf" \
  's#sarif_file: ${{ runner.temp }}/sarif/#sarif_file: ${{ runner.temp }}/out/#' 'the workflow uploads sarif_file'
plant "workflow uploading on a pull request" "$wf" \
  "/if: github.event_name != 'pull_request'/d" 'the upload step runs on a pull request'
plant "workflow naming its own category" "$wf" \
  's#^\( *\)sarif_file: \(.*\)$#\1sarif_file: \2\n\1category: codeql-cr/${{ matrix.tree }}#' 'the workflow sets a category'
plant "workflow naming a model pack that is not there" "$wf" \
  's#SARIF_MODEL_PACK_DIR: codeql-cr/burl-names#SARIF_MODEL_PACK_DIR: codeql-cr/no-such-names#' 'and codeql-cr/no-such-names/qlpack.yml is not there'
plant "analyze.sh dropping the model pack" "$az" \
  's#--model-packs="$SARIF_MODEL_PACK"#--model-packs=none#' 'analyze.sh does not pass SARIF_MODEL_PACK as --model-packs'
plant "action pinned by tag" "$wf" \
  's#upload-sarif@[0-9a-f]\{40\} \# v[0-9.]*#upload-sarif@v4#' 'not pinned by a full sha'
plant "security-events: write on the workflow" "$wf" \
  's#^permissions: {}$#permissions:\n  security-events: write#' "top-level permissions are not {}"
plant "job without security-events: write" "$wf" \
  's/security-events: write/security-events: read/' 'the job lacks security-events: write'
plant "CLI of another version" "$wf" \
  "s/CODEQL_VERSION: $version/CODEQL_VERSION: 9.9.9/" "nixpkgs at burl's pin has $version"
plant "CLI zip not checked" "$wf" \
  '/sha256sum -c/d' "does not check the CLI zip's sha256"
plant "Cachix pushing on a pull request" "$wf" \
  '/skipPush:/d' 'Cachix may push on a pull request'
plant "Cachix token on a pull request" "$wf" \
  's#authToken: .*#authToken: ${{ secrets.CACHIX_AUTH_TOKEN }}#' 'token is not withheld from a pull request'

exit $fail
