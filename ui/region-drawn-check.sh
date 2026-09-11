#!/usr/bin/env bash
# Holds `Regions::PROMISED` and the region names the render suite
# actually **drew** to each other, in both directions (#507 AC 13).
#
# ## Why this exists beside `region-promise-check.sh`
#
# That script reads *source literals*, and that is one mechanism with
# two failure modes pointing opposite ways:
#
#   - It can go **green with nothing drawing a name**, because a name
#     declared in a spelling it does not recognise is invisible to it.
#   - It can **refuse a declaration that is perfectly real**, for the
#     same reason, and say the name belongs in `RESERVED` when the
#     rectangle is on the screen.
#
# A fix that only addressed the second would have widened the grep and
# made the first worse. So the grep stays as what it is good at -- it
# costs milliseconds, needs no display, runs on darwin, and fails at
# edit time -- and **this** is the authority, because it does not model
# how a name reaches an emit. It asks the frames.
#
# The measurement that settled the shape, taken on 2026-09-10 over all
# 367 scenarios of that tree: **38 distinct region names drawn.**
# Promised and drawn by no frame: `shader_offer`, alone. Drawn and not
# promised: **eight**, exactly `region-promise-check.sh`'s exemption
# table minus `help_panel` -- nine names found once by hand when that
# script was written, sitting there ever since because nothing made them
# expire. They are promoted in `regions.cr` now.
#
# **A correction, kept here because this file is where a reader arrives
# first.** The first pass reported 44 names and five extra rectangles,
# and said the grep was "green while five real rectangles could not be
# decorated" -- `context_menu`, `file_menu`, `section_menu`,
# `spell_menu` and `view_menu`. That reading was wrong. It grepped every
# `"name"` in a manifest, and those five are `App#modal_overlay`'s
# labels for what *covers* the frame, reported under the manifest's
# `overlay` key; the same mistake produced an image called
# `nowhere.png`. **Scope the read to the `regions` array; a key name is
# not a schema.** The claim was retracted before it reached a permanent
# record, and `ui/region-check-selftest.sh` now builds a fixture
# manifest carrying both decoy keys, so reading them fails a case rather
# than being absent so nobody finds out.
#
# The headline was wrong and the finding under it was not: the silent
# half is still not the cheap half.
#
# ## The rule
#
#   Every region a frame draws is promised, and every promised region is
#   drawn by some frame.
#
# The second half is `regions.cr`'s own rule -- "a name is only promised
# if something draws into it" -- measured as an outcome for the first
# time. It has a corollary worth saying out loud: a promised region no
# scenario draws is a region no golden asserts, which is a coverage gap
# whether or not it is also a naming one.
#
# ## Run it by hand
#
#   bash ui/region-drawn-check.sh ui/src/burl_ui/regions.cr <manifest-dir>
#   bash ui/region-drawn-check.sh ui/src/burl_ui/regions.cr <dir> --partial
#
# where `<manifest-dir>` holds the `*.json` the render harness writes --
# `harness.sh`'s `$OUT_DIR`, which is where it calls this from. There is
# no separate render pass: the manifests already exist by the time the
# last scenario has been judged.
#
# `--partial` says the corpus is incomplete, and runs only the rules
# whose finding is a **presence**. Rule 2 below is the one it skips and
# argues why; the short version is that a failed scenario may have
# written no manifest, so "no frame draws this name" is not a statement
# a holed corpus can make, while "this name is in a manifest" is. The
# flag exists so that a red render run still reports a rectangle nobody
# can bind to, rather than reporting nothing because one half of the
# check could not be trusted.
#
# ## Exit codes off files, never off a pipe
#
# `grep` on a file with the result read back as text. #233: `grep -q`
# exits on its first match, SIGPIPEs the producer, and `pipefail` turns
# a *successful* match into exit 141.
set -uo pipefail

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "usage: $0 <regions.cr> <manifest-dir> [--partial]" >&2
  exit 2
fi

# `--partial` says the manifests are from a run that did not finish
# clean, so only the rules whose finding is a *presence* may be trusted.
# See rule 2 below for which one that excludes and why. `harness.sh`
# passes it on a red run and omits it on a green one, so a rectangle
# nobody can decorate is still reported when scenarios failed.
partial=0
if [ "${3:-}" = "--partial" ]; then
  partial=1
elif [ -n "${3:-}" ]; then
  echo "region-drawn-check: unknown argument: $3" >&2
  exit 2
fi

regions_cr="$1"
manifest_dir="$2"
manifest_dir="$2"

if [ ! -f "$regions_cr" ]; then
  echo "region-drawn-check: no such file: $regions_cr" >&2
  exit 2
fi
if [ ! -d "$manifest_dir" ]; then
  echo "region-drawn-check: no such directory: $manifest_dir" >&2
  exit 2
fi

