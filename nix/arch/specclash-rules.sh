# The rule behind `checks.burl-spec-clash`, over the rows `specclash.cr`
# prints. Sourced, never executed.

# Same-scope, same-signature defs in two files of one suite.
#
#   specclash_violations <rows> <violations> <where>
#
# A suite's spec files compile into one binary, and two defs with one
# scope and one signature are one method there: the copy loaded last
# replaces the other, with no warning, and a one-file run sees only its
# own copy (plan 281's backlog: `us_select!`, combined check 1031u).
#
# Two defs in ONE file are not this rule's: both are in front of whoever
# edits that file. Two suites are two binaries, so the suite is part of
# the key.
#
# A def that calls `previous_def` runs the one it replaced, so a key
# whose every def does is a chain where all of them run, and is allowed
# (`Settings.write_text`, wrapped by two ui specs). One plain def among
# them is refused: if it loads last it drops every wrapper, and load
# order is not something a spec file can see.
#
# `<violations>` gets one line per clashing key, in the store's shape --
# `<first file> <suite>:<scope>#<signature> also-in:<other files>` -- and
# no line numbers, so a def that moves does not read as new.
# `<where>` gets the same key with every `file:line`, for the message.
specclash_violations() {
  local rows="$1" out="$2" where="$3"
  # Emptied first: awk opens an output only on its first print, so a run
  # that finds nothing would otherwise leave the last run's lines.
  : >"$out"
  : >"$where"
  # Sorted by file first, so each key's file list comes out in one order
  # whatever order the producer walked the requires in.
  awk -F'\t' '$1 == "D"' "$rows" | sort -t"$(printf '\t')" -k5,5 -k6,6n |
    awk -F'\t' -v out="$out" -v where="$where" '
      {
        # Neither defines a method another file could replace: a top-level
        # `private def` is file-local, and an abstract def has no body.
        # Any other kind counts as a plain def, so a kind added later is
        # refused until this line names it.
        if ($7 == "filelocal" || $7 == "abstract") next
        key = $2 ":" $3 "#" $4
        if (!((key, $5) in seen)) {
          seen[key, $5] = 1
          nfiles[key]++
          files[key] = files[key] (nfiles[key] == 1 ? "" : ",") $5
        }
        locs[key] = locs[key] " " $5 ":" $6
        if ($7 != "wraps") plain[key]++
      }
      END {
        for (k in nfiles) {
          if (nfiles[k] < 2 || plain[k] == 0) continue
          first = files[k]; sub(/,.*/, "", first)
          rest = files[k]; sub(/^[^,]*,/, "", rest)
          print first " " k " also-in:" rest > out
          print k locs[k] > where
        }
      }'
  sort -o "$out" "$out"
  sort -o "$where" "$where"
}
