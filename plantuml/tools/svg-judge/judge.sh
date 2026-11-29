#!/usr/bin/env bash
# judge.sh LIST OUTDIR OLD NEW: burl-ff's page judge, OLD against NEW shard
# binaries, each page against the PlantUML picture jar (the target
# `../../picture-oracle.pin` names, unless ORACLE_VERSION names another).
#
# LIST holds one source path per line (anything after a space is ignored).
# Each source is copied as nNNNNN.puml and rendered in file mode by the
# picture jar (batches of 150, each JVM through ~/.claude/burl-heavyslot.sh),
# then by OLD and NEW. Every oracle page is passed through oracle_frames.py
# and compared with svgcmp (no de-duplication) against each shard's page.
# A source naming its diagram (`@startuml my-diagram`) is given to the jar
# with the name taken off, as the jar would otherwise write its page under
# that name; the shards get the source as written.
#
# OUTDIR/verdicts gets "path page old new". Per shard, a verdict is:
#   EQ, DIFF  svgcmp's verdict on that page (svgcmp exited 0);
#   ERR       no verdict could be had: svgcmp exited non-zero or printed
#             neither EQ nor DIFF, oracle_frames.py failed or wrote no .fr,
#             the oracle's page is empty, the shard's exit status was not
#             recorded, or the source could not be copied. Any ERR fails the
#             run (exit 1), and so does reading fewer sources than LIST has
#             lines;
#   REF       that shard refused this page: the source exited 200 and the
#             page is its refusal picture, or the page is missing and p0 is
#             (any other nonzero exit is ERR). Judged page by page, so a
#             source whose blocks mix drawn and refused gets svgcmp's verdict
#             on each drawn page (plan 318, lane-puml-judgepage);
#   DIFF      also when the shard drew a page the jar rejected (the jar's
#             error picture, a page whose `<svg>` root names no
#             data-diagram-type);
#   NOPAGE    the oracle drew this page, past p0, and the shard did not (a
#             shard that exits 0 without its p0 page is ERR on it);
#   EXTRA     the shard drew this page and the oracle did not;
#   -         neither the oracle nor this shard drew this page (only on a
#             line where the other shard is EXTRA).
# The oracle writes a page for every source, its error picture included (a
# batch holding a source it rejects exits 200 and writes them all). So a
# source with no oracle page, or one whose batch exited with neither 0 nor
# 200, is "path - ERR ERR": the instrument failed there, and the source has
# no verdict. Any such source fails the run (exit 1, after the verdicts are
# written). Until 2026-10-16 a source with no oracle page read O-REF, and a
# partly dead batch passed (burl-ff's CR-4 pass). Pages are p0 for
# nNNNNN.svg and pN for nNNNNN_00N.svg.
#
# OUTDIR/oracle.rc gets one "batch <name> rc <status>" line per oracle JVM
# batch, and one "nopage <nNNNNN> <path> batch <name> rc <status>" or
# "badbatch <nNNNNN> <path> batch <name> rc <status>" line per such source.
#
# Needs: PLANTUML_JAR (the jar of the version ORACLE_VERSION names, and
# unset, of the pinned target; a real run checks the jar says that version
# before any page, since the jar's error picture is told by it), JAVA (the
# lock's `jre`, the oracle's own JVM: openjdk-21.0.12+8 at this writing; a
# different build sorts the composite differently, and the check below
# stops on it), PYTHON (python3), and SVGCMP, svgcmp built from this tree's
# svgcmp.cr (`nix build .#plantuml-svgcmp`). There is no default: a binary
# found beside this script could be any old build, and a stale comparer's
# verdicts read as the current one's (lane-pumlcmp, at burl-coordinator's
# request, after a pinned pre-a03e71bd svgcmp hid two font DIFFs). svgcmp exits 0 with
# EQ/DIFF, 2 on usage, 3 with "ERR ...".
#
# The jar measures every glyph Noto Sans lacks in the next face of Java's
# composite font, so it runs under the oracle's own fonts and locale:
# FONTCONFIG_FILE is the flake's `plantuml-oracle-fonts` (ORACLE_FONTS
# overrides it), user.home is OUTDIR/home, and the locale is C.UTF-8, as the
# oracle wrappers pin it. A JVM keeps its fontconfig answer under user.home,
# not $HOME, and reuses it whatever FONTCONFIG_FILE says, so the person's own
# home would hand every run whatever composite another session cached last;
# and a Korean, Japanese or Chinese LANG, LC_CTYPE or LC_ALL puts Noto Sans
# CJK ahead of Noto Sans, so even Latin moves (plan 318, note 1183). Before
# any page, JAVA's composite under that same environment is compared with
# spec/fixtures/oracle-composite.txt, the sandbox's, and the run stops on any
# difference. JUDGE_COMPOSITE=skip turns that off for the self-tests, whose
# `java` is a stub.
set -u
[ $# = 4 ] || { echo "usage: judge.sh LIST OUTDIR OLD NEW" >&2; exit 2; }
list=$1; o=$2; old=$3; new=$4
# The jar reads `-o DIR` against each source's own directory, so a relative
# OUTDIR sent every oracle page somewhere else, and every source read O-REF
# as though the oracle had drawn nothing (burl-44, 2026-10-16: 295 of 295).
# OUTDIR is made absolute, and so is a binary given by a path.
abs() { case $1 in /*) echo "$1" ;; */*) echo "$PWD/$1" ;; *) echo "$1" ;; esac; }
case $o in /*) ;; *) o=$PWD/$o ;; esac
old=$(abs "$old"); new=$(abs "$new")
here=$(cd "$(dirname "$0")" && pwd) || exit 1
# Unset, the target: the version `picture-oracle.pin` names.
oracle_version=${ORACLE_VERSION:-}
if [ -z "$oracle_version" ]; then
  read -r oracle_version _ < "$here/../../picture-oracle.pin" || { echo "judge.sh: cannot read $here/../../picture-oracle.pin" >&2; exit 1; }
fi
: "${PLANTUML_JAR:?the $oracle_version jar}" "${JAVA:?the lock's jre java, the oracle's own}" "${PYTHON:?python3}"
: "${SVGCMP:?svgcmp built from this tree (nix build .#plantuml-svgcmp); judge.sh has no default}"
cmp=$SVGCMP
[ -x "$cmp" ] || { echo "judge.sh: no svgcmp at $cmp" >&2; exit 1; }
[ -r "$list" ] || { echo "judge.sh: cannot read $list" >&2; exit 1; }
rm -rf "$o" && mkdir -p "$o/src" "$o/osrc" "$o/8" "$o/a" "$o/b" "$o/home/.java/.userPrefs" || { echo "judge.sh: cannot make $o" >&2; exit 1; }
if [ -z "${ORACLE_FONTS:-}" ]; then
  ORACLE_FONTS=$(nix build --no-link --print-out-paths "$here/../../..#plantuml-oracle-fonts") || { echo "judge.sh: cannot build the oracle's fonts" >&2; exit 1; }
fi
export FONTCONFIG_FILE=$ORACLE_FONTS
# Through the environment, so JAVA's arguments stay `-jar JAR ...`. The
# other two option variables are cleared first: `_JAVA_OPTIONS` outranks
# this one and could set user.home or user.language back.
unset _JAVA_OPTIONS JDK_JAVA_OPTIONS
export JAVA_TOOL_OPTIONS="-Duser.home=$o/home"
# For the composite check and every batch alike, so the check sees the
# environment the pages are drawn in.
unset LC_ALL LC_CTYPE
export LANG=C.UTF-8
if [ "${JUDGE_COMPOSITE:-}" != skip ]; then
  composite_want=$here/../../spec/fixtures/oracle-composite.txt
  HOME=$o/home ~/.claude/burl-heavyslot.sh "$JAVA" --add-exports java.desktop/sun.font=ALL-UNNAMED -Djava.awt.headless=true \
    "$here/../oracle-composite/Composite.java" > "$o/composite.txt" 2> "$o/composite.err"
  if ! diff -u "$composite_want" "$o/composite.txt" > "$o/composite.diff"; then
    echo "judge.sh: this JVM's composite font is not the oracle's; every glyph Noto Sans lacks would be measured wrong:" >&2
    cat "$o/composite.diff" "$o/composite.err" >&2
    exit 1
  fi
  # The jar must be the version ORACLE_VERSION names: jar_refused tells
  # the jar's error picture by that version's `<?plantuml ...?>`, so under
  # any other jar every error picture would read as a drawn page.
  jar_version=$(HOME=$o/home ~/.claude/burl-heavyslot.sh "$JAVA" -jar "$PLANTUML_JAR" -version 2>&1 | grep -m1 "^PlantUML version")
  case $jar_version in
    "PlantUML version $oracle_version "*) ;;
    *) echo "judge.sh: PLANTUML_JAR says \"$jar_version\", not $oracle_version (ORACLE_VERSION)" >&2; exit 1 ;;
  esac
fi
# The jar needs GRAPHVIZ_DOT, the oracle wrappers' graphviz. With none it
# lays a description, C4 or state page out with Smetana, exits 0 and names
# no error, so every such page would be judged against a picture the oracle
# never draws (burl-pumlstate, 2026-11-16). Outside the composite block:
# JUDGE_COMPOSITE=skip still runs the jar on every batch below, so it must
# not turn this off. The self-tests, whose `java` is a stub, set any
# executable. The pinned one is the flake's graphviz:
# `nix build --no-link --print-out-paths nixpkgs#graphviz` follows the
# registry, not the lock, so read it off the wrapper instead:
# `grep GRAPHVIZ_DOT "$(plantuml/oracle.sh picture-which)"`.
[ -n "${GRAPHVIZ_DOT:-}" ] && [ -x "$GRAPHVIZ_DOT" ] || {
  echo "judge.sh: GRAPHVIZ_DOT is not set to an executable dot; without it the jar silently lays out with Smetana. The oracle's is the flake's pinned graphviz: grep GRAPHVIZ_DOT \"\$(plantuml/oracle.sh picture-which)\"" >&2
  exit 1
}
# Executable is not enough: a host's dot of another version lays pages out
# differently, and every dot-laid page would read DIFF with nothing to say
# why (burl-support S2, plan 1354's backlog). So the dot must say it is the
# pinned graphviz's version, as `dot -V` prints it. Its version, not its
# path, so a logging shim in front of the pinned dot still runs; the line
# naming the version is read, not the first line, so a shim that logs a
# line of its own first runs too. It cannot see a shim that forwards -V to
# the pinned dot and lays out with another (by design). A lock
# bump that moves graphviz makes every run refuse here, plantuml-judge
# included, until ORACLE_DOT_VERSION's default follows it. The version line
# is also written to OUTDIR/dot and stderr, so a run's output names its dot.
dot_version=${ORACLE_DOT_VERSION:-15.1.0}
dot_said=$("$GRAPHVIZ_DOT" -V 2>&1 | grep -m1 "graphviz version")
case $dot_said in
  "dot - graphviz version $dot_version "*) ;;
  *) echo "judge.sh: GRAPHVIZ_DOT=$GRAPHVIZ_DOT says \"$dot_said\", not graphviz $dot_version, the oracle's pinned dot (ORACLE_DOT_VERSION). Use the flake's: grep GRAPHVIZ_DOT \"\$(plantuml/oracle.sh picture-which)\"" >&2
     exit 1 ;;
esac
printf '%s %s\n' "$GRAPHVIZ_DOT" "$dot_said" > "$o/dot"
echo "judge.sh: dot $GRAPHVIZ_DOT: $dot_said" >&2
: > "$o/map" || exit 1
i=0
# `|| [ -n "$p" ]`: a list with no final newline kept its last source out
# of the loop, and the run passed on the rest (burl-ff's judgehard pass,
# 2026-10-16; the count is checked against the list below).
while read -r p _ || [ -n "$p" ]; do
  i=$((i + 1)); k=$(printf 'n%05d' $i)
  # A source that cannot be copied is recorded, and judged ERR below.
  cp "$p" "$o/src/$k.puml" || echo "judge.sh: cannot copy $p" >&2
  # The jar names a page for its block's name, `@startuml my-diagram` giving
  # my-diagram.svg, not nNNNNN.svg: every named source read ERR (the oracle
  # "failed"), and two sources sharing a name wrote one file between them.
  # The oracle is given a copy with each name taken off its `@startuml` line,
  # so it names pages as it does an unnamed source (stem.svg, stem_001.svg
  # ...), as the shard does. Measured against the jar on the seven pop25013
  # sources that name their diagram: the stripped page is byte for byte the
  # named one's. The shard is given the source as written.
  if [ -f "$o/src/$k.puml" ]; then
    sed -E 's/^(@startuml)[ \t]+[^\r]*/\1/I' "$p" > "$o/osrc/$k.puml" || echo "judge.sh: cannot copy $p" >&2
  fi
  echo "$k $p" >> "$o/map"
