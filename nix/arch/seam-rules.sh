# The seam map: for each piece of App's state, which files read it and
# which files write it. Pure functions over a list of source files.
#
# ## What the population is, named before it is counted
#
# **Ivars assigned or read in the files that reopen `class App`.** Not
# "App's ivars" -- that is the subject, and this is the closest proxy a
# lexical instrument can name honestly.
#
# The gap between the two was measured rather than waved at. Scoping to
# ivars *declared* in `app.cr` was tried first and rejected: only a small
# fraction of the multi-writer names are declared there, because Crystal
# infers an ivar from its assignment and this type is reopened across
# dozens of files. That population would have been precise-sounding,
# much smaller, and wrong -- `arch-lib.sh`'s third failure mode, reached
# by preferring the definition that was easier to grep.
#
# So the population is over-inclusive: a nested type's ivar inside one of
# those files is counted as App's. **Over-inclusive is the safe
# direction for this rule**, because the finding is coupling and a
# spurious entry costs a reader a moment rather than hiding a seam.
#
# And the one way over-inclusion could actually produce a false finding
# was measured: a false multi-writer needs the *same* ivar name assigned
# inside a nested type in *two different files*. The App files carry
# three nested structs across two files and exactly one struct-local ivar
# assignment between them, so no false multi-writer is constructible from
# them today. `arch-selftest.sh` carries the case that would fail if that
# ever stopped being true, built from two fixtures rather than from that
# sentence -- the sentence is a measurement with a date on it and the
# fixture is not.
#
# ## Which way this fails
#
# **Safe, deliberately, in both of its imprecisions.**
#
# Full-line comments are dropped and inline ones are not. An inline `#`
# inside a string would otherwise truncate the line and could hide a real
# assignment, which is the confident direction; leaving them means a
# commented-out assignment after code can be counted, which only ever
# over-reports a writer.
#
# A write through a macro, through metaprogramming, or through a setter
# called on `self` is invisible to a lexical scan. That one is genuinely
# confident and it is what phase 2's semantic importer closes. It is the
# reason this is a map to read rather than a rule to trust.

# `@ivar <file>` for every ivar assigned in each file, one pair per
# ivar per file.
#
# Assignment is `=`, `||=`, `&&=` or an arithmetic update, and never
# `==`. The trailing character class is what keeps `@mode == :tree` out
# of the writer list; without it every comparison would read as a write
# and the multi-writer list would be nearly every ivar.
seam_writes() {
  local files="$1" out="$2"
  : >"$out"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    grep -v '^[[:space:]]*#' "$f" |
      grep -oE '@[a-z_][a-z0-9_]*[[:space:]]*(\|\|=|&&=|[-+*/]=|=)([^=]|$)' |
      grep -oE '^@[a-z_][a-z0-9_]*' | sort -u | sed "s|\$| $f|"
  done <"$files" | sort -u >"$out"
}

# `@ivar <file>` for every ivar mentioned at all.
seam_reads() {
  local files="$1" out="$2"
  : >"$out"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    grep -v '^[[:space:]]*#' "$f" |
      grep -oE '@[a-z_][a-z0-9_]*' | sort -u | sed "s|\$| $f|"
  done <"$files" | sort -u >"$out"
}

# The violation: every writing file of an ivar that more than one file
# writes, as `<ivar> <file> multi-writer`.
#
# **One line per writing file, not one line per ivar with a count.** A
# count in the key would make this a count-baseline wearing a violation's
# clothes: lowering it would be editing a number, and note 115's whole
# correction to the first draft of this ticket was that a baseline is a
# list of named violations. Per file, gaining a writer adds one line and
# losing one removes a line, and both read in a diff.
seam_multi_writers() {
  local writes="$1" out="$2"
  local multi="$writes.multi"
  cut -d' ' -f1 "$writes" | sort | uniq -c | awk '$1 > 1 { print $2 }' | sort -u >"$multi"
  awk 'NR == FNR { m[$1]; next } $1 in m { print $1, $2, "multi-writer" }' \
    "$multi" "$writes" | sort -u >"$out"
  rm -f "$multi"
}

# The map a person reads: one line per ivar, writers first, then readers.
seam_map() {
  local writes="$1" reads="$2" out="$3"
  awk '
    FILENAME == ARGV[1] { w[$1] = w[$1] " " $2; wc[$1]++; next }
    { r[$1] = r[$1] " " $2; rc[$1]++ }
    END { for (i in rc) printf "%d\t%d\t%s\twrites:%s\treads:%s\n", wc[i] + 0, rc[i], i, w[i], r[i] }
  ' "$writes" "$reads" | sort -rn -k1,1 -k2,2 >"$out"
}