# The table: one line per name that is drawn and not promised, or
# promised and drawn by no scenario, with what it is waiting for.
#
# **Checked in both directions**, like `region-promise-check.sh`'s, and
# for the reason that one gives: a line whose case has gone away is a
# line the next person copies. An entry naming a region that is now both
# promised and drawn fails as "resolved -- delete the line".
#
# Fields: name|direction|reason
#   direction `undrawn`   -- promised, no frame draws it
#   direction `unpromised`-- drawn, not in PROMISED
table() {
  cat <<'EOF'
shader_offer|undrawn|No scenario's fixture carries a `.burl` with a shader in it, so the offer strip is never drawn. The right answer is a scenario, not a longer table (#507 AC 13).
EOF
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

table_file="$work/table"
# `REGION_DRAWN_TABLE` replaces the table above with a file, and exists
# for `ui/region-check-selftest.sh` alone: that script runs this one
# against fixtures with names of its own, and the table is a statement
# about *this* tree, so a fixture has to be able to supply its own
# (empty) one. Nothing in the flake sets it. It is a seam for a test,
# not a way to silence a finding -- a table entry is one line and says
# why.
if [ -n "${REGION_DRAWN_TABLE:-}" ]; then
  cp "$REGION_DRAWN_TABLE" "$table_file"
else
  table >"$table_file"
fi

# --- the two lists in regions.cr -----------------------------------------
#
# The same awk `region-promise-check.sh` uses, for the reason it gives:
# parsed rather than hand-copied, so this script cannot disagree with the
# constant it is checking.
promised_file="$work/promised"
reserved_file="$work/reserved"
awk -v promised="$promised_file" -v reserved="$reserved_file" '
  /^[ \t]*PROMISED[ \t]*=[ \t]*%w\[/ { where = promised; next }
  /^[ \t]*RESERVED[ \t]*=[ \t]*%w\[/ { where = reserved; next }
  where && /^[ \t]*\]/               { where = ""; next }
  where {
    gsub(/[ \t\r]/, "", $0)
    if ($0 != "") print $0 > where
  }
' "$regions_cr"
: >>"$promised_file"
: >>"$reserved_file"

if [ ! -s "$promised_file" ]; then
  echo "region-drawn-check: parsed no PROMISED names out of $regions_cr." \
    "The constant's shape changed and this script did not; fix the awk" \
    "above rather than deleting the check." >&2
  exit 2
fi

# --- every name a frame drew ---------------------------------------------
#
# Scoped to the `regions` array rather than grepping the whole manifest
# for `"name"`. That is not fastidiousness: the manifest has a `"name"`
# key in its images array too, and a naive grep reports `nowhere.png` as
# a region -- measured, on `body-image-missing`.
drawn="$work/drawn"
: >"$drawn"
found_manifests=0
for manifest in "$manifest_dir"/*.json; do
  [ -e "$manifest" ] || continue
  found_manifests=$((found_manifests + 1))
  awk '
    /^  "regions": \[$/ { inside = 1; next }
    inside && /^  \],?$/ { inside = 0; next }
    inside && /^      "name": "/ {
      line = $0
      sub(/^[^"]*"name": "/, "", line)
      sub(/".*$/, "", line)
      print line
    }
  ' "$manifest" >>"$drawn"
done

if [ "$found_manifests" -eq 0 ]; then
  echo "region-drawn-check: no manifests in $manifest_dir. This check is" \
    "only meaningful over a render run that happened; a pass here would" \
    "be an absence measured against nothing." >&2
  exit 2
fi

sort -u "$drawn" >"$work/drawn.names"
if [ ! -s "$work/drawn.names" ]; then
  echo "region-drawn-check: read $found_manifests manifest(s) and no region" \
    "names at all. The manifest's shape changed and the awk above did" \
    "not; fix it rather than deleting the check." >&2
  exit 2
fi

rc=0
rule_printed=0
print_rule() {
  [ "$rule_printed" -eq 1 ] && return 0
  rule_printed=1
  cat >&2 <<'EOF'

region-drawn-check: the rule this enforces (#507 AC 13)

  Every region a frame draws is promised, and every promised region is
  drawn by some frame.

  Measured off the render manifests rather than off the source, so it
  is blind to how a name is spelled: a literal, a constant and an
  interpolation all reach `record_region` and all appear here
  identically. `ui/region-promise-check.sh` reads source literals and
  is the fast early warning; this one is the authority.

  A region drawn and not promised cannot be decorated -- ADR-0024 §1
  ignores an unknown target id and draws the default, so a shader bound
  to it is a silent no-op against a rectangle that is really there.

  A promised region no frame draws is `regions.cr`'s own rule failing
  the other way, and is also a region no golden asserts.

EOF
}

# 1. Drawn, and neither promised nor tabled.
while IFS= read -r name; do
  [ -z "$name" ] && continue
  if grep -qx -- "$name" "$promised_file"; then
    continue
  fi
  if grep -q -- "^${name}|unpromised|" "$table_file"; then
    continue
  fi
  print_rule
  echo "region-drawn-check: $name is drawn by a frame and is not in" \
    "PROMISED. Add it there -- a rectangle nothing can bind to fails" \
    "silently, which is the whole reason for this check." >&2
  rc=1
done <"$work/drawn.names"

# 2. Promised, and no frame draws it.
#
# **The one rule that needs the whole corpus, and the only one
# `--partial` skips.** Every other rule in this script asserts a
# *presence* -- this name really is in a manifest, this name really is
# in `PROMISED` -- and a presence stays true however many scenarios
# failed around it. This one asserts an *absence*, and an absence
# measured over a corpus with holes in it is not a finding: a scenario
# that failed may have written no manifest at all, so a name only that
# frame draws reads as drawn by nothing.
#
# Same lesson as #233's `grep -q`, approached from the other end. There
# the question was which way a match points before deciding how alarmed
# to be; here it is which way a rule points before deciding what
# evidence it may be run on. One gate over both halves would have made
# the cheap half wait for the expensive one's precondition, and a
# rectangle nobody can bind to would go unreported on every red run.
if [ "$partial" -eq 0 ]; then
  while IFS= read -r name; do
    [ -z "$name" ] && continue
    if grep -qx -- "$name" "$work/drawn.names"; then
      continue
    fi
    if grep -q -- "^${name}|undrawn|" "$table_file"; then
      continue
    fi
    print_rule
    echo "region-drawn-check: $name is in PROMISED and no scenario draws" \
      "it. Either write the scenario that does -- which is also the golden" \
      "nothing is asserting -- or move the name to RESERVED until" \
      "something draws it." >&2
    rc=1
  done <"$promised_file"
fi

# 3. Reserved, and a frame draws it after all.
while IFS= read -r name; do
  [ -z "$name" ] && continue
  if grep -qx -- "$name" "$work/drawn.names"; then
    print_rule
    echo "region-drawn-check: $name is in RESERVED and a frame draws it." \
      "The rectangle exists now, so move the name to PROMISED and add the" \
      ".rules line that asserts it." >&2
    rc=1
  fi
done <"$reserved_file"

# 4. Every table entry, in both directions.
while IFS='|' read -r name direction reason; do
  [ -z "${name:-}" ] && continue
  case "$name" in \#*) continue ;; esac
  promised=no
  drawn_now=no
  grep -qx -- "$name" "$promised_file" && promised=yes
  grep -qx -- "$name" "$work/drawn.names" && drawn_now=yes
  case "$direction" in
    undrawn)
      if [ "$drawn_now" = yes ]; then
        print_rule
        echo "region-drawn-check: the entry for $name says no frame draws" \
          "it, and one does now. Delete the line." >&2
        rc=1
      fi
      if [ "$promised" = no ]; then
        print_rule
        echo "region-drawn-check: the entry for $name says it is promised" \
          "and undrawn, and it is not in PROMISED any more. Delete the" \
          "line." >&2
        rc=1
      fi
      ;;
    unpromised)
      if [ "$promised" = yes ]; then
        print_rule
        echo "region-drawn-check: $name is tabled as unpromised and is now" \
          "promised. It was promoted; delete the line." >&2
        rc=1
      fi
      if [ "$partial" -eq 0 ] && [ "$drawn_now" = no ]; then
        print_rule
        echo "region-drawn-check: the entry for $name outlived what it" \
          "covered -- no frame draws that name any more. Delete the line." >&2
        rc=1
      fi
      ;;
    *)
      print_rule
      echo "region-drawn-check: the table entry for $name has direction" \
        "'$direction', which is neither 'undrawn' nor 'unpromised'." >&2
      rc=1
      ;;
  esac
done <"$table_file"

if [ "$rc" -eq 0 ]; then
  promised_n="$(grep -c . "$promised_file")"
  reserved_n="$(grep -c . "$reserved_file")"
  drawn_n="$(grep -c . "$work/drawn.names")"
  table_n="$(grep -c . "$table_file")"
  # The mode is in the line because a `--partial` pass is a weaker
  # statement than a plain one, and a log that does not say which it
  # made invites the stronger reading.
  if [ "$partial" -eq 1 ]; then
    echo "region-drawn-check: ok (presence half only -- the corpus is" \
      "incomplete, so $promised_n promised name(s) were not checked for" \
      "being drawn) -- $drawn_n name(s) drawn across $found_manifests" \
      "frame(s), $reserved_n reserved, $table_n tabled"
  else
    echo "region-drawn-check: ok -- $drawn_n name(s) drawn across" \
      "$found_manifests frame(s), $promised_n promised, $reserved_n reserved," \
      "$table_n tabled"
  fi
fi
exit "$rc"
