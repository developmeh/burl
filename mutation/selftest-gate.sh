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
    printf 'FAIL  %-34s\texited 0; it must refuse\n' "$label"; fail=1; return
  fi
  case "$out" in
    *"$want"*) printf 'ok    %-34s\trefuses, and names itself\n' "$label" ;;
    *) printf 'FAIL  %-34s\trefused without saying %s:\n%s\n' "$label" "$want" "$out"; fail=1 ;;
  esac
}
expect_ok() {
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then printf 'ok    %-34s\taccepts\n' "$label"
  else printf "FAIL  %-34s\trefused and should not:\n" "$label"; "$@" 2>&1 | sed 's/^/      /'; fail=1; fi
}
expect_eq() {                      # expect_eq <label> <want> <cmd...>
  local label="$1" want="$2"; shift 2
  local got; got="$("$@" 2>/dev/null)"
  if [ "$got" = "$want" ]; then printf 'ok    %-34s\t%s\n' "$label" "$got"
  else printf 'FAIL  %-34s\texpected %s, got %s\n' "$label" "$want" "${got:-<nothing>}"; fail=1; fi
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
#
# And git's own upkeep is off. With git 2.55 a commit may pack a repo in the
# background, even one this small, when two of its objects happen to have
# names that start with 17. Commit names change with the time, so that came
# and went, and the object the "broken" clone deletes was then in a pack.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false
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
# Two objects under objects/17/ are what git counts as many, so this commit
# would pack the repo, and in the foreground, where the count can be read.
upkeep="$tmp/upkeep"
git clone -q "$clean" "$upkeep" \
  && for x in x163 x453; do printf '%s' "$x" | git -C "$upkeep" hash-object -w --stdin >/dev/null || exit 2; done \
  && git -C "$upkeep" -c gc.auto=1 -c gc.autoDetach=false -c maintenance.autoDetach=false \
       -c user.email=selftest@burl -c user.name=selftest commit -q --allow-empty -m 'one more' \
  || { echo "selftest: REFUSING -- could not build the upkeep fixture at $upkeep." >&2; exit 2; }
expect_eq 'fixtures: a commit packs nothing' 'packs 0' \
  bash -c 'printf "packs %s" "$(find "$1/.git/objects/pack" -name "*.pack" | wc -l)"' _ "$upkeep"
fix="$here/fixtures/results-synthetic.tsv"
real="$here/fixtures/results-40-at-122a8889.tsv"
bash "$here/survivors.sh" "$fix" "$clean" "$head" whole > "$tmp/surv.tsv" || {
  echo "selftest: REFUSING -- the writer failed on the synthetic fixture, so every" >&2
  echo "  case below would be comparing against nothing." >&2
  bash "$here/survivors.sh" "$fix" "$clean" "$head" whole 2>&1 | sed 's/^/    /' >&2
  exit 2; }

expect_refusal 'writer: wrong commit'      'results produced at' \
  bash "$here/survivors.sh" "$fix" "$clean" 122a8889 whole
expect_refusal 'writer: empty results'     'empty or missing' \
  bash "$here/survivors.sh" /nonexistent.tsv "$clean" "$head" whole
# An md5sum that does not read stdin gives every row the same empty line
# hash, which is the key's last field, and the writer exited 0 (plan 281,
# DESKHASH: bazelisk's file-only sha256sum stood first on the desk's PATH,
# and md5sum is the same shape of failure). The stub hashes a file as the
# real one does and prints a usage line for stdin.
filehash="$tmp/filehash"; mkdir -p "$filehash"
printf '#!%s\n[ $# -gt 0 ] && exec %q "$@"\necho "Usage: md5sum <file>"\n' "$BASH" "$(command -v md5sum)" > "$filehash/md5sum"
chmod +x "$filehash/md5sum"
expect_refusal 'writer: md5sum reads no stdin' "$filehash/md5sum" \
  env PATH="$filehash:$PATH" bash "$here/survivors.sh" "$fix" "$clean" "$head" whole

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
  bash "$here/survivors.sh" "$tmp/drifted.tsv" "$clean" "$head" whole

expect_refusal 'fresh: no survivors file'  'no survivors file' \
  bash "$here/ratchet.sh" fresh "$tmp/absent.tsv" "$clean"
# A header and one blank line: a blank line is not a survivor
# (burl-support2, reading 0e308b2d).
{ grep '^#' "$tmp/surv.tsv"; echo; } > "$tmp/no-rows.tsv"
expect_refusal 'fresh: zero survivors'     'records ZERO survivors' \
  bash "$here/ratchet.sh" fresh "$tmp/no-rows.tsv" "$clean"
# A real commit in the repo that HEAD does not descend from. A sha that
# names nothing is caught earlier, by the full-sha guard.
side="$(git -C "$clean" -c user.email=selftest@burl -c user.name=selftest commit-tree "$head^{tree}" -m side)" \
  && ! git -C "$clean" merge-base --is-ancestor "$side" "$head" \
  || { echo "selftest: REFUSING -- could not make a side commit that HEAD does not descend from." >&2; exit 2; }
sed "s|^# commit\t.*|# commit\t$side|" "$tmp/surv.tsv" > "$tmp/other-tree.tsv"
expect_refusal 'fresh: recorded elsewhere' 'about a different tree' \
  bash "$here/ratchet.sh" fresh "$tmp/other-tree.tsv" "$clean"
sed 's|^# operator-set\t.*|# operator-set\tv0|' "$tmp/surv.tsv" > "$tmp/other-set.tsv"
expect_refusal 'fresh: other operator set' 'different operator set' \
  bash "$here/ratchet.sh" fresh "$tmp/other-set.tsv" "$clean"
expect_ok      'fresh: this tree' \
  bash "$here/ratchet.sh" fresh "$tmp/surv.tsv" "$clean"

# The header must be one full sha, and one population. `HEAD` names
# whatever is being tagged, so it is its own ancestor with an empty diff
# (burl-support's break pass of 0e308b2d).
sed 's|^# commit\t.*|# commit\tHEAD|' "$tmp/surv.tsv" > "$tmp/symbolic.tsv"
expect_refusal 'fresh: a symbolic commit'  'not a full commit sha' \
  bash "$here/ratchet.sh" fresh "$tmp/symbolic.tsv" "$clean"
sed "s|^# operator-set\t|# commit\t$head\n# operator-set\t|" "$tmp/surv.tsv" > "$tmp/two-commits.tsv"
[ "$(grep -c '^# commit	' "$tmp/two-commits.tsv")" = 2 ] \
  || { echo "selftest: REFUSING -- the two-commit fixture does not carry two commit lines." >&2; exit 2; }
expect_refusal 'fresh: two commit lines'   'commit lines' \
  bash "$here/ratchet.sh" fresh "$tmp/two-commits.tsv" "$clean"
grep -v '^# population	' "$tmp/surv.tsv" > "$tmp/no-pop.tsv"
expect_refusal 'fresh: no population line' 'population line' \
  bash "$here/ratchet.sh" fresh "$tmp/no-pop.tsv" "$clean"

# The measured commit plus the release's own files, which is the only
# shape a committed survivors file can take: committing it moves HEAD.
# Built in a clone so $clean's HEAD stays what every other case expects.
rel="$tmp/release"
git clone -q "$clean" "$rel" \
  && mkdir -p "$rel/mutation" "$rel/docs/release" \
  && cp "$tmp/surv.tsv" "$rel/mutation/survivors.tsv" \
  && echo 9.9.9 > "$rel/VERSION" && echo notes > "$rel/docs/release/v9.9.9.md" \
  && git -C "$rel" add -A \
  && git -C "$rel" -c user.email=selftest@burl -c user.name=selftest commit -q -m 'release bookkeeping' \
  || { echo "selftest: REFUSING -- could not build the release clone at $rel." >&2; exit 2; }
[ "$(git -C "$rel" rev-parse HEAD)" != "$head" ] \
  || { echo "selftest: REFUSING -- the release clone's HEAD is still the measured commit, so the next case would test equality." >&2; exit 2; }
expect_ok      'fresh: measured, then release files' \
  bash "$here/ratchet.sh" fresh "$rel/mutation/survivors.tsv" "$rel"
# The same, plus a source change: the number is about another tree now.
echo '# a change after the measurement' >> "$(find "$rel/src" -type f | sort | head -1)"
git -C "$rel" -c user.email=selftest@burl -c user.name=selftest commit -q -am 'source change' \
  || { echo "selftest: REFUSING -- could not commit the source change in $rel." >&2; exit 2; }
expect_refusal 'fresh: a source change after'  'more than the release' \
  bash "$here/ratchet.sh" fresh "$rel/mutation/survivors.tsv" "$rel"
# A source file renamed INTO the allowlist. With rename detection on,
# git reports it by its new path alone, and the deleted source passed
# (burl-support's break pass of 0e308b2d). The setup asserts that git
# does detect the rename here, or the case would not test the fix.
ren="$tmp/renamed"
victim="$(cd "$clean" && find src -type f | sort | head -1)"
git clone -q "$clean" "$ren" \
  && mkdir -p "$ren/mutation" "$ren/docs/release" \
  && cp "$tmp/surv.tsv" "$ren/mutation/survivors.tsv" \
  && git -C "$ren" mv "$victim" docs/release/v9.9.8.md \
  && git -C "$ren" add -A \
  && git -C "$ren" -c user.email=selftest@burl -c user.name=selftest commit -q -m 'rename into the allowlist' \
  && ! git -C "$ren" -c diff.renames=true diff --name-only "$head" HEAD | grep -qx "$victim" \
  || { echo "selftest: REFUSING -- could not build a rename that git reports by its new path alone, at $ren." >&2; exit 2; }
expect_refusal 'fresh: a source renamed in' 'has deleted files' \
  bash "$here/ratchet.sh" fresh "$ren/mutation/survivors.tsv" "$ren"
# A diff that fails. A failed diff prints nothing, and an empty list once
# passed (burl-support2, reading 0e308b2d). The fixture deletes the
# measured commit's src tree object from a clone whose HEAD changed src:
# ancestry and rev-parse read only commits, so the diff is the first
# thing to need that tree.
broken="$tmp/broken"
mtree="$(git -C "$rel" rev-parse "$head:src")"
git clone -q "$rel" "$broken" \
  && [ "$(git -C "$broken" rev-parse HEAD:src)" != "$mtree" ] \
  && rm -f "$broken/.git/objects/${mtree:0:2}/${mtree:2}" \
  && ! git -C "$broken" cat-file -e "$mtree" 2>/dev/null \
  && git -C "$broken" merge-base --is-ancestor "$head" HEAD \
  || { echo "selftest: REFUSING -- could not build a clone whose diff fails after ancestry passes, at $broken." >&2; exit 2; }
expect_refusal 'fresh: a diff that fails'  'could not diff' \
  bash "$here/ratchet.sh" fresh "$broken/mutation/survivors.tsv" "$broken"
# A replaced measured commit. `git replace M FAKE`, where FAKE carries
# HEAD's tree, made the source change after M vanish from the diff, while
# rev-parse still returned M's real sha (burl-support2's break pass of
# 4160a6e9). The setup asserts that git does read the replacement here.
repl="$tmp/replaced"
git clone -q "$rel" "$repl" \
  && fake="$(git -C "$repl" -c user.email=selftest@burl -c user.name=selftest commit-tree "HEAD^{tree}" -m fake)" \
  && git -C "$repl" replace "$head" "$fake" \
  && [ -z "$(git -C "$repl" diff --name-only "$head" HEAD)" ] \
  || { echo "selftest: REFUSING -- could not build a replaced measured commit that git reads, at $repl." >&2; exit 2; }
expect_refusal 'fresh: a replaced commit'  'more than the release' \
  bash "$here/ratchet.sh" fresh "$repl/mutation/survivors.tsv" "$repl"
# A gitlink outside the allowlist, in a repo that tells diff to ignore
# submodules (burl-support2's break pass of 4160a6e9). The setup asserts
# that the config does hide it.
sub="$tmp/submodule"
git clone -q "$clean" "$sub" \
  && mkdir -p "$sub/mutation" && cp "$tmp/surv.tsv" "$sub/mutation/survivors.tsv" \
  && git -C "$sub" add mutation/survivors.tsv \
  && git -C "$sub" update-index --add --cacheinfo "160000,$head,vendor/lib" \
  && git -C "$sub" -c user.email=selftest@burl -c user.name=selftest commit -q -m 'a gitlink' \
  && git -C "$sub" config diff.ignoreSubmodules all \
  && ! git -C "$sub" diff --name-only "$head" HEAD | grep -qx vendor/lib \
  || { echo "selftest: REFUSING -- could not build a gitlink that the repo's config hides, at $sub." >&2; exit 2; }
expect_refusal 'fresh: a hidden submodule' 'more than the release' \
  bash "$here/ratchet.sh" fresh "$sub/mutation/survivors.tsv" "$sub"

# `tag`, the whole gate `just release` asks (Paul, 2026-11-20): a fresh
# survivors file, or release notes that declare the release unmeasured
# with the exact marker, naming the commit the follow-up run measures.
# Nothing else -- a missing file with no marker is the silent skip.
marker="Mutation: unmeasured -- #532 run follows on box-m7a against $head"
unm="$tmp/unmeasured"
git clone -q "$clean" "$unm" \
  && mkdir -p "$unm/docs/release" && echo 9.9.9 > "$unm/VERSION" \
  && printf 'v9.9.9\n\n%s\n' "$marker" > "$unm/docs/release/v9.9.9.md" \
  && printf 'v9.9.9\n\nno word about #532\n' > "$unm/docs/release/v9.9.7.md" \
  && printf 'v9.9.9\n\n%s\n%s\n' "$marker" "$marker" > "$unm/docs/release/v9.9.6.md" \
  && printf 'v9.9.9\n\n%s\n' "${marker/against $head/against ${head:0:8}}" > "$unm/docs/release/v9.9.5.md" \
  && printf 'v9.9.9\n\n%s\n' "${marker/ -- / - }" > "$unm/docs/release/v9.9.4.md" \
  && git -C "$unm" add -A \
  && git -C "$unm" -c user.email=selftest@burl -c user.name=selftest commit -q -m 'release bookkeeping, unmeasured' \
  && [ ! -e "$unm/mutation/survivors.tsv" ] \
  || { echo "selftest: REFUSING -- could not build the unmeasured release clone at $unm." >&2; exit 2; }
expect_ok      'tag: declared unmeasured' \
  bash "$here/ratchet.sh" tag "$unm/mutation/survivors.tsv" docs/release/v9.9.9.md "$unm"
expect_ok      'tag: declared, notes by full path' \
  bash "$here/ratchet.sh" tag "$unm/mutation/survivors.tsv" "$unm/docs/release/v9.9.9.md" "$unm"
expect_refusal 'tag: no survivors, no marker' 'neither measured nor declared' \
  bash "$here/ratchet.sh" tag "$unm/mutation/survivors.tsv" docs/release/v9.9.7.md "$unm"
expect_refusal 'tag: two markers'          'Mutation: lines' \
  bash "$here/ratchet.sh" tag "$unm/mutation/survivors.tsv" docs/release/v9.9.6.md "$unm"
expect_refusal 'tag: marker, abbreviated'  'not a full commit sha' \
  bash "$here/ratchet.sh" tag "$unm/mutation/survivors.tsv" docs/release/v9.9.5.md "$unm"
expect_refusal 'tag: marker, near miss'    'not the exact marker' \
  bash "$here/ratchet.sh" tag "$unm/mutation/survivors.tsv" docs/release/v9.9.4.md "$unm"
printf 'v9.9.9\n\n%s\n' "$marker" > "$unm/docs/release/v9.9.3.md"
expect_refusal 'tag: marker, notes not committed' 'not committed' \
  bash "$here/ratchet.sh" tag "$unm/mutation/survivors.tsv" docs/release/v9.9.3.md "$unm"
rm -f "$unm/docs/release/v9.9.3.md"
# Committed without the marker, and given one only in the working copy:
# the tag's message would carry a declaration the tagged tree does not.
printf 'v9.9.9\n\n%s\n' "$marker" > "$unm/docs/release/v9.9.7.md"
expect_refusal 'tag: marker only in the working copy' 'not committed' \
  bash "$here/ratchet.sh" tag "$unm/mutation/survivors.tsv" docs/release/v9.9.7.md "$unm"
git -C "$unm" checkout -q -- docs/release/v9.9.7.md
# The declared commit must be the tree being tagged, as `fresh` asks of
# a measured one: a source change after it is another tree.
echo '# a change after the declaration' >> "$unm/$(cd "$clean" && find src -type f | sort | head -1)"
git -C "$unm" -c user.email=selftest@burl -c user.name=selftest commit -q -am 'source change' \
  || { echo "selftest: REFUSING -- could not commit the source change in $unm." >&2; exit 2; }
expect_refusal 'tag: marker, then a source change' 'more than the release' \
  bash "$here/ratchet.sh" tag "$unm/mutation/survivors.tsv" docs/release/v9.9.9.md "$unm"
# The declared commit replaced by one carrying HEAD's tree, which made a
# later change vanish from fresh's diff (burl-support2, 4160a6e9); `tag`
# reads the real objects too. The setup asserts git reads the replacement.
urepl="$tmp/unmeasured-replaced"
git clone -q "$unm" "$urepl" \
  && ufake="$(git -C "$urepl" -c user.email=selftest@burl -c user.name=selftest commit-tree "HEAD^{tree}" -m fake)" \
  && git -C "$urepl" replace "$head" "$ufake" \
  && [ -z "$(git -C "$urepl" diff --name-only "$head" HEAD)" ] \
  || { echo "selftest: REFUSING -- could not build a replaced declared commit that git reads, at $urepl." >&2; exit 2; }
expect_refusal 'tag: a replaced commit'    'more than the release' \
  bash "$here/ratchet.sh" tag "$urepl/mutation/survivors.tsv" docs/release/v9.9.9.md "$urepl"
# Measured wins without a marker: the notes need not mention #532.
# $rel's release commit, before its source change, carries notes saying
# only "notes"; nothing after this case uses $rel.
git -C "$rel" reset -q --hard HEAD~1 \
  && [ "$(cat "$rel/docs/release/v9.9.9.md")" = notes ] \
  || { echo "selftest: REFUSING -- could not put $rel back on its release commit with plain notes." >&2; exit 2; }
expect_ok      'tag: measured, no marker needed' \
  bash "$here/ratchet.sh" tag "$rel/mutation/survivors.tsv" docs/release/v9.9.9.md "$rel"

# The population has to be named: a sample's file lacks every undrawn
# key, and compare reads a missing key as killed.
expect_refusal 'writer: no population'     'name the population' \
  bash "$here/survivors.sh" "$fix" "$clean" "$head"
expect_ok      'compare: whole against whole' \
  bash "$here/ratchet.sh" compare "$tmp/surv.tsv" "$tmp/surv.tsv"
# Capital S on purpose: compare must accept exactly `whole`, and a
# denylist of `sample*` passes this one.
sed 's|^# population\t.*|# population\tSample 3 of 40, seed 1|' "$tmp/surv.tsv" > "$tmp/sample.tsv"
grep -q '^# population	Sample' "$tmp/sample.tsv" \
  || { echo "selftest: REFUSING -- the sample fixture has no sample population line." >&2; exit 2; }
expect_refusal 'compare: a sample'         'not a whole-tree run' \
  bash "$here/ratchet.sh" compare "$tmp/surv.tsv" "$tmp/sample.tsv"
expect_refusal 'compare: no population line' 'population lines' \
  bash "$here/ratchet.sh" compare "$tmp/surv.tsv" "$tmp/no-pop.tsv"

printf 'x\tno-such-key\tx\n' > "$tmp/empty-decisions.tsv"
expect_refusal 'audit: unruled survivors'  'nobody has ruled' \
  bash "$here/ratchet.sh" audit "$tmp/surv.tsv" "$tmp/empty-decisions.tsv"
# every key ruled -> accepts. Built from the survivors file itself, which
# is the only way to assert the ACCEPTING branch exists at all.
awk -F'\t' '!/^#/ && NF {printf "accepted\t%s\tselftest\n", $1}' "$tmp/surv.tsv" > "$tmp/all-ruled.tsv"
expect_ok      'audit: every survivor ruled' \
  bash "$here/ratchet.sh" audit "$tmp/surv.tsv" "$tmp/all-ruled.tsv"

# A CRASHED row is its own term in the chain. Without it in `bysub` the
# two derivations of `judged` disagree and the chain refuses -- which is
# the loudness the ticket asked for until the verdict was enumerated.
awk -F'\t' 'BEGIN{OFS="\t"} NR==1{print;next} $6=="yes" && $9=="KILLED-BY-AFFINE" && !done {$9="CRASHED"; $10="readings:x"; done=1} {print}' "$real" > "$tmp/crashed.tsv"
expect_ok      'chain: CRASHED is its own term' \
  awk -F"\t" -f "$here/chain.awk" "$tmp/crashed.tsv"

# The runner writes each killer as `kind<TAB>example;`, so the killers
# column holds tabs and runs across fields 10 to the one before `secs`.
# Reading `$10` alone saw only the first killer's kind: a kill whose
# first killer raised and a later one failed an assertion was counted
# as by exception only. Measured on the e2962e7c baseline: 784 of 3,495
# kills (plan 310, slice 3).
{ head -1 "$real"
  printf '1\tsrc/a.cr\t1\tCMP_NEGATE\t==\tyes\tspec/a_spec.cr\t0\tKILLED-BY-AFFINE\terror\tspec.a raises;failure\tspec.a asserts;\t3\n'
} > "$tmp/later-failure.tsv"
expect_ok      'chain: a later failure is by assertion' \
  bash -c '[ "$(awk -F"\t" -f "$1" "$2" | awk "/by assertion/{a=\$4} /by exception ONLY/{e=\$5} END{print a, e}")" = "1 0" ]' \
  _ "$here/chain.awk" "$tmp/later-failure.tsv"

# --- a mutant's run: mut_run_outcome (lib.sh) ----------------------------
#
# Each case is one branch, on a JUnit directory built to the shape that
# branch exists for, so neutering a branch turns exactly its own case red
# (`selftest-mutations.sh`).
. "$here/lib.sh"
junit() {                          # junit <dir> <testcases>
  mkdir -p "$1"; : > "$1/stdout.log"
  { echo '<testsuite>'; i=0; while [ "$i" -lt "$2" ]; do echo "<testcase name=\"t$i\"/>"; i=$((i+1)); done; echo '</testsuite>'; } > "$1/output.xml"
}
mkdir -p "$tmp/o-none"; echo 'Stack overflow (e.g., infinite or very deep recursion)' > "$tmp/o-none/stdout.log"
junit "$tmp/o-five" 5; junit "$tmp/o-two" 2
expect_eq 'outcome: the deadline'               DID-NOT-FINISH mut_run_outcome "$tmp/o-none" 124 ""  affine
expect_eq 'outcome: an affine run that died'    CRASHED        mut_run_outcome "$tmp/o-none" 1   ""  affine
expect_eq 'outcome: a full run at the baseline' RAN            mut_run_outcome "$tmp/o-five" 1   5   full
# Cut short by a SEGV: the verdict, and the readings naming the signal --
# one case, because they are one branch.
expect_eq 'outcome: a full run cut short'       CRASHED/SEGV \
  bash -c '. "$1/lib.sh"; v="$(mut_run_outcome "$2" 139 5 full)"; printf "%s/%s" "$v" "$(sed -n "s/^# crashed: exit 139, signal //p" "$2/crash.txt")"' _ "$here" "$tmp/o-two"
# An exit of 0 with no JUnit is a crash too, not a refusal (#532: svg_child.cr:279
# at 0de5fa73 stopped the binary after one character and exited 0, and the old
# refusal ended a run 124 mutants in). What is still refused is a FULL run that
# exits 0 but records fewer testcases than the baseline: nothing says why.
expect_eq 'outcome: exit 0 and no JUnit'     CRASHED        mut_run_outcome "$tmp/o-none" 0   ""  affine
expect_refusal 'outcome: a full run short, exit 0' 'Neither a finished run' \
  mut_run_outcome "$tmp/o-two" 0 5 full
# Crystal's own SIGSEGV handler: `exit 11`, the signal only in the log --
# the shape the end-to-end run at a4e57272 produced.
mkdir -p "$tmp/o-segv"; echo '....Invalid memory access (signal 11) at address 0x0' > "$tmp/o-segv/stdout.log"
expect_eq 'outcome: the log names the signal'   SEGV \
  bash -c '. "$1/lib.sh"; mut_crash_readings "$2" 11 0 -; sed -n "s/^# crashed: exit 11, signal //p" "$2/crash.txt"' _ "$here" "$tmp/o-segv"
# The signature is recorded, so the streak below can tell a stack
# overflow from the environment failing.
expect_eq 'readings: the signature is recorded' 'Stack overflow' \
  bash -c '. "$1/lib.sh"; mut_crash_readings "$2" 1 0 -; sed -n "s/^# signature: //p" "$2/crash.txt"' _ "$here" "$tmp/o-none"
# `crystal spec`'s driver, when the spec binary under it died by a
# signal: exit 1, and one sentence the only trace. This stdout.log is
# byte-for-byte what lenovo-server's 702, 703 and 714 left -- OOM kills
# that read `signal -` and so counted as UNexplained. That a named
# signal explains a crash is the streak guard's own case, below; this
# one asserts the signal is named.
mkdir -p "$tmp/o-oom"; printf "warning: Git tree '/x' is dirty\nProcess terminated abnormally\n" > "$tmp/o-oom/stdout.log"
expect_eq 'readings: the driver names a signal' 'ABRT|HUP|KILL|QUIT|TERM' \
  bash -c '. "$1/lib.sh"; mut_crash_readings "$2" 1 0 -; sed -n "s/^# crashed: exit 1, signal //p" "$2/crash.txt"' _ "$here" "$tmp/o-oom"
# The no-standing case: the driver's one sentence that is NOT a signal.
mkdir -p "$tmp/o-unk"; printf 'Process terminated abnormally, the cause is unknown\n' > "$tmp/o-unk/stdout.log"
expect_eq 'readings: an unknown cause, no signal' - \
  bash -c '. "$1/lib.sh"; mut_crash_readings "$2" 1 0 -; sed -n "s/^# crashed: exit 1, signal //p" "$2/crash.txt"' _ "$here" "$tmp/o-unk"
# Memory sampled while it ran, in the shape mut_run_with_deadline writes
# -- the numbers are 703's, off the kernel's OOM line.
printf '# rss+swap\n# started_epoch\t1759752000\n# peak_kb\tpeak_at_s\tlast_kb\tlast_at_s\tpids\n13868732\t1790\t13860000\t1810\t2018106\n' > "$tmp/o-oom/memory.tsv"
expect_eq 'readings: the memory is recorded' 'peak 13543 MiB rss+swap at 1790s; last sample 13535 MiB at 1810s' \
  bash -c '. "$1/lib.sh"; mut_crash_readings "$2" 1 0 -; sed -n "s/^# memory: //p" "$2/crash.txt"' _ "$here" "$tmp/o-oom"
expect_eq 'readings: no sample is said' 'not sampled (the run ended before the first sample)' \
  bash -c '. "$1/lib.sh"; mut_crash_readings "$2" 1 0 -; sed -n "s/^# memory: //p" "$2/crash.txt"' _ "$here" "$tmp/o-unk"
# The kernel's record, with `journalctl` stubbed in `-o short-unix`
# shape. The run started at S (memory.tsv's started_epoch); a kill
# counts only inside [S, now], and is ours by a sampled pid or by
# `crystal-run-*` at oom_score_adj 1000. burl-ff's two shapes (note 382)
# are the reused pid before the window and the victim never sampled.
S=1759752000
kstub() {                          # kstub <lines...>: a journalctl that is readable
  printf 'journalctl() { case " $* " in *" -n 1 "*) echo up ;; *) printf "%%b" "%s" ;; esac; }' "$*"
}
klines() { local l; for l in "$@"; do printf '%s\\n' "$l"; done; }
kcase() {                          # kcase <label> <want> <stub-lines...>
  local label="$1" want="$2"; shift 2
  expect_eq "$label" "$want" bash -c "$(kstub "$(klines "$@")")"'; . "$1/lib.sh"; mut_oom_line "$2/memory.tsv" | sed -n "s/^# kernel: //p"' _ "$here" "$tmp/o-oom"
}
# Ours by pid: a sampled pid, at adj 0 -- a box that refused the adj write.
kcase 'kernel: names our OOM kill' 'Out of memory: Killed process 2018106 (crystal-run-spe) anon-rss:13868732kB oom_score_adj:0' \
  "$((S+1700)).1 h kernel: Out of memory: Killed process 4195 (ruby) anon-rss:1kB oom_score_adj:1000" \
  "$((S+1810)).2 h kernel: Out of memory: Killed process 2018106 (crystal-run-spe) anon-rss:13868732kB oom_score_adj:0"
# A neighbour's kill of the same pid NUMBER, before the run began.
kcase 'kernel: a reused pid is not ours' "no OOM kill in the run's window" \
  "$((S-3600)).0 h kernel: Out of memory: Killed process 2018106 (java) anon-rss:1kB oom_score_adj:936"
# The victim started after the last sample: ours by comm and adj.
kcase 'kernel: an unsampled victim is ours' 'Out of memory: Killed process 2099999 (crystal-run-spe) anon-rss:9kB oom_score_adj:1000' \
  "$((S+40)).5 h kernel: Out of memory: Killed process 2099999 (crystal-run-spe) anon-rss:9kB oom_score_adj:1000"
# Neighbours inside the window are counted and disowned -- 201810 is a
# PREFIX of the sampled 2018106, so a substring match would claim it.
kcase 'kernel: neighbours are not ours' "2 OOM kill(s) in the run's window, none of this run's (not among sampled pids 2018106, and no crystal-run-* at oom_score_adj 1000)" \
  "$((S+60)).0 h kernel: Out of memory: Killed process 4195 (ruby) anon-rss:1kB oom_score_adj:1000" \
  "$((S+61)).0 h kernel: Out of memory: Killed process 201810 (java) anon-rss:1kB oom_score_adj:936"
expect_eq 'kernel: an unreadable log is said' 'log not readable here (journalctl -k); OOM not checked' \
  bash -c 'journalctl() { echo "No journal files were opened due to insufficient permissions." >&2; return 1; }; . "$1/lib.sh"; mut_oom_line "$2/memory.tsv" | sed -n "s/^# kernel: //p"' _ "$here" "$tmp/o-oom"
# --- one mutant per occurrence: sites.awk, mutate.awk, the writer -------
#
# The line is lenovo-server's 702/703, `diff3.cr:122`: two `<` on one
# line used to be two IDENTICAL sites, both mutating the first `<`.
mkdir -p "$tmp/occ/src"
printf 'def f\n      while i < b_mid.size || j < o_mid.size\nend\n' > "$tmp/occ/src/o.cr"
expect_eq 'sites: each occurrence its own site' '< <#2/0' \
  bash -c 'cd "$2"; s="$(grep -Hn "" src/o.cr | awk -f "$1/mask.awk" -f "$1/sites.awk")"; printf "%s/%s" "$(printf "%s\n" "$s" | grep CMP_BOUNDARY | cut -d: -f4 | tr "\n" " " | sed "s/ $//")" "$(printf "%s\n" "$s" | sort | uniq -d | grep -c .)"' _ "$here" "$tmp/occ"
# Two occurrences, two different trees -- each edit on its own `<` --
# and a third that the line does not have refused, never quietly read as
# the first. One case, because one count decides all three.
expect_eq 'mutate: one tree per occurrence' 'while i <= b_mid.size || j < o_mid.size|while i < b_mid.size || j <= o_mid.size|MUTATE-FAILED token not found outside literals' \
  bash -c 'm() { awk -v OP=CMP_BOUNDARY -v TOK="$1" -v LN=2 -f "$H/mask.awk" -f "$H/mutate.awk" "$F" 2>/dev/null | sed -n 2p | sed "s/^ *//"; }; H="$1"; F="$2"; c="$(awk -v OP=CMP_BOUNDARY -v TOK="<#3" -v LN=2 -f "$H/mask.awk" -f "$H/mutate.awk" "$F" 2>&1 >/dev/null)"; printf "%s|%s|%s" "$(m "<")" "$(m "<#2")" "$c"' _ "$here" "$tmp/occ/src/o.cr"
# Two survivors of one token on one line are two keys, and the writer's
# token check reads `<#2` as `<`.
git -C "$tmp/occ" init -q . && git -C "$tmp/occ" add -A \
  && git -C "$tmp/occ" -c user.email=selftest@burl -c user.name=selftest commit -q -m occ
printf 'n\tfile\tline\top\ttoken\tlanded\taffine\tbuild\tverdict\tkillers\tsecs\n1\tsrc/o.cr\t2\tCMP_BOUNDARY\t<\tyes\tspec/o_spec.cr\t0\tSURVIVED\t\t9\n2\tsrc/o.cr\t2\tCMP_BOUNDARY\t<#2\tyes\tspec/o_spec.cr\t0\tSURVIVED\t\t9\n' > "$tmp/occ-results.tsv"
expect_eq 'writer: two occurrences, two keys' 2 \
  bash -c 'bash "$1/survivors.sh" "$2" "$3" HEAD whole | grep -v "^#" | cut -f1 | sort -u | grep -c .' _ "$here" "$tmp/occ-results.tsv" "$tmp/occ"
# And a sites file from the OLD awk, repeats and all, is refused.
printf 'src/o.cr:2:CMP_BOUNDARY:<\nsrc/o.cr:2:CMP_BOUNDARY:<\n' > "$tmp/sites-dup.txt"
expect_refusal 'sites: a repeated site refuses' 'appear more than once' \
  mut_sites_unique_or_refuse "$tmp/sites-dup.txt"
printf 'src/o.cr:2:CMP_BOUNDARY:<\nsrc/o.cr:2:CMP_BOUNDARY:<#2\n' > "$tmp/sites-uniq.txt"
expect_ok      'sites: numbered occurrences pass' \
  mut_sites_unique_or_refuse "$tmp/sites-uniq.txt"

# --- one definition of code: mask.awk (lane-mutmask) ----------------------
#
# sites.awk and mutate.awk read code through ONE mask, so a site exists
# exactly when mutate.awk can apply it. Each fixture in
# `fixtures/mask/` is one mechanism of that mask, shaped like the line at
# e2962e7c that the two old definitions disagreed on. Each case asserts
# the exact sites (line:token), that every one applies, and that each
# gives a different tree. One mechanism per case, so neutering one goes
# red in one place.
#
#     mprobe <fixture> [awk]  ->  "<line:token ...>|applied <ok>/<n>|trees <distinct>"
mfix="$here/fixtures/mask"
mprobe() {
  local fx="$1" a="${2:-awk}" s n=0 ok=0 sums="" f ln op tok out
  s="$(cd "$mfix" && grep -Hn '' "$fx" | "$a" -f "$here/mask.awk" -f "$here/sites.awk")"
  while IFS=: read -r f ln op tok; do
    [ -n "$f" ] || continue
    n=$((n+1))
    out="$(cd "$mfix" && "$a" -v OP="$op" -v TOK="$tok" -v LN="$ln" -f "$here/mask.awk" -f "$here/mutate.awk" "$f" 2>&1)"
    case "$out" in *MUTATE-FAILED*) ;; *) ok=$((ok+1)) ;; esac
    sums="$sums$(printf '%s' "$out" | cksum)
