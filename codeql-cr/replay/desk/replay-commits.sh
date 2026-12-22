#!/usr/bin/env bash
# On the remote machine, in $WORK: the measured suite and the table queries on
# each commit's tree ($WORK/SHA/tree, with the queries at $WORK/ql), one command
# at a time. replay-commits.sh SHA...  Sources are only read: the extractor and
# the queries run, nothing of the project is built or run. Run it through
# runner.sh, which sets $CODEQL, $PACK, $WORK and $QLFLAGS.
set -u
tables=(ShellInterpolation SqlInterpolation UncheckedPathJoin LocalTaint UnboundedRead WorkBeforeAdmission SecretCompare SqlBuiltEarlier WireToSink LooseFileMode VerdictDropped RescueAdmits SecretPrinted Listeners SizeFromWire UnescapedHtml)
ql=$WORK/ql
# The CLI does not scan a symlinked pack root: pass the store path.
PACK=$(readlink -f "$PACK")
for sha in "$@"; do
  d=$WORK/$sha; [ -d "$d/tree/src" ] || { echo "$sha: no tree"; exit 2; }
  [ -e "$d/DONE" ] && continue
  rm -rf "$d/db"
  timeout 600 "$CODEQL" database create "$d/db" --language=crystal --search-path="$PACK" $QLFLAGS \
    --source-root="$d/tree" --extractor-option=crystal.paths=src,spec >"$d/create.log" 2>&1
  c=$?; echo "$sha create rc=$c $(grep -o 'codeql-cr-extractor: .*' "$d/create.log" | tail -1)"; [ $c = 0 ] || { echo "STOPPED: no database for $sha"; exit 2; }
  timeout 600 "$CODEQL" database analyze "$d/db" "$ql/src/security/measured.qls" --rerun $QLFLAGS \
    --search-path="$PACK" --additional-packs="$ql" --format=sarif-latest --no-group-results \
    --output="$d/alerts.sarif" >"$d/analyze.log" 2>&1
  rc=$?; echo "$sha analyze rc=$rc $(date +%T)"; [ $rc = 124 ] && { echo "STOPPED: past 10 minutes"; exit 3; }
  jq -r '.runs[].results[] | [.ruleId, .locations[0].physicalLocation.artifactLocation.uri, .locations[0].physicalLocation.region.startLine] | @tsv' "$d/alerts.sarif" | sort >"$d/alerts.tsv"
  mkdir -p "$d/tables"
  for q in "${tables[@]}"; do
    timeout 600 "$CODEQL" query run $QLFLAGS --database="$d/db" --search-path="$PACK" --additional-packs="$ql" \
      --output="$d/tables/$q.bqrs" "$ql/src/security/$q.ql" >"$d/tables/$q.log" 2>&1
    rc=$?; [ $rc = 124 ] && { echo "STOPPED at $sha $q: past 10 minutes"; exit 3; }
    [ $rc = 0 ] && "$CODEQL" bqrs decode --format=csv --no-titles "$d/tables/$q.bqrs" | sort >"$d/tables/$q.csv"
    echo "$sha $q rc=$rc rows=$(wc -l <"$d/tables/$q.csv" 2>/dev/null)"
  done
  touch "$d/DONE"; echo "$sha done $(date +%T) MemAvailable $(awk '/MemAvailable/ { print int($2/1024) }' /proc/meminfo) MiB"
done
echo "ALL DONE $(date +%T)"
