#!/usr/bin/env bash
# judge-selftest.sh: judge.sh's two guards on its own instrument, with a
# stand-in JVM. Needs PYTHON and SVGCMP as judge.sh does (the jar and the
# JDK are stood in for). Run it after any change to judge.sh; it exits 0
# when each arm gives the exit status and the verdicts it must.
#
# - "relative OUTDIR": the stand-in reads `-o DIR` against each source's
#   own directory, as the jar does; judge.sh is run from another directory
#   with OUTDIR and both binaries given as relative paths. Every source must
#   get a page verdict, none O-REF, and the run exit 0.
# - "blind oracle": the stand-in draws nothing. The run must exit 1 with
#   an ERR on stderr, not report every source O-REF.
# - "partly blind oracle": the stand-in draws one page of three and exits 1
#   (burl-ff's java1, CR-4 pass, 2026-10-16). Exit 1, every source ERR.
# - "a batch that exits 200": draws every page and exits 200, as the jar
#   does when a source in the batch is one it rejects. Exit 0: a 200 is
#   not a failure.
# - the arms after the page stand-ins: a source that names its diagram is
#   judged page by page, whatever name the jar writes it under.
set -u
# Every stand-in starts with this bash's own path, and the script under test
# is run through "$BASH", never by its /usr/bin/env shebang: a nix build
# sandbox has no /usr/bin/env (measured 2026-11-17), and a flake check runs
# this there (plan 318, "No svg-judge selftest runs in any flake check").
# judge.sh refuses a run whose GRAPHVIZ_DOT does not answer `-V` with the
# pinned graphviz version. The stub `java` here never runs dot, so a stub
# dot that only answers `-V` stands in for it (made below, once $t exists).
here=$(cd "$(dirname "$0")" && pwd)
: "${PYTHON:?python3}" "${SVGCMP:?svgcmp}"
t=$(mktemp -d)
trap 'rm -r "$t"' EXIT
mkdir -p "$t/src" "$t/run"
printf '#!%s\necho "dot - graphviz version 15.1.0 (0)"\n' "$BASH" > "$t/dot"; chmod +x "$t/dot"
export GRAPHVIZ_DOT=$t/dot
page=$here/controls/base.svg
# The jar: `-jar JAR -tsvg -o DIR FILE...`, DIR relative to each FILE's dir.
cat > "$t/java" << EOF
#!$BASH
shift 2; shift; shift; d=\$1; shift
for f in "\$@"; do
  case \$d in /*) out=\$d ;; *) out=\$(dirname "\$f")/\$d ;; esac
  mkdir -p "\$out"; cp "$page" "\$out/\$(basename "\$f" .puml).svg"
done
EOF
printf '#!%s\nexit 0\n' "$BASH" > "$t/blind"
# One page of the batch, then exit 1; and every page, then exit 200.
cat > "$t/java1" << STUB
#!$BASH
shift 4; d=\$1; shift
mkdir -p "\$d"; cp "$page" "\$d/\$(basename "\$1" .puml).svg"
exit 1
STUB
cat > "$t/java200" << STUB
#!$BASH
"$t/java" "\$@"; exit 200
STUB
# A shard in file mode: `-tsvg -o DIR FILE`.
cat > "$t/run/shard" << EOF
#!$BASH
mkdir -p "\$3"; cp "$page" "\$3/\$(basename "\$4" .puml).svg"
EOF
chmod +x "$t/java" "$t/blind" "$t/java1" "$t/java200" "$t/run/shard"
for i in 1 2 3; do printf '@startuml\nA -> B : %s\n@enduml\n' "$i" > "$t/src/s$i.puml"; done
ls "$t"/src/*.puml > "$t/list"
fail=0
report() { if [ "$2" = ok ]; then echo "ok   $1"; else echo "FAIL $1: $2"; fail=1; fi; }

(cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$t/java "$BASH" "$here/judge.sh" "$t/list" out ./shard ./shard > "$t/r1.log" 2>&1); rc=$?
v=$(awk '{print $3}' "$t/run/out/verdicts" 2> /dev/null | sort -u | tr '\n' ' ')
if [ "$rc" = 0 ] && [ "$(wc -l < "$t/run/out/verdicts")" = 3 ] && ! grep -q O-REF "$t/run/out/verdicts"; then
  report "relative OUTDIR" ok
else report "relative OUTDIR" "exit $rc, verdicts [$v]"; fi
# Plan 281, BOXGONE: the judge says how far it has got, per oracle batch
# and per stage, so a slow run reads as alive to a reader and to the
# router's stall watchdog, which ends a run whose log stops for 20 min.
if grep -qx "judge.sh: oracle batch 1 of 1 done, rc 0" "$t/r1.log" \
  && grep -qx "judge.sh: the shards ran on 3 of 3 sources" "$t/r1.log" \
  && grep -qx "judge.sh: judged 3 of 3 sources" "$t/r1.log"; then
  report "progress lines" ok
else report "progress lines" "the log says: $(grep '^judge.sh:' "$t/r1.log" | tr '\n' '|')"; fi

(cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$t/blind "$BASH" "$here/judge.sh" "$t/list" "$t/out2" ./shard ./shard > "$t/r2.log" 2>&1); rc=$?
if [ "$rc" = 1 ] && grep -q "ERR the oracle failed for 3 of 3 sources" "$t/r2.log"; then
  report "blind oracle" ok
else report "blind oracle" "exit $rc, $(tail -1 "$t/r2.log")"; fi
# Every source here leaves the verdict loop early, with no oracle page;
# the count must still reach the last one.
if grep -qx "judge.sh: judged 3 of 3 sources" "$t/r2.log"; then
  report "progress lines, every source without a page" ok
else report "progress lines, every source without a page" "the log says: $(grep '^judge.sh:' "$t/r2.log" | tr '\n' '|')"; fi
(cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$t/java1 "$BASH" "$here/judge.sh" "$t/list" "$t/out3" ./shard ./shard > "$t/r3.log" 2>&1); rc=$?
if [ "$rc" = 1 ] && [ "$(awk '$3 == "ERR"' "$t/out3/verdicts" | wc -l)" = 3 ]; then
  report "partly blind oracle" ok
else report "partly blind oracle" "exit $rc, $(awk '{print $3}' "$t/out3/verdicts" | tr '\n' ' ')"; fi

(cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$t/java200 "$BASH" "$here/judge.sh" "$t/list" "$t/out4" ./shard ./shard > "$t/r4.log" 2>&1); rc=$?
if [ "$rc" = 0 ] && [ "$(wc -l < "$t/out4/verdicts")" = 3 ] && ! grep -q ERR "$t/out4/verdicts"; then
  report "a batch that exits 200" ok
else report "a batch that exits 200" "exit $rc, $(awk '{print $3}' "$t/out4/verdicts" | tr '\n' ' ')"; fi

# burl-ff's judgehard pass, 2026-10-16 (lane-puml-judgehard): each of these
# exited 0 with a source left unjudged.
# - "list with no final newline": `while read` skipped the last source, and
#   the run passed on two of three.
printf '%s\n%s\n%s' "$t/src/s1.puml" "$t/src/s2.puml" "$t/src/s3.puml" > "$t/list_noeol"
(cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$t/java "$BASH" "$here/judge.sh" "$t/list_noeol" "$t/out5" ./shard ./shard > "$t/r5.log" 2>&1); rc=$?
if [ "$rc" = 0 ] && [ "$(wc -l < "$t/out5/verdicts")" = 3 ]; then
  report "list with no final newline" ok
else report "list with no final newline" "exit $rc, $(wc -l < "$t/out5/verdicts") verdicts for 3 sources"; fi
# - a per-page ERR: a shard that crashes on one source, an svgcmp that
#   crashes, and an oracle_frames.py that fails. Each must fail the run.
cat > "$t/run/shcrash" << EOF
#!$BASH
case \$(basename "\$4") in n00003.puml) exit 139 ;; esac
mkdir -p "\$3"; cp "$page" "\$3/\$(basename "\$4" .puml).svg"
EOF
printf '#!%s\necho "ERR stand-in crash"\nexit 3\n' "$BASH" > "$t/cmpcrash"
printf '#!%s\nexit 1\n' "$BASH" > "$t/pyfail"
# - "an empty oracle page": the oracle writes a 0-byte page and exits 0.
#   The page is removed before it is written empty: it is a copy of
#   base.svg, which is read-only when this runs from the nix store (the
#   plantuml-judge-selftest check), and there `: >` alone failed, left the
#   drawn page, and the arm read EQ.
cat > "$t/java0" << STUB
#!$BASH
"$t/java" "\$@"; d=\$5; for f in "\${@:6}"; do case \$(basename "\$f") in n00002.puml) rm -f "\$d/n00002.svg"; : > "\$d/n00002.svg" ;; esac; done
STUB
chmod +x "$t/run/shcrash" "$t/cmpcrash" "$t/pyfail" "$t/java0"
arm() { # name java old new python svgcmp: exit 1 and an ERR verdict
  local d=$t/out-${1// /_}
  (cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$2 PYTHON=$5 SVGCMP=$6 "$BASH" "$here/judge.sh" "$t/list" "$d" "$3" "$4" > "$d.log" 2>&1); local rc=$?
  if [ "$rc" = 1 ] && grep -q ' ERR' "$d/verdicts"; then report "$1" ok
  else report "$1" "exit $rc, $(awk '{print $3, $4}' "$d/verdicts" 2> /dev/null | tr '\n' ';')"; fi
}
arm "a shard crash"          "$t/java"  ./shard ./shcrash "$PYTHON"  "$SVGCMP"
arm "an svgcmp crash"        "$t/java"  ./shard ./shard   "$PYTHON"  "$t/cmpcrash"
arm "an oracle_frames fault" "$t/java"  ./shard ./shard   "$t/pyfail" "$SVGCMP"
arm "an empty oracle page"   "$t/java0" ./shard ./shard   "$PYTHON"  "$SVGCMP"
# burl-ff's judgehard re-check, 2026-10-16 (lane-puml-judgehard2): a shard
# that exits 0 and writes no page read NOPAGE on every page, and one that
# writes its page under the wrong name (only `_001`) read NOPAGE and EXTRA.
# Neither failed the run, so a mis-wired NEW binary read clean everywhere.
printf '#!%s\nexit 0\n' "$BASH" > "$t/run/sh_silent"
cat > "$t/run/sh_wrongname" << EOF
#!$BASH
mkdir -p "\$3"; cp "$page" "\$3/\$(basename "\$4" .puml)_001.svg"
EOF
chmod +x "$t/run/sh_silent" "$t/run/sh_wrongname"
arm "a shard drawing no page"        "$t/java" ./shard ./sh_silent    "$PYTHON" "$SVGCMP"
arm "a shard drawing no first page"  "$t/java" ./shard ./sh_wrongname "$PYTHON" "$SVGCMP"

# lane-puml-judgepage (plan 318): a source of two blocks, the first drawn
# and the second rejected by both, as c0881 is. The jar draws p0 and its
# error picture as p1 and exits 200; the shard draws p0, writes its refusal
# picture as p1, and exits 200. Each page is judged by its own file: `p0 EQ
# EQ`, `p1 REF REF`, exit 0. When the source's exit status and p0's file
# judged every page, this read `p0 ERR ERR`, `p1 ERR ERR` and exited 1.
# A second shard draws p1 where the jar rejected it: DIFF, not svgcmp's ERR
# on the jar's `<image>`.
two=$t/two
mkdir -p "$two/src"
printf '@startuml\nA -> B : ok\n@enduml\n@startuml\nthis is junk\n@enduml\n' > "$two/src/c.puml"
echo "$two/src/c.puml" > "$two/list"
cat > "$two/java" << STUB
#!$BASH
shift 4; d=\$1; shift
for f in "\$@"; do n=\$(basename "\$f" .puml); cp "$page" "\$d/\$n.svg"; cp "$here/controls/jar-error.svg" "\$d/\${n}_001.svg"; done
exit 200
STUB
cat > "$two/shard" << STUB
#!$BASH
n=\$(basename "\$4" .puml); mkdir -p "\$3"; cp "$page" "\$3/\$n.svg"; cp "$here/controls/shard-refusal.svg" "\$3/\${n}_001.svg"; exit 200
STUB
cat > "$two/shard_drew" << STUB
#!$BASH
n=\$(basename "\$4" .puml); mkdir -p "\$3"; cp "$page" "\$3/\$n.svg"; cp "$page" "\$3/\${n}_001.svg"; exit 0
STUB
chmod +x "$two/java" "$two/shard" "$two/shard_drew"
two_arm() { # name new-shard expected-verdicts
  local d=$two/out-${1// /_}
  (cd "$two" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$two/java "$BASH" "$here/judge.sh" "$two/list" "$d" ./shard "$2" > "$d.log" 2>&1); local rc=$?
  local v
  v=$(awk '{print $2, $3, $4}' "$d/verdicts" 2> /dev/null | tr '\n' ';')
  if [ "$rc" = 0 ] && [ "$v" = "$3" ]; then report "$1" ok; else report "$1" "exit $rc, [$v]"; fi
}
two_arm "two blocks, the second refused by both" ./shard      "p0 EQ EQ;p1 REF REF;"
two_arm "a page the jar rejected, drawn"         ./shard_drew "p0 EQ EQ;p1 REF DIFF;"
# The jar writes p0 only and exits 0, and the shard still writes its
# refusal picture as p1 and exits 200: a page the oracle has none of, read
# as the shard refusing it (REF), not as a page it drew (EXTRA).
cat > "$two/java_p0" << STUB
#!$BASH
shift 4; d=\$1; shift
for f in "\$@"; do cp "$page" "\$d/\$(basename "\$f" .puml).svg"; done
STUB
chmod +x "$two/java_p0"
d=$two/out-extra
(cd "$two" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$two/java_p0 "$BASH" "$here/judge.sh" "$two/list" "$d" ./shard ./shard > "$d.log" 2>&1); rc=$?
v=$(awk '{print $2, $3, $4}' "$d/verdicts" 2> /dev/null | tr '\n' ';')
if [ "$rc" = 0 ] && [ "$v" = "p0 EQ EQ;p1 REF REF;" ]; then report "a refused page the jar has none of" ok
else report "a refused page the jar has none of" "exit $rc, [$v]"; fi

# burl-support's break pass on lane-puml-judgepage: the pictures were told
# apart by their text. A drawn page labelled "burl's plantuml refused this
# diagram" read REF (j04, never compared) or ERR (j03), and a drawn jar page
# with `<img:...>` and the version footer in a label read as the jar's error
# picture. They are told apart by the `<svg>` root now. Each stand-in below
# writes the pages it is given as p0, p1, ... and exits with the status given.
pg=$t/pages
mkdir -p "$pg"
sed "s/>hi</>burl's plantuml refused this diagram</" "$page" > "$pg/phrase.svg"
sed "s/>hi</>burl's plantuml refused this diagram, drawn wrong</" "$page" > "$pg/phrase-wrong.svg"
# The shard's refusal root with its sentence taken out: only a hand-made
# page has it (svg.cr writes the sentence first on every refusal picture).
sed 's/<text[^>]*>[^<]*<\/text>//g' "$here/controls/shard-refusal.svg" > "$pg/refused-root.svg"
# A drawn jar page, typed, with an `<image>` and the footer's text.
# Its version is the target, the one judge.sh judges against by default.
read -r target _ < "$here/../../picture-oracle.pin" || { echo "judge-selftest: cannot read the pin" >&2; exit 1; }
sed -e 's/<svg /<svg data-diagram-type="SEQUENCE" /' -e "s/>hi</>PlantUML version $target \\/ x</" \
  -e "s/<\\/svg>\$/<?plantuml $target?><image height=\"4\" width=\"4\" x=\"0\" y=\"0\" href=\"data:image\\/png;base64,AA==\"\\/><\\/svg>/" "$page" > "$pg/jar-img.svg"
if ! grep -q '>hi<' "$page" || ! grep -q '<svg data-diagram-type="SEQUENCE" ' "$pg/jar-img.svg" \
  || ! grep -qF "<?plantuml $target?><image" "$pg/jar-img.svg" \
  || grep -q 'refused this diagram' "$pg/refused-root.svg"; then report "page stand-ins" "a sed did not land"; fi
# The stand-in's own lines are written out literally.
# shellcheck disable=SC2016
stub() { # file rc page... : a stand-in writing page i as p<i>
  local f=$1 rc=$2 n
  shift 2
  { echo "#!$BASH"
    echo 'case $1 in -jar) shift 4 ;; *) shift 2 ;; esac; d=$1; shift; mkdir -p "$d"'
    echo 'for s in "$@"; do b=$(basename "$s" .puml)'
    n=0
    for p in "$@"; do
      if [ $n = 0 ]; then echo "  cp '$p' \"\$d/\$b.svg\""; else echo "  cp '$p' \"\$d/\${b}_00$n.svg\""; fi
      n=$((n + 1))
    done
    echo "done; exit $rc"
  } > "$f"
  chmod +x "$f"
}
pg_arm() { # name java old new expected-verdicts expected-exit [svgcmp]
  local d=$pg/out-${1// /_} rc v
  (cd "$two" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$2 SVGCMP=${7:-$SVGCMP} "$BASH" "$here/judge.sh" "$two/list" "$d" "$3" "$4" > "$d.log" 2>&1); rc=$?
  v=$(awk '{print $2, $3, $4}' "$d/verdicts" 2> /dev/null | tr '\n' ';')
  if [ "$rc" = "$6" ] && [ "$v" = "$5" ]; then report "$1" ok; else report "$1" "exit $rc, [$v]"; fi
}
err=$here/controls/jar-error.svg ref=$here/controls/shard-refusal.svg
stub "$pg/j-phrase" 0 "$pg/phrase.svg"
stub "$pg/s-phrase" 0 "$pg/phrase.svg"
pg_arm "j03: a drawn page saying the refusal sentence" "$pg/j-phrase" "$pg/s-phrase" "$pg/s-phrase" "p0 EQ EQ;" 0
stub "$pg/j-phrase-err" 200 "$pg/phrase.svg" "$err"
stub "$pg/s-phrase-ref" 200 "$pg/phrase.svg" "$ref"
stub "$pg/s-wrong-ref" 200 "$pg/phrase-wrong.svg" "$ref"
pg_arm "j04: that page, then a refused block" "$pg/j-phrase-err" "$pg/s-phrase-ref" "$pg/s-phrase-ref" "p0 EQ EQ;p1 REF REF;" 0
pg_arm "j04, drawn wrong" "$pg/j-phrase-err" "$pg/s-phrase-ref" "$pg/s-wrong-ref" "p0 EQ DIFF;p1 REF REF;" 0
stub "$pg/j-base-err" 200 "$page" "$err"
stub "$pg/s-root" 200 "$page" "$pg/refused-root.svg"
pg_arm "a refusal root with no sentence" "$pg/j-base-err" "$pg/s-root" "$pg/s-root" "p0 EQ EQ;p1 REF REF;" 0
# Refused whole: p1 is missing, so it is read by p0's refusal().
stub "$pg/j-err-err" 200 "$err" "$err"
stub "$pg/s-root-only" 200 "$pg/refused-root.svg"
pg_arm "refused whole, by the root" "$pg/j-err-err" "$pg/s-root-only" "$pg/s-root-only" "p0 REF REF;p1 REF REF;" 0
# The attribute's own text in a label is not the root's attribute.
sed 's/>hi</> data-diagram-type="REFUSED"</' "$page" > "$pg/attr-label.svg"
stub "$pg/attr" 0 "$pg/attr-label.svg"
pg_arm "a label spelling the refusal root's attribute" "$pg/attr" "$pg/attr" "$pg/attr" "p0 EQ EQ;" 0
# A drawn jar page with `<image>` and the footer reaches the comparer, not
# the DIFF of a rejected block. The comparer is a stand-in answering EQ,
# so the arm reads which branch judged the page, whatever svgcmp makes of
# an `<image>`.
printf '#!%s\necho EQ\n' "$BASH" > "$pg/cmpeq"
chmod +x "$pg/cmpeq"
stub "$pg/j-img" 0 "$pg/jar-img.svg"
stub "$pg/s-base" 0 "$page"
pg_arm "a drawn jar page with an image and the footer" "$pg/j-img" "$pg/s-base" "$pg/s-base" "p0 EQ EQ;" 0 "$pg/cmpeq"
# burl-support's second pass on lane-puml-judgepage: a refusal picture is REF
# only on exit 200, and an exit 200 must come with one (F4/F5: a 200 with
# drawn pages only read EQ). OLD behaves; NEW does not.
stub "$pg/j-base" 0 "$page"
stub "$pg/s-ref200" 200 "$ref"
stub "$pg/s-ref0" 0 "$ref"
pg_arm "a refusal picture on exit 0" "$pg/j-base" "$pg/s-ref200" "$pg/s-ref0" "p0 REF ERR;" 1
stub "$pg/j-base2" 0 "$page" "$page"
stub "$pg/s-base2" 0 "$page" "$page"
stub "$pg/s-drew200" 200 "$page" "$page"
pg_arm "exit 200 with drawn pages only" "$pg/j-base2" "$pg/s-base2" "$pg/s-drew200" "p0 EQ ERR;p1 EQ ERR;" 1
# The same on a page the oracle has none of: ERR, not EXTRA.
pg_arm "exit 200 with drawn pages only, one extra" "$pg/j-base" "$pg/s-base" "$pg/s-drew200" "p0 EQ ERR;p1 - ERR;" 1
if ! grep -q 'ERR shard b exited 200 on .* with no refusal picture' "$pg/out-exit_200_with_drawn_pages_only.log"; then
  report "exit 200 with drawn pages only, named" "no message naming the exit-200 rule"
fi

# lane-judge-named (plan 318): a source that names its diagram, `@startuml
# my-diagram`, makes the jar write my-diagram.svg, not <file>.svg; judge.sh
# looked for the file's own name and read ERR ("the oracle failed"). The
# stand-in jar names its page as the jar does, off the source it is given.
# Each arm is judged page by page: right shard page EQ, wrong page DIFF.
nm=$t/named
mkdir -p "$nm"
cat > "$nm/java" << STUB
#!$BASH
shift 4; d=\$1; shift
for f in "\$@"; do
  stem=\$(basename "\$f" .puml); i=0
  while read -r name; do
    if [ -n "\$name" ]; then cp "\$NAMED_ORACLE" "\$d/\$name.svg"
    elif [ \$i = 0 ]; then cp "\$NAMED_ORACLE" "\$d/\$stem.svg"
    else cp "\$NAMED_ORACLE" "\$d/\${stem}_00\$i.svg"; fi
    i=\$((i + 1))
  done < <(sed -n -E 's/^@startuml[ \t]*(.*)\$/\1/p' "\$f")
done
exit 0
STUB
chmod +x "$nm/java"
printf '@startuml my-diagram\nA -> B\n@enduml\n' > "$nm/one.puml"
printf '@startuml my-diagram\nC -> D\n@enduml\n' > "$nm/same.puml"
printf '@startuml first\nA -> B\n@enduml\n@startuml second\nC -> D\n@enduml\n' > "$nm/two.puml"
# A shard in file mode, page names as the shard's: <stem>.svg, <stem>_001.svg.
nm_shard() { # file page...
  local f=$1 n=0
  shift
  { echo "#!$BASH"
    echo 'b=$(basename "$4" .puml); mkdir -p "$3"'
    for p in "$@"; do
      if [ $n = 0 ]; then echo "cp '$p' \"\$3/\$b.svg\""; else echo "cp '$p' \"\$3/\${b}_00$n.svg\""; fi
      n=$((n + 1))
    done
  } > "$f"
  chmod +x "$f"
}
nm_shard "$nm/s-right" "$page"
nm_shard "$nm/s-wrong" "$pg/phrase-wrong.svg"
nm_shard "$nm/s-right2" "$page" "$page"
nm_shard "$nm/s-wrong2" "$page" "$pg/phrase-wrong.svg"
named_arm() { # name source old new expected-verdicts
  local d=$nm/out-${1// /_} rc v
  echo "$nm/$2.puml" > "$nm/list-$2"
  # `same` is judged beside `one`, which names its diagram the same.
  [ "$2" != same ] || echo "$nm/one.puml" >> "$nm/list-$2"
  (cd "$nm" && NAMED_ORACLE=$page JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$nm/java "$BASH" "$here/judge.sh" "$nm/list-$2" "$d" "$3" "$4" > "$d.log" 2>&1); rc=$?
  v=$(awk '{print $2, $3, $4}' "$d/verdicts" 2> /dev/null | tr '\n' ';')
  if [ "$rc" = 0 ] && [ "$v" = "$5" ]; then report "$1" ok; else report "$1" "exit $rc, [$v]"; fi
}
named_arm "a named source, the shard's page right" one ./s-right ./s-right "p0 EQ EQ;"
named_arm "a named source, the shard's page wrong" one ./s-right ./s-wrong "p0 EQ DIFF;"
named_arm "two blocks, both named" two ./s-right2 ./s-right2 "p0 EQ EQ;p1 EQ EQ;"
named_arm "two blocks, both named, the second drawn wrong" two ./s-right2 ./s-wrong2 "p0 EQ EQ;p1 EQ DIFF;"
named_arm "two sources sharing one name" same ./s-right ./s-right "p0 EQ EQ;p0 EQ EQ;"
exit $fail