"
  done <<< "$s"
  printf '%s|applied %s/%s|trees %s' "$(printf '%s\n' "$s" | cut -d: -f2,4 | tr '\n' ' ' | sed 's/ $//')" \
    "$ok" "$n" "$(printf '%s' "$sums" | sort -u | grep -c .)"
}
# `<` and `>` INSIDE a string with \" escapes are not code; a `||`
# BETWEEN two such strings is (tools.cr:1333/1419/1420, html_export.cr:425).
expect_eq 'mask: escaped quotes in a string' '2:< 2:if 3:|||applied 3/3|trees 3' mprobe escaped-strings.txt
# A char literal's closing quote is found by its escape, never the next
# quote. Lines 1-3 have the shapes of the source lines that met it
# (spell.cr:199 and :225, burl-ff F3; table_source.cr:181). A misread
# quote mostly falls back to code, so on those lines alone the case
# would pass with escapes neutered. Lines 4-6 are where the escape rules
# alone decide: read without them, a stray quote pairs with the next `,`
# and the `<` or `>` after it becomes code. No token repeats on a line,
# so this case does not depend on `#k` numbering.
expect_eq 'mask: char literals with escapes' '1:== 1:!= 1:&& 1:|| 2:unless 3:== 3:!= 3:&& 3:|||applied 9/9|trees 9' mprobe char-literals.txt
# A percent literal is a literal; its #{} is code, once (footer.cr:245).
expect_eq 'mask: percent literals' '1:< 1:if 2:|||applied 3/3|trees 3' mprobe percent-literals.txt
expect_eq 'mask: interpolation is code' '1:< 1:|| 1:unless|applied 3/3|trees 3' mprobe interpolation.txt
# A string that spans lines: its second line is not code.
expect_eq 'mask: a string across lines' '3:<|applied 1/1|trees 1' mprobe multiline-string.txt
# A heredoc body is not code, and the line after its terminator is.
expect_eq 'mask: a heredoc' '4:<|applied 1/1|trees 1' mprobe heredoc.txt
# A macro branch Linux never compiles is not code: the darwin side of
# `{% if flag?(:darwin) %}` and the else side of `{% if flag?(:linux) %}`.
# Their mutants could only survive on the Linux run box (mac_open.cr,
# app.cr:1374). The nested `{% unless %}...{% end %}` on lines 4-6 must
# not close the darwin branch, so line 7 is masked too. The darwin
# block's else (line 9), the linux branch (line 12) and the line after
# the blocks are code, and so are the two `{% if %}` lines: Linux
# evaluates them, and inverting one changes what Linux compiles.
expect_eq 'mask: darwin-gated macro branches' '1:< 2:if 9:<= 11:if 12:!= 16:>|applied 6/6|trees 6' mprobe darwin-gate.txt
# A regex literal is a literal: the `>` inside line 1's pattern is the
# shape of citations.cr:23. A `/` after a value is division (line 2), an
# escaped `\/` does not end the pattern (line 3), its #{} is code (line
# 4), and `//` is integer division, not an empty pattern (line 5). A
# `/` misread as a pattern masks the rest of its own line only (line 6
# reads `"s" / 2` that way, the masked string leaving `=` before the
# `/`), so line 7 is code. A method name ending in `?` or `!`
# ends a value, so lines 8 and 9 are division and their `<` is a site
# (burl-ff F1); a keyword does not (line 10, F2), unless it follows `.`
# and names a method (line 11). Lines 12-19 and 22-26 put a pattern
# after each other reserved word that can precede an expression, so each
# line's only `<` site is the one after the pattern; `next` and `break`
# also start an early exit. A keyword is a whole identifier: `motif` and
# `undo` end in `if` and `do` and are values, so lines 20 and 21 are
# division. Lines 27-39 are the thirteen reserved words after which `/`
# is division or a method name, so each `<` there is a site. `yield`
# decides by spacing, as Crystal does: `yield / 2` divides (line 40) and
# `yield /a<b/` is a pattern (line 41). `end` closes a value, so the
# `/` after `begin ... end` is division (line 42).
expect_eq 'mask: regex literals' '1:< 1:if 2:> 3:&& 4:> 5:> 7:< 8:< 9:< 10:< 11:< 12:< 13:< 14:< 15:< 15:guard 16:< 16:guard 17:< 18:< 19:< 20:< 21:< 22:< 23:< 24:< 25:< 26:< 27:< 28:< 29:< 30:< 31:< 32:< 33:< 34:< 35:< 36:< 37:< 38:< 38:true 39:< 39:false 40:< 41:< 42:<|applied 46/46|trees 46' mprobe regex-literal.txt
# `->` is a proc arrow, `class X < Y` inheritance and `def <=` an
# operator's definition: none is a comparison. The case reads the sites
# AND the edit of line 1, because the old reading edited the arrow
# (`->=(x ...`) and left the comparison alone.
arrow_probe() {
  printf '%s|%s' "$(mprobe arrow-inheritance.txt)" \
    "$(cd "$mfix" && awk -v OP=CMP_BOUNDARY -v TOK=">" -v LN=1 -f "$here/mask.awk" -f "$here/mutate.awk" arrow-inheritance.txt | sed -n 1p)"
}
expect_eq 'mask: arrow, inheritance, def <=' '1:> 3:<|applied 2/2|trees 2|  f = ->(x : Int32) { x >= 1 }' arrow_probe
# The mask's state is per FILE: a heredoc left open at the end of one
# file must not mask the next.
expect_eq 'mask: state resets per file' 'reset-b.txt:1:CMP_BOUNDARY:<' \
  bash -c 'cd "$2"; grep -Hn "" reset-a.txt reset-b.txt | awk -f "$1/mask.awk" -f "$1/sites.awk" | grep "^reset-b"' _ "$here" "$mfix"
