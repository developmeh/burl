# Shape: how big the files and the defs are, as pure functions over a
# list of source files.
#
# ## The thresholds came from the distribution, not from taste
#
# Measured across the Crystal source trees on 2026-09-12. Files: median
# 97 non-comment lines, p90 433. Branching defs: median 6 code lines,
# p90 23, p95 33. So the thresholds below sit well past the tail rather
# than in the middle of it -- a limit near the median would put most of
# the tree in a baseline nobody reads, and a ratchet nobody reads is a
# ratchet nobody can lower.
#
# The numbers are here in a comment because a reader needs to know they
# were chosen from a distribution rather than invented. **The
# distribution itself is not asserted anywhere and will drift**; re-take
# it before changing a threshold rather than trusting this paragraph.
SHAPE_MAX_FILE_LINES="${SHAPE_MAX_FILE_LINES:-500}"
SHAPE_MAX_DEF_LINES="${SHAPE_MAX_DEF_LINES:-60}"

# ## The table exemption, and the measurement that says it is not a hole
#
# "A def with no branch is a table and is excused" is the backlog's rule
# and it is a good one: a long `case` mapping keys to strings is not
# complexity, it is data that happens to be written in Crystal.
#
# **An exemption is worth only as much as the measurement that says it is
# not being used as a loophole.** Of 1,127 defs with no branch in them,
# exactly one exceeds the def threshold. So the exemption is excusing
# tables rather than excusing long code, which is the thing to check
# before trusting it -- if most tables were long, the rule would be
# laundering the problem rather than classifying it.
#
# ## Which way this fails
#
# **Confident, in one specific way, and it is why this is a ratchet
# rather than a limit.** Def extents are found by matching an `end` at
# the same indent as the `def`, so a file the formatter has not touched,
# or a macro that emits an unbalanced block, can give a def the wrong
# extent. `crystal tool format` runs in the flake, so every file here is
# formatter-stable; the day that stops being true this instrument gets
# quietly worse and nothing will say so. Phase 1's parser closes it.
#
# Safe in its smaller imprecision: a `#` inside a string is treated as a
# comment start when measuring a file's non-comment lines, so a file can
# measure slightly smaller than it is. That under-reports size, which
# can only keep something out of a baseline rather than put it in
# wrongly.

# `<count> <file>` for every file, non-comment non-blank lines. A comment
# line is one that starts with `marker`: `#` for Crystal, `//` for the
# mod's TypeScript. A TypeScript `/* */` block counts as code, so a file
# that used one would measure larger than it is; the mod has none
# (measured 2026-10-30 at feb0fa83).
shape_file_lines() {
  local files="$1" out="$2" marker="${3:-#}"
  : >"$out"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    printf '%s %s\n' "$(grep -vcE "^[[:space:]]*(${marker}|\$)" "$f")" "$f"
  done <"$files" | sort -rn >"$out"
}

# `<count> <kind> <file>:<line> <name>` per def, kind being `branching`
# or `table`.
shape_defs() {
  local files="$1" out="$2"
  : >"$out"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    awk -v F="$f" '
      { line = $0; sub(/[[:space:]]*#.*$/, "", line) }
      !indef && line ~ /^[[:space:]]*(private[[:space:]]+|protected[[:space:]]+)?def[[:space:]]/ {
        indef = 1; ind = match(line, /[^ ]/); code = 0; branch = 0
        name = line; sub(/.*def[[:space:]]+/, "", name); sub(/[( ].*$/, "", name)
        start = NR; next
      }
      indef {
        if (line ~ /^[[:space:]]*end[[:space:]]*$/ && match(line, /[^ ]/) == ind) {
          printf "%d %s %s:%d %s\n", code, (branch ? "branching" : "table"), F, start, name
          indef = 0; next
        }
        if (line !~ /^[[:space:]]*$/) code++
        if (line ~ /(^|[^a-z_])(if|unless|case|when|while|until|rescue|elsif|else)([^a-z_]|$)/) branch = 1
        if (line ~ /(&&|\|\||\?)/) branch = 1
      }
    ' "$f"
  done <"$files" | sort -rn >"$out"
}

# Files over the threshold, as `<file> file-lines over-<threshold>`.
#
# The count is **not** in the key. A file that grows from 600 lines to
# 610 must not read as a new violation and then as a resolved one on the
# way back -- that is a count baseline churning, and the whole point of
# naming violations is that the line is stable while the condition holds.
shape_big_files() {
  local lines="$1" out="$2" limit="${3:-$SHAPE_MAX_FILE_LINES}"
  awk -v lim="$limit" '$1 > lim { print $2, "file-lines", "over-" lim }' "$lines" | sort -u >"$out"
}

# Branching defs over the threshold, as `<file> <name> def-lines over-N`.
#
# Keyed by name rather than by line, for the reason every other rule here
# keeps: a def that moves down its file is the same def.
shape_big_defs() {
  local defs="$1" out="$2" limit="${3:-$SHAPE_MAX_DEF_LINES}"
  awk -v lim="$limit" '$2 == "branching" && $1 > lim {
    split($3, at, ":"); print at[1], $4, "def-lines", "over-" lim
  }' "$defs" | sort -u >"$out"
}

# The tables the exemption is excusing at all, so the exemption's cost is
# visible rather than assumed. Reported, never a violation.
shape_excused_tables() {
  local defs="$1" out="$2" limit="${3:-$SHAPE_MAX_DEF_LINES}"
  awk -v lim="$limit" '$2 == "table" && $1 > lim {
    split($3, at, ":"); print at[1], $4, $1 " lines, no branch -- excused"
  }' "$defs" | sort -u >"$out"
}
