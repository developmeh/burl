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

# Split the dead set into spec-only and residue.
#
# ## Why this is computed rather than ruled
#
# A def unreachable from every binary but reached by a spec is not a
# deletion candidate: deleting it breaks a test rather than a build, and
# the compiler says so immediately. That is a question about whether the
# test still means anything, and it is not the question this check asks.
#
# It is **computed on every run rather than frozen as a ruling**, and the
# difference matters. A frozen ruling says "these were spec-only in
# September". A computed category says what is true of the tree in front
# of you, and moves on its own when a def gains a real caller or loses
# its last spec.
#
# It also keeps a machine out of the decisions file. Writing a hundred
# keep-with-reason rows into a file whose whole design refuses
# machine-written baselines would have been that refusal defeated by its
# own author -- the same shape as a `?` row counting as a ruling.
#
# ## Which way it fails, and it is chosen rather than lucky
#
# **Toward keeping code.** A def wrongly classified spec-only is kept and
# stops being asked about; a def wrongly left in residue is asked about
# again. So every inaccuracy here costs a question rather than a
# deletion, which is the right way round for a category that decides what
# a person is shown.
#
# The one thing that could make it wrong in bulk is an aggregator that
# does not cover the suite -- see `spec_probe_write`, which refuses
# rather than reclassifying quietly.
unreachable_classify() {
  local dead="$1" spec_tallies="$2" speconly="$3" residue="$4"
  local live="$dead.speclive"

  : >"$live"
  while read -r csv; do
    [ -n "${csv:-}" ] || continue
    tail -n +2 "$csv" |
      awk -v FPAT='([^,]*)|("[^"]*")' '$1 > 0 { f = $3; sub(/^lib\/burl-backend\//, "", f); if (f ~ /^lib\//) next; n = $2; gsub(/"/, "", n); print f " " n }'
  done <"$spec_tallies" | sort -u >"$live"

  sed -E 's/ unreachable(-in .*)?$//' "$dead" | sort -u >"$dead.keys"
  comm -12 "$dead.keys" "$live" >"$speconly"
  comm -23 "$dead.keys" "$live" >"$residue"
  rm -f "$live" "$dead.keys"
}

# Write a spec aggregator and refuse if it does not cover the suite.
#
#   spec_probe_write <shard-dir> <probe-path>
#
# **The aggregator is generated from the same glob `crystal spec` uses,
# so coverage is by construction rather than by maintenance** -- there is
# no static list to drift. The count is asserted anyway, because a glob
# that quietly matches nothing is the failure this whole directory exists
# to make impossible, and because a future nested spec directory would
# change what `crystal spec` compiles without changing this line.
#
# This refusal is load-bearing rather than tidy. The classification above
# decides which defs a person is ever asked about; an aggregator covering
# half the suite would file genuinely dead code as spec-only and it would
# stop being asked about, silently and for good.
spec_probe_write() {
  local dir="$1" probe="$2"
  local n
  n=$(find "$dir/spec" -maxdepth 1 -name '*_spec.cr' | wc -l)

  if [ "$n" -eq 0 ]; then
    echo "arch-lib: refusing -- no spec files found under $dir/spec, so the" \
      "spec-reachability pass would walk nothing and every def would be" \
      "classified residue. That is an empty population wearing a clean" \
      "result." >&2
    return 2
  fi

  find "$dir/spec" -maxdepth 1 -name '*_spec.cr' -printf '%f\n' |
    sort | sed 's|^|require "./spec/|; s|\.cr$|"|' >"$probe"

  local written
  written=$(grep -c '^require ' "$probe")
  if [ "$written" -ne "$n" ]; then
    echo "arch-lib: refusing -- the spec aggregator covers $written of $n spec" \
      "files under $dir/spec. A partial aggregator files genuinely dead code as" \
      "spec-only, where it stops being asked about." >&2
    return 2
  fi
  echo "  spec aggregator for $dir covers $written spec file(s)"
}

