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

# Comments inside a CREATE statement in schema.sql (plan 281 item 178).
#
# SQLite stores a CREATE statement's text in `sqlite_master` as written,
# from `CREATE` to the `;` that ends it, comments and all. So every such
# comment is bytes in every new .burl: one once cost +1439 bytes, one
# more page, and every golden that paints a file's size went red.
# Measured on 2026-11-20 with sqlite 3: a comment on the CREATE line,
# inside a table's parens, inside an index, and inside a trigger's body
# are all stored; one above `CREATE` or after the `;` is not. And a
# database built from this tree's schema.sql stores exactly the 345
# comment lines this scan finds, in the same seven tables.
#
# A comment that explains a column belongs above its CREATE statement.
# The ones already inside are the baseline: moving them would change
# every new file's bytes, and that is its own decision.
#
# Input is the schema file; LABEL names it in each row (repo-relative).
# Each row is `<label> <object> <n>:<comment text>`, the text with its
# whitespace collapsed and <n> counting that same text within the
# object. So an edit inside the statement that moves no comment is not
# a new row, a second `--` blank line is, and so is any changed text.
#
# A trigger ends at `END;`, everything else at its first `;`, both read
# from the code before any `--`. Which way it fails: a `--` inside a
# quoted string reads as a comment, which can only add a row (toward
# red); a `;` inside a quoted string would end the statement early and
# miss what follows (toward green). schema.sql has neither today.
shape_schema_comments() {
  local schema="$1" out="$2" label="${3:-$1}"
  awk -v LABEL="$label" '
    {
      line = $0
      c = index(line, "--")
      code = c > 0 ? substr(line, 1, c - 1) : line
      if (!ins && code ~ /^[[:space:]]*CREATE[[:space:]]/) {
        ins = 1
        trig = (code ~ /CREATE[[:space:]]+(TEMP[A-Z]*[[:space:]]+)?TRIGGER/)
        name = code
        sub(/^[[:space:]]*CREATE[[:space:]]+([A-Z]+[[:space:]]+)*/, "", name)
        sub(/[^A-Za-z0-9_].*/, "", name)
        split("", seen)
      }
      # The end is decided before the comment is read: on the line that
      # ends the statement, the `;` is in the code before the `--`, so
      # the comment comes after it and is not stored.
      ends = ins && code ~ /;/ && (!trig || code ~ /(^|[^A-Za-z_])END[[:space:]]*;/)
      if (ins && c > 0 && !ends) {
        text = substr(line, c + 2)
        gsub(/[[:space:]]+/, " ", text)
        sub(/^ /, "", text)
        sub(/ $/, "", text)
        print LABEL " " name " " (++seen[text]) ":" text
      }
      if (ends) ins = 0
    }
  ' "$schema" | sort -u >"$out"
}

# Plan 281, ENVSHEBANG: `<file>: <line>` for each line of each listed .nix
# file that writes `#!/usr/bin/env` into a script, whether as a script's
# first line inside a string or through a `printf` mid-line. A build
# sandbox has no /usr/bin/env, so a script a check writes and runs with
# that shebang fails there with "No such file or directory" (exit 127),
# which reads like a missing command, and passes on any NixOS host, which
# has one (lane-macdist, 2026-11-20). Write the interpreter's store path
# instead, `#!${pkgs.bash}/bin/bash`, or `printf '#!%s\n' "$BASH"`.
#
# A Nix comment line (a `#` then anything but `!`) that only mentions the
# shebang is not a row. Which way it fails: a shebang written at the start
# of a line and followed by text a comment would have reads as a row
# (toward red); a `#!/usr/bin/env` assembled from pieces reads as nothing
# (toward green).
shape_env_shebangs() {
  local list="$1" out="$2" f
  while IFS= read -r f; do
    awk -v F="$f" '
      /^[[:space:]]*#([^!]|$)/ { next }
      index($0, "#!/usr/bin/env") {
        line = $0
        sub(/^[[:space:]]+/, "", line)
        sub(/[[:space:]]+$/, "", line)
        print F ": " line
      }' "$f"
  done <"$list" | sort -u >"$out"
}

