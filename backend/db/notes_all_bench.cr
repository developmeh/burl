# Ticket #105, answered by running it rather than by reading the code --
# the same instruction `note_count_bench.cr` next door carries, and this
# file exists because that one answered a different question.
#
#   cd backend && crystal run db/notes_all_bench.cr --release
#
# ## Why a second file rather than a fifth section in #80's
#
# `note_count_bench.cr` is #80's artefact and its narrative is about
# `Notes#count`. It measured `Notes#all` once, in passing, to give the
# count something to be small against -- and that passing number, 15 068us
# at 10 000 notes, became #105. A ticket's own bench should be able to
# say what it measured without a reader disentangling it from another
# ticket's argument.
#
# ## What #105 says, and what has changed under it
#
# #105 describes `Notes#all` as "an unordered `SELECT` that materialises
# every column of every row". That was true when it was filed, around
# 2026-08-23. It is not true now: the smart-views work (6ade2f1c,
# 6905a77b, 2026-09-10) gave it a default path with a predicate --
#
#     def all(including_views : Bool = false) : Array(Note)
#       return rows("SELECT * FROM notes") if including_views
#       rows("SELECT * FROM notes WHERE #{NOT_A_VIEW}")
#     end
#
# -- so the measured figure is eighteen days older than the method. That
# is arm 2 below, and it is the reason this file leads with a prediction
# rather than a conclusion.
#
# ## The four arms, and which one decides the ticket
#
#   1. the baseline, re-derived on today's method, with the regime printed
#   2. `NOT_A_VIEW` priced -- the one known change since the number
#   3. `SELECT *` against a narrow column list, INTERLEAVED A/B/B/A
#   4. `reload_from_disk!`'s sort-and-value-compare, priced apart from the
#      fetch it follows
#
# **Arm 3 decides it.** #105's suggested direction is a
# `Notes#all_without_bodies` for the tree snapshot, and that is only
# worth building if `body` is where the time goes -- which is the
# ticket's own hypothesis and has never been tested. Arm 4 is why the
# suggestion might be wrong anyway: #105 says the comparison "is not free
# at scale" and then never prices it, and if the comparison dominates
# then dropping `body` from the fetch fixes the cheaper half.
#
# **No fix is proposed in this file and none is measured.** That is
# #105's own closing sentence and it still applies.
#
# ## The prediction, written before the run
#
# Arm 2: `NOT_A_VIEW` will be **slightly slower** than the unfiltered
# select, because it is an added per-row predicate over a seeded set that
# contains no views and therefore returns identical rows either way.
# "Slightly" is not quantified on purpose -- a number invented here would
# be something to rationalise against afterwards. **Direction unknown
# enough to be worth measuring**; SQLite could plan it differently, and
# the materialisation into `Note` structs may swamp it entirely.
#
# Recorded here so the result can contradict it. A prediction made after
# the fact is not one.

# ## What it said, 2026-09-13, on `7f866465` (v1.49.0)
#
# Recorded here because **a number whose instrument is not in the tree is
# unciteable** -- which is why CLAUDE.md marks #379's 4.7x UNREPRODUCED,
# and the failure this file exists to avoid repeating.
#
#     regime start  io some avg10=3.63 avg60=1.40   cpu some avg10=0.26   load 0.87 1.45 1.75
#     regime end    io some avg10=2.58 avg60=1.34   cpu some avg10=0.18   load 0.96 1.46 1.75
#
#     ARM 1   1 000 notes    1 662.4us
#             10 000 notes  20 575.9us     123.5% of a 60fps frame
#
#     ARM 2   filtered      20 723.9us
#             unfiltered    20 840.1us     predicate -116.1us, -0.6%
#
#     ARM 3   wide   A 18 400.9us  A' 18 169.1us   spread 1.3%
#             narrow B 10 185.3us  B' 10 160.2us   spread 0.2%
#             wide / narrow = 1.80x
#
#     ARM 4   fetch 21 107.9us   sort+compare 1 486.6us   7% of the pair
#
# **Arm 2 did not confirm its own prediction and does not refute it.**
# Predicted slightly slower; measured 0.6% faster, which is *inside the
# noise floor this run establishes* -- arm 3's wide read varies 1.3%
# between two interleaved halves of itself. So: **no measurable
# difference**, and the predicate is not the reason for arm 1's number.
# That is all this arm supports.
#
# And its weakness, stated rather than left to be found: **arm 2 is two
# sequential blocks, not interleaved.** Only arm 3 got A/B/B/A. A real
# answer on `NOT_A_VIEW` needs arm 3's shape; this one cannot separate a
# small effect from drift.
#
# **Arm 3 supports #105's direction and overstates it.** 1.80x is well
# outside both spreads, so dropping `body`, `rich_spans`, the timestamps
# and `extension` is a real win -- but it **halves** the row read,
# ~18.3ms to ~10.2ms. `all_without_bodies` would leave ~10ms of the
# ~20ms baseline standing. Anyone reading "drop the bodies" and expecting
# the cost to go away needs that sentence.
#
# **Arm 4 contradicts #105.** The ticket says the sort-and-value-compare
# "is not free at scale" and never prices it: it is **7% of the pair**,
# 1.5ms against a 21ms fetch. That paragraph is describing a design
# constraint, not an expense.
#
# **The 37% is unexplained and deliberately left so.** 20 576us here
# against the 15 068us in #105's title, same row count, same body size.
# Arm 2 rules out the predicate. Not separated: a different box, a tree
# eighteen days apart, the two columns the schema gained, or `Note`
# construction -- arm 1 builds structs and arm 3 does not, and the ~2.2ms
# between them is about that size. **This is not a claim that `Notes#all`
# got slower.** The old figure's regime was never recorded, which is
# precisely why arm 1 exists.
#
# ## And the population #105 states is wrong
#
# The title says "three hot paths". There are **eight**
# `@tree.replace_items(@notes.all)` sites in `ui/src` plus the
# `reload_from_disk!` fetch -- and `app_search.cr` already says so in a
# comment reading "The other eight ... sites in this". Every line number
# in the ticket body has also expired; the mechanism claims all hold when
# found by name. Posted to the ticket on 2026-09-13.
require "../src/burl"