# lenovo-server's awk is mawk 1.3.4; these cases run gawk. Every
# fixture's sites and edits must read the same under both. A missing
# mawk is a failure, not a skip: a skip passes the case it exists for.
# Both awks are named: a host whose `awk` IS mawk (lenovo) would
# otherwise compare mawk with itself and pass. Every fixture in the
# directory is read, not a list of them, and the reset pair is read
# through the two-file pipeline that is its point.
mawk_same() {
  command -v mawk >/dev/null || { echo no-mawk; return; }
  command -v gawk >/dev/null || { echo no-gawk; return; }
  local fx n=0 pair
  for fx in "$mfix"/*.txt; do
    fx="${fx##*/}"; n=$((n+1))
    [ "$(mprobe "$fx" gawk)" = "$(mprobe "$fx" mawk)" ] || { echo "differs: $fx"; return; }
  done
  [ "$n" -ge 11 ] || { echo "read $n fixtures, expected at least 11"; return; }
  pair() { (cd "$mfix" && grep -Hn '' reset-a.txt reset-b.txt | "$1" -f "$here/mask.awk" -f "$here/sites.awk"); }
  [ "$(pair gawk)" = "$(pair mawk)" ] || { echo "differs: the reset pair"; return; }
  echo same
}
expect_eq 'mask: mawk reads it as gawk does' same mawk_same

