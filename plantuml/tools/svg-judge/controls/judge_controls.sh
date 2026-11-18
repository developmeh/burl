#!/usr/bin/env bash
# judge_controls.sh [SVGCMP]: judge.sh's verdicts for shards that cannot be
# trusted, with no JVM. A fake `java` writes one fixed oracle page per
# source; fake shards draw that page, refuse as the shard does (exit 200
# with its refusal picture), crash (exit 1, nothing written), or are not
# runnable at all (a file without the execute bit, and a path that does
# not exist). Only the refusal may read REF; every broken shard must read
# ERR on every page, never REF, or a broken NEW would report 0 drawn-wrong.
# Needs PYTHON (python3). Exits 1 on any mismatch.
set -u
# judge.sh refuses a run whose GRAPHVIZ_DOT is not an executable answering
# `-V` with the pinned graphviz's version. The stub `java` here never runs
# dot, so a stub dot that only answers `-V` stands in for it (below).
here=$(cd "$(dirname "$0")" && pwd)
cmp=${1:-${SVGCMP:-}}
[ -n "$cmp" ] || { echo "judge_controls.sh: no svgcmp given (argument or SVGCMP); there is no default" >&2; exit 2; }
: "${PYTHON:?python3}"
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
# The pinned version's `dot -V` line, and another version's, for the dot cases.
printf '#!%s\necho "dot - graphviz version 15.1.0 (0)"\n' "$BASH" > "$t/dot"; chmod +x "$t/dot"
printf '#!%s\necho "dot - graphviz version 2.43.0 (0)"\n' "$BASH" > "$t/olddot"; chmod +x "$t/olddot"
export GRAPHVIZ_DOT=$t/dot
page='<svg xmlns="http://www.w3.org/2000/svg" width="80px" height="40px" viewBox="0 0 80 40"><g><line x1="1" y1="1" x2="9" y2="1" style="stroke:#181818;stroke-width:1;"/></g></svg>'
printf '%s\n' "$page" > "$t/page.svg"
# java -jar JAR -tsvg -o DIR files...: one page per source, or three for a
# source holding "pages3" (stem.svg, stem_001.svg, stem_002.svg). The stubs
# start with this bash's own path, not /usr/bin/env, which a nix build
# sandbox lacks (the plantuml-judge-controls check runs this script there).
cat > "$t/java" <<EOS
#!$BASH
while [ "\$1" != -o ]; do shift; done; d=\$2; shift 2
for f in "\$@"; do
  b=\$(basename "\$f" .puml); cp "$t/page.svg" "\$d/\$b.svg"
  if grep -q pages3 "\$f"; then cp "$t/page.svg" "\$d/\${b}_001.svg"; cp "$t/page.svg" "\$d/\${b}_002.svg"; fi
