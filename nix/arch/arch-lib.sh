# Shared refusals and the violation store for the phase-0 architecture
# checks (#518). Sourced, never executed.
#
# ## The one line this file exists to enforce
#
# **The population must be what was looked at, never what was found.**
#
# A rule phrased over its own violations has a population of zero
# whenever it passes, and zero is the one answer that cannot tell
# "nothing violates" from "nothing was examined". "raylib-widgets never
# requires burl" over *the burl-requires* is vacuous by construction --
# it runs over an empty list, finds nothing, and reports green forever.
# Over *the eighteen files*, or *the ten requires those files carry*, it
# is a real measurement and an empty population is a genuine refusal.
#
# Every helper below takes the subjects as a named, counted collection
# for that reason, and every one of them refuses at zero.
#
# ## Three ways a population can be wrong, and only two are refusable
#
# All three were met on this tree in a single day. The library refuses
# the first two mechanically. **It cannot refuse the third**, and saying
# so is the point of listing them together.
#
# 1. **Empty.** #528: two region checks whose interesting branch had
#    never executed with a subject in it, in a test or in a real run,
#    because the parser could not match the declaration's shape and
#    handed the loop an empty file. The loop over nothing was clean and
#    clean read as green. `arch_population` refuses at zero.
#
# 2. **Truncated.** `crystal tool dependencies` exits 1 on a missing
#    shard and **still prints a partial graph to stdout**. Measured here:
#    a backend scan died a few files in, printed those files, and put its
#    error on stderr. Read with `2>/dev/null` and counted, that partial
#    output says the backend pulls no shard, which is the opposite of the
#    truth. A truncated population is indistinguishable from a complete
#    one unless the exit status is read, so `arch_capture` reads it off a
#    file and refuses on non-zero.
#
# 3. **Wrong: full, well-formed, confidently counted, and not the rule's
#    subject.** The proposed third layering rule was argued from a grep
#    for `Burl::` across the UI, described as "files that touch the
#    database". Those names are the *data model* -- a file that draws a
#    task names the type of a task -- and the count of files naming the
#    database class is smaller by most of an order of magnitude. The rule
#    the number appeared to justify would have forbidden the interface
#    layer from describing the things it draws. It was dropped.
#
#    **This is the hardest of the three to notice, because nothing about
#    it looks like a failure.** The grep worked. The number was real. It
#    was a count of something nobody wanted a rule against.
#
#    No refusal can catch it, because the collection is neither empty nor
#    truncated. The only thing that catches it is a habit, and here it
#    is: **name the population before you count it, and check that the
#    name is the rule's subject rather than a proxy you could grep for.**
#    "Files mentioning `Burl::`" is a proxy. "Files holding a live
#    database handle" is the subject.
#
# ## A count that will not reconcile is the cheapest bug detector here
#
# Two defects in the reachability pass were invisible in its output and
# both were caught by arithmetic that refused to close. Neither would
# have been found by reading the rows, because every row looked
# plausible.
#
# The first run said 331. After the `-i lib` fix it said 149, and
# 331 - 186 false positives = 145, not 149. **Four rows unaccounted
# for**, and they were generic types whose names carry commas being
# misparsed out of a quoted CSV, landing under file paths that do not
# exist.
#
# With that fixed the list was 145, and the check reported **144**
# undecided against a file holding 145 rows. One row short. The key was
# being cut at the first space, and a generic's name carries a space
# (`LruBudget(K, V)#size`), so two distinct methods collapsed into one
# truncated key.
#
# Same root cause twice, in two different places, neither visible by
# inspection. **So when two measurements of the same thing can be made to
# agree, make them agree, and treat a remainder as a defect rather than
# as rounding.** The by-tree and by-binary breakdowns of the same list
# partitioning it identically is the same trick used deliberately, and it
# costs one command.
#
# ## A mitigation chosen against a known failure does not transfer
#
# **This is the reusable half of the `-i lib` story, and the flag is
# not.**
#
# That default was found in `crystal tool dependencies` at the start of
# this work: it hides every cross-shard require, so a layering rule over
# its output is evaluated against a population where the violation cannot
# appear. The defence chosen against exactly that class -- an
# intersection across binaries, so that live-somewhere code never reaches
# a deletion list -- was then defeated by **the same default, one tool
# over**. `crystal tool unreachable` excludes `lib` too. The UI pass saw
# 1,706 defs instead of 5,174, could not see the 712 backend defs the UI
# alone calls, and 186 of 331 rows were live code headed for review.
#
# So: knowing a failure mode, and having built the right defence against
# it, bought nothing when the next instrument arrived with the same
# default. The knowledge did not transfer because the *mitigation* was
# attached to the first tool rather than to the class.
#
# The question that would have caught it, and it is cheap: **when you
# reach for a second instrument in the same family, ask what it hides by
# default before asking what it reports.** Not "does this tool have the
# bug I know about" -- that is a yes/no somebody answers from memory --
# but "what is this tool's default population, and is it the one my rule
# is about".
#
# ## And a rule that has never been shown to fail
#
# Separate from the population, and phase 0's answer is
# `arch-selftest.sh`: every rule is driven over input that must make
# it red and over input where the correct answer is silence. A rule with
# no failing case is not wired.
#
# Two things learned writing that selftest, both the hard way:
#
#   - **An alternation whose arms cannot be individually falsified is a
#     guard with holes no run will show you.** Rule 2's first version had
#     four overlapping alternatives; deleting one left the suite green,
#     because the fixture written for it was caught by a neighbour.
#   - **A mutation that did not land and a guard that did not fire
#     produce identical output.** A failed substitution once read as "the
#     selftest is blind". Verify the mutated line is visibly changed
#     before drawing any conclusion from the run.
#
# ## The store, shaped after ArchUnit's (note 115, note 121 section 2)
#
# A directory holding `stored.rules` -- `description<TAB>filename`, one
# rule per line, sorted -- and one file per frozen rule holding **one
# violation per line**. Kept from ArchUnit verbatim in behaviour:
#
#   - A violation is matched ignoring line numbers, so a violation that
#     moves does not re-fire and one that is fixed does.
#   - **Creation is opt-in** (`ARCH_STORE_CREATE=1`). A frozen rule with
#     no store file is **red**, with the message saying how to create
#     one. That is #205's rule arriving from Java: a check with no
#     baseline reports a problem, never `ok`.
#   - A stored violation that no longer occurs is **reported** as
#     resolved, in the idiom `region-promise-check.sh` already uses, so
#     lowering a ratchet is visible in the run and in the diff.
#
# Deliberately different from ArchUnit, and allowed to be: the index is
# plain tab-separated text rather than Java `Properties`, and the
# filename is a slug of the description rather than a UUID, so both diff
# cleanly and neither needs a parser. The claim is "shaped after", never
# "compatible" -- see note 121 for why the byte claim cannot be made
# honestly.

