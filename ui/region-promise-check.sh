#!/usr/bin/env bash
# Holds `Regions::PROMISED` and the region names this build actually
# emits to each other, in both directions (#492; the nine names it has
# to exempt are #502's).
#
# ## The rule, which is the whole point of the script
#
#   Every region name the code emits is promised, and every promised
#   name is emitted.
#
# `regions.cr` states the second half already -- "**A name is only
# promised if something draws into it**", the rule `tree.scrollbar`,
# `body.scrollbar` and `divider.grab` were each dropped on -- and
# `regions_spec.cr` asserts it for exactly those three by hand. Nothing
# asserted the first half at all, and the first half is where the tree
# had drifted.
#
# ## Why the first half matters, which is not "a list is untidy"
#
# ADR-0024 §1: **an unknown target id is ignored and draws the
# default.** That rule exists so a `.burl` decorated by a newer burl
# still opens on an older one, and it is right. Turned on a name this
# build genuinely draws, it is a silent no-op: a shader bound to
# `settings_panel` -- a rectangle really on the screen, declared by
# `app_regions.cr` on every frame the settings panel is open -- does
# nothing at all. No error. No log line. Nothing to debug, because
# every part of the system is behaving as specified.
#
# It is latent only because `ShaderFeature::ENABLED` is false. Nothing
# is broken on screen today; everything is broken the day #250 unblocks.
#
# Nine names were in that state when this script was written, and none
# of them had been noticed in the year `PROMISED` has existed, because
# the two lists are in different files and nothing compared them. They
# are in the exemption table below, and **#502 is what empties it** --
# that ticket's job is already "every `app_*.cr` reopening `App` names a
# region it draws", which is this sentence with the nine as its
# worked examples. Until then the table doubles as a progress bar on the
# refactor.
#
# **The argument that they are an oversight rather than a policy is the
# contrast inside `app_regions.cr` itself.** `empty_state`,
# `file_browser` and `shader_offer` are emitted from that same method,
# under the same kind of `if`, and all three *are* promised. Nothing
# distinguishes the nine from those three except which year they were
# added in. There is no reading on which a modal panel is decoratable
# and the settings panel beside it is not.
#
#
# ## Why this script survives `region-drawn-check.sh` becoming the
# ## authority, and the reason is not speed
#
# The obvious tidy-up, once "is this drawn" is answered off the render
# manifests, is to delete this file: the manifest check does not model
# how a name reaches an emit, so it cannot be wrong about spelling, and
# that makes it strictly better at the question both scripts ask. The
# reasons this one stayed used to be milliseconds, no display, darwin,
# and a failure at edit time. Those are real and they are the weaker
# argument.
#
# **The real one is a case the manifest check cannot see at all.** A
# name that is emitted, **not** promised and drawn by **no** frame falls
# through both of its rules: the drawn-and-unpromised rule skips it
# because no manifest carries the name, and the promised-and-undrawn
# rule skips it because it is not in `PROMISED`. Nothing in that script
# has anything to say about it, and nothing ever will, because its only
# evidence is frames and this name is on none of them.
#
# `help_panel` is exactly that shape today -- emitted at
# `app_regions.cr:249`, unpromised, and drawn by no scenario because
# none opens the help overlay. It is visible here, in the table below,
# **only because this script reads source**, which is the same property
# that makes it weaker everywhere else.
#
# So: neither check covers that case alone. The pair does. Found on
# 2026-09-11 by a coordinator asking why one name appeared in two counts
# and the other did not, which was a question about arithmetic and
# turned out to be about coverage.
# ## Run it by hand
#
#   bash ui/region-promise-check.sh ui/src/burl_ui/regions.cr ui/src
#
# from the repo root -- the same arguments `checks.burl-region-promises`
# passes. Needs no display, no shard and no `lib/`: grep-shaped on
# purpose, like `gl-primitive-check.sh` (#349), `help-keys-check.sh`
# (#242), `docs/adr/status-check.sh` (#234) and `docs/diagrams/
# manifest.sh` (#228). It costs milliseconds and runs on darwin.
#
# ## The five spellings a declaration is recognised by
#
# This is the part to read before adding a region, because a name
# declared some sixth way fails the *second* half of the rule and the
# message will look like the name is missing rather than misspelled:
#
#   emit.call("name", ...)            # a layout region (app_regions.cr)
#   record_region("name", ...)        # a drawn region (app_footer.cr,
#                                     # app_body.cr, app_draw.cr)
#   Regions::Region.new("name", ...)  # the constructor, spelled out
#   context_section("name", ...)      # a CONTEXT section (#493)
#   filter_row("name", ...)           # a FILTERS field (#497)
#
# All four take the name as a string literal in first position, which is
# what makes them greppable. **A name held in a variable is invisible
# here and always will be**, and the fourth spelling exists because of
# exactly that. #492 emitted the seven CONTEXT sections as seven
# literals; #493 replaced them with one walk of `#context_sections`
# calling `emit.call(section.id, ...)`, and this check went red with
# "context.backlinks is in PROMISED and nothing emits it" -- the second
# half of the rule catching a *refactor* rather than a mistake.
#
# The right answer was to follow the declaration rather than to weaken
# the check. A CONTEXT section's id is now declared where the section is
# built, in `app_context_pane.cr`'s `#backlinks_section` and its six
# siblings, all of which go through one private helper. That helper is
# the fourth pattern. If a fifth surface ever declares names some other
# way, the same failure will say so in the same words.
#
# ## Comments are prose, not call sites
#
# burl's comments quote these spellings constantly while explaining the
# code beneath them, so a naive grep fails hardest on the files that
# documented themselves best. The two strips are `gl-primitive-check.sh`'s,
# in its order and for its reasons: backtick-quoted spans go first (this
# repo's comments quote code that way without exception), then a `#` at
# line-start or after whitespace takes the rest of the line, with `#{`
# protected first so string interpolation does not truncate real code.
#
# ## Exit codes off files, never off a pipe
#
# `grep -c` on a file with the count read back as text, no
# `producer | grep -q` anywhere. #233 is why: `grep -q` exits on its
# first match, SIGPIPEs the producer, and `pipefail` turns a
# *successful* match into exit 141.
set -uo pipefail

