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
# judge.sh refuses a run with no executable GRAPHVIZ_DOT. The stub `java` here
# never runs dot, so any executable stands in for it.
export GRAPHVIZ_DOT=$BASH
here=$(cd "$(dirname "$0")" && pwd)
cmp=${1:-$here/../svgcmp}
: "${PYTHON:?python3}"
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
page='<svg xmlns="http://www.w3.org/2000/svg" width="80px" height="40px" viewBox="0 0 80 40"><g><line x1="1" y1="1" x2="9" y2="1" style="stroke:#181818;stroke-width:1;"/></g></svg>'
printf '%s\n' "$page" > "$t/page.svg"
# java -jar JAR -tsvg -o DIR files...: one page per source.
cat > "$t/java" <<EOS
#!/usr/bin/env bash
while [ "\$1" != -o ]; do shift; done; d=\$2; shift 2
for f in "\$@"; do cp "$t/page.svg" "\$d/\$(basename "\$f" .puml).svg"; done
EOS
# shard -tsvg -o DIR file: draws, refuses, or crashes.
mk() { printf '#!/usr/bin/env bash\nd=$3; f=$4; n=$(basename "$f" .puml)\n%s\n' "$2" > "$t/$1"; chmod +x "$t/$1"; }
mk draws 'cp '"$t"'/page.svg "$d/$n.svg"'
mk refuses 'printf "<svg><text>burl'"'"'s plantuml refused this diagram</text></svg>\n" > "$d/$n.svg"; exit 200'
mk crashes 'exit 1'
mk bare200 'exit 200'
printf 'not a program\n' > "$t/noexec"; chmod -x "$t/noexec"
chmod +x "$t/java"
for i in 1 2 3; do printf '@startuml\nA -> B : %s\n@enduml\n' "$i" > "$t/s$i.puml"; echo "$t/s$i.puml"; done > "$t/list"
fail=0
check() { # name OLD NEW expected-old expected-new
  JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=/dev/null JAVA="$t/java" PYTHON="$PYTHON" SVGCMP="$cmp" "$here/../judge.sh" "$t/list" "$t/out-$1" "$2" "$3" > /dev/null 2>&1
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
exit $fail
