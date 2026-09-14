#!/usr/bin/env bash
# Every refusal in the gate, watched failing (#532).
#
#   mutation/selftest-gate.sh
#
# A guard nobody has watched fail is a guard nobody has tested, and this
# gate is made entirely of refusals -- there is no positive output to
# notice going wrong. Each case below asserts the guard fires AND that it
# says which one fired, because a refusal that does not name itself sends
# the reader to the wrong guard.
#
# It uses `mutation/fixtures/results-40-at-122a8889.tsv` -- the artefact
# of the first complete run this tool made, 40 mutants at a named commit
# -- so the whole gate is exercised without a five-day whole-tree run.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/.." && pwd)"
fix="$here/fixtures/results-40-at-122a8889.tsv"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fail=0

expect_refusal() {                 # expect_refusal <label> <substring> <cmd...>
  local label="$1" want="$2"; shift 2
  local out; out="$("$@" 2>&1)"; local rc=$?
  if [ $rc -eq 0 ]; then
    printf 'FAIL  %-34s exited 0; it must refuse\n' "$label"; fail=1; return
  fi
  case "$out" in
    *"$want"*) printf 'ok    %-34s refuses, and names itself\n' "$label" ;;
    *) printf 'FAIL  %-34s refused without saying %s:\n%s\n' "$label" "$want" "$out"; fail=1 ;;
  esac
}
expect_ok() {
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then printf 'ok    %-34s accepts\n' "$label"
  else printf "FAIL  %-34s refused and should not:\n" "$label"; "$@" 2>&1 | sed 's/^/      /'; fail=1; fi
}

# A SYNTHETIC repo to run the writer against -- built, not borrowed.
#
# ## Why not a worktree of burl
#
# The first version made a worktree of HEAD and, failing that, **fell
# back to the live repo**. Two problems and the second is fatal:
#
#   - **a fallback is the failure.** A harness that silently runs against
#     the dirty repo instead of a clean tree produces green, and green is
#     what it produces either way. This project's rule is blunt: a
#     matcher that falls back to "the only thing I could find" is the
#     failure. It refuses now, and names what could not be built rather
#     than reporting that it coped.
#   - **it cannot run where the check will run.** `lib.fileset.toSource`
#     copies tracked files, so a nix sandbox gets a directory with no
#     `.git` -- no `rev-parse`, no `worktree add`. The harness assumed it
#     was standing inside burl's repo, which was true everywhere it had
#     ever been run and is the definition of a blind spot in its own
#     environment.
#
# ## Why the fixture brings its own source tree
#
# `survivors.sh` OPENS the file every survivor row names. Pointing it at
# burl's source would force the check's fileset to drag in `backend/src`
# and `ui/src` -- a gate about `mutation/` rebuilding on every source
# change -- and would make the selftest about burl's code rather than
# about the writer. `fixtures/tree/` argues this at length.
#
# Three sandbox details, measured rather than assumed: `git` is not
# implicitly present, `HOME` is unset and git wants one, and there is no
# global identity so it is passed per-commit.
clean="$tmp/repo"
mkdir -p "$clean"
cp -r "$here/fixtures/tree/src" "$clean/src"
export HOME="${HOME:-$tmp/home}"; mkdir -p "$HOME"
git -C "$clean" init -q . \
  && git -C "$clean" add -A \
  && git -C "$clean" -c user.email=selftest@burl -c user.name=selftest commit -q -m 'fixture tree' \
  || { echo "selftest: REFUSING -- could not build a git repo at $clean." >&2
       echo "  Every writer case below needs one, and running them against whatever" >&2
       echo "  repo this script happens to be standing in is how a harness measures" >&2
       echo "  a tree nobody chose." >&2
       exit 2; }
head="$(git -C "$clean" rev-parse HEAD)"
fix="$here/fixtures/results-synthetic.tsv"
real="$here/fixtures/results-40-at-122a8889.tsv"
bash "$here/survivors.sh" "$fix" "$clean" "$head" > "$tmp/surv.tsv" || {
  echo "selftest: REFUSING -- the writer failed on the synthetic fixture, so every" >&2
  echo "  case below would be comparing against nothing." >&2
  bash "$here/survivors.sh" "$fix" "$clean" "$head" 2>&1 | sed 's/^/    /' >&2
  exit 2; }