# Refuse if a vendored shard resolves outside the tree being analysed.
#
#   shards_are_local <repo-root> <tree>...
#
# ## The third time this trap has been met, and the first time it is a gate
#
# `ui/lib/burl-backend` is an **absolute symlink into the main checkout**.
# So a worktree that passes `-i lib` analyses that checkout's backend
# rather than its own branch's, and nothing says so: the paths in the
# output are relative and look local.
#
# Measured here, and it is why this exists. After 38 defs were deleted in
# a worktree, the pass reported 16 of them as still unreachable-and-
# present -- because the UI walk was reading a copy where they had never
# been deleted. The count went **up** rather than down, and every one of
# the phantom rows named a file the same run had just seen shrink.
#
# What makes it worth a refusal rather than a note is the history. This
# repo already knew: the trap is written into `just layering`'s own
# output and into this directory's flake module, by the same author, in
# the same day's work -- and a measurement was then built on top of it
# anyway. **A documented hazard is not a mitigated one.** The nix checks
# are unaffected, because `vendorShards` supplies the shard from the
# flake's own source; this fires only where it is wrong, which is a local
# run in a worktree.
#
# Which way it fails: **safe and loud.** It refuses rather than
# reclassifying, so the bad outcome is a stopped check rather than a
# silently wrong list of what to delete.
shards_are_local() {
  local root="$1"
  shift
  local bad=0 tree link target
  for tree in "$@"; do
    [ -d "$root/$tree/lib" ] || continue
    for link in "$root/$tree/lib"/*; do
      [ -L "$link" ] || continue
      target=$(cd "$(dirname "$link")" && readlink -f "$(basename "$link")" 2>/dev/null)
      case "$target" in
        "$root"/*) ;;
        *)
          echo "arch-lib: refusing -- $tree/lib/$(basename "$link") resolves to" \
            "$target, which is outside $root. A pass that follows it analyses" \
            "another checkout's source while reporting relative paths that look" \
            "local, so deleted code reads as present and present code can read" \
            "as deleted." >&2
          bad=1
          ;;
      esac
    done
  done
  [ "$bad" -eq 0 ]
}

# The backend the UI analyses must be the backend we are analysing.
#
#   vendored_backend_matches <repo-root>
#
# `shards_are_local` catches the symlink form of this. It does not catch
# the other form, and the sandbox uses the other form: a nix build
# *copies* the backend into `ui/lib/burl-backend` rather than linking it,
# and a copy that has gone stale is a real directory inside the tree,
# which passes every check a symlink test can make.
#
# **So the property is compared rather than inferred.** Same bytes, or
# refuse. It is the invariant both forms were only ever proxies for, and
# it is what the measured failure was really about: after 38 defs were
# deleted here, the UI pass read a backend where they still existed, and
# the dead count rose after a deletion.
#
# Cheap: a sorted checksum of each tree, once per run, next to five
# whole-program type-checks.
vendored_backend_matches() {
  local root="$1"
  local vendored="$root/ui/lib/burl-backend/src"
  [ -d "$vendored" ] || return 0

  local a b
  a=$(cd "$root/backend/src" && find . -name '*.cr' -type f -exec sha256sum {} + | sort -k2 | sha256sum)
  b=$(cd "$vendored" && find . -name '*.cr' -type f -exec sha256sum {} + | sort -k2 | sha256sum)

  if [ "$a" != "$b" ]; then
    echo "arch-lib: refusing -- the backend vendored into ui/lib/burl-backend is not" \
      "the backend in this tree. The UI pass would analyse one copy while the" \
      "backend pass analyses another, so a def deleted here can still read as" \
      "present and the dead count can rise after a deletion." >&2
    echo "  backend/src:              $a" >&2
    echo "  ui/lib/burl-backend/src:  $b" >&2
    return 1
  fi
}
