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

# ## Which part of App a file belongs to
#
# Each `class App` carries `@[Part("name")]` on the line above it. A part
# owns the state its files declare: written in the class body, outside any
# method. A file of another part may not name that state. `window` is the
# code that is in no part yet, and its state stays open to every file.
#
# This reads names in formatted source: a declaration is an ivar indented
# one step inside its `class App`, and comment lines are dropped. Two
# parts that use one name inside a small type of their own read as one
# name; `just codeql-parts` tells them apart.
SEAM_PARTS="window identity"

# `seam_parts <files> <faults> <owned>` writes one fault per line, tab
# separated, to <faults> and one `part @ivar` per owned piece of state to
# <owned>. The faults:
#   unmarked  file line         an opening of class App with no mark
#   unknown   file line name    a mark that names no part in SEAM_PARTS
#   mixed     file line name    a second name in one file
#   outside   file line @ivar owner
#   undeclared file line @ivar part   named only in a part, declared nowhere
seam_parts() {
  local files="$1" faults="$2" owned="$3"
  : >"$faults"
  : >"$owned"
  local -a list
  mapfile -t list <"$files"
  awk -v parts="$SEAM_PARTS" -v owned="$owned" '
    BEGIN { n = split(parts, p, " "); for (i = 1; i <= n; i++) known[p[i]] = 1; OFS = "\t" }
    FNR == 1 { prev = ""; inapp = 0; part = "window" }
    /^[ \t]*#/ { prev = $0; next }
    /^[ \t]*class App([ \t]|$)/ {
      match($0, /^ */); indent = RLENGTH; inapp = 1
      if (match(prev, /^[ \t]*@\[Part\("[^"]*"\)\][ \t]*$/)) {
        part = prev; sub(/^[^"]*"/, "", part); sub(/".*$/, "", part)
        if (!(part in known)) print "unknown", FILENAME, FNR - 1, part
        else if ((FILENAME in of) && of[FILENAME] != part) print "mixed", FILENAME, FNR - 1, part
        else of[FILENAME] = part
      } else {
        print "unmarked", FILENAME, FNR
        part = "window"
      }
      prev = $0; next
    }
    inapp {
      match($0, /^ */)
      if (RLENGTH == indent && $0 ~ /^ *end([ \t]|$)/) inapp = 0
      else if (RLENGTH == indent + 2 && $0 ~ /^ *@[a-z_][a-z0-9_]*[ \t]*(:|=([^=]|$))/) {
        name = $0; sub(/^ */, "", name); sub(/[^@a-z0-9_].*$/, "", name)
        declared[part, name] = 1
        if (part != "window") owner[name] = part
      }
    }
    {
      rest = $0; before = ""
      while (match(rest, /@[a-z_][a-z0-9_]*/)) {
        name = substr(rest, RSTART, RLENGTH)
        if (RSTART > 1) before = substr(rest, RSTART - 1, 1)
        if (before !~ /[A-Za-z0-9_@]/) { uses++; ufile[uses] = FILENAME; uline[uses] = FNR; uname[uses] = name }
        before = substr(rest, RSTART + RLENGTH - 1, 1)
        rest = substr(rest, RSTART + RLENGTH)
      }
      prev = $0
    }
    END {
      for (key in declared) {
        split(key, k, SUBSEP)
        if (k[1] != "window") print k[1] " " k[2] >owned
        anywhere[k[2]] = 1
      }
      for (i = 1; i <= uses; i++) {
        q = (ufile[i] in of) ? of[ufile[i]] : "window"
        if (q == "window") open[uname[i]] = 1
      }
      for (i = 1; i <= uses; i++) {
        name = uname[i]
        q = (ufile[i] in of) ? of[ufile[i]] : "window"
        if ((name in owner) && !((q, name) in declared) && !seen[ufile[i], uline[i], name]++)
          print "outside", ufile[i], uline[i], name, owner[name]
        else if (q != "window" && !(name in anywhere) && !(name in open) && !told[name]++)
          print "undeclared", ufile[i], uline[i], name, q
      }
    }
  ' "${list[@]}" >"$faults"
}

# What the check prints: every fault of one run, and what mends it.
seam_parts_report() {
  local faults="$1" unmarked wholly n

  unmarked=$(awk -F'\t' '$1 == "unmarked" { print $2 }' "$faults" | sort -u)
  wholly=""
  for f in $unmarked; do
    grep -q '^[[:space:]]*@\[Part(' "$f" || wholly="$wholly $f"
  done
  if [ -n "$wholly" ]; then
    n=$(wc -w <<<"$wholly")
    if [ "$n" -eq 1 ]; then
      echo "burl-seams: 1 file does not say which part owns it:"
    else
      echo "burl-seams: $n files do not say which part owns them:"
    fi
    printf '    %s\n' $wholly
    echo "  If it belongs to no part yet, run:"
    printf '    %s%s\n' "sed -i 's/^\\( *\\)class App\$/\\1@[Part(\"window\")]\\n&/'" "$wholly"
  fi
  awk -F'\t' -v wholly="$wholly " -v parts="$SEAM_PARTS" '
    function head(kind, text) { if (!said[kind]++) print "burl-seams: " text }
    $1 == "unmarked" && !index(wholly, " " $2 " ") { a[++na] = "    " $2 ":" $3 }
    $1 == "unknown" { b[++nb] = "    " $2 ":" $3 ": " $4 }
    $1 == "mixed" { c[++nc] = "    " $2 ":" $3 ": " $4 }
    $1 == "outside" { d[++nd] = "    " $2 ":" $3 ": " $4 " belongs to " $5 }
    $1 == "undeclared" { e[++ne] = "    " $2 ":" $3 ": " $4 " in " $5 }
    END {
      if (na) { print "burl-seams: class App opened with no part above it:"; for (i = 1; i <= na; i++) print a[i]; print "  Write the same @[Part(...)] line as the other opening of the file." }
      if (nb) { print "burl-seams: no part has this name (the parts are " parts "):"; for (i = 1; i <= nb; i++) print b[i] }
      if (nc) { print "burl-seams: a file names two parts:"; for (i = 1; i <= nc; i++) print c[i]; print "  Give one file one part." }
      if (nd) { print "burl-seams: state used from outside the part that owns it:"; for (i = 1; i <= nd; i++) print d[i]; print "  Call a method of that part instead." }
      if (ne) { print "burl-seams: new state of a part that none of its files declares:"; for (i = 1; i <= ne; i++) print e[i]; print "  Declare it in the class body of a file of that part." }
    }
  ' "$faults"
}
