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
# Per-mutant deadline, in seconds.  Generous by default: the point is to
# bound a mutant that will NEVER finish, not to race a slow one -- and
# 0005's second cause is a contended box, where a real run is merely
# slow and scoring it `DID-NOT-FINISH` would be the wrong finding.
DEADLINE="${MUT_DEADLINE:-1800}"

# The worktree's run lock comes before anything is written, here or in
# the tree, so a second run on a busy worktree refuses having changed
# nothing (`mut_lock_worktree_or_refuse`).
DEV_ENV_DIR="$(mut_dev_env_dir "$W")" || exit 13
mut_lock_worktree_or_refuse "$DEV_ENV_DIR" "$W" || exit $?
mkdir -p "$OUT"

# --- the sites file names the tree it was generated against ----------
#
# **A sites file is a list of line numbers, and a line number is a fact
# about a tree.**  This runner takes the two as independent arguments,
# and before this check nothing compared them: a commit landing between
# generating the one and running against the other moves every site
# below its edits, silently.
#
# Measured, in the 40-mutant bracket at `122a8889`: one row named
# `smart_view.cr:748` for a site #519 had moved to 767.  It was caught
# only because the line it drifted onto was a comment -- see
# `mut_assert_landed`, which now checks the line and not only the shape.
# This refuses the whole run instead, because one drifted site means the
# file is stale and the other 4,522 are unexamined.
#
# Generate one with the stamp:
#
#     { echo "#rev $(git -C <worktree> rev-parse HEAD)"
#       grep -Hn '' <files...> | awk -f mutation/mask.awk -f mutation/sites.awk
#     } > sites.txt
#
# Refusing a file with no stamp rather than accepting it is deliberate
# and is this file's standing polarity: an unstamped sites file is one
# whose provenance nobody can check, and every failure mode of a stale
# one pushes the survivors file in the FLATTERING direction.
mut_sites_rev_or_refuse() {
  local sites="$1" w="$2" stamped head
  stamped="$(head -1 "$sites" | sed -n 's/^#rev  *//p')"
  head="$(git -C "$w" rev-parse HEAD)"
  if [ -z "$stamped" ]; then
    echo "mutation: REFUSING -- $sites carries no '#rev <sha>' first line, so" \
         "nothing can say which tree its line numbers describe.  See run.sh" \
         "for how to generate one." >&2
    return 7
  fi
  if [ "$stamped" != "$head" ]; then
    echo "mutation: REFUSING -- $sites was generated at $stamped and $w is at" \
         "$head.  Every site below a changed line has moved; regenerate the" \
         "sites file against this tree." >&2
    return 7
  fi
  return 0
}
mut_sites_rev_or_refuse "$SITES" "$W" || exit $?
# Everything downstream reads the stamped file through this one, so the
# header is stripped in exactly one place rather than in each consumer.
SITES_BODY="$OUT/sites-body.txt"
grep -v '^#' "$SITES" > "$SITES_BODY"
mut_sites_unique_or_refuse "$SITES_BODY" || exit $?

# The runner owns its own entry files: written here, removed on the way
# out, and gitignored so no check compiles them and `just check` has
# nothing untracked to refuse on. Each requires exactly the files
# `crystal spec` compiles -- see `mut_write_entry` for the two non-spec
# files that broke a `require "./**"` entry, silently.
for _s in backend ui; do mut_write_entry "$W/$_s" || exit $?; done

mut_require_private_cache || exit $?
mut_assert_clean "$W" "before the baseline" || exit $?

