#!/usr/bin/env bash
# Runs `tempdir-check.sh` against fixtures whose answers are known, in
# both directions (#107).
#
# ## Why this file exists at all
#
# `region-check-selftest.sh` next door states the rule and this is the
# same rule one gate over: **a check that has only ever been run against
# cases it passes is not known to be able to fail.** The gate it tests
# exists precisely because a silent failure went unnoticed for three
# weeks — #107 was filed naming one artefact and by the time anybody
# looked there were twelve — so a version of it that could not fail
# would be the original defect with more ceremony.
#
# ## And the green cases are not filler
#
# The first version of the gate refused **all 428 artefacts** on a local
# `just render`, because outside a nix sandbox the harness writes into
# `$(mktemp -d)` and so `$OUT_DIR` is itself under `$TMPDIR` — every log
# quotes it, since `burl-ui` announces "wrote manifest <OUT_DIR>/x.json"
# every scenario. In the sandbox `$OUT_DIR` is a store path and the same
# gate was silent. **Firing on everything in one configuration and never
# in the other** is the failure this file's `out_dir_is_under_tmp` case
# pins, and it was found by running the thing rather than by reading it.
#
# It needs no display, no Crystal and no render: it writes its own
# fixtures and runs a shell script over them, in milliseconds.
set -uo pipefail

gate="${1:?usage: tempdir-check-selftest.sh <path to tempdir-check.sh>}"
failures=0

# `$1` expected exit, `$2` a string the output must contain (empty for
# "say nothing about a file"), `$3` a label, then the directory and the
# tempdir to hand the gate.
expect() {
  local want="$1" saying="$2" label="$3" dir="$4" tmp="$5"
  local out status
  out="$(bash "$gate" "$dir" "$tmp" 2>&1)"
  status=$?
  if [ "$status" -ne "$want" ]; then
    echo "FAIL $label: exit $status, wanted $want"
    echo "$out" | sed 's/^/    /'
    failures=$((failures + 1))
    return
  fi
  if [ -n "$saying" ] && ! printf '%s' "$out" | grep -qF -- "$saying"; then
    echo "FAIL $label: exit $status as wanted, but the output never said" \
         "'$saying'"
    echo "$out" | sed 's/^/    /'
    failures=$((failures + 1))
    return
  fi
  echo "ok   $label"
}

root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT

# --- green: nothing to find --------------------------------------------

clean="$root/clean"
mkdir -p "$clean"
printf 'INFO: Window closed successfully\n' > "$clean/a.log"
printf '{"rows":2,"directory":"<scenario-tmpdir>"}\n' > "$clean/a.json"
expect 0 "" "clean output passes" "$clean" "/build"

# The case the first version of the gate got wrong. `$OUT_DIR` is under
# the tempdir and every artefact names it; nothing else does. That is a
# local `just render`, and it must pass.
under="$root/tmp.AbCdEf1234"
mkdir -p "$under"
printf 'burl: wrote manifest %s/a.json (2 rows)\n' "$under" > "$under/a.log"
printf 'burl: wrote screenshot %s/a.png (100 bytes)\n' "$under" >> "$under/a.log"
expect 0 "" "out_dir_is_under_tmp passes" "$under" "$root"

# The same, with `$OUT_DIR` two levels down rather than directly under the
# tempdir: a local `nix run .#verify-render -- <dir>` into a scratch tree
# (burl-3a, lane-vrender, 2026-10-06: every green run exited 1). The
# offender used to be cut at its first path component under the tempdir,
# so it never contained `$OUT_DIR` and the exemption above never matched.
nested="$root/scratch/run/out"
mkdir -p "$nested"
printf 'burl: wrote screenshot %s/a.png (100 bytes)\n' "$nested" > "$nested/a.log"
expect 0 "" "out_dir_nested_under_tmp passes" "$nested" "$root"

# The exemption is for `$OUT_DIR`'s own paths and nothing else: a foreign
# temp path in a file that also quotes the nested `$OUT_DIR` is still
# refused, and named.
mixed="$root/scratch/run/mixed"
mkdir -p "$mixed"
printf 'burl: wrote screenshot %s/a.png\nburl: opened %s/burl-scenario.Ab12Cd/scenario.burl\n' \
  "$mixed" "$root" > "$mixed/a.log"
expect 1 "burl-scenario.Ab12Cd" "a foreign path beside the nested out_dir is refused" "$mixed" "$root"

# And a path that only starts with `$OUT_DIR`'s name is not inside it: the
# exemption matches "$OUT_DIR/", not "$OUT_DIR".
sibling="$root/scratch/run/out2"
mkdir -p "$sibling"
printf 'burl: read %s-other/x.burl\n' "$sibling" > "$sibling/a.log"
expect 1 "out2-other" "a sibling of the out_dir is not exempt" "$sibling" "$root"

# --- red: each mechanism #107 found, separately ------------------------

# `File.tempname`'s attachment directory, quoted by the xdg-open failure
# that `attachment-opened` photographs. This is the one the ticket named.
attach="$root/attach"
mkdir -p "$attach"
printf 'burl: could not run xdg-open for /build/burl-attachment-20260914-10832-y7mwmm/outline.md: No such file\n' \
  > "$attach/attachment-opened.log"
expect 1 "attachment-opened.log" "attachment tempname is refused" "$attach" "/build"

# The harness's own `mktemp -d`, recorded by the file browser as its
# `directory`. Eleven manifests carried this and the ticket described
# none of them.
browser="$root/browser"
mkdir -p "$browser"
printf '{"rows":6,"directory":"/build/tmp.oc4jP96Rhd"}\n' \
  > "$browser/attach-browser-open.json"
expect 1 "attach-browser-open.json" "browser mktemp dir is refused" "$browser" "/build"

# A path inside a binary file. `--binary-files=text` is what makes this
# reachable, and without it a path written into image metadata would be
# the third mechanism nobody found.
binary="$root/binary"
mkdir -p "$binary"
printf '\211PNG\r\n\032\n\000\000tEXtSource\000/build/tmp.ZZZZZZZZZZ\000\001\002\003' \
  > "$binary/frame.png"
expect 1 "frame.png" "a temp path inside a binary file is refused" "$binary" "/build"

# Both mechanisms at once, counted rather than merely reported: the
# header is what a reader scans, and "1" when there are two is how
# twelve got read as one in the first place.
both="$root/both"
mkdir -p "$both"
cp "$attach/attachment-opened.log" "$both/"
cp "$browser/attach-browser-open.json" "$both/"
expect 1 "2 shipped artefact(s)" "the count is the number of files" "$both" "/build"

# --- refusals ----------------------------------------------------------

# A missing tempdir must not read as "nothing to check". This is the
# gate's own version of the rule it enforces: silence is the dangerous
# answer, so it is not an available one.
expect 2 "both are required" "a missing tempdir is refused, not defaulted" "$clean" ""
expect 2 "not a directory" "a missing directory is refused" "$root/nope" "/build"

if [ "$failures" -gt 0 ]; then
  echo "$failures tempdir-check selftest case(s) failed"
  exit 1
fi

echo "tempdir-check selftest: all cases passed"
