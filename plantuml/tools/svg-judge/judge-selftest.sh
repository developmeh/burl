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
set -u
here=$(cd "$(dirname "$0")" && pwd)
: "${PYTHON:?python3}" "${SVGCMP:?svgcmp}"
t=$(mktemp -d)
trap 'rm -r "$t"' EXIT
mkdir -p "$t/src" "$t/run"
page=$here/controls/base.svg
# The jar: `-jar JAR -tsvg -o DIR FILE...`, DIR relative to each FILE's dir.
cat > "$t/java" << EOF
#!/usr/bin/env bash
shift 2; shift; shift; d=\$1; shift
for f in "\$@"; do
  case \$d in /*) out=\$d ;; *) out=\$(dirname "\$f")/\$d ;; esac
  mkdir -p "\$out"; cp "$page" "\$out/\$(basename "\$f" .puml).svg"
done
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$t/blind"
# One page of the batch, then exit 1; and every page, then exit 200.
cat > "$t/java1" << STUB
#!/usr/bin/env bash
shift 4; d=\$1; shift
mkdir -p "\$d"; cp "$page" "\$d/\$(basename "\$1" .puml).svg"
exit 1
STUB
cat > "$t/java200" << STUB
#!/usr/bin/env bash
"$t/java" "\$@"; exit 200
STUB
# A shard in file mode: `-tsvg -o DIR FILE`.
cat > "$t/run/shard" << EOF
#!/usr/bin/env bash
mkdir -p "\$3"; cp "$page" "\$3/\$(basename "\$4" .puml).svg"
EOF
chmod +x "$t/java" "$t/blind" "$t/java1" "$t/java200" "$t/run/shard"
for i in 1 2 3; do printf '@startuml\nA -> B : %s\n@enduml\n' "$i" > "$t/src/s$i.puml"; done
ls "$t"/src/*.puml > "$t/list"
fail=0
report() { if [ "$2" = ok ]; then echo "ok   $1"; else echo "FAIL $1: $2"; fail=1; fi; }

(cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$t/java "$here/judge.sh" "$t/list" out ./shard ./shard > "$t/r1.log" 2>&1); rc=$?
v=$(awk '{print $3}' "$t/run/out/verdicts" 2> /dev/null | sort -u | tr '\n' ' ')
if [ "$rc" = 0 ] && [ "$(wc -l < "$t/run/out/verdicts")" = 3 ] && ! grep -q O-REF "$t/run/out/verdicts"; then
  report "relative OUTDIR" ok
else report "relative OUTDIR" "exit $rc, verdicts [$v]"; fi

(cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$t/blind "$here/judge.sh" "$t/list" "$t/out2" ./shard ./shard > "$t/r2.log" 2>&1); rc=$?
if [ "$rc" = 1 ] && grep -q "ERR the oracle failed for 3 of 3 sources" "$t/r2.log"; then
  report "blind oracle" ok
else report "blind oracle" "exit $rc, $(tail -1 "$t/r2.log")"; fi
(cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$t/java1 "$here/judge.sh" "$t/list" "$t/out3" ./shard ./shard > "$t/r3.log" 2>&1); rc=$?
if [ "$rc" = 1 ] && [ "$(awk '$3 == "ERR"' "$t/out3/verdicts" | wc -l)" = 3 ]; then
  report "partly blind oracle" ok
else report "partly blind oracle" "exit $rc, $(awk '{print $3}' "$t/out3/verdicts" | tr '\n' ' ')"; fi

(cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$t/java200 "$here/judge.sh" "$t/list" "$t/out4" ./shard ./shard > "$t/r4.log" 2>&1); rc=$?
if [ "$rc" = 0 ] && [ "$(wc -l < "$t/out4/verdicts")" = 3 ] && ! grep -q ERR "$t/out4/verdicts"; then
  report "a batch that exits 200" ok
else report "a batch that exits 200" "exit $rc, $(awk '{print $3}' "$t/out4/verdicts" | tr '\n' ' ')"; fi

# burl-ff's judgehard pass, 2026-10-16 (lane-puml-judgehard): each of these
# exited 0 with a source left unjudged.
# - "list with no final newline": `while read` skipped the last source, and
#   the run passed on two of three.
printf '%s\n%s\n%s' "$t/src/s1.puml" "$t/src/s2.puml" "$t/src/s3.puml" > "$t/list_noeol"
(cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$t/java "$here/judge.sh" "$t/list_noeol" "$t/out5" ./shard ./shard > "$t/r5.log" 2>&1); rc=$?
if [ "$rc" = 0 ] && [ "$(wc -l < "$t/out5/verdicts")" = 3 ]; then
  report "list with no final newline" ok
else report "list with no final newline" "exit $rc, $(wc -l < "$t/out5/verdicts") verdicts for 3 sources"; fi
# - a per-page ERR: a shard that crashes on one source, an svgcmp that
#   crashes, and an oracle_frames.py that fails. Each must fail the run.
cat > "$t/run/shcrash" << EOF
#!/usr/bin/env bash
case \$(basename "\$4") in n00003.puml) exit 139 ;; esac
mkdir -p "\$3"; cp "$page" "\$3/\$(basename "\$4" .puml).svg"
EOF
printf '#!/usr/bin/env bash\necho "ERR stand-in crash"\nexit 3\n' > "$t/cmpcrash"
printf '#!/usr/bin/env bash\nexit 1\n' > "$t/pyfail"
# - "an empty oracle page": the oracle writes a 0-byte page and exits 0.
cat > "$t/java0" << STUB
#!/usr/bin/env bash
"$t/java" "\$@"; d=\$5; for f in "\${@:6}"; do case \$(basename "\$f") in n00002.puml) : > "\$d/n00002.svg" ;; esac; done
STUB
chmod +x "$t/run/shcrash" "$t/cmpcrash" "$t/pyfail" "$t/java0"
arm() { # name java old new python svgcmp: exit 1 and an ERR verdict
  local d=$t/out-${1// /_}
  (cd "$t/run" && JUDGE_COMPOSITE=skip ORACLE_FONTS=/dev/null PLANTUML_JAR=x JAVA=$2 PYTHON=$5 SVGCMP=$6 "$here/judge.sh" "$t/list" "$d" "$3" "$4" > "$d.log" 2>&1); local rc=$?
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
printf '#!/usr/bin/env bash\nexit 0\n' > "$t/run/sh_silent"
cat > "$t/run/sh_wrongname" << EOF
#!/usr/bin/env bash
mkdir -p "\$3"; cp "$page" "\$3/\$(basename "\$4" .puml)_001.svg"
EOF
chmod +x "$t/run/sh_silent" "$t/run/sh_wrongname"
arm "a shard drawing no page"        "$t/java" ./shard ./sh_silent    "$PYTHON" "$SVGCMP"
arm "a shard drawing no first page"  "$t/java" ./shard ./sh_wrongname "$PYTHON" "$SVGCMP"
exit $fail