done
EOS
# shard -tsvg -o DIR file: draws, refuses, or crashes.
mk() { printf '#!%s\nd=$3; f=$4; n=$(basename "$f" .puml)\n%s\n' "$BASH" "$2" > "$t/$1"; chmod +x "$t/$1"; }
mk draws 'cp '"$t"'/page.svg "$d/$n.svg"'
# The shard's real refusal picture. judge.sh tells it by its root's
# data-diagram-type="REFUSED" (refused_page), not by its text; a stub that
# wrote only the text read ERR, and nothing ran this script to notice
# (from f4516b6c, 2026-11-07, until plan 1354's backlog fix).
mk refuses 'cp '"$here"'/shard-refusal.svg "$d/$n.svg"; exit 200'
mk crashes 'exit 1'
mk bare200 'exit 200'
# Three pages drawn; and p0 drawn, p1 refused, p2 never written, exit 200: a
# shard that refused one block and lost the page after it.
mk draws3 'for p in "" _001 _002; do cp '"$t"'/page.svg "$d/$n$p.svg"; done'
mk partial 'cp '"$t"'/page.svg "$d/$n.svg"; cp '"$here"'/shard-refusal.svg "$d/${n}_001.svg"; exit 200'
printf 'not a program\n' > "$t/noexec"; chmod -x "$t/noexec"
chmod +x "$t/java"
for i in 1 2 3; do printf '@startuml\nA -> B : %s\n@enduml\n' "$i" > "$t/s$i.puml"; echo "$t/s$i.puml"; done > "$t/list"
fail=0
check() { # name OLD NEW expected-old expected-new
  JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=/dev/null JAVA="$t/java" PYTHON="$PYTHON" SVGCMP="$cmp" "$BASH" "$here/../judge.sh" "$t/list" "$t/out-$1" "$2" "$3" > /dev/null 2>&1
  got=$(awk '{print $3" "$4}' "$t/out-$1/verdicts" 2> /dev/null | sort -u | tr '\n' ';')
  n=$(wc -l < "$t/out-$1/verdicts" 2> /dev/null || echo 0)
  if [ "$got" = "$4 $5;" ] && [ "$n" = 3 ]; then r=PASS; else r=FAIL; fail=1; fi
  printf '%-14s expect %-10s got %-12s pages %s %s\n' "$1" "$4 $5" "$got" "$n" "$r"
}
check drawn        "$t/draws"    "$t/draws"    EQ EQ
check refused      "$t/draws"    "$t/refuses"  EQ REF
check noexec-new   "$t/draws"    "$t/noexec"   EQ ERR
check missing-old  "$t/missing"  "$t/draws"    ERR EQ
check crash-new    "$t/draws"    "$t/crashes"  EQ ERR
check bare200-new  "$t/draws"    "$t/bare200"  EQ ERR
# A page missing from a shard that exited 200 with a refusal among its pages
# is judged by refusal(), and p0 is drawn, so it is ERR, not REF. This is
# the only case that reaches refusal()'s ERR arm (burl-support's S1 on
# ed7ece4e): a mutant printing REF there survived every other case.
printf '@startuml\nA -> B : pages3\n@enduml\n' > "$t/m.puml"; echo "$t/m.puml" > "$t/mlist"
JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=/dev/null JAVA="$t/java" PYTHON="$PYTHON" SVGCMP="$cmp" "$BASH" "$here/../judge.sh" "$t/mlist" "$t/out-missing" "$t/draws3" "$t/partial" > /dev/null 2>&1
got=$(awk '{print $2" "$3" "$4}' "$t/out-missing/verdicts" 2> /dev/null | tr '\n' ';')
if [ "$got" = "p0 EQ EQ;p1 EQ REF;p2 EQ ERR;" ]; then r=PASS; else r=FAIL; fail=1; fi
printf '%-14s expect p0 EQ EQ;p1 EQ REF;p2 EQ ERR; got %s %s\n' missing-page "$got" "$r"
# The run names its dot: OUTDIR/dot holds the path and its `-V` line.
if grep -qF "$t/dot dot - graphviz version 15.1.0 (0)" "$t/out-drawn/dot" 2> /dev/null; then r=PASS; else r=FAIL; fail=1; fi
printf '%-14s expect OUTDIR/dot naming the pinned dot %s\n' dot-named "$r"
# A dot that is not the pinned version, and none at all: refused before any
# page, so no verdicts are written, and the reason is on stderr.
dotcase() { # name GRAPHVIZ_DOT-or-UNSET stderr-text
  local e rc
  if [ "$2" = UNSET ]; then e=(env -u GRAPHVIZ_DOT); else e=(env GRAPHVIZ_DOT="$2"); fi
  "${e[@]}" JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=/dev/null JAVA="$t/java" PYTHON="$PYTHON" SVGCMP="$cmp" "$BASH" "$here/../judge.sh" "$t/list" "$t/out-$1" "$t/draws" "$t/draws" > /dev/null 2> "$t/err-$1"
  rc=$?
  if [ "$rc" = 1 ] && [ ! -e "$t/out-$1/verdicts" ] && grep -qF -- "$3" "$t/err-$1"; then r=PASS; else r=FAIL; fail=1; fi
  printf '%-14s expect refused (%s) rc %s %s\n' "$1" "$3" "$rc" "$r"
}
# A shim that logs a line of its own before the pinned dot's -V line runs.
printf '#!%s\necho "shim: logging to /tmp/x"\necho "dot - graphviz version 15.1.0 (0)" >&2\n' "$BASH" > "$t/shimdot"; chmod +x "$t/shimdot"
GRAPHVIZ_DOT=$t/shimdot check dot-shim "$t/draws" "$t/draws" EQ EQ
dotcase dot-other "$t/olddot" "not graphviz 15.1.0"
dotcase dot-unset UNSET       "GRAPHVIZ_DOT is not set"
# No SVGCMP: refused by name before any page, even with an executable
# `svgcmp` beside judge.sh. That decoy says EQ to everything; judge.sh used
# to fall back to it, so a stale build read as the tree's comparer
# (lane-pumlcmp, at burl-coordinator's request). A copy of judge.sh is run
# so that the decoy sits beside it.
mkdir -p "$t/decoy" && cp "$here/../judge.sh" "$t/decoy/judge.sh"
printf '#!%s\necho EQ\n' "$BASH" > "$t/decoy/svgcmp"; chmod +x "$t/decoy/svgcmp"
env -u SVGCMP ORACLE_VERSION=x JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=/dev/null JAVA="$t/java" PYTHON="$PYTHON" "$BASH" "$t/decoy/judge.sh" "$t/list" "$t/out-nocmp" "$t/draws" "$t/draws" > /dev/null 2> "$t/err-nocmp"
rc=$?
if [ "$rc" = 1 ] && [ ! -e "$t/out-nocmp/verdicts" ] && grep -qF "SVGCMP" "$t/err-nocmp"; then r=PASS; else r=FAIL; fail=1; fi
printf '%-14s expect refused (SVGCMP unset, decoy beside judge.sh) rc %s %s\n' svgcmp-unset "$rc" "$r"
exit $fail
