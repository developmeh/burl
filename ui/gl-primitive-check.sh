#!/usr/bin/env bash
# Refuses any raylib primitive whose pixel coverage is decided by a
# device-space tie-break, outside the allowlist below (#349).
#
# ## The rule, which is the whole point of the script
#
#   No primitive whose pixel coverage is decided by a device-space
#   tie-break.
#
# `GL_LINES` resolves its endpoints with the diamond-exit rule, and a
# filled triangle resolves its edges with the top-left fill rule. Both
# are decided in *device* space, so both flip when Mesa hands a window
# framebuffer and an FBO opposite y orientations -- and compositing
# draws into an FBO. Every such primitive therefore renders differently
# composited than not. Axis-aligned filled rectangles on integer bounds
# do not, and neither do glyph quads, which is why the rest of burl's
# chrome is made of exactly those two things.
#
# That sentence cost three tickets to learn: #324 found it by hand on
# the footer rule, #326 generalised it into `App#draw_thin_outline`, and
# #329 removed the last one. `HANDOFF.md` had recorded half of it before
# any of the three. Nothing failed while the drift was live, which is
# the gap this closes -- the same shape as `help-keys-check.sh` (#242),
# `docs/adr/status-check.sh` (#234) and `docs/diagrams/manifest.sh`
# (#228), one directory over each time.
#
# ## Run it by hand
#
#   bash ui/gl-primitive-check.sh ui/src raylib-widgets/src raylib-compose/src
#
# from the repo root -- the same two arguments `checks.burl-gl-primitives`
# passes it. Needs no display, no shard and no `lib/`: it is grep-shaped
# on purpose, so it costs milliseconds and runs on darwin too.
#
# ## What it reads, and what it deliberately does not
#
# The roots are the shards that can put a pixel on the screen: ui,
# raylib-widgets and raylib-compose (#571).
# `raylib-widgets/src` is Raylib-free today and has been by design since
# it was split out; it is in scope anyway, because the day that stops
# being true is exactly the day nobody remembers this rule.
#
# `ui/bench/` is **out** of scope, and that is a decision rather than an
# oversight. A bench draws nothing a golden ever reads, and several of
# them exist precisely to time one primitive against another -- a bench
# that may not call `draw_line` cannot measure `draw_line`.
#
# `Raylib.draw_rectangle_pro` is a known gap. It is safe at rotation
# zero and not safe otherwise, and no amount of grep can tell those
# apart. Nothing in the tree calls it; if something ever does, that is
# the moment to decide whether this script grows a special case or the
# call site grows a comment.
#
# ## Comments are prose, not call sites
#
# Six of burl's comments quote these primitive names while explaining
# why the code beneath them does not use one, so a naive grep fails on
# the very files that got this right. Two strips handle it, in this
# order: backtick-quoted spans are removed (this repo's comments quote
# code that way without exception, and a real call site never sits
# inside backticks), then a `#` at line-start or after whitespace takes
# the rest of the line with it. `#{` is protected first so string
# interpolation does not truncate a line of real code.
#
# The other half of the naming problem is burl's own: `draw_line_edit`
# and `draw_line_conflict` are methods here, with a dozen call sites
# between them and nothing to do with GL. The qualified pattern below
# is anchored on `Raylib.`; the bare one requires a `(` immediately
# after the name, which `draw_line_edit(` cannot satisfy. Both
# exclusions are driven as test arms rather than believed.
#
# ## Exit codes off files, never off a pipe
#
# `grep -c` on a file, with the count read back as text -- no
# `producer | grep -q` anywhere. #233 is why: `grep -q` exits on its
# first match, which SIGPIPEs the producer, and `pipefail` then turns a
# *successful* match into exit 141. `help-keys-check.sh` does exactly
# that twice and is safe only because its payload is 642 bytes (#247),
# a property nobody chose and nothing checks. A grep over two source
# trees is far past a pipe buffer, so this script does not borrow that
# shape.
set -uo pipefail

if [ "$#" -eq 0 ]; then
  echo "usage: $0 <source-root> [source-root...]" >&2
  exit 2
