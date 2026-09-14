#!/usr/bin/env bash
# Phase 1 of #532's runner: enough of the loop to produce the
# affine-survivor rate honestly, and nothing else.
#
# Usage:  mutation/run.sh <worktree> <sites-file> <out-dir> [full-run-budget]
#
# The sites file is `path:line:OPERATOR:token`, as `mutation/sites.awk`
# emits it.  Feed it a SAMPLE; the rate does not need the population.
#
# ## Which way this fails
#
# Every guard refuses rather than warning, and all of them fail CLOSED.
# The reason is in `docs/design/0005` §7: the failure modes of this loop
# -- an unrestored tree, a shared compiler cache, an edit that did not
# land -- all push the survivors file in the FLATTERING direction, and a
# survivors file is read as a to-do list.  There is no downstream signal
# for a survivors file that is too short.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"
. "$here/affine.sh"

W="${1:?worktree}"; SITES="${2:?sites file}"; OUT="${3:?out dir}"; FULL_BUDGET="${4:-3}"
mkdir -p "$OUT"

# The runner owns its own entry files: written here, removed on the way
# out, and gitignored so no check compiles them and `just check` has
# nothing untracked to refuse on.
for _s in backend ui; do printf %s\\n 'require "./**"' > "$W/$_s/spec/__mut_entry.cr"; done

mut_require_private_cache || exit $?
mut_assert_clean "$W" "before the baseline" || exit $?


