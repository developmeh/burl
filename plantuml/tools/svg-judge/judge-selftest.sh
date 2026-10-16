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
# A shard in file mode: `-tsvg -o DIR FILE`.
cat > "$t/run/shard" << EOF
#!/usr/bin/env bash
mkdir -p "\$3"; cp "$page" "\$3/\$(basename "\$4" .puml).svg"
EOF
chmod +x "$t/java" "$t/blind" "$t/run/shard"
for i in 1 2 3; do printf '@startuml\nA -> B : %s\n@enduml\n' "$i" > "$t/src/s$i.puml"; done
ls "$t"/src/*.puml > "$t/list"
fail=0
report() { if [ "$2" = ok ]; then echo "ok   $1"; else echo "FAIL $1: $2"; fail=1; fi; }

(cd "$t/run" && PLANTUML_JAR=x JAVA=$t/java "$here/judge.sh" "$t/list" out ./shard ./shard > "$t/r1.log" 2>&1); rc=$?
v=$(awk '{print $3}' "$t/run/out/verdicts" 2> /dev/null | sort -u | tr '\n' ' ')
if [ "$rc" = 0 ] && [ "$(wc -l < "$t/run/out/verdicts")" = 3 ] && ! grep -q O-REF "$t/run/out/verdicts"; then
  report "relative OUTDIR" ok
else report "relative OUTDIR" "exit $rc, verdicts [$v]"; fi

(cd "$t/run" && PLANTUML_JAR=x JAVA=$t/blind "$here/judge.sh" "$t/list" "$t/out2" ./shard ./shard > "$t/r2.log" 2>&1); rc=$?
if [ "$rc" = 1 ] && grep -q "ERR the oracle drew no page for any of 3 sources" "$t/r2.log"; then
  report "blind oracle" ok
else report "blind oracle" "exit $rc, $(tail -1 "$t/r2.log")"; fi
exit $fail
