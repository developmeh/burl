# `crystal tool unreachable` as a rule, as pure functions over its output.
# Sourced by `unreachable-check.sh` and by the selftest.
#
# ## The population here is not the finding, and that distinction is the
# ## whole reason this uses `--tallies`
#
# For the layering rules an empty population means the instrument went
# blind. Here it would not: **zero unreachable defs is a legitimate good
# answer**, so refusing at zero findings would refuse the success case.
#
# `--tallies` is what separates the two. It prints *every* def the
# whole-program pass considered, with its call count, so the population
# is the defs examined and the violations are the rows whose count is
# zero. A tallies run that returns no rows at all examined nothing and is
# refused; a tallies run with rows and no zeroes is a clean tree.
#
# That is `arch-lib.sh`'s opening line applied to a tool whose natural
# output is only the violations: the population must be what was looked
# at, and this tool will happily hand you only what it found.
#
# ## The key drops the line and column, deliberately
#
# `crystal tool unreachable -f csv` prints
# `name,file,line,column,length,annotations`. A def that merely moves
# down its file must not read as a new violation, so the key is
# `<file> <name>` and the position is carried only in the message. Same
# rule ArchUnit's store keeps, and the same one the layering violations
# follow.
#
# ## Which way this fails
#
# **Safe, and for a reason worth stating: it is the compiler's own
# whole-program pass rather than a name match.** A def called only
# through a proc table, a macro, or `responds_to?` is genuinely
# unreachable to this analysis and will be reported, so the error is
# toward reporting a live def as dead rather than missing a dead one.
# That is the right direction for a decision list a person reads, and it
# is why the decisions file has a `keep` verb at all.

# Every def the pass examined. Input is `--tallies -f csv`.
unreachable_population() {
  local tallies="$1" out="$2"
  tail -n +2 "$tallies" >"$out"
}

# The defs nothing calls, as `<file> <name> unreachable`.
#
# Sorted and de-duplicated because a reopened type can present the same
# member twice, and a baseline that depends on which copy came first is a
# baseline that churns.
unreachable_violations() {
  local tallies="$1" out="$2"
  tail -n +2 "$tallies" |
    awk -F, '$1 == 0 { print $3 " " $2 " unreachable" }' |
    sort -u >"$out"
}

# Join the violations against the decisions file.
#
#   unreachable_decide <violations> <decisions> <undecided-out> <stale-out> <pending-out>
#
# The decisions file is `<verb><TAB><file> <name><TAB><reason>`, verb
# being `keep` or `delete`. Three answers come out of the join and they
# are deliberately three rather than one:
#
#   - **undecided**: unreachable and nobody has ruled on it. This is the
#     only one that is red. It is the ratchet: a new dead def cannot
#     arrive without somebody saying what it is.
#   - **stale**: a decision whose def is no longer unreachable. Reported
#     so the line gets deleted, in the idiom the region checks already
#     use -- a ratchet lowering belongs in the run and in the diff.
#   - **pending**: ruled `delete` and still there. Reported every run,
#     loudly, and **not red**. Making agreed deletions red would paint
#     the tree red the moment the decisions were made and would block
#     every unrelated merge until the deletions landed; a decision that
#     does that gets reverted rather than acted on.
unreachable_decide() {
  local found="$1" decisions="$2" undecided="$3" stale="$4" pending="$5"
  local keys="$found.keys"

  # Everything before the context, not the first two space-separated
  # fields. A generic type's name carries a space -- `LruBudget(K, V)#size`
  # -- so `cut -d" " -f1,2` truncates the key at the comma and collapses
  # every generic method of one type into a single row. Measured: it turned
  # 145 rows into 144 and merged two distinct defs.
  sed -E 's/ unreachable(-in .*)?$//' "$found" | sort -u >"$keys"
  awk -F'\t' '!/^#/ && NF >= 2 && $1 != "?" { print $2 }' "$decisions" | sort -u >"$decisions.keys"

  comm -23 "$keys" "$decisions.keys" >"$undecided"
  comm -13 "$keys" "$decisions.keys" >"$stale"

  awk -F'\t' '!/^#/ && $1 == "delete" { print $2 }' "$decisions" | sort -u >"$pending.all"
  comm -12 "$keys" "$pending.all" >"$pending"
  rm -f "$pending.all" "$decisions.keys"
}

# How many decisions a decisions file actually holds.
#
# **Counted as lines that are decisions, never as bytes.** The file ships
# with a header explaining its own format, so it is never zero bytes, and
# a `[ -s ]` test on it reports "this file has content" when what the
# caller asked was "has anybody ruled on anything". That mistake was
# made while writing this and caught by asking the file the question the
# caller meant rather than the one that was easy to write -- the same
# proxy-versus-subject error `arch-lib.sh`'s header ends on.
unreachable_decision_count() {
  awk -F'\t' '!/^#/ && NF >= 2 && $1 != "?"' "$1" | wc -l
}