# The status reaches the caller and the output reaches the log -- the
# two halves a redirect around the call swapped, which left every `rc`
# empty on master and `DID-NOT-FINISH` unreachable.
expect_eq 'run: status to caller, output to log' 3/out \
  bash -c '. "$1/lib.sh"; rc="$(mut_run_logged 5 "$2/r.tsv" "$2" "$2/run.log" -- bash -c "echo out; exit 3")"; printf "%s/%s" "$rc" "$(cat "$2/run.log")"' _ "$here" "$tmp"

# --- the per-mutant build entry: mut_write_entry (lib.sh) ---------------
#
# **Compared with Crystal's own glob, not with this file's idea of it.**
# The entry is right exactly when it is `crystal spec`'s file set, so the
# oracle is the compiler. Two trees, so each guard owns one case:
#
#   set/   specs at three depths and one under a hidden directory, and NO
#          non-spec file -- the completeness and hidden-path cases.
#   clash/ two specs and a non-spec helper that redefines a spec's
#          constant, which is the shape of seed_large.cr (`already
#          initialized constant Burl::VERSION`) -- the non-spec case.
command -v crystal >/dev/null 2>&1 || {
  echo "selftest: REFUSING -- crystal is not on PATH, and the entry cases compare" >&2
  echo "  with Crystal's own glob. Skipping them would pass a generator nobody checked." >&2
  exit 2; }