# **Every sort and every comparison here runs under `LC_ALL=C`, and a
# baseline recorded any other way is not portable.**
#
# `comm` requires both inputs sorted in the collation it is comparing
# under. Recorded under a locale whose sort differs from the sandbox's,
# a baseline comes back as dozens of NEW violations and a pile of
# resolved ones -- the populations agree exactly, the counts agree, and
# the diff is pure noise from collation. Measured here: the first
# non-empty baseline recorded locally failed in nix with `comm: file 2
# is not in sorted order` and 32 invented violations.
#
# It was invisible until then, because the layering baselines are empty
# and two empty files sort the same in every locale. **A defect that only
# appears once a baseline has content is one the first check to have
# content pays for**, which is worth knowing before writing the next
# store-backed rule.
export LC_ALL=C

arch_rc=0

# Refuse unless a variable naming this check's store directory is set.
# One sentence naming a variable beats a hundred failures a long way
# from their cause.
arch_init() {
  if [ -z "${ARCH_STORE:-}" ]; then
    echo "arch-lib: ARCH_STORE is not set -- it names the directory holding" \
      "stored.rules and one file per frozen rule. Set it before sourcing" \
      "any rule." >&2
    exit 2
  fi
  mkdir -p "$ARCH_STORE"
}

# Run a producer, and refuse rather than read a truncated one.
#
#   arch_capture <stdout-file> <what-it-is> -- cmd...
#
# Reason 2 above. Note the output goes to a **file** and the status is
# read off `$?` directly, never off a pipeline -- this repo has lost
# months to `producer | grep -q` under `pipefail` reporting the status of
# the wrong end.
arch_capture() {
  local out="$1" what="$2"
  shift 2
  [ "$1" = "--" ] && shift

  local err="${out}.err"
  "$@" >"$out" 2>"$err"
  local status=$?

  if [ "$status" -ne 0 ]; then
    echo "arch-lib: refusing -- the producer for $what exited $status, so its" \
      "output is a TRUNCATED population and a rule over it cannot be trusted" \
      "to fail. This is not a rule violation; it is the instrument breaking." >&2
    echo "  command: $*" >&2
    sed 's/^/  /' "$err" >&2
    exit 2
  fi
  rm -f "$err"
}