spec_run() {                       # spec_run <shard> <target> <junit-dir>
  local shard="$1" target="$2" jdir="$3" flake="$W"
  [ "$shard" = ui ] && flake="$W#ui"
  rm -rf "$jdir"; mkdir -p "$jdir"
  # `--junit_output` is given an explicit FILE path, never the directory.
  # Measured 2026-09-14, crystal 1.19.1, same command three ways:
  #   dir does not exist      -> writes <dir>/output.xml
  #   dir already exists      -> writes NOTHING, exit 0, spec runs normally
  #   explicit <dir>/file.xml -> writes it, whether or not <dir> exists
  # The middle one is this harness's shape, and it is silent: the suite
  # runs, prints its examples, exits 0, and leaves no XML -- which an
  # oracle reading `new failures vs baseline` cannot tell from green.
  if [ -n "$target" ]; then
    ( cd "$W/$shard" && nix develop "$flake" -c crystal spec --no-color --junit_output "$jdir/output.xml" "$target" ) \
      > "$jdir/stdout.log" 2>&1
  else
    ( cd "$W/$shard" && nix develop "$flake" -c crystal spec --no-color --junit_output "$jdir/output.xml" ) \
      > "$jdir/stdout.log" 2>&1
  fi
  echo $?
}
identities() { cat "$1"/*.xml 2>/dev/null | awk -f "$here/junit.awk" | sort -u; }

# How many testcases a run actually recorded.
#
# **This is the difference between a green run and a run that did not
# happen**, and nothing else in the loop can tell them apart: `identities`
# returns empty for both, and empty means "nothing failed". A baseline
# taken from a run that never executed makes every later mutant compare
# against an empty set, so every mutant reads as KILLED -- flattering,
# silent, and the survivors file comes back short.
#
# Found by this runner's own smoke test, which reported
# `baseline backend: exit 0, 0 non-passing` over an empty log.
cases() { cat "$1"/*.xml 2>/dev/null | grep -o '<testcase' | grep -c . ; }

mut_assert_ran() {
  local jdir="$1" what="$2" floor="$3" n
  n="$(cases "$jdir")"
  if [ "${n:-0}" -lt "$floor" ]; then
    echo "mutation: REFUSING -- $what recorded ${n:-0} testcase(s), fewer than" \
         "the $floor this run must see. An empty or missing JUnit file reads" \
         "as 'nothing failed', which is the same answer a green run gives." >&2
    [ -s "$jdir/stdout.log" ] && tail -5 "$jdir/stdout.log" >&2
    return 5
  fi
  return 0
}
# --- affine preconditions, counted up front rather than met per mutant -
#
# **Affine-first assumes every spec file runs standalone, and in this
# project some do not.** `serve_spec.cr` uses `with_file_size_limit`,
# which is defined in `database_spec.cr:49`; under `crystal spec` the
# whole directory compiles together so it resolves, and compiled ALONE
# -- which is what the affine step does -- it does not exist.
#
# A PRECONDITION and not a fallback, for the same reason `NO-AFFINE` is
# its own verdict: a fallback makes those mutants quietly pay the full
# suite and the floor moves with nothing saying why. This prints the
# count and the names.
#
# Measured 2026-09-14 over the 23 affine targets of one 40-mutant
# sample: 22 compile standalone, 1 does not, and that one carries 313 of
# 4,523 mutants -- 6.9% of the population, 25.4 h of full-suite time.
# The distribution is what matters, not the file count.
declare -A AFFINE_USABLE
affine_precheck() {
  local spec shard flake rel rc bad=0 good=0
  while read -r spec; do
    [ -n "$spec" ] || continue
    case "$spec" in backend/*) shard=backend; flake="$W" ;; *) shard=ui; flake="$W#ui" ;; esac
    rel="${spec#$shard/}"
    ( cd "$W/$shard" && nix develop "$flake" -c crystal build --no-codegen "$rel" ) \
      > "$OUT/precheck-$(echo "$spec" | tr / _).log" 2>&1
    rc=$?
    if [ $rc -eq 0 ]; then AFFINE_USABLE["$spec"]=1; good=$((good+1))
    else
      AFFINE_USABLE["$spec"]=0; bad=$((bad+1))
      printf 'affine UNUSABLE: %s -- %s\n' "$spec" \
        "$(grep -m1 '^Error:' "$OUT/precheck-$(echo "$spec" | tr / _).log")"
    fi
  done < "$1"
  printf 'affine targets: %s usable, %s unusable\n' "$good" "$bad"
}

# The distinct affine targets this sites file will ask for.  Called HERE
# and not earlier: bash executes definitions as it reads them, so a call
# above `affine_precheck() {` is a `command not found` that `set -uo`
# does not stop -- leaving AFFINE_USABLE empty and every target reading
# UNUSABLE.  Plausible, wrong, and in the floor-inflating direction.
while IFS=: read -r _f _l _o _t; do mut_affine_for "$W" "$_f" || true; done < "$SITES" | sort -u > "$OUT/affine-targets.txt"
affine_precheck "$OUT/affine-targets.txt"
[ "${#AFFINE_USABLE[@]}" -gt 0 ] || { echo "mutation: REFUSING -- the affine precheck resolved no targets at all, so every mutant would read AFFINE-UNUSABLE." >&2; exit 6; }

# --- baselines -------------------------------------------------------
# Identities, never counts.  The local `ui` suite is red by construction
# (`help_text_spec.cr:23` wants a file only the nix buildPhase writes),
# so a count-based oracle reports every ui mutant killed, including one
# that killed nothing.
for shard in backend ui; do
  rc=$(spec_run "$shard" "" "$OUT/baseline-$shard")
  mut_assert_ran "$OUT/baseline-$shard" "the $shard baseline" 100 || exit $?
  identities "$OUT/baseline-$shard" > "$OUT/baseline-$shard.ids"
  printf 'baseline %s: exit %s, %s non-passing example(s)\n' \
    "$shard" "$rc" "$(grep -c . "$OUT/baseline-$shard.ids")"
done
mut_assert_clean "$W" "after the baseline" || exit $?

# Restore on ANY exit from here on, not only on the loop's own path.
#
# The design's decision is `restore unconditionally`, and the first
# implementation did not honour it: every in-loop guard is
# `... || exit $?`, which leaves the mutation on disk -- the exact
# state section 7 is built around, produced by the guards written to
# prevent it.  Measured: a refusal on mutant 2 left
# `serve/blobs.cr` carrying `if stop > first` for `if stop >= first`
# until somebody looked.
#
# A trap rather than a restore before each exit, because the next
# guard added would have to remember, and this one did not.
trap 'git -C "$W" checkout -- . 2>/dev/null || true; rm -f "$W"/backend/spec/__mut_entry.cr "$W"/ui/spec/__mut_entry.cr' EXIT

printf 'n\tfile\tline\top\ttoken\tlanded\taffine\tbuild\tverdict\tkillers\tsecs\n' > "$OUT/results.tsv"
n=0; full_left="$FULL_BUDGET"
while IFS=: read -r f ln op tok; do
  n=$((n+1))
  case "$f" in backend/*) shard=backend ;; *) shard=ui ;; esac
  affine="$(mut_affine_for "$W" "$f" || true)"
  affine_rel="${affine#$shard/}"

  awk -v OP="$op" -v TOK="$tok" -v LN="$ln" -f "$here/mutate.awk" "$W/$f" \
    > "$OUT/.mut" 2>"$OUT/.muterr"
  mv "$OUT/.mut" "$W/$f"
  landed="$(mut_assert_landed "$W" "$f" "$op" "$OUT/.muterr")"

  verdict=""; killers=""; build=""; start=$(date +%s)
  if [ "$landed" != "yes" ]; then
    verdict=NOT-APPLIED
  else
    # Build separated from run ON PURPOSE: a stillborn is the compiler's
    # own non-zero exit with its own message, which is a positive test.
    # Keying it on a missing JUnit file cannot separate "the compiler
    # refused" from "the binary crashed before writing anything".
    flake="$W"; [ "$shard" = ui ] && flake="$W#ui"
    ( cd "$W/$shard" && nix develop "$flake" -c crystal build --no-codegen spec/__mut_entry.cr ) \
      > "$OUT/build-$n.log" 2>&1
    build=$?
    if [ "$build" -ne 0 ]; then
      verdict=STILLBORN
    elif [ -z "$affine" ]; then
      verdict=NO-AFFINE            # no mapping; pays the full suite -- a FLOOR term
    elif [ "${AFFINE_USABLE[$affine]:-0}" != "1" ]; then
      verdict=AFFINE-UNUSABLE      # mapping exists, file will not compile alone -- also a FLOOR term
    else
      rc=$(spec_run "$shard" "$affine_rel" "$OUT/affine-$n")
      mut_assert_ran "$OUT/affine-$n" "mutant $n's affine run ($affine_rel)" 1 || exit $?
      killers="$(comm -13 "$OUT/baseline-$shard.ids" <(identities "$OUT/affine-$n") | tr '\n' ';')"
      if [ -n "$killers" ]; then verdict=KILLED-BY-AFFINE
      else
        verdict=AFFINE-SURVIVOR
        if [ "$full_left" -gt 0 ]; then
          full_left=$((full_left-1))
          rc=$(spec_run "$shard" "" "$OUT/full-$n")
          mut_assert_ran "$OUT/full-$n" "mutant $n's full-suite run" 100 || exit $?
          killers="$(comm -13 "$OUT/baseline-$shard.ids" <(identities "$OUT/full-$n") | tr '\n' ';')"
          [ -n "$killers" ] && verdict=KILLED-BY-SUITE || verdict=SURVIVED
        fi
      fi
    fi
  fi
  secs=$(( $(date +%s) - start ))
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$n" "$f" "$ln" "$op" "$tok" "$landed" "${affine:-none}" "${build:--}" "$verdict" "$killers" "$secs" \
    >> "$OUT/results.tsv"

  mut_reap_or_refuse "$W" || exit $?
  mut_restore "$W"
  mut_assert_clean "$W" "after restoring mutant $n" || exit $?
done < "$SITES"
echo "mutation: $n mutants, results in $OUT/results.tsv"