# Every `nix develop` below enters one of these, never the worktree's
# flake: see `mut_dev_env` for the 434 GiB that cost.
#
# **Each profile is a GC root, so it is removed before the run and on
# every exit.** Before, because a SIGKILLed run (an OOM kill) left its
# links behind; on exit, for every other way out. They live in the
# worktree's git dir, and `mut_drop_dev_envs` says why. The logs stay
# with the run's output.
mut_drop_dev_envs "$DEV_ENV_DIR"
trap 'mut_drop_dev_envs "$DEV_ENV_DIR"' EXIT
declare -A DEV_ENV
DEV_ENV[backend]="$(mut_dev_env "$W/backend" "$W" "$DEV_ENV_DIR/mut-dev-env-backend" "$OUT/dev-env-backend.log")" || exit $?
DEV_ENV[ui]="$(mut_dev_env "$W/ui" "$W#ui" "$DEV_ENV_DIR/mut-dev-env-ui" "$OUT/dev-env-ui.log")" || exit $?

# The ui shard's help page is generated by the flake's builds, not
# committed, and this shell has no buildPhase: write it where
# `HelpText` reads it, or three help examples fail in every run. See
# `mut_write_help`.
mut_write_help "$W" || exit $?


spec_run() {                       # spec_run <shard> <target> <junit-dir>
  local shard="$1" target="$2" jdir="$3" flake="${DEV_ENV[$1]}" link=()
  # **`-lraygui` for the ui shard, and the dev shell is why.** It puts
  # `pkg-config` on PATH, nixpkgs' `raygui.pc` has an empty `Libs:`, and
  # Crystal prefers pkg-config's empty answer to its own `-lraygui`
  # (`ui/bench/measure_text_bench.cr` met it first). Measured at
  # 331716e1: the full ui suite fails to link in `nix develop .#ui` with
  # 58 undefined `Gui*` references, so the ui BASELINE recorded 0
  # testcases and the run refused before mutant 1. A single spec that
  # never calls raygui links, which is why one file does not show it.
  [ "$shard" = ui ] && link=(--link-flags -lraygui)
  rm -rf "$jdir"; mkdir -p "$jdir"
  # `--junit_output` is given an explicit FILE path, never the directory.
  # Measured 2026-09-14, crystal 1.19.1, same command three ways:
  #   dir does not exist      -> writes <dir>/output.xml
  #   dir already exists      -> writes NOTHING, exit 0, spec runs normally
  #   explicit <dir>/file.xml -> writes it, whether or not <dir> exists
  # The middle one is this harness's shape, and it is silent: the suite
  # runs, prints its examples, exits 0, and leaves no XML -- which an
  # oracle reading `new failures vs baseline` cannot tell from green.
  #
  # **Under a deadline, and 124 means it did not finish.** A mutant can
  # put the program into a state no example terminates from -- 0005
  # measured one, a cycle guard inverted at `notes.cr:1345`, spinning at
  # 91.5% CPU and never recovering. One in a small sample; over ~4,523
  # mutants across days, with no deadline, that stalls an unattended run
  # silently. The readings taken at the kill go beside the run's log so
  # the row can say WHICH of the two causes it was.
  #
  # The log is written by `mut_run_logged`, never by a redirect around
  # the call -- see it in lib.sh for the status that redirect swallowed.
  local rc
  if [ -n "$target" ]; then
    rc=$(mut_run_logged "$DEADLINE" "$jdir/readings.tsv" "$W" "$jdir/stdout.log" -- \
      env -C "$W/$shard" nix develop "$flake" -c \
        crystal spec --no-color "${link[@]}" --junit_output "$jdir/output.xml" "$target")
  else
    rc=$(mut_run_logged "$DEADLINE" "$jdir/readings.tsv" "$W" "$jdir/stdout.log" -- \
      env -C "$W/$shard" nix develop "$flake" -c \
        crystal spec --no-color "${link[@]}" --junit_output "$jdir/output.xml")
  fi
  echo "$rc"
}
identities() { cat "$1"/*.xml 2>/dev/null | awk -f "$here/junit.awk" | sort -u; }

# The baselines' floor. **Only the baselines are refused here now**: a
# mutant's run goes through `mut_run_outcome` (lib.sh), which scores a
# crash rather than ending the run. A baseline runs the unmutated tree,
# so it has no crash to score -- one that did not run is the box or the
# harness, and every later comparison is against it.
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
    case "$spec" in backend/*) shard=backend ;; *) shard=ui ;; esac
    flake="${DEV_ENV[$shard]}"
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
while IFS=: read -r _f _l _o _t; do mut_affine_for "$W" "$_f" || true; done < "$SITES_BODY" | sort -u > "$OUT/affine-targets.txt"
affine_precheck "$OUT/affine-targets.txt"
[ "${#AFFINE_USABLE[@]}" -gt 0 ] || { echo "mutation: REFUSING -- the affine precheck resolved no targets at all, so every mutant would read AFFINE-UNUSABLE." >&2; exit 6; }

# --- baselines -------------------------------------------------------
# Identities, never counts.  The local `ui` suite is red by construction
# (`help_text_spec.cr:23` wants a file only the nix buildPhase writes),
# so a count-based oracle reports every ui mutant killed, including one
# that killed nothing.
# **The baselines are deliberately NOT given a `DID-NOT-FINISH` branch.**
# They run the unmutated tree, so a deadline here means the box and never
# the mutation -- and a baseline that did not finish must stop the run
# rather than become a verdict, because every later comparison is against
# it. `mut_assert_ran` refusing on the missing JUnit is the correct
# behaviour and says so in its own message.
declare -A BASE_CASES
for shard in backend ui; do
  rc=$(spec_run "$shard" "" "$OUT/baseline-$shard")
  mut_assert_ran "$OUT/baseline-$shard" "the $shard baseline" 100 || exit $?
  # What every full-suite run of a mutant in this shard must record
  # (`mut_run_outcome`): the baseline's count, not the floor above.
  BASE_CASES[$shard]="$(cases "$OUT/baseline-$shard")"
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
trap 'git -C "$W" checkout -- . 2>/dev/null || true; rm -f "$W"/backend/spec/__mut_entry.cr "$W"/ui/spec/__mut_entry.cr; mut_drop_dev_envs "$DEV_ENV_DIR"' EXIT

printf 'n\tfile\tline\top\ttoken\tlanded\taffine\tbuild\tverdict\tkillers\tsecs\n' > "$OUT/results.tsv"
n=0; full_left="$FULL_BUDGET"
# Read on fd 3, never stdin: every command in the body inherits stdin,
# and one that reads it (a spec binary, an `ssh`, a `nix develop`) eats the
# sites after it. Measured at 0de5fa73: the run stopped silently at 124 of
# 300 sites and printed "124 mutants" as a finished run.
while IFS=: read -r -u 3 f ln op tok; do
  n=$((n+1))
  case "$f" in backend/*) shard=backend ;; *) shard=ui ;; esac
  affine="$(mut_affine_for "$W" "$f" || true)"
  affine_rel="${affine#$shard/}"

  awk -v OP="$op" -v TOK="$tok" -v LN="$ln" -f "$here/mask.awk" -f "$here/mutate.awk" "$W/$f" \
    > "$OUT/.mut" 2>"$OUT/.muterr"
  mv "$OUT/.mut" "$W/$f"
  landed="$(mut_assert_landed "$W" "$f" "$op" "$OUT/.muterr" "$ln")"

  verdict=""; killers=""; build=""; start=$(date +%s)
  if [ "$landed" != "yes" ]; then
    verdict=NOT-APPLIED
  else
    # Build separated from run ON PURPOSE: a stillborn is the compiler's
    # own non-zero exit with its own message, which is a positive test.
    # Keying it on a missing JUnit file cannot separate "the compiler
    # refused" from "the binary crashed before writing anything".
    # `mut_build` scores STILLBORN only on the compiler's own `Error:`
    # line, and refuses any other failure (lib.sh says why).
    flake="${DEV_ENV[$shard]}"
    built="$(mut_build "$W/$shard" "$flake" "$OUT/build-$n.log")" || exit $?
    [ "$built" = BUILT ] && build=0 || build=1
    if [ "$built" = STILLBORN ]; then
      verdict=STILLBORN
    elif [ -z "$affine" ]; then
      verdict=NO-AFFINE            # no mapping; pays the full suite -- a FLOOR term
    elif [ "${AFFINE_USABLE[$affine]:-0}" != "1" ]; then
      verdict=AFFINE-UNUSABLE      # mapping exists, file will not compile alone -- also a FLOOR term
    else
      rc=$(spec_run "$shard" "$affine_rel" "$OUT/affine-$n")
      # **The outcome before any failure is compared, and the order
      # matters.** A killed run (`DID-NOT-FINISH`) and a dead one
      # (`CRASHED`) both leave no JUnit, so comparing first would read
      # "nothing failed"; refusing instead would turn one unscorable
      # mutant into a dead unattended run. Both are verdicts, and
      # `chain.awk` subtracts each as its own term rather than folding
      # it into killed or survived.
      outcome="$(mut_run_outcome "$OUT/affine-$n" "$rc" "" "mutant $n's affine run ($affine_rel)")" || exit $?
      case "$outcome" in
        DID-NOT-FINISH) verdict=DID-NOT-FINISH; killers="readings:$OUT/affine-$n/readings.tsv" ;;
        CRASHED)        verdict=CRASHED;        killers="readings:$OUT/affine-$n/crash.txt" ;;
        *)
      killers="$(comm -13 "$OUT/baseline-$shard.ids" <(identities "$OUT/affine-$n") | tr '\n' ';')"
      if [ -n "$killers" ]; then verdict=KILLED-BY-AFFINE
      else
        verdict=AFFINE-SURVIVOR
        if [ "$full_left" -gt 0 ]; then
          full_left=$((full_left-1))
          rc=$(spec_run "$shard" "" "$OUT/full-$n")
          # The same outcome step as the affine run above, held to the
          # baseline's count. Omitting it here would leave the expensive
          # path -- the one most likely to meet a non-terminating or
          # crashing mutant, because it runs every example rather than
          # one file's -- as the only way one mutant can end the run.
          outcome="$(mut_run_outcome "$OUT/full-$n" "$rc" "${BASE_CASES[$shard]}" "mutant $n's full-suite run")" || exit $?
          case "$outcome" in
            DID-NOT-FINISH) verdict=DID-NOT-FINISH; killers="readings:$OUT/full-$n/readings.tsv" ;;
            CRASHED)        verdict=CRASHED;        killers="readings:$OUT/full-$n/crash.txt" ;;
            *)
              killers="$(comm -13 "$OUT/baseline-$shard.ids" <(identities "$OUT/full-$n") | tr '\n' ';')"
              [ -n "$killers" ] && verdict=KILLED-BY-SUITE || verdict=SURVIVED ;;
          esac
        fi
      fi ;;
      esac
    fi
  fi
  secs=$(( $(date +%s) - start ))
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$n" "$f" "$ln" "$op" "$tok" "$landed" "${affine:-none}" "${build:--}" "$verdict" "$killers" "$secs" \
    >> "$OUT/results.tsv"

  mut_reap_or_refuse "$W" || exit $?
  mut_restore "$W"
  mut_assert_clean "$W" "after restoring mutant $n" || exit $?
  # After the row is written and the tree restored, so a refusal here
  # leaves both behind intact.
  crash=""; case "$killers" in readings:*/crash.txt) crash="${killers#readings:}" ;; esac
  mut_crash_streak_or_refuse "$verdict" "$crash" || exit $?
  # Five STILLBORN in a row build the restored, unmutated tree once.
  sflake="${DEV_ENV[$shard]}"
  mut_stillborn_streak_or_refuse "$verdict" "$W/$shard" "$sflake" "$OUT/control-$n.log" || exit $?
done 3< "$SITES_BODY"
echo "mutation: $n mutants, results in $OUT/results.tsv"