# Refuse a population of zero.
#
#   arch_population <what-it-is> <file-of-subjects>
#
# Reason 1 above. Prints the count so a run says what it looked at
# rather than only what it found -- a check that reports nothing on a
# green run is indistinguishable from one that examined nothing.
arch_population() {
  local what="$1" file="$2"
  local n
  n=$(wc -l <"$file")

  if [ "$n" -eq 0 ]; then
    echo "arch-lib: refusing -- the population '$what' is empty, and an empty" \
      "population cannot go red. Zero subjects cannot distinguish 'nothing" \
      "violates' from 'nothing was looked at'. Fix the producer, or if you" \
      "genuinely mean to assert that nothing exists, say so as its own check." >&2
    exit 2
  fi
  echo "  population '$what': $n subject(s)"
}

arch_slug() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-//;s/-$//'
}

# Compare a rule's violations against its frozen baseline.
#
#   arch_rule <description> <file-of-violations>
#
# One violation per line, in the shape `<file> <subject> <what>`. A line
# number belongs in the *message* a rule prints, never in this file: a
# violation that merely moved would otherwise read as new, which is the
# ratchet firing on a diff that changed nothing.
arch_rule() {
  local description="$1" found="$2"
  local slug file
  slug="$(arch_slug "$description")"
  file="$ARCH_STORE/$slug.txt"

  sort -u -o "$found" "$found"

  if [ ! -f "$file" ]; then
    if [ "${ARCH_STORE_CREATE:-}" = "1" ]; then
      cp "$found" "$file"
      printf '%s\t%s\n' "$description" "$slug.txt" >>"$ARCH_STORE/stored.rules"
      sort -u -o "$ARCH_STORE/stored.rules" "$ARCH_STORE/stored.rules"
      # Printed, not only written. The creation run is the one moment a
      # frozen defect is most likely to be noticed, and a file nobody
      # opens is the defect with extra steps (note 121 section 6).
      echo "arch-lib: CREATED baseline for \"$description\" with $(wc -l <"$file") violation(s):"
      sed 's/^/    /' "$file"
      return 0
    fi
    echo "arch-lib: refusing -- \"$description\" is not frozen and no baseline" \
      "exists at $file. A check with no baseline reports a problem, never ok." \
      "Re-run with ARCH_STORE_CREATE=1 to record the current violations as the" \
      "baseline, read every line it prints, and commit the file on purpose." >&2
    arch_rc=1
    return 1
  fi

  local new resolved
  new=$(comm -23 "$found" "$file")
  resolved=$(comm -13 "$found" "$file")

  if [ -n "$new" ]; then
    echo "arch-lib: \"$description\" -- $(printf '%s\n' "$new" | wc -l) NEW violation(s):" >&2
    printf '%s\n' "$new" | sed 's/^/    /' >&2
    echo "    Raising a baseline is adding these lines to $file on purpose." >&2
    arch_rc=1
  fi

  if [ -n "$resolved" ]; then
    # Reported rather than silently dropped: a ratchet lowering is a
    # thing somebody did, and it belongs in the run and in the diff.
    echo "arch-lib: \"$description\" -- $(printf '%s\n' "$resolved" | wc -l) resolved -- delete the line(s) from $file:"
    printf '%s\n' "$resolved" | sed 's/^/    /'
  fi

  if [ -z "$new" ] && [ -z "$resolved" ]; then
    echo "  \"$description\": $(wc -l <"$file") known violation(s), unchanged"
  fi
}
