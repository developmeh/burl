#!/usr/bin/env bash
# judge.sh LIST OUTDIR OLD NEW: burl-ff's page judge, OLD against NEW shard
# binaries, each page against PlantUML 1.2026.8.
#
# LIST holds one source path per line (anything after a space is ignored).
# Each source is copied as nNNNNN.puml and rendered in file mode by the
# 1.2026.8 jar (batches of 150, each JVM through ~/.claude/burl-heavyslot.sh),
# then by OLD and NEW. Every oracle page is passed through oracle_frames.py
# and compared with svgcmp (no de-duplication) against each shard's page.
#
# OUTDIR/verdicts gets "path page old new". Per shard, a verdict is:
#   EQ, DIFF  svgcmp's verdict on that page (svgcmp exited 0);
#   ERR       no verdict could be had: svgcmp exited non-zero or printed
#             neither EQ nor DIFF, oracle_frames.py failed or wrote no .fr,
#             the oracle's page is empty, the shard's exit status was not
#             recorded, or the source could not be copied. Any ERR fails the
#             run (exit 1), and so does reading fewer sources than LIST has
#             lines;
#   REF       that shard refused the source: exit 200 and its refusal
#             picture written (any other nonzero exit is ERR);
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
# Needs: PLANTUML_JAR (the 1.2026.8 jar, sha256 5e1ecfa8...c462), JAVA (the
# lock's `jre`, the oracle's own JVM: openjdk-21.0.12+8 at this writing; a
# different build sorts the composite differently, and the check below
# stops on it), PYTHON (python3), and svgcmp built from svgcmp.cr beside
# this script (SVGCMP, default ./svgcmp next to it). svgcmp exits 0 with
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
: "${PLANTUML_JAR:?the 1.2026.8 jar}" "${JAVA:?the lock's jre java, the oracle's own}" "${PYTHON:?python3}"
cmp=${SVGCMP:-$here/svgcmp}
[ -x "$cmp" ] || { echo "judge.sh: no svgcmp at $cmp" >&2; exit 1; }
[ -r "$list" ] || { echo "judge.sh: cannot read $list" >&2; exit 1; }
rm -rf "$o" && mkdir -p "$o/src" "$o/8" "$o/a" "$o/b" "$o/home/.java/.userPrefs" || { echo "judge.sh: cannot make $o" >&2; exit 1; }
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
fi
: > "$o/map" || exit 1
i=0
# `|| [ -n "$p" ]`: a list with no final newline kept its last source out
# of the loop, and the run passed on the rest (burl-ff's judgehard pass,
# 2026-10-16; the count is checked against the list below).
while read -r p _ || [ -n "$p" ]; do
  i=$((i + 1)); k=$(printf 'n%05d' $i)
  # A source that cannot be copied is recorded, and judged ERR below.
  cp "$p" "$o/src/$k.puml" || echo "judge.sh: cannot copy $p" >&2
  echo "$k $p" >> "$o/map"
done < "$list"
[ -s "$o/map" ] || { echo "judge.sh: $list lists no sources" >&2; exit 1; }
want=$(grep -c '' "$list"); got=$(wc -l < "$o/map")
[ "$got" -eq "$want" ] || { echo "judge.sh: read $got of the $want lines of $list" >&2; exit 1; }
if ls "$o"/src/*.puml > /dev/null 2>&1; then
  ls "$o"/src/*.puml | split -l 150 - "$o/batch." || { echo "judge.sh: split failed" >&2; exit 1; }
fi
pids=() names=()
for b in "$o"/batch.*; do
  [ -f "$b" ] || continue
  HOME=$o/home LANG=C.UTF-8 ~/.claude/burl-heavyslot.sh "$JAVA" -jar "$PLANTUML_JAR" -tsvg -o "$o/8" $(cat "$b") > /dev/null 2>&1 &
  pids+=($!) names+=("$(basename "$b")")
done
: > "$o/oracle.rc"
for j in "${!pids[@]}"; do
  wait "${pids[$j]}"; echo "batch ${names[$j]} rc $?" >> "$o/oracle.rc"
done
for f in "$o"/src/*.puml; do
  [ -f "$f" ] || continue
  k=$(basename "$f" .puml)
  "$old" -tsvg -o "$o/a" "$f" > /dev/null 2>&1; echo $? > "$o/a/$k.rc"
  "$new" -tsvg -o "$o/b" "$f" > /dev/null 2>&1; echo $? > "$o/b/$k.rc"
done

# A shard that exited $3 on source $2, on side $1: REF only when it refused
# the way the shard refuses, exit 200 with its refusal picture written as
# the source's page; anything else (126/127 for a binary that cannot run
# or is missing, a crash, a refusal with no picture) is ERR. A broken shard
# must never read as "it refused everything", which would report 0
# drawn-wrong pages (burl-3a, 2026-10-15: a mistyped OLD path read REF on
# every page).
refusal() {
  if [ "$3" = 200 ] && grep -q "refused this diagram" "$o/$1/$2.svg" 2> /dev/null; then echo REF; else echo ERR; fi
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
while read -r k p; do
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
      rc=$(cat "$o/$s/$k.rc" 2> /dev/null)
      if [ -z "$rc" ]; then v=ERR
      elif [ "$rc" != 0 ]; then v=$(refusal "$s" "$k" "$rc")
      # A shard that exits 0 draws its first page: without p0 it drew
      # nothing it was asked for, and NOPAGE on every page let a mis-wired
      # binary read clean (burl-ff's judgehard re-check, judgehard2). NOPAGE
      # stays for a later page the oracle drew and the shard did not.
      elif [ ! -f "$o/$s/$sv" ] && [ "$sv" = "$k.svg" ]; then v=ERR
      elif [ ! -f "$o/$s/$sv" ]; then v=NOPAGE
      elif [ "$frc" != 0 ] || [ ! -f "$o/8/$sv.fr" ]; then v=ERR
      else
        out=$("$cmp" "$o/$s/$sv" "$o/8/$sv.fr" 2> /dev/null); crc=$?
        v=${out%%[ $'\n']*}
        if [ "$crc" != 0 ] || { [ "$v" != EQ ] && [ "$v" != DIFF ]; }; then v=ERR; fi
      fi
      vs="$vs $v"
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
      elif [ "$rc" != 0 ]; then v=$(refusal "$s" "$k" "$rc")
      elif [ -f "$o/$s/$sv" ]; then v=EXTRA
      else v=-
      fi
      vs="$vs $v"
    done
    echo "$p $(label "$sv" "$k")$vs" >> "$o/verdicts"
  done
done < "$o/map"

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