fi

# The allowlist: one line per (file, primitive) pair that is allowed to
# exist, with the number of call sites expected and the reason.
#
# `count` is not decoration. The ticket's ask was that a *second*
# triangle fail as loudly as a first one would have, and a bare
# file/primitive pair cannot say that. It is checked for equality in
# both directions: too many fails, and so does too few, because an
# allowlist entry with nothing behind it is #205's shape one directory
# over -- a line that grants an exemption nobody is using and that the
# next person copies.
#
# Fields: path|primitive|count|reason
allowlist() {
  cat <<'EOF'
ui/src/burl_ui/app_file_menu.cr|draw_triangle|1|the file-browser parent mark. Measured identical composited and not, because the goldens have been pinned to llvmpipe since #74 and both the recorder and the check go through it -- but it is the last primitive in the tree that CAN differ, and a golden re-recorded against a real DISPLAY would be the wrong golden. See `#draw_browser_mark`, which carries the same warning at the call site.
EOF
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
hits="$work/hits"
: >"$hits"

# Written once so the lookup below can grep a *file*: `allowlist |
# grep -q` would be exactly the pipe-verdict shape this file's own
# header comment says it avoids (#247, same root cause as #233). Safe
# today only because the allowlist is one short line -- a property of
# its current size, not of the code -- and #247 is the ticket that
# found that "small enough" is not something anyone was checking.
allowlist_file="$work/allowlist"
allowlist >"$allowlist_file"

# One pass over every Crystal file under the roots, emitting
# `path:line:primitive` for each live call site. The stripping and the
# matching are both awk's, so nothing here is piped and no exit code is
# read off a pipeline.
#
# The two families, kept apart because they are two different rules
# with the same consequence:
#
#   * everything drawn as `GL_LINES` -- the diamond-exit endpoint rule;
#   * everything drawn as filled triangles -- the top-left fill rule.
#     Circles, ellipses, rings, sectors and rounded rectangles are all
#     triangle fans in raylib, so they belong here even though only the
#     one `draw_triangle` is live today. None of those five were
#     measured; they are listed because the rule covers them, and a name
#     that catches nothing costs nothing.
line_family='line|rectangle_lines|circle_lines|ellipse_lines|ring_lines|triangle_lines|poly_lines'
fill_family='triangle|poly|circle|ellipse|ring|rectangle_rounded'

# ## Two receivers, because one of them was a hole
#
# Every call in the tree today is written `Raylib.draw_x`, and anchoring
# on that receiver is what keeps burl's own `draw_line_edit` and
# `draw_line_conflict` -- a dozen call sites, nothing to do with GL --
# out of the results.
#
# It is also a hole, found by asking what state this would pass in that
# it should not: **a file that does `include Raylib` can call
# `draw_line(...)` bare, and every pattern anchored on the receiver
# misses it.** Nothing in the tree does that today, which is exactly why
# a check anchored on today's spelling would have gone on saying `ok`.
# Measured before it was closed: a bare `draw_line(x, y, x2, y, ink)`
# appended to `app_footer.cr` was reported as clean.
#
# So the bare form is matched too, and the trailing `(` is what makes
# that safe: `draw_line[[:space:]]*\(` cannot match `draw_line_edit(`,
# because the paren has to come straight after the name. The qualified
# hits are blanked out of the line before the bare pass runs, so one
# `Raylib.draw_triangle` is one hit and not two -- which matters,
# because the allowlist compares counts.
bare_names="draw_${line_family//|/|draw_}|draw_${fill_family//|/|draw_}"

find "$@" -type f -name '*.cr' -print0 |
  sort -z >"$work/files"

while IFS= read -r -d '' file; do
  awk -v file="$file" \
      -v qpat="Raylib[.]draw_($line_family|$fill_family)[a-z0-9_]*" \
      -v bpat="(^|[^A-Za-z0-9_.])($bare_names)[ \t]*[(]" '
    {
      line = $0
      gsub(/#\{/, "\001", line)      # interpolation is code, not a comment
      gsub(/`[^`]*`/, " ", line)     # backticked prose in a comment
      sub(/^[ \t]*#.*$/, "", line)   # a whole-line comment
      sub(/[ \t]#.*$/, "", line)     # a trailing comment

      # Qualified: `Raylib.draw_x`, reported without the receiver so the
      # allowlist reads as the raylib names themselves.
      work = line
      while (match(work, qpat)) {
        tok = substr(work, RSTART, RLENGTH)
        sub(/^Raylib[.]/, "", tok)
        printf "%s:%d:%s\n", file, NR, tok
        work = substr(work, RSTART + RLENGTH)
      }

      # Bare: the same names with no receiver, on a copy the qualified
      # ones have been removed from.
      bare = line
      gsub(qpat, " ", bare)
      while (match(bare, bpat)) {
        tok = substr(bare, RSTART, RLENGTH)
        sub(/^[^A-Za-z0-9_]/, "", tok)   # the guard character, if any
        sub(/[ \t]*[(]$/, "", tok)        # the paren that made it a call
        printf "%s:%d:%s\n", file, NR, tok
        bare = substr(bare, RSTART + RLENGTH)
      }
    }
  ' "$file" >>"$hits"
done <"$work/files"

sort "$hits" >"$work/hits.sorted"

rc=0
rule_printed=0
print_rule() {
  [ "$rule_printed" -eq 1 ] && return 0
  rule_printed=1
  cat >&2 <<'EOF'

gl-primitive-check: the rule this enforces (#349, after #324/#326/#329)

  No primitive whose pixel coverage is decided by a device-space
  tie-break.

  GL_LINES uses the diamond-exit endpoint rule and filled triangles use
  the top-left fill rule. Both are resolved in device space, so both
  flip when Mesa gives a window framebuffer and an FBO opposite y
  orientations. Compositing draws into an FBO, so such a primitive
  renders differently composited than not -- and the render goldens
  only ever see one of the two.

  Axis-aligned filled rectangles on integer bounds do not have this
  problem, and neither do glyph quads. A 1px rule is
  `Raylib.draw_rectangle(x, y, w, 1, c)`; a box outline is
  `App#draw_thin_outline` (ui/src/burl_ui/app_draw.cr), which is four
  such rectangles and exists for exactly this reason.

  If a primitive here genuinely has to stay, add it to the allowlist in
  ui/gl-primitive-check.sh with the count and the argument for it.

EOF
}

# Every hit that no allowlist line covers.
while IFS= read -r hit; do
  [ -z "$hit" ] && continue
  path="${hit%%:*}"
  rest="${hit#*:}"
  lineno="${rest%%:*}"
  prim="${rest#*:}"
  if ! grep -q "^${path}|${prim}|" "$allowlist_file"; then
    print_rule
    echo "gl-primitive-check: $path:$lineno: $prim is not allowlisted" >&2
    rc=1
  fi
done <"$work/hits.sorted"

# Every allowlist line, against the count actually found.
while IFS='|' read -r path prim want reason; do
  [ -z "${path:-}" ] && continue
  case "$path" in \#*) continue ;; esac
  have="$(grep -c "^${path}:[0-9]*:${prim}\$" "$work/hits.sorted")"
  if [ "$have" != "$want" ]; then
    print_rule
    if [ "$have" -gt "$want" ]; then
      echo "gl-primitive-check: $path has $have $prim call sites," \
        "the allowlist expects $want. A new one appeared; it needs the" \
        "same argument the first one has, or it needs to be a rectangle." >&2
    else
      echo "gl-primitive-check: $path has $have $prim call sites," \
        "the allowlist expects $want. The exemption outlived what it" \
        "exempted -- delete the allowlist line." >&2
    fi
    rc=1
  fi
done < <(allowlist)

if [ "$rc" -eq 0 ]; then
  total="$(grep -c . "$work/hits.sorted")"
  echo "gl-primitive-check: ok -- $total orientation-sensitive call site(s), all allowlisted"
fi
exit "$rc"