export CRYSTAL_CACHE_DIR="${MUT_SELFTEST_CRYSTAL_CACHE:-$tmp/crystal-cache}"
set_t="$tmp/set"; mkdir -p "$set_t/spec/sub/deeper" "$set_t/spec/.hidden"
echo 'A = 1' > "$set_t/spec/a_spec.cr"; echo 'B = 1' > "$set_t/spec/sub/b_spec.cr"
echo 'C = 1' > "$set_t/spec/sub/deeper/c_spec.cr"; echo 'D = 1' > "$set_t/spec/.hidden/d_spec.cr"
# A symlinked spec, which Crystal's glob includes and `find -type f` drops
# (burl-ff). The target is outside spec/, so only the link can list it.
mkdir -p "$tmp/elsewhere"; echo 'E = 1' > "$tmp/elsewhere/e.cr"
ln -s "$tmp/elsewhere/e.cr" "$set_t/spec/sub/e_spec.cr"
( cd "$set_t" && crystal eval 'puts Dir["spec/**/*_spec.cr"].join("\n")' ) 2>/dev/null \
  | sed 's|^spec/||' | LC_ALL=C sort > "$tmp/set-crystal.txt"
mut_write_entry "$set_t" 2>/dev/null
sed -n 's|^require "\./\(.*\)"$|\1|p' "$set_t/spec/__mut_entry.cr" | LC_ALL=C sort > "$tmp/set-entry.txt"
# The oracle itself, asserted before it is used: an empty Crystal answer
# would make both comparisons below vacuously true.
expect_eq 'entry: crystal glob answered'        yes bash -c '[ "$(grep -c . "$1")" -ge 3 ] && echo yes' _ "$tmp/set-crystal.txt"
expect_eq 'entry: every spec crystal compiles'  "" bash -c 'LC_ALL=C comm -23 "$1" "$2" | tr "\n" " "' _ "$tmp/set-crystal.txt" "$tmp/set-entry.txt"
expect_eq 'entry: nothing crystal spec skips'   "" bash -c 'LC_ALL=C comm -13 "$1" "$2" | tr "\n" " "' _ "$tmp/set-crystal.txt" "$tmp/set-entry.txt"

