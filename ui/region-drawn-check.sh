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
# Promised and drawn by no frame: `panel.shader_offer`, alone. Drawn and not
# promised: **eight**, exactly `region-promise-check.sh`'s exemption
# table minus `panel.help` -- nine names found once by hand when that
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
panel.shader_offer|undrawn|`ShaderFeature::ENABLED` is `false`, so `ShaderInventory.by_name` answers empty for any database at all, an empty source set digests to nil, and `#shader_offer_visible?` cannot be true in a built binary whatever is opened. **No fixture can change that** -- this entry used to say no fixture carries a shader, which is true, is not the binding constraint, and is #516: a ticket scoped, assigned and worked to add a fixture that could not have helped. The right answer is flipping `ENABLED`, then a scenario; never a longer table.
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
# Parsed rather than hand-copied, so this script cannot disagree with the
# constant it is checking. `region-promise-check.sh` parses them with this same block
# and the two have to stay identical.
#
# ## Three shapes, because the formatter preserves all three (#528)
#
# The opener used to be spelled `%w\[` and nothing else, on the stated
# grounds that both blocks have had that shape since #140 and that
# `crystal tool format` keeps them in it. **The formatter keeps whichever
# shape the author wrote**, and the reserved list is declared
# `RESERVED = [] of String` -- so it never matched, parsed to zero names,
# and branch 3 below could not fire for either script.
#
# So: `NAME = %w[` over several lines, `NAME = %w[a b]` on one, and
# `NAME = ["a", "b"]` or `NAME = [] of String` as an array literal. A
# reader adding a fourth shape should expect this to refuse rather than
# to quietly parse nothing, which is what the located/parsed split below
# is for.
#
# ## Located and parsed are two facts and both are reported
#
# **An empty RESERVED is a legitimate state and an unlocatable RESERVED
# is not**, and the old guard could not tell them apart because it only
# ever asked `[ -s ]` of the promised file. Zero names is a fine answer
# to *"what is reserved"*; zero declarations means this script stopped
# reading the file it is about. They exit differently and they say
# different sentences, and neither is reachable from the other's cause.
promised_file="$work/promised"
reserved_file="$work/reserved"
located_file="$work/located"
awk -v promised="$promised_file" -v reserved="$reserved_file" \
    -v located="$located_file" '
  # Whitespace- and comma-separated, quotes stripped: one function for
  # `%w[a b]` and for `["a", "b"]`, because the only difference between
  # them is punctuation this throws away.
  function emit(s, where,   n, i, a) {
    gsub(/[",]/, " ", s)
    n = split(s, a, "[ \t\r]+")
    for (i = 1; i <= n; i++)
      if (a[i] != "") print a[i] > where
  }
  # First, so a comment mentioning either constant is prose and a
  # comment *inside* a list is not a name.
  /^[ \t]*#/ { next }
  /^[ \t]*(PROMISED|RESERVED)[ \t]*=/ {
    if ($0 ~ /^[ \t]*PROMISED/) { which = "PROMISED"; where = promised }
    else                        { which = "RESERVED"; where = reserved }
    rest = $0
    sub(/^[ \t]*[A-Z]+[ \t]*=[ \t]*/, "", rest)
    # **Located is recorded with how it was read**, which is the third
    # state the old guard had nowhere to put: a declaration that is
    # there and whose opener this does not recognise is neither
    # "missing" nor "empty", and reporting it as empty is how the #528
    # defect would come back wearing a new shape.
    if (!sub(/^%w\[/, "", rest) && !sub(/^\[/, "", rest)) {
      print which " unparsed" > located
      where = ""
      next
    }
    print which " ok" > located
    # `] of String` and `a b]` both end the list on its own line; `%w[`
    # and a bare `[` keep capturing.
    if (sub(/\].*$/, "", rest)) { emit(rest, where); where = ""; next }
    emit(rest, where)
    next
  }
  where && /^[ \t]*\]/ { where = ""; next }
  where { emit($0, where) }
' <"$regions_cr"
: >>"$promised_file"
: >>"$reserved_file"
: >>"$located_file"

promised_n="$(wc -l <"$promised_file")"
reserved_n="$(wc -l <"$reserved_file")"

# **Three states, three messages, and none of them reachable from
# another cause** -- which is the rule this pass is about and the reason
# #533 cost its reader an hour reading well-formed JSON.
#
#   missing   the declaration is not in the file     -> the awk stopped matching
#   unparsed  it is there and its opener is new      -> the awk needs the shape
#   ok        it was read; the count may still be 0  -> a real answer
for list in PROMISED RESERVED; do
  if grep -qx "$list unparsed" "$located_file"; then
    echo "region-drawn-check: located the $list declaration in $regions_cr and could" \
      "not read its shape. That is neither an empty list nor a missing" \
      "one: its opener is not %w[ and not [, so a population of zero" \
      "would be reported about a list that may hold anything. Teach the" \
      "awk above the new shape rather than deleting the check." >&2
    exit 2
  fi
  if ! grep -qx "$list ok" "$located_file"; then
    echo "region-drawn-check: could not locate the $list declaration in $regions_cr." \
      "That is not the same as finding no names in it -- this script did" \
      "not read the constant at all. Its shape changed and the awk above" \
      "did not; fix the awk rather than deleting the check." >&2
    exit 2
  fi
done

if [ "$promised_n" -eq 0 ]; then
  echo "region-drawn-check: located the PROMISED declaration in $regions_cr and" \
    "parsed no names out of it. An empty PROMISED would mean this build" \
    "promises no region at all, which is not a state this tree has; the" \
    "declaration's shape changed inside its opener." >&2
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
  # **Read by redirect, never as an awk file operand (#533).** An operand
  # whose name looks like `name=value` before its first `/` is a variable
  # assignment to awk, not a filename -- so a relative manifest_dir of
  # `out=/tmp/x` made this read **stdin** for all 417 manifests and
  # extract nothing, while the message below blamed the manifest's shape
  # and sent its reader to inspect JSON that was well formed the whole
  # time. Measured: the trap needs a *relative* path, because a leading
  # `/` disqualifies the operand from being an assignment.
  if ! awk '
    /^  "regions": \[$/ { inside = 1; next }
    inside && /^  \],?$/ { inside = 0; next }
    inside && /^      "name": "/ {
      line = $0
      sub(/^[^"]*"name": "/, "", line)
      sub(/".*$/, "", line)
      print line
    }
  ' <"$manifest" >>"$drawn"; then
    echo "region-drawn-check: could not read $manifest. This is not the" \
      "same report as reading it and finding no names -- the file could" \
      "not be opened at all, so nothing here is a statement about what" \
      "the render drew." >&2
    exit 2
  fi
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

# 5. A frame that draws a covering panel's region reports that panel as
#    the frame's overlay (#514).
#
# **The membership rule, missing on the day a panel was registered
# through one door and not the other.** burl used to declare a covering
# panel twice: `app_regions.cr` answered *what has ink in it*, and
# `App#modal_overlay` answered *what covers the frame* (the manifest's
# `overlay` key, row occlusion, the body's link cursor, the
# write-conflict hover, the shader offer's refusal of a press).
# `Mode::MergePreview` was in the first and not the second for its whole
# life. Since #571 slice 3 both are one declaration in the composition
# kit (`App#open_kit_panel`), so the pair cannot be written half-done any
# more. This rule stays because it asks the FRAMES, which is how every
# rule in this file audits a claim the code makes about itself.
#
# **Which panels it asks about, with no list.** It used to read a hand
# list of nine names, and the list had rotted: `panel.import_pick` (#520
# S3) and `panel.tracing` (#563 S6b) are covering panels, both joined
# after the list was written, and nothing checked them. Both were correct
# anyway, and that is the failure mode worth naming: a list that nobody
# is made to extend goes quiet rather than wrong. So the covering panels
# are now read off each frame: **a `panel.<name>` region drawn together
# with its `panel.<name>.border` ring is a covering panel.** The `panel.`
# prefix is ADR-0024 §10's namespace for panels, and it is not optional:
# the write-conflict hover card draws a ring too
# (`body.conflict_hover.border`), and it is a card inside the body that
# covers nothing. The first version of this rule keyed off the ring
# alone and went red on the real corpus, on `write-conflict-hover`.
# Every floating panel draws that
# ring (ADR-0024 §10 D2, `record_thin_outline("panel.<name>.border")` or
# the kit canvas's `#outline`), and neither offer strip has one, although
# both emit the umbrella `panel` region -- which is why the umbrella
# cannot be the test: the guidance offer emits it on frames with no
# overlay at all.
#
# **Which way it fails.** A covering panel drawn without its overlay, or
# with another one named, is RED, naming the frame. A covering panel
# that draws NO border ring is invisible here, which is the direction this
# fails *confident*. What covers it is the kit declaration: a panel's
# region and label are one object's answers.
frame_regions="$work/frame-regions"
panels_checked=0
: >"$work/panels-seen"

for manifest in "$manifest_dir"/*.json; do
  [ -e "$manifest" ] || continue
  # The readability test is here rather than around each awk because
  # this loop reads the same file twice, and the two reports a reader
  # needs to tell apart are "could not open it" and "opened it and found
  # nothing" -- not "which of the two reads failed". Both reads below
  # are redirects for #533's reason; this is the message half of it.
  if [ ! -r "$manifest" ]; then
    echo "region-drawn-check: could not read $manifest. This is not the" \
      "same report as reading it and finding no names in it." >&2
    exit 2
  fi
  # The frame's own overlay name, or empty for `"overlay": null`. Read
  # off that key rather than out of the `regions` array -- which is the
  # distinction this whole rule is about, and the one this script's own
  # header records getting wrong once already.
  overlay_name="$(awk '
    /^  "overlay": \{$/ { inside = 1; next }
    inside && /^  \},?$/ { inside = 0 }
    inside && /^    "name": "/ {
      line = $0
      sub(/^[^"]*"name": "/, "", line)
      sub(/".*$/, "", line)
      print line
      exit
    }
  ' <"$manifest")"
  awk '
    /^  "regions": \[$/ { inside = 1; next }
    inside && /^  \],?$/ { inside = 0; next }
    inside && /^      "name": "/ {
      line = $0
      sub(/^[^"]*"name": "/, "", line)
      sub(/".*$/, "", line)
      print line
    }
  ' <"$manifest" | sort -u >"$frame_regions"
  # The covering panels this frame draws: every name whose `.border`
  # ring is drawn in the same frame.
  while IFS= read -r panel; do
    [ -z "$panel" ] && continue
    case "$panel" in panel.*.border | panel) continue ;; panel.*) ;; *) continue ;; esac
    grep -qxF -- "$panel.border" "$frame_regions" || continue
    panels_checked=$((panels_checked + 1))
    echo "$panel" >>"$work/panels-seen"
    if [ -z "$overlay_name" ]; then
      print_rule
      echo "region-drawn-check: $(basename "$manifest" .json) draws the" \
        "$panel panel (its region and its $panel.border ring) and reports" \
        "no overlay. A covering panel's region and its overlay label come" \
        "from one kit declaration (App#open_kit_panel, ADR-0048): the" \
        "region feeds the 'no ink outside' rule, the overlay feeds row" \
        "occlusion, the body link cursor, the conflict hover and the" \
        "shader offer's refusal of a press. This is #514." >&2
      rc=1
    elif [ "$overlay_name" != "$panel" ]; then
      print_rule
      echo "region-drawn-check: $(basename "$manifest" .json) draws the" \
        "$panel panel and names its overlay '$overlay_name'. Two covering" \
        "panels in one frame, or the wrong one named." >&2
      rc=1
    fi
  done <"$frame_regions"
done

# ...and rule 5's own absence half: a corpus in which it found NO
# covering panel at all. Found by the support seat on d6f5be84, after
# this rule stopped reading a list: `panels_checked` was printed and
# never refused on. So renaming the `.border` suffix, moving the ring out
# of the kit canvas's `#outline`, or changing the `panel.` prefix would
# have made rule 5 examine nothing and pass, printing "0 covering-panel
# frame(s) checked" in the line nobody reads on a green run. Tightening
# the ring test cannot fix that, because the ring is also what separates
# a strip from a panel (`HostSurface`); the fix is to refuse a zero.
#
# **Held back by `--partial`, for rule 2's reason**: a holed corpus may
# simply be missing every panel frame, so "none found" is not a
# statement it can make. `REGION_DRAWN_MIN_PANELS` (default 1) is the
# seam `ui/region-check-selftest.sh` sets to 0 for fixtures that carry no
# panel, the way it once emptied the hand list this replaced. Nothing in
# the flake sets it.
min_panels="${REGION_DRAWN_MIN_PANELS:-1}"
if [ "$partial" -eq 0 ] && [ "$panels_checked" -lt "$min_panels" ]; then
  print_rule
  echo "region-drawn-check: rule 5 found $panels_checked covering-panel" \
    "frame(s) in $found_manifests, and needs at least $min_panels. It finds" \
    "a covering panel as a 'panel.<name>' region drawn with its" \
    "'panel.<name>.border' ring, so a corpus with none means the ring or" \
    "the prefix changed shape and this rule has stopped looking, not that" \
    "every overlay is right." >&2
  rc=1
fi

# ...and PER PANEL (the support seat, on slice 4): the zero refusal above
# counts (frame, panel) pairs, so 59 of 60 covering-panel frames going
# missing -- every frame of one panel whose ring stopped being drawn or
# was renamed -- still passes it. The hand list this rule used to read
# had an absence half for exactly this, and it went with the list. It is
# back, read from the data rule 2 already reads rather than from a list:
# every PROMISED `panel.<name>` whose `panel.<name>.border` is promised
# too is a covering panel, and a full corpus must show it as one --
# region and ring in one frame -- at least once, or this names it.
# `--partial` holds it back for rule 2's reason.
if [ "$partial" -eq 0 ]; then
  sort -u -o "$work/panels-seen" "$work/panels-seen"
  while IFS= read -r promised; do
    case "$promised" in panel.*.border | panel) continue ;; panel.*) ;; *) continue ;; esac
    grep -qxF -- "$promised.border" "$promised_file" || continue
    if ! grep -qxF -- "$promised" "$work/panels-seen"; then
      print_rule
      echo "region-drawn-check: $promised is promised with its" \
        "$promised.border ring, so it is a covering panel, and no frame" \
        "draws the two together. Either no scenario opens it any more, or" \
        "its ring stopped being recorded or changed its name -- and while" \
        "either is true, rule 5 cannot check its overlay." >&2
      rc=1
    fi
  done <"$promised_file"
fi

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
      "frame(s), $reserved_n reserved, $table_n tabled, $panels_checked covering-panel" \
      "frame(s) checked against their overlay" \
      "(both declarations located)"
  else
    echo "region-drawn-check: ok -- $drawn_n name(s) drawn across" \
      "$found_manifests frame(s), $promised_n promised, $reserved_n reserved," \
      "$table_n tabled, $panels_checked covering-panel frame(s) checked against" \
      "their overlay (both declarations located)"
  fi
fi
exit "$rc"