FRAME_BUDGET_MS = 1000.0 / 60.0

# 65_534 is `Database#save`'s ceiling -- one ZIP entry per note and a
# `UInt16` EOCD count. `note_count_bench.cr` establishes it by
# measurement; it is quoted rather than re-derived here.
CEILING = 65_534

# #80's regime, so this baseline is comparable to the figure it replaces:
# 10 000 rows with ~2KB bodies, which makes the `notes` b-tree 39.15 MB
# against 1.20 MB for ~12-byte ones.
BIG_BODY   = "x" * 2048
SMALL_BODY = "a short body"

def timed_us(samples : Int32, &) : Float64
  # One untimed pass: crystal-db caches prepared statements per
  # connection, and timing the first call would time the prepare too.
  yield 0
  start = Time.instant
  samples.times { |i| yield i }
  (Time.instant - start).total_nanoseconds / samples / 1000.0
end

# **The regime, printed rather than remembered.**
#
# CLAUDE.md marks #379's 4.7x UNREPRODUCED for exactly one reason:
# nobody can now say whether its arm was taken on a contended box. This
# run is producing the number that replaces #105's, so it prints what it
# was taken on, at both ends -- a figure whose regime is beside it is
# citable, and one whose regime is remembered is not.
def regime(label : String) : Nil
  io = File.read("/proc/pressure/io").lines.first? || "(no PSI)"
  cpu = File.read("/proc/pressure/cpu").lines.first? || "(no PSI)"
  load = File.read("/proc/loadavg").split[0, 3].join(" ")
  puts "  #{label}"
  puts "    io   #{io}"
  puts "    cpu  #{cpu}"
  puts "    load #{load}"
end

def seed!(db, n : Int32, body : String) : Nil
  db.exec "BEGIN"
  n.times do |i|
    db.exec(
      "INSERT INTO notes (parent_id, sort_key, title, body, stable_id) " \
      "VALUES (NULL, :k, :t, :b, :s)",
      "V#{i.to_s.rjust(9, '0')}1", "Note #{i}", body, "seed-#{i}-#{Random.rand(1_000_000_000)}")
  end
  db.exec "COMMIT"
end

def open_seeded(n : Int32, body : String)
  path = File.join(Dir.tempdir, "burl-notes-all-#{n}-#{Random.rand(1_000_000)}.burl")
  db = Burl::Database.create(path)
  seed!(db.db, n, body)
  {db, path}
end

# Reads every column of every row and throws the values away. Not
# `Notes#all`: this is the SQL and the row-read WITHOUT the `Note`
# struct construction, which is what arm 3 needs to hold constant.
def read_wide(db) : Int32
  n = 0
  db.query("SELECT id, parent_id, sort_key, title, body, icon, created_at, " \
           "updated_at, format, rich_spans, stable_id, extension FROM notes") do |rs|
    rs.each do
      rs.read(Int64)
      rs.read(Int64?)
      rs.read(String)
      rs.read(String)
      rs.read(String)
      rs.read(String?)
      rs.read(String)
      rs.read(String)
      rs.read(String)
      rs.read(String?)
      rs.read(String?)
      rs.read(String?)
      n += 1
    end
  end
  n
end

# The columns the TREE actually renders, which is #105's proposal in its
# cheapest possible form: no `body`, no `rich_spans`, no timestamps.
def read_narrow(db) : Int32
  n = 0
  db.query("SELECT id, parent_id, sort_key, title, icon, format FROM notes") do |rs|
    rs.each do
      rs.read(Int64)
      rs.read(Int64?)
      rs.read(String)
      rs.read(String)
      rs.read(String?)
      rs.read(String)
      n += 1
    end
  end
  n