# The intersection: defs unreachable in **every binary that compiles
# them** (coordinator's decision, 2026-09-12).
#
# ## Why the intersection, and why "that compiles them" is not a detail
#
# A def unreachable in `burl-ui` and live in `burl-mcp` is not dead code.
# It is shared code, and deleting it breaks the other binary. A per-
# binary list would hand a reviewer rows that are not decisions at all,
# just artefacts of which entrypoint was walked, and they would have to
# reject them one at a time to find out which -- the fastest way to make
# somebody stop trusting a list.
#
# **But a naive intersection is wrong in the other direction.** A def in
# `ui/src` is compiled only by `burl-ui`; `burl-backend` never sees it,
# so it appears in no backend tally. Intersecting "unreachable sets"
# would require it to be unreachable in a binary that has never heard of
# it, and every UI def would fall out of the list.
#
# `--tallies` is what makes the honest version possible: it reports every
# def a binary *examined*, so the set of binaries that compile a def is
# readable rather than assumed. A def is dead when every binary whose
# tallies mention it counted zero callers.
#
# Input is one `<name> <tallies-csv>` pair per line. Output is
# `<file> <def> unreachable-in <names>`, the names being every binary
# that compiles it -- carried as context rather than as separate
# decisions, because "unreachable in ui and backend, live in mcp" is a
# layering observation for the seam and layering instruments rather than
# a delete-or-keep question.
# ## The `-i lib` trap, met a second time and measured
#
# `crystal tool unreachable` excludes `lib` by default, exactly as
# `crystal tool dependencies` does. So `burl-ui`'s pass reports **only
# its own defs** and says nothing about the backend shard it is built on.
#
# Measured on 2026-09-12: the UI pass sees 1,706 defs by default and
# 5,174 with `-i lib`, and **712 backend defs are called by the UI and by
# nothing else in its own tree.** Run without the flag, the intersection
# judged every backend def on the evidence of `burl-backend` and
# `burl-mcp` alone -- and produced **186 false positives out of 331**,
# live code that would have gone in front of a reviewer as deletion
# candidates.
#
# That is the precise failure the intersection was chosen to avoid,
# arriving through a default flag. The flag is not optional here.
#
# ## Two consequences for the join
#
# **Paths must be normalised or the join silently fails.** `burl-ui`
# names a backend def `lib/burl-backend/src/burl/notes.cr`, and
# `burl-backend` names the same def `src/burl/notes.cr`. Unnormalised,
# those are two keys, the intersection never joins them, and every
# backend def looks unreachable in a binary that was in fact calling it.
#
# **Third-party shards are excluded from the findings but not from the
# analysis.** A raylib def nothing calls is not burl's to delete. It must
# still be *walked*, because walking it is how a burl def it calls stays
# alive. So `lib/` is included on the way in and filtered on the way out.
unreachable_intersection() {
  local specs="$1" out="$2" live="${3:-/dev/null}"
  local all="$out.all"
  : >"$all"

  while read -r name csv; do
    [ -n "${name:-}" ] || continue
    # `FPAT` rather than `-F,`: a generic type's name carries commas
    # (`RaylibWidgets::BodyMemo(T, K)#forget!`) and the CSV quotes it. Split
    # on every comma and the file column shifts, so the row is attributed to
    # a path that does not exist and lands in the list as a garbled
    # deletion candidate. Measured: 28 such rows in the UI pass, and four of
    # them reached a findings list before this was fixed.
    #
    # This needs an awk with FPAT. `arch-selftest.sh` parses a quoted row and
    # asserts the file column, so an awk without it fails the selftest loudly
    # rather than misparsing here in silence.
    tail -n +2 "$csv" | awk -v FPAT='([^,]*)|("[^"]*")' -v b="$name" '{ f = $3; sub(/^lib\/burl-backend\//, "", f); if (f ~ /^lib\//) next; n = $2; gsub(/"/, "", n); print f " " n "\t" b "\t" ($1 == 0 ? "dead" : "live") }'
  done <"$specs" >"$all"

  # Grouped by def: dead everywhere it is compiled, or live somewhere.
  # Grouped by def: dead everywhere it is compiled, or live somewhere.
  #
  # The binary names are de-duplicated. A def can appear more than once in
  # one binary's tallies -- **overloads share a tallies key**, which is
  # `<file> <name>` and carries no signature -- and without this the
  # context read `unreachable-in burl-ui burl-ui`, which is noise that
  # looks like a bug in the analysis rather than in the string.
  #
  # The overload conflation itself is real and stays, with its direction
  # named: two overloads of one name are one row here, and if **either**
  # is called the row is live. So it errs toward keeping code rather than
  # listing a live overload as dead, which is the right way round for a
  # list somebody deletes from. Phase 2's semantic importer is what
  # separates them.
  sort "$all" | awk -F'\t' '
    { if (!((  $1 SUBSEP $2) in mark)) { mark[$1 SUBSEP $2]; seen[$1] = seen[$1] " " $2 }
      if ($3 == "live") alive[$1] = 1 }
    END {
      for (d in seen) {
        if (d in alive) print d "\tlive" seen[d] > LIVE
        else print d " unreachable-in" seen[d]
      }
    }
  ' LIVE="$live" | sort -u >"$out"
}

# The binaries a shard declares, as `<name> <main>`, so the check can
# refuse an entrypoint it does not know about.
#
# **Built rather than noted, on the coordinator's instruction and for a
# good reason: the intersection narrows silently.** Add a fourth binary
# and forget to join it, and every def that binary alone keeps alive
# drops into the dead list as a false positive -- which is precisely the
# failure mode the intersection was chosen to avoid, arriving through the
# back door.
shard_targets() {
  awk '
    /^targets:/ { in_t = 1; next }
    in_t && /^[^ \t]/ { in_t = 0 }
    in_t && /^  [a-zA-Z0-9_-]+:/ { name = $1; sub(/:$/, "", name); next }
    in_t && /^    main:/ { print name, $2 }
  ' "$1"
}

# How many rows the decisions file holds at all, ruled or not.
#
# Distinct from `unreachable_decision_count` on purpose. An empty file
# and a file of 145 unruled rows are both "nothing decided", and they
# want different answers: the first is a check with no input, which
# refuses; the second is a review in progress, which reports every unruled
# def by name so the person doing it can see what is left.
unreachable_row_count() {
  awk -F'\t' '!/^#/ && NF >= 2' "$1" | wc -l
}