clash="$tmp/clash"; mkdir -p "$clash/spec/support"
echo 'A = 1' > "$clash/spec/a_spec.cr"; echo 'VERSION = 1' > "$clash/spec/b_spec.cr"
echo 'VERSION = 2' > "$clash/spec/support/seed.cr"
# The fixture fired: `require "./**"` on this tree fails the way master's
# ui entry did. Without this, the case below could pass on a tree that
# never clashed.
echo 'require "./**"' > "$clash/spec/__glob_entry.cr"
expect_refusal 'entry: ./** breaks on the clash'  'already initialized constant' \
  bash -c 'cd "$1" && crystal build --no-codegen spec/__glob_entry.cr' _ "$clash"
rm -f "$clash/spec/__glob_entry.cr"
mut_write_entry "$clash" 2>/dev/null
expect_ok      'entry: a non-spec file cannot break it' \
  bash -c 'cd "$1" && crystal build --no-codegen spec/__mut_entry.cr' _ "$clash"
mkdir -p "$tmp/nospecs/spec"; echo 'not crystal' > "$tmp/nospecs/spec/README"
expect_refusal 'entry: a spec dir with no specs' 'holds no *_spec.cr' \
  mut_write_entry "$tmp/nospecs"

# --- the per-mutant build: mut_build (lib.sh), burl-ff F1 --------------
#
# A fake `nix` first on PATH, so the real function runs and only the
# thing it calls is replaced. Two shapes: crystal refusing the mutant
# (its `Error:` line), and nix itself failing before crystal ran.
#
# **The shebang is bash's absolute path, not `/usr/bin/env bash`**: the
# nix sandbox has no `/usr/bin/env`, so a fake written that way never
# runs there. It failed with 127 -- and "nix failing is refused" PASSED
# on it, because an unrunnable fake also refuses. "a build that passes"
# is what caught it, and it stays as the fake's liveness control.
fake="$tmp/fakebin"; mkdir -p "$fake"
printf '#!%s\n' "$(command -v bash)" > "$fake/nix"
cat >> "$fake/nix" <<'FAKE'
# Every invocation counted, when asked, so a case can count the builds
# a guard actually made rather than infer them from what it returned.
[ -n "${FAKE_NIX_COUNT:-}" ] && echo x >> "$FAKE_NIX_COUNT"
# Whether the run lock is held while nix runs, when asked: a lock of our
# own on the file fails while run.sh holds it.
[ -n "${FAKE_NIX_LOCK:-}" ] && \
  { flock -n "$FAKE_NIX_LOCK" true && echo free || echo held; } >> "$FAKE_NIX_LOCK.probes"
case "${FAKE_NIX:-}" in
  compiler) printf 'In src/x.cr:1:1\n\n 1 | x\n     ^\nError: undefined local variable or method x\n'; exit 1 ;;
  nixfails) printf "error: cannot open connection to remote store 'daemon'\n"; exit 1 ;;
  # Exit 0 and save nothing, so a caller that trusts the status alone
  # is caught.
  noprofile) exit 0 ;;
esac
# `nix build <flake>#burl-ui-help-text --print-out-paths`: writes a file and
# names it, as the real one names a store path. FAKE_HELP_TEXT sets what is
# in it; an empty string makes the empty file the guard must refuse.
if [ "${1:-}" = build ]; then
  printf "%s" "${FAKE_HELP_TEXT-fake help page}" > "$(dirname "$0")/help.out"
  printf "%s\n" "$(dirname "$0")/help.out"; exit 0