end

puts "== #105: Notes#all, re-derived on the method as it ships =="
puts
puts "  burl VERSION #{Burl::VERSION}"
puts
regime("regime at start")
puts

puts "-- 1. the baseline, on today's filtered path --------------------"
puts
puts "  `Notes#all` with no argument -- the path every caller in ui/src"
puts "  takes. #80's regime: ~2KB bodies, so this is comparable to the"
puts "  15 068us at 10 000 notes that became #105."
puts
[1_000, 10_000].each do |n|
  db, path = open_seeded(n, BIG_BODY)
  notes = Burl::Notes.new(db.db)
  all_us = timed_us(20) { notes.all }
  printf("  %6d notes, ~2KB bodies:  Notes#all %10.1fus  (%.1f%% of a 60fps frame)\n",
    n, all_us, all_us / 1000.0 / FRAME_BUDGET_MS * 100)
  db.close
  File.delete(path)
end
puts

puts "-- 2. what NOT_A_VIEW costs ------------------------------------"
puts
puts "  PREDICTION, written before the run: slightly slower filtered,"
puts "  because it is an added per-row predicate over a seeded set with"
puts "  no views in it, so both return identical rows. Not quantified on"
puts "  purpose. The result may contradict this."
puts
[10_000].each do |n|
  db, path = open_seeded(n, BIG_BODY)
  notes = Burl::Notes.new(db.db)
  filtered_us = timed_us(20) { notes.all }
  unfiltered_us = timed_us(20) { notes.all(including_views: true) }
  printf("  %6d notes:  filtered (NOT_A_VIEW) %10.1fus\n", n, filtered_us)
  printf("  %6d notes:  unfiltered            %10.1fus\n", n, unfiltered_us)
  printf("  the predicate costs %+.1fus, %+.1f%%\n",
    filtered_us - unfiltered_us, (filtered_us - unfiltered_us) / unfiltered_us * 100)
  db.close
  File.delete(path)
end
puts

puts "-- 3. is `body` where the time goes? (A/B/B/A) ------------------"
puts
puts "  THE ARM THAT DECIDES THE TICKET. #105 proposes a"
puts "  `Notes#all_without_bodies` for the tree snapshot; that is worth"
puts "  building only if the wide read is the expensive part."
puts
puts "  Both sides read rows and discard them -- no `Note` struct on"
puts "  either -- so this isolates the columns and nothing else."
puts "  Interleaved A/B/B/A rather than run as two blocks, so a drift in"
puts "  the box shows up as disagreement between the halves instead of"
puts "  as a result."
puts
[10_000].each do |n|
  db, path = open_seeded(n, BIG_BODY)
  wide1 = timed_us(20) { read_wide(db.db) }
  narrow1 = timed_us(20) { read_narrow(db.db) }
  narrow2 = timed_us(20) { read_narrow(db.db) }
  wide2 = timed_us(20) { read_wide(db.db) }
  printf("  %6d notes:  wide   A %9.1fus   A' %9.1fus   (spread %.1f%%)\n",
    n, wide1, wide2, (wide2 - wide1).abs / wide1 * 100)
  printf("  %6d notes:  narrow B %9.1fus   B' %9.1fus   (spread %.1f%%)\n",
    n, narrow1, narrow2, (narrow2 - narrow1).abs / narrow1 * 100)
  printf("  wide / narrow = %.2fx\n",
    ((wide1 + wide2) / 2) / ((narrow1 + narrow2) / 2))
  db.close
  File.delete(path)
end
puts

puts "-- 4. the comparison reload_from_disk! makes -------------------"
puts
puts "  #105 says the sort-and-value-compare \"is not free at scale\" and"
puts "  never prices it. `Note` is a struct, so `fresh.sort_by(&.id) =="
puts "  @tree.items.sort_by(&.id)` is a value comparison of every column"
puts "  of every row, on top of the fetch."
puts
puts "  If this dominates, dropping `body` from the fetch fixes the"
puts "  cheaper half and the ticket's stated direction is wrong."
puts
[10_000].each do |n|
  db, path = open_seeded(n, BIG_BODY)
  notes = Burl::Notes.new(db.db)
  held = notes.all
  fetch_us = timed_us(20) { notes.all }
  # The guard as `reload_from_disk!` runs it, minus the fetch: two sorts
  # and a full value comparison over rows already in memory.
  compare_us = timed_us(20) { notes_equal = held.sort_by(&.id) == held.sort_by(&.id) }
  printf("  %6d notes:  fetch %10.1fus   sort+compare %10.1fus   (%.0f%% of the pair)\n",
    n, fetch_us, compare_us, compare_us / (fetch_us + compare_us) * 100)
  db.close
  File.delete(path)
end
puts

regime("regime at end")
puts
puts "  No fix is proposed here and none was measured -- #105's own"
puts "  closing sentence, and still true of this file."
