#!/usr/bin/env bash
# run.sh: the alert queries against the ground-truth set, counted.
#
#   CODEQL_CR_PACK=<built codeql-cr-pack> codeql-cr/truth/run.sh [WORKDIR]
#
# Builds two databases, one of flawed/ and one of fixed/, so that a fixed
# form never shares a database with the flawed program it mirrors: the
# rules that match methods by name would otherwise read the two together.
# Runs the measured suite, every alert query, on each, and the engine's
# path queries (ql/src/security/paths) when this tree has them. Joins every
# result with cases.tsv, and prints for each family of queries:
#
#   K of N    the must and known-miss rows it reports, and the misses by name
#   F of M    the must-not and known-false rows it reports, by name
#
# A family is the syntax query of the row's class, the taint query of its
# source kind, or the engine query of its class. A url row's taint query is
# request-forgery-alert, and a tls or hash row has only a syntax query.
# A row whose source kind
# is pending:<topic> or none accepts either taint query until the kind is
# settled; then cases.tsv says remote or local, and only that one counts.
#
# Exit 1 when any of these holds, each listed by row:
#   - a must row is not reported;
#   - a must-not row is reported;
#   - a known-miss row is reported, or a known-false row is not: the
#     manifest is out of date, so a fix is recorded and a miss cannot come
#     back unseen;
#   - a result lands on a line no row names for that family.
# Exit 2 for a setup problem: no pack, no CLI, no jq, a database or a query
# that fails. One CodeQL job at a time: run this alone.
set -euo pipefail

truth=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$truth")
ql=$root/ql
codeql=${CODEQL:-codeql}
pack=${CODEQL_CR_PACK:?set CODEQL_CR_PACK to a built codeql-cr-pack}
command -v "$codeql" >/dev/null || { echo "run.sh: no CodeQL CLI ($codeql)" >&2; exit 2; }
command -v jq >/dev/null || { echo "run.sh: jq is needed" >&2; exit 2; }
[ -f "$pack/codeql-extractor.yml" ] || { echo "run.sh: $pack is not an extractor pack" >&2; exit 2; }
"$truth/check-manifest.sh" >/dev/null || { echo "run.sh: cases.tsv does not check; run check-manifest.sh" >&2; exit 2; }

work=${1:-$(mktemp -d)}
mkdir -p "$work"

queries=("$ql/src/security/measured.qls")
engine=no
if [ -d "$ql/src/security/paths" ]; then
  engine=yes
  for q in CommandInjection SqlInjection PathInjection; do
    queries+=("$ql/src/security/paths/$q.ql")
  done
fi

# The Kemal names (codeql-cr/kemal-names) are passed unless
# TRUTH_KEMAL_NAMES=off: the rows under remote/kemal_* measure the rule
# they switch on. Off, those rows read as the pack for others reads them,
# and the run is red on them by design.
packs=(--additional-packs="$ql")
if [ "${TRUTH_KEMAL_NAMES:-on}" != off ]; then
  kemal=$root/kemal-names
  grep -qx "name: burl/crystal-kemal-names" "$kemal/qlpack.yml" 2>/dev/null || {
    echo "run.sh: the Kemal names are on, and $kemal is not the model pack burl/crystal-kemal-names (TRUTH_KEMAL_NAMES=off runs without it)" >&2
    exit 2
  }
  packs=(--additional-packs="$ql:$kemal" --model-packs=burl/crystal-kemal-names)
fi

: >"$work/results.tsv"
for side in flawed fixed; do
  db=$work/db-$side
  "$codeql" database create "$db" --overwrite --language=crystal --search-path="$pack" \
    --source-root="$truth" --extractor-option="crystal.paths=$side" \
    >"$work/create-$side.log" 2>&1 || { echo "run.sh: database create failed ($work/create-$side.log)" >&2; exit 2; }
  "$codeql" database analyze "$db" "${queries[@]}" \
    --search-path="$pack" "${packs[@]}" \
    --format=sarif-latest --no-group-results --output="$work/$side.sarif" \
    >"$work/analyze-$side.log" 2>&1 || { echo "run.sh: analyze failed ($work/analyze-$side.log)" >&2; exit 2; }
  jq -r '.runs[].results[] | [.ruleId, .locations[0].physicalLocation.artifactLocation.uri, .locations[0].physicalLocation.region.startLine] | @tsv' \
    "$work/$side.sarif" >>"$work/results.tsv"
done