fi
# `--profile <path>` saves the shell as the real one does: the profile
# and its `-1-link`. Each save is recorded when asked, with how many
# `-7-link`s (a killed run's leftovers, planted by a case) were there.
while [ $# -gt 0 ]; do
  if [ "$1" = --profile ]; then
    [ -n "${FAKE_NIX_PROFILES:-}" ] && \
      echo "$2 stale=$(ls "$(dirname "$2")" | grep -c -- '-7-link$')" >> "$FAKE_NIX_PROFILES"
    : > "$2"; : > "$2-1-link"; break
  fi
  shift
done
exit 0
FAKE
chmod +x "$fake/nix"
expect_eq 'build: the compiler Error is STILLBORN' STILLBORN \
  env PATH="$fake:$PATH" FAKE_NIX=compiler bash -c '. "$1/lib.sh"; mut_build "$2" x "$2/b1.log"' _ "$here" "$tmp"
expect_eq 'build: a build that passes'          BUILT \
  env PATH="$fake:$PATH" FAKE_NIX=ok bash -c '. "$1/lib.sh"; mut_build "$2" x "$2/b2.log"' _ "$here" "$tmp"
expect_refusal 'build: nix failing is refused'  "exited 1 with no compiler 'Error:' line" \
  env PATH="$fake:$PATH" FAKE_NIX=nixfails bash -c '. "$1/lib.sh"; mut_build "$2" x "$2/b3.log"' _ "$here" "$tmp"

# --- each shard's dev shell, saved once: mut_dev_env (lane-mutleak) -----
#
# The saved profile is what every later `nix develop` enters, so the
# path it echoes must be the file nix wrote, and absolute: the loop
# enters it from inside the shard directory.
expect_eq 'devenv: the saved profile, absolute' "$tmp/de1" \
  env PATH="$fake:$PATH" FAKE_NIX=ok bash -c '. "$1/lib.sh"; cd "$2" && mut_dev_env "$2" x de1 "$2/de1.log"' _ "$here" "$tmp"
expect_refusal 'devenv: nix failing is refused'  'could not save the dev shell' \
  env PATH="$fake:$PATH" FAKE_NIX=nixfails bash -c '. "$1/lib.sh"; mut_dev_env "$2" x "$2/de2" "$2/de2.log"' _ "$here" "$tmp"
expect_refusal 'devenv: no profile is refused'   'could not save the dev shell' \
  env PATH="$fake:$PATH" FAKE_NIX=noprofile bash -c '. "$1/lib.sh"; mut_dev_env "$2" x "$2/de3" "$2/de3.log"' _ "$here" "$tmp"
# Every profile link goes, of both shards and any generation, and
# nothing else in the directory does.
mkdir -p "$tmp/dd"
for f in mut-dev-env-backend mut-dev-env-backend-1-link mut-dev-env-backend-7-link \
         mut-dev-env-ui mut-dev-env-ui-1-link keep-me; do : > "$tmp/dd/$f"; done
expect_eq 'devenv: drop removes every link'  keep-me \
  bash -c '. "$1/lib.sh"; mut_drop_dev_envs "$2"; ls "$2"' _ "$here" "$tmp/dd"

# --- the ui help page: mut_write_help (lib.sh) --------------------------
#
# The runner's dev shell has no buildPhase, so `ui/generated/burl-ui-help.txt`
# was absent and three examples failed in every run (14f2e610, on the box).
# The page must land where `HelpText` reads it, byte for byte, and an empty
# one must be refused, because an empty page IS the failure.
hw="$tmp/helpw"; mkdir -p "$hw/ui"
expect_eq 'help: the page lands where it is read' 'fake help page' \
  env PATH="$fake:$PATH" FAKE_NIX=ok bash -c '. "$1/lib.sh"; mut_write_help "$2" && cat "$2/ui/generated/burl-ui-help.txt"' _ "$here" "$hw"
expect_eq 'help: and is writable, as a store copy is not' yes \
  bash -c '[ -w "$1/ui/generated/burl-ui-help.txt" ] && echo yes' _ "$hw"
rm -rf "$hw/ui/generated"
expect_refusal 'help: an empty page is refused'   'missing or empty' \
  env PATH="$fake:$PATH" FAKE_NIX=ok FAKE_HELP_TEXT= bash -c '. "$1/lib.sh"; mut_write_help "$2"' _ "$here" "$hw"
expect_eq 'help: a refusal writes no page' 0 \
  bash -c 'ls "$1/ui/generated" 2>/dev/null | grep -c .' _ "$hw"
expect_refusal 'help: nix failing is refused'     'could not build packages.burl-ui-help-text' \
  env PATH="$fake:$PATH" FAKE_NIX=nixfails bash -c '. "$1/lib.sh"; mut_write_help "$2"' _ "$here" "$hw"

# run.sh's own handling, through the fake nix (burl-support on
# 48711e38): a real run.sh on a synthetic repo, which refuses after the
# profiles are saved and before the loop. A killed run's link is planted
# first. The run must save both shells (the case's liveness), find no
# leftover when it does (the drop before the run), and leave no link
# (the drop on exit).
rr="$tmp/runrepo"
mkdir -p "$rr/backend/src" "$rr/backend/spec" "$rr/ui/spec"
echo 'x = 1 < 2' > "$rr/backend/src/a.cr"
# Two specs a shard, so the `entry: every spec` arm (which drops the
# first) leaves this case's path unchanged and stays its own.
for s in backend/spec/a_spec.cr backend/spec/b_spec.cr ui/spec/a_spec.cr ui/spec/b_spec.cr; do
  echo 'require "spec"' > "$rr/$s"; done
echo '__mut_entry.cr' > "$rr/.gitignore"
# As in the real tree (`ui/.gitignore`): the generated help page is ignored, so
# the clean-tree guard of a second run does not see the first run's copy.
echo '/generated/' > "$rr/ui/.gitignore"
git -C "$rr" init -q . && git -C "$rr" add -A \
  && git -C "$rr" -c user.email=selftest@burl -c user.name=selftest commit -q -m 'run fixture'
printf '#rev %s\nbackend/src/a.cr:1:CMP_BOUNDARY:<\n' "$(git -C "$rr" rev-parse HEAD)" > "$tmp/run-sites.txt"
: > "$rr/.git/mut-dev-env-ui-7-link"
: > "$tmp/run-profiles"
expect_eq 'run: profiles dropped before and after' 'saved 2, stale 0, left 0' \
  bash -c 'env PATH="$1:$PATH" FAKE_NIX=ok FAKE_NIX_PROFILES="$2/run-profiles" CRYSTAL_CACHE_DIR="$2/run-cache" \
             bash "$3/run.sh" "$4" "$2/run-sites.txt" "$2/run-out" > "$2/run.log" 2>&1
           printf "saved %s, stale %s, left %s" "$(grep -c . "$2/run-profiles")" \
             "$(grep -c -v " stale=0$" "$2/run-profiles")" "$(ls "$4/.git" | grep -c mut-dev-env)"' \
  _ "$fake" "$tmp" "$here" "$rr"

# The run lock (burl-support, plan 310): a second run.sh on a worktree
# whose run is still going refuses before it touches anything. `flock`
# holds the lock for the length of the second run, standing in for the
# first. A killed run's link is planted again: a run that got as far as
# its drop would delete it, and one that got further would call nix,
# write its output dir or write the entry files.
# The run above leaves its entry files (only the loop's trap removes
# them), so they go first.
: > "$rr/.git/mut-dev-env-ui-7-link"
rm -f "$rr"/backend/spec/__mut_entry.cr "$rr"/ui/spec/__mut_entry.cr
: > "$tmp/lock-nix-count"
expect_eq 'run: a busy worktree refuses untouched' 'exit 14, in use, nix 0, out 0, entries 0, link 1' \
  bash -c 'env PATH="$1:$PATH" FAKE_NIX=ok FAKE_NIX_COUNT="$2/lock-nix-count" CRYSTAL_CACHE_DIR="$2/run-cache" \
             flock "$4/.git/mut-run.lock" bash "$3/run.sh" "$4" "$2/run-sites.txt" "$2/lock-out" > "$2/lock.log" 2>&1
           rc=$?
           printf "exit %s, %s, nix %s, out %s, entries %s, link %s" "$rc" \
             "$(grep -q "is in use" "$2/lock.log" && echo in use || echo silent)" \
             "$(grep -c . "$2/lock-nix-count")" "$(ls -d "$2/lock-out" 2>/dev/null | grep -c .)" \
             "$(ls "$4"/backend/spec "$4"/ui/spec | grep -c __mut_entry)" \
             "$(ls "$4/.git" | grep -c -- mut-dev-env-ui-7-link)"' \
  _ "$fake" "$tmp" "$here" "$rr"
# Without flock on PATH, the refusal names flock rather than claiming
# the worktree is in use. The lock function alone, on a PATH with no
# flock, so where run.sh calls it does not change this case.
nf="$tmp/noflock"; mkdir -p "$nf" "$tmp/nf-git"
expect_refusal 'run: no flock is named'           'flock (util-linux) is not on PATH' \
  bash -c '. "$1/lib.sh"; PATH="$2"; mut_lock_worktree_or_refuse "$3" w' _ "$here" "$nf" "$tmp/nf-git"
# Held for the run, not only taken: the fake nix tries the lock each time
# it is called. The same run is also the control for the case above: with
# the lock free, run.sh gets past it.
expect_eq 'run: the lock is held while it runs' 'past the lock, held at every nix call' \
  bash -c 'env PATH="$1:$PATH" FAKE_NIX=ok FAKE_NIX_LOCK="$4/.git/mut-run.lock" CRYSTAL_CACHE_DIR="$2/run-cache" \
             bash "$3/run.sh" "$4" "$2/run-sites.txt" "$2/held-out" > "$2/held.log" 2>&1
           p="$4/.git/mut-run.lock.probes"
           if grep -q "is in use" "$2/held.log"; then echo "refused as in use"
           elif [ "$(grep -c . "$p")" -eq 0 ]; then echo "nix never called"
           elif grep -q free "$p"; then echo "free at $(grep -c free "$p") of $(grep -c . "$p") nix calls"
           else echo "past the lock, held at every nix call"; fi' \
  _ "$fake" "$tmp" "$here" "$rr"

# --- a streak of unexplained crashes: mut_crash_streak_or_refuse --------
#
# crash.txt files in the shape mut_crash_readings writes: one that says
# nothing, and one explained by each of the three things that can.
crash() {                          # crash <file> <signal> <testcases> <signature>
  printf '# crashed: exit 1, signal %s\n# testcases recorded %s, baseline -\n# signature: %s\n' "$2" "$3" "$4" > "$1"
}
crash "$tmp/c-quiet" - 0 none
crash "$tmp/c-sig"   - 0 'Stack overflow'
crash "$tmp/c-tc"    - 4 none
crash "$tmp/c-segv"  SEGV 0 none
expect_refusal 'streak: three quiet crashes refuse' 'in a row died with no' \
  bash -c '. "$1/lib.sh"; for i in 1 2 3; do mut_crash_streak_or_refuse CRASHED "$2" || exit $?; done' _ "$here" "$tmp/c-quiet"
# A crash.txt that cannot be read explains nothing. A full disk, one of the
# environments this guard is for, leaves it empty or missing.
: > "$tmp/c-empty"
expect_refusal 'streak: three empty files refuse' 'in a row died with no' \
  bash -c '. "$1/lib.sh"; for i in 1 2 3; do mut_crash_streak_or_refuse CRASHED "$2" || exit $?; done' _ "$here" "$tmp/c-empty"
expect_refusal 'streak: three missing files refuse' 'in a row died with no' \
  bash -c '. "$1/lib.sh"; for i in 1 2 3; do mut_crash_streak_or_refuse CRASHED "$2" || exit $?; done' _ "$here" "$tmp/c-missing"
# Never three quiet in a row: each explained crash between must reset.
expect_ok      'streak: an explained crash resets it' \
  bash -c '. "$1/lib.sh"; q="$2/c-quiet"
           for c in "$q" "$q" "$2/c-sig" "$q" "$q" "$2/c-tc" "$q" "$q" "$2/c-segv" "$q" "$q"; do
             mut_crash_streak_or_refuse CRASHED "$c" || exit $?; done' _ "$here" "$tmp"
# A row that ran no spec leaves the count alone. Compared with the same
# streak without it, so the case holds whether or not the threshold
# fires -- the threshold has its own case above.
expect_eq 'streak: a row that ran no spec leaves it' same \
  bash -c '. "$1/lib.sh"; q="$2/c-quiet"
           run() { MUT_CRASH_STREAK=0; for v in "$@"; do mut_crash_streak_or_refuse "$v" "$q" 2>/dev/null || { echo refused; return; }; done; echo ran; }
           want="$(run CRASHED CRASHED CRASHED)"
           for x in NOT-APPLIED STILLBORN NO-AFFINE AFFINE-UNUSABLE; do
             [ "$(run CRASHED CRASHED "$x" CRASHED)" = "$want" ] || { echo "differs at $x"; exit; }; done
           echo same' _ "$here" "$tmp"

# --- a STILLBORN streak's positive control: mut_stillborn_streak_or_refuse
#
# Through the fake nix, counting its invocations: the control is a
# build, so the count of builds is what says the control ran.
sb() {                             # sb <FAKE_NIX> <verdicts...> -> controls built
  local mode="$1"; shift
  : > "$tmp/sb-count"
  env PATH="$fake:$PATH" FAKE_NIX="$mode" FAKE_NIX_COUNT="$tmp/sb-count" \
    bash -c '. "$1/lib.sh"; t="$2"; shift 2
             for v in "$@"; do mut_stillborn_streak_or_refuse "$v" "$t" x "$t/ctl.log" 2>/dev/null || exit $?; done' \
    _ "$here" "$tmp" "$@" || { echo refused; return; }
  grep -c . "$tmp/sb-count"
}
S5="STILLBORN STILLBORN STILLBORN STILLBORN STILLBORN"; S4="STILLBORN STILLBORN STILLBORN STILLBORN"
expect_eq 'stillborn: the control runs at the fifth' 1 \
  bash -c "$(declare -f sb); fake=\"\$1\" tmp=\"\$2\" here=\"\$3\"; sb ok $S5" _ "$fake" "$tmp" "$here"
# After the fifth, four more: a control that passed must have reset the
# count, so no second control. A DIFFERENCE, so the threshold's own
# neutering (no controls at all, 0 - 0) does not turn this case red.
expect_eq 'stillborn: a passing control resets it' 0 \
  bash -c "$(declare -f sb); fake=\"\$1\" tmp=\"\$2\" here=\"\$3\"; a=\$(sb ok $S5); b=\$(sb ok $S5 $S4); echo \$((b - a))" _ "$fake" "$tmp" "$here"
expect_eq 'stillborn: a mutant that built resets it' 0 \
  bash -c "$(declare -f sb); fake=\"\$1\" tmp=\"\$2\" here=\"\$3\"; sb ok $S4 KILLED-BY-AFFINE $S4" _ "$fake" "$tmp" "$here"
expect_eq 'stillborn: NOT-APPLIED leaves it'    same \
  bash -c "$(declare -f sb); fake=\"\$1\" tmp=\"\$2\" here=\"\$3\"; [ \"\$(sb ok $S4 NOT-APPLIED STILLBORN)\" = \"\$(sb ok $S5)\" ] && echo same || echo differs" _ "$fake" "$tmp" "$here"
expect_refusal 'stillborn: an unbuildable tree refuses' 'does not build either' \
  env PATH="$fake:$PATH" FAKE_NIX=compiler bash -c '. "$1/lib.sh"; mut_stillborn_control "$2" x "$2/ctl.log"' _ "$here" "$tmp"

# --- the stopped-run watch: run-watch.sh (plan 310, lane-mutstop) ------
#
# A fake ssh runs the probe's remote half here, against a run dir under
# a fake remote home, so the remote half is what is tested and not a
# canned answer. A fake burl-mcp records each question it is asked.
# Each case counts those questions, because a watch that never asks and
# a run that never stops look the same.
printf '#!%s\n' "$(command -v bash)" > "$fake/ssh"
cat >> "$fake/ssh" <<'FAKE'
case "${FAKE_SSH:-}" in
  down) echo "ssh: connect to host x port 22: No route to host" >&2; exit 255 ;;
  motd) cat > /dev/null; echo "Welcome to the box"; exit 0 ;;
