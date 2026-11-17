#!/usr/bin/env bash
# oracle-cmp.sh LIST OUTDIR JAR_A JAR_B: the same sources drawn by two
# PlantUML jars, each page compared byte for byte.
#
# LIST holds one source path per line, the whole line, so a path may hold spaces.
# Each source is copied as nNNNNN.puml with its `@start... NAME` (any diagram kind,
# any indent) stripped to `@start...`, as judge.sh does for `@startuml`, so the jar names its pages after the source
# and not after the block, and rendered in file mode (`-tsvg`, batches of
# 150) by JAR_A and by JAR_B, each under the oracle's own fonts, locale and
# user.home. No shard is involved: this asks what changed between two jars,
# which is plan 1354's question.
#
# OUTDIR/verdicts gets "path VERDICT" per source, in LIST order:
#   EQ           both jars drew the same pages and every page is equal;
#   DIFF         a page differs, or one jar drew a page the other did not;
#   ERR a|b|a+b  no verdict could be had on that side: its batch exited with
#                neither 0 nor 200, or it drew no page, or the source could
#                not be copied. Any ERR fails the run (exit 1).
# A jar draws an error picture for a source it rejects and exits 200; that
# picture is compared like any page, so two jars rejecting a source the same
# way read EQ.
#
# "Equal" is byte equality after the jar-specific text is taken off:
# `<?plantuml-src ...?>` (the source the page was drawn from),
# `<?plantuml VERSION?>` (which names the jar, so differs on every page of
# two jars by construction), and the version number wherever else it prints
# (the jar's error picture shows it in its text), masked to `1.2026.N`;
# and the jar's wall-clock stamp, `_` and 13 digits (currentTimeMillis in
# node-style state labels' transition_* ids and comments, which differs
# between two runs of one jar), masked to `_TS`. A source where that last mask
# is what made a page equal reads `EQ masked:timestamp` in its verdict line, so an id that really changed is not hidden by the filter. Nothing
# else is normalised: not whitespace, not a number's digits, and the same
# edits are made to both sides.
#
# THE DOT CONTROL. Before any source, each jar draws one state diagram with
# and without `!pragma layout smetana`; if the two come out alike the jar did
# not use Graphviz (a jar that cannot find dot falls back to Smetana and exits
# 0), and the run stops, exit 1. GRAPHVIZ_DOT must name the dot to use. The
# control's pages are in OUTDIR/control/a and b.
#
# OUTDIR/keep/{a,b,src} holds both sides' pages (and the source) of every DIFF
# or ONLY-A/B page and every ERR source, up to KEEP_CAP pairs (default 2000).
#
# OUTDIR/pages gets "path PAGE SAME|DIFF|ONLY-A|ONLY-B TYPE_A TYPE_B" per
# page (PAGE p0, p1 ...; a type is the <svg> root's data-diagram-type, ERROR
# when it names none, - when that side drew no such page).
# OUTDIR/counts gets "EQ n DIFF n ERR n total n". OUTDIR/diff/ holds a
# unified diff of each DIFF page (a page is one line, so it is split at every
# `><` first), the first DIFF_CAP (default 200) of them.
# OUTDIR/oracle.rc has one "batch SIDE NAME rc N" line per JVM batch.
#
# Needs JAVA (the lock's jre, the oracle's own); GRAPHVIZ_DOT (the oracle's dot); ORACLE_FONTS (the flake's
# `plantuml-oracle-fonts`; built here when unset); JOBS (JVMs at once,
# default 4, the heavy pool's size). JUDGE_COMPOSITE=skip turns off the
# composite-font check, as in judge.sh, for a self-test whose java is a stub.
set -u
[ $# = 4 ] || { echo "usage: oracle-cmp.sh LIST OUTDIR JAR_A JAR_B" >&2; exit 2; }
list=$1; o=$2; jar_a=$3; jar_b=$4
case $o in /*) ;; *) o=$PWD/$o ;; esac
here=$(cd "$(dirname "$0")" && pwd) || exit 1
: "${JAVA:?the lock's jre java, the oracle's own}"
jobs=${JOBS:-4}; cap=${DIFF_CAP:-200}
[ -r "$list" ] || { echo "oracle-cmp.sh: cannot read $list" >&2; exit 1; }
[ -r "$jar_a" ] || { echo "oracle-cmp.sh: cannot read JAR_A $jar_a" >&2; exit 1; }
[ -r "$jar_b" ] || { echo "oracle-cmp.sh: cannot read JAR_B $jar_b" >&2; exit 1; }
rm -rf "$o" && mkdir -p "$o/src" "$o/a" "$o/b" "$o/diff" "$o/home/.java/.userPrefs" || { echo "oracle-cmp.sh: cannot make $o" >&2; exit 1; }
if [ -z "${ORACLE_FONTS:-}" ]; then
  ORACLE_FONTS=$(nix build --no-link --print-out-paths "$here/../../..#plantuml-oracle-fonts") || { echo "oracle-cmp.sh: cannot build the oracle's fonts" >&2; exit 1; }
fi
export FONTCONFIG_FILE=$ORACLE_FONTS
unset _JAVA_OPTIONS JDK_JAVA_OPTIONS
export JAVA_TOOL_OPTIONS="-Duser.home=$o/home"
unset LC_ALL LC_CTYPE
export LANG=C.UTF-8
# The laptop's shared pool when there is one; the box's sandbox has none.
heavy=$HOME/.claude/burl-heavyslot.sh
if [ ! -x "$heavy" ]; then heavy=; fi
if [ "${JUDGE_COMPOSITE:-}" != skip ]; then
  want=$here/../../spec/fixtures/oracle-composite.txt
  HOME=$o/home ${heavy:+"$heavy"} "$JAVA" --add-exports java.desktop/sun.font=ALL-UNNAMED -Djava.awt.headless=true \
    "$here/../oracle-composite/Composite.java" > "$o/composite.txt" 2> "$o/composite.err"
  if ! diff -u "$want" "$o/composite.txt" > "$o/composite.diff"; then
    echo "oracle-cmp.sh: this JVM's composite font is not the oracle's; every glyph Noto Sans lacks would be measured wrong:" >&2
    cat "$o/composite.diff" "$o/composite.err" >&2
    exit 1
  fi
fi
# The dot control. A state, C4 or description diagram is laid out by
# Graphviz, and a jar that cannot find `dot` falls back to Smetana and exits
# 0 (burl-pumlstate, w41): every such page would then compare one fallback
# with another, and read EQ for the wrong reason. So GRAPHVIZ_DOT must name a
# dot, and each jar must draw one state diagram differently with and without
# `!pragma layout smetana`. A jar that draws them alike did not use dot, and
# the run stops before it renders a source. The control's pair of pages per
# side is kept in OUTDIR/control.
: "${GRAPHVIZ_DOT:?the Graphviz dot the oracle lays diagrams out with (plantuml/flake-module.nix pinnedDot)}"
[ -x "$GRAPHVIZ_DOT" ] || { echo "oracle-cmp.sh: GRAPHVIZ_DOT=$GRAPHVIZ_DOT is not an executable" >&2; exit 1; }
export GRAPHVIZ_DOT
mkdir -p "$o/control"
printf '@startuml\nstate A\nstate B\nstate C\nA --> B\nB --> C\nA --> C\n@enduml\n' > "$o/control/ctl.puml"
printf '@startuml\n!pragma layout smetana\nstate A\nstate B\nstate C\nA --> B\nB --> C\nA --> C\n@enduml\n' > "$o/control/ctl_smetana.puml"
for s in a b; do
  if [ "$s" = a ]; then jar=$jar_a; else jar=$jar_b; fi
  mkdir -p "$o/control/$s"
  HOME=$o/home ${heavy:+"$heavy"} "$JAVA" -jar "$jar" -tsvg -o "$o/control/$s" "$o/control/ctl.puml" "$o/control/ctl_smetana.puml" > /dev/null 2>&1
  crc=$?
  # The pragma adds a source line, so data-source-line is masked here.
  cnorm() { sed -E 's/<\?plantuml[^?]*\?>//g; s/data-source-line="[0-9]*"//g; s/1\.2026\.[0-9]+/1.2026.N/g' "$1" 2> /dev/null; }
  if [ "$crc" != 0 ] || [ ! -s "$o/control/$s/ctl.svg" ] || [ ! -s "$o/control/$s/ctl_smetana.svg" ]; then
    echo "oracle-cmp.sh: the dot control could not run on JAR_$s (exit $crc, pages in $o/control/$s)" >&2
    exit 1
  fi
  if cmp -s <(cnorm "$o/control/$s/ctl.svg") <(cnorm "$o/control/$s/ctl_smetana.svg"); then
    echo "oracle-cmp.sh: the dot control FAILED on JAR_$s: a state diagram drew the same with and without !pragma layout smetana, so this jar did not use Graphviz dot ($GRAPHVIZ_DOT). Every diagram that needs dot would compare Smetana with Smetana. Pages are in $o/control/$s." >&2
    exit 1
  fi
done
: > "$o/map"
i=0
while IFS= read -r p || [ -n "$p" ]; do
  # A blank line names nothing, as an editor's last newline or an `echo` leaves one.
  [ -n "${p//[[:space:]]/}" ] || continue
  i=$((i + 1)); k=$(printf 'n%05d' $i)
  sed -E 's/^[ \t]*(@start[a-z]+)[ \t]+[^\r]*/\1/I' "$p" > "$o/src/$k.puml" || { echo "oracle-cmp.sh: cannot copy $p" >&2; rm -f "$o/src/$k.puml"; }
  echo "$k $p" >> "$o/map"
done < "$list"
[ -s "$o/map" ] || { echo "oracle-cmp.sh: $list lists no sources" >&2; exit 1; }
want_n=$(grep -c '[^[:space:]]' "$list"); got_n=$(wc -l < "$o/map")
[ "$got_n" -eq "$want_n" ] || { echo "oracle-cmp.sh: read $got_n of the $want_n lines of $list" >&2; exit 1; }
# find, never `ls *.puml`: on a list of tens of thousands the glob overflows
# ARG_MAX and ls runs nothing, with no error (burl-pumlrev9, on pop25013).
find "$o/src" -name '*.puml' -type f | LC_ALL=C sort | split -l 150 - "$o/batch." || { echo "oracle-cmp.sh: split failed" >&2; exit 1; }
# One JVM per (side, batch), at most $jobs at a time.
: > "$o/oracle.rc"
running=0
for b in "$o"/batch.*; do
  [ -f "$b" ] || continue
  for s in a b; do
    if [ "$s" = a ]; then jar=$jar_a; else jar=$jar_b; fi
    if [ "$running" -ge "$jobs" ]; then wait -n; running=$((running - 1)); fi
    ( HOME=$o/home ${heavy:+"$heavy"} "$JAVA" -jar "$jar" -tsvg -o "$o/$s" $(cat "$b") > /dev/null 2>&1
      echo "batch $s $(basename "$b") rc $?" >> "$o/oracle.rc" ) &
    running=$((running + 1))
  done
done
wait
# A page with its jar-specific text taken off, on stdout.
strip_raw() { sed -E 's/<\?plantuml-src [^?]*\?>//g; s/<\?plantuml [^?]*\?>//g; s/1\.2026\.[0-9]+/1.2026.N/g' "$1"; }
# The same, with the jar's wall-clock stamp masked: node-style state labels
# write currentTimeMillis (13 digits) into their transition_* ids and
# comments, so two runs of one jar differ there (burl-pumlstate, w43-w45).
# A page where this mask is what made two sides equal is reported
# `masked:timestamp`, so a real difference hiding in such an id stays visible.
strip() { strip_raw "$1" | sed -E 's/_[0-9]{13}([^0-9]|$)/_TS\1/g'; }
# Keeps a page pair, up to KEEP_CAP pairs, for a person to open afterwards.
nkeep=0; kcap=${KEEP_CAP:-2000}
keep() {
  if [ "$nkeep" -ge "$kcap" ]; then return; fi
  nkeep=$((nkeep + 1)); mkdir -p "$o/keep/a" "$o/keep/b" "$o/keep/src"
  [ -f "$o/a/$1" ] && cp "$o/a/$1" "$o/keep/a/$1"
  [ -f "$o/b/$1" ] && cp "$o/b/$1" "$o/keep/b/$1"
  cp "$o/src/${1%%.svg}.puml" "$o/keep/src/" 2> /dev/null
  return 0
}
# The diagram type a page's <svg> root names; ERROR when it names none.
dtype() {
  local r
  r=$(grep -o -m1 '<svg[^>]*>' "$1" 2> /dev/null | head -1)
  case $r in
    *' data-diagram-type="'*) r=${r#*data-diagram-type=\"}; echo "${r%%\"*}" ;;
    *) echo ERROR ;;
  esac
}
pages_of() { (cd "$1" && ls "$2.svg" "$2"_[0-9][0-9][0-9].svg 2> /dev/null); }
# The recorded status of the batch that carried source $2 on side $1.
batch_rc() {
  local bn
  bn=$(grep -l "/$2.puml\$" "$o"/batch.* 2> /dev/null | head -1)
  bn=$(basename "${bn:-x}")
  awk -v s="$1" -v b="$bn" '$2 == s && $3 == b {print $5}' "$o/oracle.rc" | head -1
}
: > "$o/verdicts"; : > "$o/pages"
eq=0; df=0; er=0; total=0; ndiff=0
while read -r k p; do
  total=$((total + 1))
  bad=""
  if [ ! -f "$o/src/$k.puml" ]; then
    bad="a+b"
  else
    for s in a b; do
      rc=$(batch_rc "$s" "$k")
      if { [ "$rc" != 0 ] && [ "$rc" != 200 ]; } || [ -z "$(pages_of "$o/$s" "$k")" ]; then
        bad=${bad:+$bad+}$s
      fi
    done
  fi
  if [ -n "$bad" ]; then
    echo "$p ERR $bad" >> "$o/verdicts"; er=$((er + 1))
    for s in a b; do for f in $(pages_of "$o/$s" "$k"); do keep "$f"; done; done
    mkdir -p "$o/keep/src"; cp "$o/src/$k.puml" "$o/keep/src/" 2> /dev/null
    continue
  fi
  pa=$(pages_of "$o/a" "$k"); pb=$(pages_of "$o/b" "$k")
  v=EQ; mk=""
  for f in $(printf '%s\n%s\n' "$pa" "$pb" | sort -u); do
    n=${f%.svg}; n=${n#$k}
    if [ -z "$n" ]; then lab=p0; else lab=p$((10#${n#_})); fi
    ta=-; tb=-
    if [ -f "$o/a/$f" ]; then ta=$(dtype "$o/a/$f"); fi
    if [ -f "$o/b/$f" ]; then tb=$(dtype "$o/b/$f"); fi
    if [ ! -f "$o/b/$f" ]; then pv=ONLY-A
    elif [ ! -f "$o/a/$f" ]; then pv=ONLY-B
    elif cmp -s <(strip "$o/a/$f") <(strip "$o/b/$f"); then
      pv=SAME
      if ! cmp -s <(strip_raw "$o/a/$f") <(strip_raw "$o/b/$f"); then mk=masked:timestamp; fi
    else
      pv=DIFF
      if [ "$ndiff" -lt "$cap" ]; then
        diff -u <(strip "$o/a/$f" | sed "s/></>\n</g") <(strip "$o/b/$f" | sed "s/></>\n</g") > "$o/diff/${f%.svg}.diff"; ndiff=$((ndiff + 1))
      fi
    fi
    if [ "$pv" != SAME ]; then v=DIFF; fi
    if [ "$pv" != SAME ]; then keep "$f"; fi
    echo "$p $lab $pv $ta $tb" >> "$o/pages"
  done
  echo "$p $v${mk:+ $mk}" >> "$o/verdicts"
  if [ "$v" = EQ ]; then eq=$((eq + 1)); else df=$((df + 1)); fi
done < "$o/map"
echo "EQ $eq DIFF $df ERR $er total $total" > "$o/counts"
if [ "$er" -gt 0 ]; then exit 1; fi
exit 0