# `<file>: <line>` for each `sqlite3:` address, or `DB.open`, in the listed
# Crystal files that carries `mode=ro` or `immutable=1`. crystal-sqlite3
# drops both: it opens read-write, makes a file that is not there, and folds
# the -wal in when it is the last to close. `Database.read_beside` and
# `Database.read_alone` read without any of that.
#
# A statement carried on by a trailing backslash is read as one. A comment
# line is not asked, and neither is a `file:` address, which goes to
# SQLite's own open and is honored there. Which way it fails: an address
# put together from pieces in separate statements reads as nothing (toward
# green).
shape_dropped_open_modes() {
  local list="$1" out="$2" f
  while IFS= read -r f; do
    awk -v F="$f" '
      /^[[:space:]]*#/ { next }
      {
        line = $0
        sub(/^[[:space:]]+/, "", line)
        sub(/[[:space:]]+$/, "", line)
        held = held (held == "" ? "" : " ") line
        if (line ~ /\\$/) next
        if (held ~ /sqlite3:|DB\.open/ && held ~ /mode=ro|immutable=1/) print F ": " held
        held = ""
      }' "$f"
  done <"$list" | sort -u >"$out"
}

# `<file>: <line>` for each call of `as_i` or `as_i?` in the listed Crystal
# files. Both raise OverflowError for a number past 32 bits, `as_i?` too, so
# a number from a file or another program goes through `Burl::JsonWhole.of`.
#
# A comment line is not asked. Which way it fails: a method of that name on
# anything else is a row too (toward red), and a `to_i` on an `as_i64` is not
# (toward green).
shape_narrow_whole_numbers() {
  local list="$1" out="$2" f
  while IFS= read -r f; do
    awk -v F="$f" '
      /^[[:space:]]*#/ { next }
      /\.as_i([^A-Za-z0-9_]|$)/ {
        line = $0
        sub(/^[[:space:]]+/, "", line)
        print F ": " line
      }' "$f"
  done <"$list" | sort -u >"$out"
}

# `<file>: <line>` for each line of the listed Crystal files that names the
# levels last seen in Identity (`Burl::Identity::TrustSeen`, or its file by
# a require) where it may not. That file records a look; nothing that
# decides a level reads it. So under `backend/src` only
# `identity_trust_seen.cr` names it. In `ui/src` the window's own two
# files do, and `app_identity_people.cr` and `app_identity_link.cr` may
# name its require and `TrustSeen.stamp`, which reads the notebook and not
# the file, and nothing else of it.
#
# A comment line is not asked. Which way it fails: a name put together
# from pieces reads as nothing (toward green), and a second thing named on
# a line with `TrustSeen.stamp` is a row (toward red).
shape_trust_seen_readers() {
  local list="$1" out="$2" f stamp
  while IFS= read -r f; do
    stamp=0
    case "$f" in
      *backend/src/burl/identity_trust_seen.cr) continue ;;
      *ui/src/burl_ui/app_trust_since.cr | *ui/src/burl_ui/trust_since_reads.cr) continue ;;
      *ui/src/burl_ui/app_identity_people.cr | *ui/src/burl_ui/app_identity_link.cr) stamp=1 ;;
    esac
    awk -v F="$f" -v STAMP="$stamp" '
      /^[[:space:]]*#/ { next }
      /TrustSeen|identity_trust_seen/ {
        line = $0
        sub(/^[[:space:]]+/, "", line)
        rest = line
        if (STAMP == 1) {
          gsub(/TrustSeen\.stamp\(/, "", rest)
          if (rest ~ /^require "burl-backend\/burl\/identity_trust_seen"$/) next
        }
        if (rest ~ /TrustSeen|identity_trust_seen/) print F ": " line
      }' "$f"
  done <"$list" | sort -u >"$out"
}