if [ "$#" -lt 2 ]; then
  echo "usage: $0 <regions.cr> <source-root> [source-root...]" >&2
  exit 2
fi

regions_cr="$1"
shift

if [ ! -f "$regions_cr" ]; then
  echo "region-promise-check: no such file: $regions_cr" >&2
  exit 2
fi

# The exemption table: one line per name that is emitted and not
# promised, with what it is waiting for.
#
# **Both directions are checked, and that is what makes this table
# shrink rather than rot.** A name here that the tree no longer emits
# fails ("the exemption outlived what it exempted"), and a name here
# that has since been promised fails too ("promoted -- delete the
# line"). #205's shape one directory over: an exemption nobody is using
# is a line the next person copies.
#
# There is deliberately no way to exempt a name in the other direction
# -- promised with nothing drawing it. That is `regions.cr`'s own rule
# and `RESERVED` is where a decided-but-undrawn name goes.
#
# Fields: name|reason
exemptions() {
  cat <<'EOF'
help_panel|Emitted by `app_regions.cr` whenever `Mode::Help` is up, and drawn by **no render scenario at all** -- nothing opens the help overlay. Promoting it would trade a naming gap for a coverage one, so it waits for the scenario that draws it, at which point `region-drawn-check.sh` promotes it and this line fails as outlived (#507 AC 13).
EOF
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Written to a file so every lookup below greps a *file* rather than a
# pipeline -- the shape this script's header says it avoids.
exempt_file="$work/exemptions"
# `REGION_EXEMPTIONS` replaces the table above with a file, for
# `ui/region-check-selftest.sh` alone -- see the identical seam in
# `region-drawn-check.sh` for why a fixture needs to supply its own.
# Nothing in the flake sets it.
if [ -n "${REGION_EXEMPTIONS:-}" ]; then
  cp "$REGION_EXEMPTIONS" "$exempt_file"
else
  exemptions >"$exempt_file"
fi

# --- the two lists in regions.cr -----------------------------------------
#
# Parsed rather than hand-copied, so this script cannot disagree with the
# constant it is checking. Both blocks are `NAME = %w[` ... `]` with one
# bare word per line, which is the shape they have had since #140 and the
# shape `crystal tool format` keeps them in.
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
  echo "region-promise-check: parsed no PROMISED names out of $regions_cr." \
    "The constant's shape changed and this script did not; fix the awk" \
    "above rather than deleting the check." >&2
  exit 2
fi

# --- every name the tree emits -------------------------------------------
find "$@" -type f -name '*.cr' -print0 | sort -z >"$work/files"

emitted="$work/emitted"
: >"$emitted"
while IFS= read -r -d '' file; do
  awk -v file="$file" '
    {
      line = $0
      gsub(/#\{/, "\001", line)      # interpolation is code, not a comment
      gsub(/`[^`]*`/, " ", line)     # backticked prose in a comment
      sub(/^[ \t]*#.*$/, "", line)   # a whole-line comment
      sub(/[ \t]#.*$/, "", line)     # a trailing comment

      pat = "(emit[.]call|record_region|context_section|filter_row|Regions::Region[.]new)[ \t]*\\([ \t]*\"[a-z_.]+\""
      while (match(line, pat)) {
        tok = substr(line, RSTART, RLENGTH)
        # Up to and including the *opening* quote, then the closing one.
        # `^.*"` would be greedy and take the whole token with it, which
        # is how this first read every name as the empty string.
        sub(/^[^"]*"/, "", tok)
        sub(/"$/, "", tok)
        printf "%s:%d:%s\n", file, NR, tok
        line = substr(line, RSTART + RLENGTH)
      }
    }
  ' "$file" >>"$emitted"
done <"$work/files"

sort -u "$emitted" >"$work/emitted.sorted"
awk -F: '{ print $3 }' "$work/emitted.sorted" | sort -u >"$work/emitted.names"

rc=0
rule_printed=0
print_rule() {
  [ "$rule_printed" -eq 1 ] && return 0
  rule_printed=1
  cat >&2 <<'EOF'

region-promise-check: the rule this enforces (#492)

  Every region name the code emits is promised, and every promised name
  is emitted.

  A region that is drawn but not in `Regions::PROMISED` cannot be
  decorated: ADR-0024 §1 says an unknown target id is ignored and draws
  the default, so a shader bound to it is a silent no-op against a
  rectangle that is really on the screen.

  **This script no longer judges the other direction.** A promised
  name that nothing draws is `ui/region-drawn-check.sh`'s question,
  because it is an absence and source literals cannot settle one:
  a name declared in a spelling this script does not read looks
  exactly like a name nothing draws. See the note where that check
  used to be.

  Declarations are recognised by three spellings, each taking the name
  as a string literal in first position:

    emit.call("name", ...)
    record_region("name", ...)
    Regions::Region.new("name", ...)
    context_section("name", ...)
    filter_row("name", ...)

EOF
}

# 1. Emitted, and neither promised nor exempt.
while IFS= read -r hit; do
  [ -z "$hit" ] && continue
  path="${hit%%:*}"
  rest="${hit#*:}"
  lineno="${rest%%:*}"
  name="${rest#*:}"
  if grep -qx -- "$name" "$promised_file"; then
    continue
  fi
  if grep -q -- "^${name}|" "$exempt_file"; then
    continue
  fi
  print_rule
  echo "region-promise-check: $path:$lineno: $name is emitted but not in" \
    "PROMISED. Add it there in this commit -- a region nothing can bind" \
    "to fails silently, which is the whole reason for this check." >&2
  rc=1
done <"$work/emitted.sorted"

# 2. Promised, and nothing draws it -- **removed** (#507 AC 13), and
#    this comment is the whole of what is left of it.
#
#    It read source literals to decide an *absence*, which is the one
#    thing source literals cannot settle: a name declared in a spelling
#    this script does not recognise looks exactly like a name nothing
#    draws. It refused `context.filters.query` for sitting in a
#    constant, and it would have refused all five of `#modal_overlay`'s
#    menus the moment anybody promised them.
#
#    The same mechanism pointing the other way is check 1 below, and it
#    is sound: a literal that *is* here proves something declares that
#    name. Presence is what a grep can establish. Absence is not, and
#    `ui/region-drawn-check.sh` establishes it off the render manifests
#    instead -- blind to spelling, because a literal, a constant and an
#    interpolation all arrive at `record_region` identically.
#
#    Do not put this back. Widening the recognised spellings is the
#    obvious repair and it is the wrong one: it makes check 1 quieter
#    about names nothing draws while never finishing the job, which is
#    how five menus stayed invisible for as long as they existed.

# 3. Reserved, and something draws it after all -- the promotion that was
#    not finished. The lane that draws a reserved rectangle moves the
#    string to PROMISED in the same commit; this is what makes that a
#    requirement rather than a courtesy.
while IFS= read -r name; do
  [ -z "$name" ] && continue
  if grep -qx -- "$name" "$work/emitted.names"; then
    print_rule
    echo "region-promise-check: $name is in RESERVED and something emits" \
      "it. The rectangle exists now, so move the name to PROMISED and" \
      "add the .rules line that asserts it." >&2
    rc=1
  fi
done <"$reserved_file"

# 4. Every exemption, in both directions.
while IFS='|' read -r name reason; do
  [ -z "${name:-}" ] && continue
  case "$name" in \#*) continue ;; esac
  if ! grep -qx -- "$name" "$work/emitted.names"; then
    print_rule
    echo "region-promise-check: the exemption for $name outlived what it" \
      "exempted -- nothing emits that name any more. Delete the line." >&2
    rc=1
  fi
  if grep -qx -- "$name" "$promised_file"; then
    print_rule
    echo "region-promise-check: $name is exempt and also promised." \
      "It was promoted; delete the exemption line in ui/region-promise-check.sh." >&2
    rc=1
  fi
done <"$exempt_file"

if [ "$rc" -eq 0 ]; then
  promised_n="$(grep -c . "$promised_file")"
  reserved_n="$(grep -c . "$reserved_file")"
  exempt_n="$(grep -c . "$exempt_file")"
  emitted_n="$(grep -c . "$work/emitted.names")"
  echo "region-promise-check: ok -- $emitted_n name(s) emitted," \
    "$promised_n promised, $reserved_n reserved, $exempt_n exempt"
fi
exit "$rc"