esac
HOME="$FAKE_SSH_HOME" bash -s
FAKE
printf '#!%s\n' "$(command -v bash)" > "$fake/burl-mcp"
cat >> "$fake/burl-mcp" <<'FAKE'
while IFS= read -r l; do
  case "$l" in
    *'"method":"initialize"'*)
      printf '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"x","capabilities":{},"serverInfo":{"name":"burl","version":"%s"}}}\n' "${FAKE_MCP_VERSION:-1.66.2}" ;;
    *'"method":"tools/call"'*)
      echo "$l" >> "$FAKE_MCP_CALLS"
      if [ -n "${FAKE_MCP_FAIL:-}" ]; then echo '{"jsonrpc":"2.0","id":2,"result":{"content":[],"isError":true}}'
      else echo '{"jsonrpc":"2.0","id":2,"result":{"content":[],"isError":false}}'; fi ;;
  esac
done
FAKE
chmod +x "$fake/ssh" "$fake/burl-mcp"
# A live process group, and the pgid of one that has exited.
setsid -f bash -c 'echo $$ > "$0"; exec sleep 600' "$tmp/alive.pid"
dead_pid="$(bash -c 'echo $$')"; dead_pid2="$(bash -c 'echo $$')"
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$tmp/alive.pid" ] && break; sleep 0.2; done
alive_pgid="$(cat "$tmp/alive.pid")"
wrun() {                           # wrun <case> <pgid> <last line>: a run dir for a case
  local d="$tmp/w-$1/home/mutation-run/run-x"; mkdir -p "$d" "$tmp/w-$1/state"
  echo "2026-10-30T11:55:29-04:00 watching pgid $2, window 10" > "$d/watchdog.log"
  printf '2026-10-30T11:55:29-04:00 chunk 3: from global mutant 5625\n%s\n' "$3" > "$d/supervisor.log"
  : > "$tmp/w-$1/calls"
}
watch() {                          # watch <case> [VAR=value...]: one tick, in that case's dirs
  local c="$1"; shift
  env PATH="$fake:$PATH" FAKE_SSH_HOME="$tmp/w-$c/home" FAKE_MCP_CALLS="$tmp/w-$c/calls" \
      MUTWATCH_MCP=burl-mcp MUTWATCH_BURL=x MUTWATCH_STATE="$tmp/w-$c/state" "$@" \
      bash "$here/run-watch.sh" >> "$tmp/w-$c/log" 2>&1
}
calls() { grep -c . "$tmp/w-$1/calls"; }
STOPLINE='2026-10-18T15:32:28-04:00 STOP: chunk 2 exited 9 (not a mutant crash)'
export -f wrun watch calls; export tmp here fake STOPLINE dead_pid2

wrun alive "$alive_pgid" '2026-10-30T12:00:00-04:00 chunk 3: from global mutant 5625'
expect_eq 'watch: a live run asks nothing'      'calls 0, running' \
  bash -c 'watch alive; watch alive; printf "calls %s, %s" "$(calls alive)" "$(grep -q "is running" "$tmp/w-alive/log" && echo running || echo silent)"'
# With no MUTWATCH_RUN the live run is the one watched, even after a
# file is written into an older run's dir, which moves that dir's mtime
# and not the live run's (burl-support W1).
wrun pick "$alive_pgid" '2026-10-30T12:00:00-04:00 chunk 3: from global mutant 5625'
old="$tmp/w-pick/home/mutation-run/run-old"; mkdir -p "$old"
echo "2026-10-20T00:00:00-04:00 watching pgid $dead_pid, window 10" > "$old/watchdog.log"
echo "$STOPLINE" > "$old/supervisor.log"
touch -d '2026-10-20 00:00' "$old/supervisor.log" "$old"
touch -d '2026-10-29 00:00' "$tmp/w-pick/home/mutation-run/run-x" "$tmp/w-pick/home/mutation-run/run-x/supervisor.log"
: > "$old/survivors.tsv"
expect_eq 'watch: the live run is the one picked' 'probed run-x' \
  bash -c 'watch pick; printf "probed %s" "$(grep -o "mutation-run/run-[a-z]*" "$tmp/w-pick/log" | head -n 1 | sed "s|.*/||")"'
# Three ticks on one stopped run, then a resumed run under a new pgid
# that stopped too: one question each.
wrun stop "$dead_pid" "$STOPLINE"
expect_eq 'watch: one question per stopped run' 'calls 1, stopped, line, then 2' \
  bash -c 'watch stop; watch stop; watch stop; a="$(calls stop)"
           k="$(grep -c "stopped (pgid" "$tmp/w-stop/calls")"; l="$(grep -c "chunk 2 exited 9" "$tmp/w-stop/calls")"
           echo "2026-10-30T13:00:00-04:00 watching pgid $dead_pid2, window 10" >> "$tmp/w-stop/home/mutation-run/run-x/watchdog.log"
           watch stop; watch stop
           printf "calls %s, %s, %s, then %s" "$a" "$([ "$k" = 1 ] && echo stopped || echo "kind $k")" \
             "$([ "$l" = 1 ] && echo line || echo "line $l")" "$(calls stop)"'
wrun done "$dead_pid" '2026-10-31T02:00:00-04:00 DONE: 6122 of 6122 sites, 0 recorded CRASHED'
expect_eq 'watch: a finished run asks what next' 'calls 1, finished' \
  bash -c 'watch done; printf "calls %s, %s" "$(calls done)" "$(grep -q "finished (pgid" "$tmp/w-done/calls" && echo finished || echo other)"'
wrun died "$dead_pid" '2026-10-30T12:00:00-04:00 chunk 3: from global mutant 5625'
expect_eq 'watch: a run gone with no line'      'calls 1, died' \
  bash -c 'watch died; printf "calls %s, %s" "$(calls died)" "$(grep -q "died without a STOP or DONE" "$tmp/w-died/calls" && echo died || echo other)"'
# Down for three ticks asks, a fourth does not; a read in between ends
# the outage, so the next three ask again.
wrun down "$alive_pgid" 'x'
expect_eq 'watch: unreachable asks after N'     '0 0 1 1 1 1 1 2' \
  bash -c 'for s in down down down down "" down down down; do watch down FAKE_SSH="$s" MUTWATCH_TRIES=3; printf "%s " "$(grep -c "could not be read" "$tmp/w-down/calls")"; done | sed "s/ $//"'
wrun motd "$alive_pgid" 'x'
expect_eq 'watch: a probe that reads nothing counts' 'calls 1, unreadable' \
  bash -c 'watch motd FAKE_SSH=motd MUTWATCH_TRIES=1; printf "calls %s, %s" "$(calls motd)" "$(grep -q "could not be read" "$tmp/w-motd/calls" && echo unreadable || echo other)"'
# Refused, then asked once a good writer is back: the refusal is not
# recorded as asked.
wrun oldmcp "$dead_pid" "$STOPLINE"
expect_eq 'watch: an old burl-mcp is refused'   'calls 0, refused, then 1' \
  bash -c 'watch oldmcp FAKE_MCP_VERSION=1.65.0; watch oldmcp FAKE_MCP_VERSION=dev; a="$(calls oldmcp)"
           watch oldmcp
           printf "calls %s, %s, then %s" "$a" "$(grep -c "REFUSING" "$tmp/w-oldmcp/log" | sed "s/^2$/refused/")" "$(calls oldmcp)"'
wrun failwrite "$dead_pid" "$STOPLINE"
expect_eq 'watch: a failed write is retried'    'calls 1, then 2' \
  bash -c 'watch failwrite FAKE_MCP_FAIL=1; a="$(calls failwrite)"; watch failwrite
           printf "calls %s, then %s" "$a" "$(calls failwrite)"'
kill -- "-$alive_pgid" 2>/dev/null

[ "$fail" = "0" ] && echo "mutation selftest: all guards refuse when they should, and accept when they should." || echo "mutation selftest: FAILURES above." >&2
exit "$fail"