expect_refusal 'writer: wrong commit'      'results produced at' \
  bash "$here/survivors.sh" "$fix" "$clean" 122a8889
expect_refusal 'writer: empty results'     'empty or missing' \
  bash "$here/survivors.sh" /nonexistent.tsv "$clean" "$head"

# The two cross-checks in chain.awk, driven by doctored results. Both
# are comparisons BETWEEN two derivations rather than within one --
# every stage summing correctly is what a wrong denominator looks like.
awk -F'\t' 'NR==1{print;next} NR<=5{ if ($9=="KILLED-BY-AFFINE") $10=""; print }' OFS="\t" "$real" > "$tmp/nokiller.tsv"
expect_refusal 'chain: a kill with no killer'  'no killing example' \
  awk -F"\t" -f "$here/chain.awk" "$tmp/nokiller.tsv"
awk -F'\t' 'NR==1{print;next} {if (NR==3) $9="SOME-NEW-VERDICT"; print}' OFS="\t" "$real" > "$tmp/newverdict.tsv"
expect_refusal 'chain: an unenumerated verdict' 'by subtraction and' \
  awk -F"\t" -f "$here/chain.awk" "$tmp/newverdict.tsv"

# Drift: the site moved and the row still names the old line. Shape
# checks cannot see this -- one file dirty, one added one deleted, no
# MUTATE-FAILED are all satisfied by a drifted site. #519 moved
# smart_view.cr:748 by nineteen lines; in that run it was caught by
# LUCK, because the new line happened to be a comment.
awk -F'\t' 'BEGIN{OFS="\t"} NR==1{print;next} $9=="SURVIVED" && !done {$3=$3+19; done=1} {print}' "$fix" > "$tmp/drifted.tsv"
expect_refusal 'writer: a drifted site'      'does not hold a' \
  bash "$here/survivors.sh" "$tmp/drifted.tsv" "$clean" "$head"

expect_refusal 'fresh: no survivors file'  'no survivors file' \
  bash "$here/ratchet.sh" fresh "$tmp/absent.tsv" "$clean"
grep '^#' "$tmp/surv.tsv" > "$tmp/no-rows.tsv"
expect_refusal 'fresh: zero survivors'     'records ZERO survivors' \
  bash "$here/ratchet.sh" fresh "$tmp/no-rows.tsv" "$clean"
sed 's|^# commit\t.*|# commit\t0000000000000000000000000000000000000000|' "$tmp/surv.tsv" > "$tmp/other-tree.tsv"
expect_refusal 'fresh: recorded elsewhere' 'about a different tree' \
  bash "$here/ratchet.sh" fresh "$tmp/other-tree.tsv" "$clean"
sed 's|^# operator-set\t.*|# operator-set\tv0|' "$tmp/surv.tsv" > "$tmp/other-set.tsv"
expect_refusal 'fresh: other operator set' 'different operator set' \
  bash "$here/ratchet.sh" fresh "$tmp/other-set.tsv" "$clean"
expect_ok      'fresh: this tree' \
  bash "$here/ratchet.sh" fresh "$tmp/surv.tsv" "$clean"

printf 'x\tno-such-key\tx\n' > "$tmp/empty-decisions.tsv"
expect_refusal 'audit: unruled survivors'  'nobody has ruled' \
  bash "$here/ratchet.sh" audit "$tmp/surv.tsv" "$tmp/empty-decisions.tsv"
# every key ruled -> accepts. Built from the survivors file itself, which
# is the only way to assert the ACCEPTING branch exists at all.
awk -F'\t' '!/^#/ && NF {printf "accepted\t%s\tselftest\n", $1}' "$tmp/surv.tsv" > "$tmp/all-ruled.tsv"
expect_ok      'audit: every survivor ruled' \
  bash "$here/ratchet.sh" audit "$tmp/surv.tsv" "$tmp/all-ruled.tsv"

[ "$fail" = "0" ] && echo "mutation selftest: all guards refuse when they should, and accept when they should." || echo "mutation selftest: FAILURES above." >&2
exit "$fail"