awk -F'\t' -v OFS='\t' -v engine="$engine" '
  function syntax_id(cl) { return cl == "tls" ? "crystal/security/tls-validation-off-alert" : cl == "hash" ? "crystal/security/weak-secret-hash-alert" : cl == "sql" ? "crystal/security/sql-interpolation-alert" : cl == "shell" ? "crystal/security/shell-interpolation-alert" : "crystal/security/unchecked-path-join-alert" }
  function engine_id(cl) { return cl == "sql" ? "crystal/security/engine/sql-injection" : cl == "shell" ? "crystal/security/engine/command-injection" : "crystal/security/engine/path-injection" }
  function family_of(rule) {
    if (rule ~ /-interpolation-alert$|unchecked-path-join-alert$|tls-validation-off-alert$|weak-secret-hash-alert$/) return "syntax"
    if (rule ~ /-taint-alert$|request-forgery-alert$/) return "taint"
    if (rule ~ /\/engine\/(sql|command|path)-injection$/) return "engine"
    return ""
  }
  # The rule ids a row accepts for a family.
  function accepts(fam, cl, kind, rule) {
    if (fam == "syntax") return rule == syntax_id(cl)
    if (fam == "engine") return rule == engine_id(cl)
    if (cl == "url") return rule == "crystal/security/request-forgery-alert"
    if (kind == "remote") return rule == "crystal/security/remote-taint-alert"
    if (kind == "local") return rule == "crystal/security/local-taint-alert"
    return rule ~ /-taint-alert$/
  }
  FNR == 1 && FILENAME != ARGV[1] { next }
  FILENAME == ARGV[1] { seen[$1 "\t" $2 "\t" $3] = 1; next }
  {
    nrow++
    cs[nrow] = $1; fl[nrow] = $2; ln[nrow] = $3; cl[nrow] = $5; kind[nrow] = $6
    want["syntax", nrow] = $7; want["taint", nrow] = $8; want["engine", nrow] = $9
    named[$2 "\t" $3] = named[$2 "\t" $3] " " nrow
  }
  END {
    bad = 0
    split("syntax taint engine", fams, " ")
    for (fi = 1; fi <= 3; fi++) {
      fam = fams[fi]
      if (fam == "engine" && engine != "yes") { print "engine: not run (this tree has no ql/src/security/paths)"; continue }
      K = N = F = M = 0; misses = falses = ""
      for (r = 1; r <= nrow; r++) {
        w = want[fam, r]
        if (w == "-") continue
        got = 0
        for (key in seen) {
          split(key, p, "\t")
          if (p[2] == fl[r] && p[3] == ln[r] && accepts(fam, cl[r], kind[r], p[1])) got = 1
        }
        where = cs[r] " (" fl[r] ":" ln[r] ")"
        if (w == "must" || w == "known-miss") {
          N++
          if (got) K++; else misses = misses "\n    " where (w == "known-miss" ? " [known]" : "")
          if (w == "must" && !got) { print "FAIL " fam ": must, not reported: " where; bad = 1 }
          if (w == "known-miss" && got) { print "FAIL " fam ": known-miss is now reported, update cases.tsv: " where; bad = 1 }
        } else if (w == "must-not" || w == "known-false") {
          M++
          if (got) { F++; falses = falses "\n    " where (w == "known-false" ? " [known]" : "") }
          if (w == "must-not" && got) { print "FAIL " fam ": must-not, reported: " where; bad = 1 }
          if (w == "known-false" && !got) { print "FAIL " fam ": known-false no longer reported, update cases.tsv: " where; bad = 1 }
        }
      }
      printf "%s: K %d of N %d reported; F %d of M %d wrongly reported\n", fam, K, N, F, M
      if (misses != "") print "  misses:" misses
      if (falses != "") print "  wrong:" falses
    }
    # A result on a line no row names for its family.
    for (key in seen) {
      split(key, p, "\t"); fam = family_of(p[1])
      if (fam == "" || (fam == "engine" && engine != "yes")) continue
      listed = 0; n = split(named[p[2] "\t" p[3]], rows, " ")
      for (i = 1; i <= n; i++) if (want[fam, rows[i]] != "-" && accepts(fam, cl[rows[i]], kind[rows[i]], p[1])) listed = 1
      if (!listed) { print "FAIL unlisted result: " p[1] " at " p[2] ":" p[3]; bad = 1 }
    }
    exit bad
  }
' "$work/results.tsv" "$truth/cases.tsv"
