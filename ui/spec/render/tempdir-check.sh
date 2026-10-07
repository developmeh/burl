#!/usr/bin/env bash
#
# Refuse a shipped render artefact that carries a path under the build's
# temporary directory (ticket #107).
#
# ## What this is for, and why it is not the `sed` beside it
#
# `harness.sh` scrubs the two temp-path shapes that are known to reach a
# `.log` or a `.json`: the demo database's `mktemp -d` parent, and
# `File.tempname`'s `burl-attachment-<date>-<pid>-<rand>`. A scrub can
# only ever remove shapes somebody has already met.
#
# That is exactly how #107 grew. It was filed naming **one** file --
# `attachment-opened.log` -- and on the tree it was filed against that
# was true. Measured three weeks later across the 241 `burl-ui-render`
# outputs sitting in the nix store, the run at today's 427 scenarios
# carries **twelve**: that one log, plus eleven manifests whose file
# browser recorded `"directory": "/build/tmp.XXXXXXXXXX"`. A second
# mechanism, never reported, accumulating in silence for three weeks --
# because the only thing that ever complains is `nix build --rebuild`,
# and it complains identically whether one file differs or twelve.
#
# **So the scrub fixes the instances and this fixes the class.** A third
# shape appearing tomorrow fails the build on the run that introduces
# it, named, instead of being found by whoever next reaches for
# `--rebuild`.
#
# ## Why a whole-directory grep rather than a per-file rule
#
# The artefacts are `.png`, `.json` and `.log`, and the next one is not
# knowable from here. Grepping the directory rather than enumerating
# extensions means a new artefact kind is covered on the day it is
# added, which is the same argument `#205`'s refusal makes one directory
# over.
#
# `grep -r` on binary PNGs is deliberate rather than sloppy: a path
# written into a PNG's metadata is exactly as non-reproducible as one in
# a log, and `--binary-files=text` is what lets it be seen.
#
# ## Arguments
#
#   $1  the directory to check -- `$OUT_DIR`, which for the nix check is
#       `$out` itself
#   $2  the temporary directory whose paths are refused; `/build` inside
#       a nix sandbox, `$TMPDIR` outside one
#
# Both are required and named rather than defaulted, so that a caller
# that has not thought about the second cannot silently check nothing.
# Taking it as an argument is also what lets this be run against a
# *stored* output from a past build -- `/build` there, `/tmp` here --
# which is how it was verified to catch all twelve before it was wired
# in.
set -uo pipefail

if [ "$#" -ne 2 ] || [ -z "${1:-}" ] || [ -z "${2:-}" ]; then
  echo "usage: tempdir-check.sh <artefact-dir> <tempdir>" >&2
  echo "  both are required: a missing tempdir would check nothing and pass" >&2
  exit 2
fi

dir="$1"
tmp="${2%/}"

if [ ! -d "$dir" ]; then
  echo "FAIL: $dir is not a directory" >&2
  exit 2
fi

# Read off a file rather than a pipe, which is this repo's standing rule
# and has bitten `grep -q` here before: a producer writing more than a
# pipe buffer while `grep` stops reading early exits 141 under
# `pipefail` and is indistinguishable from a real failure.
hits="$(mktemp)"
found="$(mktemp)"
trap 'rm -f "$hits" "$found"' EXIT

grep -rl --binary-files=text -F -e "$tmp/" "$dir" > "$hits" 2>/dev/null || true

# **`$dir` itself is excluded, and finding that out cost the first run of
# this gate.** Outside a nix sandbox the harness writes into
# `$(mktemp -d)`, so `$OUT_DIR` is *itself* under `$tmp` -- and every log
# quotes it, because `burl-ui` announces "wrote manifest <OUT_DIR>/x.json"
# on every scenario. The first version refused all 428 artefacts on a
# `just render` for that reason alone, while passing in the sandbox where
# `$OUT_DIR` is a store path. A gate that fires on everything in one
# configuration and never in the other is worse than no gate: the
# configuration it is silent in is the one that ships.
#
# So a match is only a finding when it names something *other than* the
# artefact directory. That is also the honest rule rather than a
# convenience -- `$OUT_DIR` is the same string for every file in a given
# build and is whatever the caller chose, so it cannot be the thing that
# differs between two builds of one derivation.
#
# The match is the WHOLE path, and the exemption is "is `$OUT_DIR` or
# under it". It used to stop at the first component under `$tmp` and then
# ask whether that fragment contained `$OUT_DIR`, which holds only when
# `$OUT_DIR` sits directly under `$tmp` (the default `mktemp -d`); an
# explicit `$OUT_DIR` deeper down fired on every artefact (plan 283,
# lane-harnessclean). `index`, not a regex: `$OUT_DIR` is a path, not a
# pattern. A path that merely starts with `$OUT_DIR`'s name is not under it.
outdir="${dir%/}"
: > "$found"
while IFS= read -r file; do
  offenders="$(grep -ho --binary-files=text -E "[^ \"']*${tmp}/[A-Za-z0-9._/-]+" "$file" |
    awk -v d="$outdir" '{
      i = index($0, d); after = substr($0, i + length(d), 1)
      if (i && (after == "/" || after == "")) next
      print
    }' | sort -u)"
  [ -n "$offenders" ] || continue
  {
    printf '  %s\n' "${file#"$dir"/}"
    printf '%s\n' "$offenders" | sed 's/^/      /'
  } >> "$found"
done < "$hits"

if [ -s "$found" ]; then
  count="$(grep -c '^  [^ ]' "$found")"
  echo "FAIL: $count shipped artefact(s) carry a path under $tmp --"
  echo "      the output is not bit-reproducible and \`nix build --rebuild\`"
  echo "      will report this derivation as non-deterministic (#107)."
  cat "$found"
  echo "      Scrub it where it is written (see harness.sh), or stop shipping it."
  exit 1
fi

exit 0