done < "$list"
[ -s "$o/map" ] || { echo "judge.sh: $list lists no sources" >&2; exit 1; }
want=$(grep -c '' "$list"); got=$(wc -l < "$o/map")
[ "$got" -eq "$want" ] || { echo "judge.sh: read $got of the $want lines of $list" >&2; exit 1; }
if ls "$o"/osrc/*.puml > /dev/null 2>&1; then
  ls "$o"/osrc/*.puml | split -l 150 - "$o/batch." || { echo "judge.sh: split failed" >&2; exit 1; }
fi
pids=() names=()
for b in "$o"/batch.*; do
  [ -f "$b" ] || continue
  HOME=$o/home LANG=C.UTF-8 ~/.claude/burl-heavyslot.sh "$JAVA" -jar "$PLANTUML_JAR" -tsvg -o "$o/8" $(cat "$b") > /dev/null 2>&1 &
  pids+=($!) names+=("$(basename "$b")")
done
# The judge says how far it has got on stderr: once per oracle batch, and
# every 100 sources and at the last in each per-source stage. A full
# corpus takes over an hour and otherwise prints nothing until it ends, so
# slow could not be told from hung (plan 281, BOXGONE), and the router's
# stall watchdog ends a run whose log is silent for 20 min.
total_src=$(wc -l < "$o/map")
progress() { # done what
  [ "$1" -gt 0 ] || return 0
  [ $(($1 % 100)) = 0 ] || [ "$1" = "$total_src" ] || return 0
  echo "judge.sh: $2 $1 of $total_src sources" >&2
}
: > "$o/oracle.rc"
for j in "${!pids[@]}"; do
  wait "${pids[$j]}"; brc=$?
  echo "batch ${names[$j]} rc $brc" >> "$o/oracle.rc"
  echo "judge.sh: oracle batch $((j + 1)) of ${#pids[@]} done, rc $brc" >&2
done
ran=0
for f in "$o"/src/*.puml; do
  [ -f "$f" ] || continue
  k=$(basename "$f" .puml)
  "$old" -tsvg -o "$o/a" "$f" > /dev/null 2>&1; echo $? > "$o/a/$k.rc"
  "$new" -tsvg -o "$o/b" "$f" > /dev/null 2>&1; echo $? > "$o/b/$k.rc"
  ran=$((ran + 1)); progress "$ran" "the shards ran on"
done

# A shard that exited $3 on source $2, on side $1: REF only when it refused
# the way the shard refuses, exit 200 with its refusal picture written as
# the source's page; anything else (126/127 for a binary that cannot run
# or is missing, a crash, a refusal with no picture) is ERR. A broken shard
# must never read as "it refused everything", which would report 0
# drawn-wrong pages (burl-3a, 2026-10-15: a mistyped OLD path read REF on
# every page).
refusal() {
  if [ "$3" = 200 ] && refused_page "$o/$1/$2.svg"; then echo REF; else echo ERR; fi
}

# The pictures are told apart by their `<svg>` root, never by their text: a
# drawn page can carry any sentence in a label (burl-support's break pass on
# lane-puml-judgepage: `A -> B : refused this diagram` read REF and was never
# compared). The first `<svg` tag is the root, as text writes `<` as `&lt;`.
svg_root() { grep -o -m1 '<svg[^>]*>' "$1" 2> /dev/null | head -1; }
# Whether file $1 is a shard's refusal picture: svg.cr writes
# data-diagram-type="REFUSED" on that picture's root and on no other page.
refused_page() { case $(svg_root "$1") in *' data-diagram-type="REFUSED"'*) return 0 ;; esac; return 1; }
# Whether oracle page $1 is the jar's error picture: a page of the judged
# version (its `<?plantuml VERSION?>`) whose root has no data-diagram-type. Every drawn
# page of the jar's names its type there, and its error, welcome and crash
# pictures name none (pop25013: 22,197 typed pages, all drawn, and 3,486
# untyped, all error pictures). The jar draws one per block it rejects and
# the blocks around it as usual. Not its `<image>` and version footer: a
# drawn page with `<img:...>` and that text in a label has both.
jar_refused() {
  case $(svg_root "$1") in '' | *' data-diagram-type='*) return 1 ;; esac
  grep -qF "<?plantuml $oracle_version?>" "$1"
}

# Whether shard $1 exited 200 on source $2 with no refusal picture among
# its pages. The shard exits 200 because it refused a block, and writes
# that block's refusal picture; a 200 with drawn pages only is a shard
# wired or broken some other way, and every page of it is ERR, as the
# source's status made it before pages were judged one by one (burl-
# support's F4/F5 on lane-puml-judgepage: those pages read EQ).
bare200() {
  local sv
  [ "$(cat "$o/$1/$2.rc" 2> /dev/null)" = 200 ] || return 1
  for sv in $(pages_of "$o/$1" "$2"); do refused_page "$o/$1/$sv" && return 1; done
  return 0
}

# Shard $1's verdict on page $3 of source $2, given its exit status $4, for
# a page the oracle drew, judged page by page: a source whose blocks mix
# drawn and refused writes a page for each, and exits 200 (lane-puml-
# judgepage, plan 318; c0881 read `p0 ERR ERR`, `p1 ERR ERR` when the
# source's exit status and p0's file judged every page). A page of its
# own:
# - an exit 200 with no refusal picture among its pages is ERR (bare200);
# - the shard's refusal picture is REF when the source exited 200, else ERR;
# - a drawn page against the jar's error picture is DIFF: the shard drew a
#   block the jar rejects;
# - any other drawn page is svgcmp's, whatever the exit status.
# A missing page is judged as before: a nonzero exit by p0's refusal, so a
# source refused whole stays REF on every page.
verdict() {
  local f=$o/$1/$3 out crc v
  # A crash or a binary that cannot run is never a verdict, page or no page.
  if [ -z "$4" ] || { [ "$4" != 0 ] && [ "$4" != 200 ]; }; then echo ERR
  elif [ "$4" = 200 ] && bare200 "$1" "$2"; then echo ERR
  elif [ -f "$f" ] && refused_page "$f"; then if [ "$4" = 200 ]; then echo REF; else echo ERR; fi
  elif [ -f "$f" ] && jar_refused "$o/8/$3"; then echo DIFF
  elif [ -f "$f" ]; then
    if [ "$frc" != 0 ] || [ ! -f "$o/8/$3.fr" ]; then echo ERR; return; fi
    out=$("$cmp" "$f" "$o/8/$3.fr" 2> /dev/null); crc=$?
    v=${out%%[ $'\n']*}
    if [ "$crc" != 0 ] || { [ "$v" != EQ ] && [ "$v" != DIFF ]; }; then v=ERR; fi
    echo "$v"
  elif [ "$4" != 0 ]; then refusal "$1" "$2" "$4"
  # A shard that exits 0 draws its first page: without p0 it drew
  # nothing it was asked for, and NOPAGE on every page let a mis-wired
  # binary read clean (burl-ff's judgehard re-check, judgehard2). NOPAGE
  # stays for a later page the oracle drew and the shard did not.
  elif [ "$3" = "$2.svg" ]; then echo ERR
  else echo NOPAGE
  fi
}

# The pages in directory $1 for source $2, one file name per line.
pages_of() { (cd "$1" && ls "$2.svg" "$2"_[0-9][0-9][0-9].svg 2> /dev/null); }
# The page label of file name $1 for source $2: p0, p1, ...
label() { local n=${1%.svg}; n=${n#$2}; if [ -z "$n" ]; then echo p0; else echo "p$((10#${n#_}))"; fi; }
# The batch that carried source $1, and its recorded status.
batch_of() {
  local bn
  bn=$(grep -l "/$1.puml\$" "$o"/batch.* 2> /dev/null | head -1)
  bn=${bn:+$(basename "$bn")}
  echo "batch ${bn:--} rc $(awk -v b="$bn" '$2 == b {print $4}' "$o/oracle.rc" | head -1)"
}

: > "$o/verdicts"
judged=0
while read -r k p; do
  # Counted here, for the source before this one, because three paths
  # below leave the loop early.
  progress "$judged" judged
  judged=$((judged + 1))
  if [ ! -f "$o/src/$k.puml" ]; then echo "$p - ERR ERR" >> "$o/verdicts"; continue; fi
  pages=$(pages_of "$o/8" "$k")
  b=$(batch_of "$k"); brc=${b##* }
  if [ "$brc" != 0 ] && [ "$brc" != 200 ]; then
    echo "$p - ERR ERR" >> "$o/verdicts"
    echo "badbatch $k $p $b" >> "$o/oracle.rc"
    continue
  fi
  if [ -z "$pages" ]; then
    echo "$p - ERR ERR" >> "$o/verdicts"
    echo "nopage $k $p $b" >> "$o/oracle.rc"
    continue
  fi
  for s in a b; do
    if bare200 "$s" "$k"; then
      echo "judge.sh: ERR shard $s exited 200 on $p with no refusal picture: 200 means it refused a block, and writes that block's picture" >&2
    fi
  done
  for sv in $pages; do
    # An empty oracle page is no picture to judge against: it read DIFF DIFF
    # (burl-ff's judgehard pass, 2026-10-16). ERR on both sides.
    if [ ! -s "$o/8/$sv" ]; then
      echo "$p $(label "$sv" "$k") ERR ERR" >> "$o/verdicts"
      echo "emptypage $k $p $sv" >> "$o/oracle.rc"
      continue
    fi
    rm -f "$o/8/$sv.fr"
    "$PYTHON" "$here/oracle_frames.py" --oracle-side "$o/8/$sv" "$o/8/$sv.fr"; frc=$?
    vs=""
    for s in a b; do
      vs="$vs $(verdict "$s" "$k" "$sv" "$(cat "$o/$s/$k.rc" 2> /dev/null)")"
    done
    echo "$p $(label "$sv" "$k")$vs" >> "$o/verdicts"
  done
  # Pages a shard drew that the oracle did not.
  extra=$( (pages_of "$o/a" "$k"; pages_of "$o/b" "$k") | sort -u)
  for sv in $extra; do
    [ -f "$o/8/$sv" ] && continue
    vs=""
    for s in a b; do
      rc=$(cat "$o/$s/$k.rc" 2> /dev/null)
      if [ -z "$rc" ]; then v=ERR
      elif [ "$rc" = 200 ] && bare200 "$s" "$k"; then v=ERR
      elif [ -f "$o/$s/$sv" ] && refused_page "$o/$s/$sv"; then
        if [ "$rc" = 200 ]; then v=REF; else v=ERR; fi
      elif [ "$rc" != 0 ] && [ "$rc" != 200 ]; then v=ERR
      elif [ -f "$o/$s/$sv" ]; then v=EXTRA
      elif [ "$rc" != 0 ]; then v=$(refusal "$s" "$k" "$rc")
      else v=-
      fi
      vs="$vs $v"
    done
    echo "$p $(label "$sv" "$k")$vs" >> "$o/verdicts"
  done
done < "$o/map"
progress "$judged" judged

# A source with no oracle page, or from a batch that died, is the
# instrument failing there (a wrong jar, a broken JVM, pages written
# elsewhere), never a result. ERR, exit 1.
n=$(wc -l < "$o/map"); bad=$(grep -c '^nopage \|^badbatch ' "$o/oracle.rc")
if [ "$bad" -gt 0 ]; then
  echo "judge.sh: ERR the oracle failed for $bad of $n sources (no page, or a batch exiting other than 0 or 200); see $o/oracle.rc" >&2
  exit 1
fi
# Any page with no verdict fails the run too: a shard that crashed, an
# svgcmp or oracle_frames.py that failed, an empty oracle page. Each was
# written ERR and the run still passed (burl-ff's judgehard pass,
# 2026-10-16).
errs=$(awk '{for (i = 3; i <= NF; i++) if ($i == "ERR") {print; break}}' "$o/verdicts" | wc -l)
if [ "$errs" -gt 0 ]; then
  echo "judge.sh: ERR $errs page(s) have no verdict on one side or both; see $o/verdicts" >&2
  exit 1
fi
