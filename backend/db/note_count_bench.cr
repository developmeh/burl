# Ticket #80, answered by running it rather than by reading the code --
# the same instruction `save_perf_bench.cr`, `blocks_perf_bench.cr` and
# `merkle_perf_bench.cr` carry, and the same reason: the ticket calls
# `Notes#count` "a full table scan per frame", which is a claim about
# SQLite's query planner that nobody had asked SQLite about.
#
#   cd backend && crystal run db/note_count_bench.cr --release
#
# ## What this measures
#
# `App#update_after_layout` (ui/src/burl_ui/app.cr) runs, every frame:
#
#     refresh_db_file_size          # File.size on the .burl
#     @note_count = @notes.count    # SELECT COUNT(*) FROM notes   <-- #80
#     detect_external_change!       # PRAGMA data_version
#
# ...so the count is timed here beside its two neighbours and beside a
# `SELECT 1`, which is the crystal-db round-trip floor: whatever `SELECT
# 1` costs is what *any* per-frame scalar costs, count or not, and the
# only part #80 could ever remove is the difference between them.
#
# Two axes, because "full table scan" is falsifiable:
#
#   1. **note count** -- 100 / 1k / 10k / 100k rows.
#   2. **body size at a fixed row count** -- the same 10k notes with
#      ~12-byte bodies and with ~2KB bodies, which makes the `notes`
#      b-tree 32x heavier: 1.20 MB against 39.15 MB, measured by
#      section 3 rather than assumed. Not the ~170x the body sizes
#      alone imply -- `title`, `sort_key`, `stable_id` and the two
#      timestamps are fixed per-row cost that a 12-byte body does not
#      dominate. A table scan reads every row's payload, so 32x the
#      table would cost proportionally more; a covering-index scan
#      reads neither `body` nor its overflow pages and costs the same.
#      The EXPLAIN QUERY PLAN is printed too, but the invariance is the
#      measurement -- the plan is the explanation.
#
# Everything is reported against one 60fps frame, because that is the
# only unit in which "per frame" means anything.

require "../src/burl"

FRAME_BUDGET_MS = 1000.0 / 60.0
# 65_534 is not a round number: it is the largest note count
# `Burl::Database#save` can write. The lean tail is one ZIP entry per
# note plus `README.txt`, and the EOCD's entry count is a `UInt16`
# (`zip_writer.cr:80`, `entries.size.to_u16`), so a 65_535th note makes
# `#save` raise `OverflowError`. Measured, not read: 65_535 ZIP entries
# build, 65_536 raise. That makes it the ceiling of the *supported*
# range, and the reason the 100k and 1M points below are labelled as
# past-the-format rather than as realistic.
CEILING      = 65_534
SIZES        = [100, 1_000, 10_000, CEILING]
SAMPLES      = 2_000

BIG_BODY    = "x" * 2048
SMALL_BODY  = "a short body"

# Microseconds per call, over `samples` calls.
def timed_us(samples : Int32, &) : Float64
  # One untimed pass: crystal-db caches prepared statements per
  # connection, and timing the first call would time the `sqlite3_prepare`
  # as well -- which the app pays once at startup, not per frame.
  yield 0
  start = Time.instant
  samples.times { |i| yield i }
  (Time.instant - start).total_nanoseconds / samples / 1000.0
end

def pct_frame(us : Float64) : String
  "#{(us / 1000.0 / FRAME_BUDGET_MS * 100).round(4)}%"
end

# Seeds `n` notes with raw INSERTs. Deliberately not `Notes#create`:
# that fires the block materialisation and the hash, which is the write
# path's cost and has nothing to do with what a read costs afterwards.
# The rows it produces are the rows `COUNT(*)` counts either way.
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
  path = File.join(Dir.tempdir, "burl-note-count-#{n}-#{Random.rand(1_000_000)}.burl")
  db = Burl::Database.create(path)
  seed!(db.db, n, body)
  {db, path}
end

puts "-- 1. what the plan actually is ---------------------------------"
puts
db, path = open_seeded(1_000, SMALL_BODY)
db.db.query("EXPLAIN QUERY PLAN SELECT COUNT(*) FROM notes") do |rs|
  rs.each { puts "  #{rs.read(Int32)} #{rs.read(Int32)} #{rs.read(Int32)} #{rs.read(String)}" }
end
db.close
File.delete(path)
puts

puts "-- 2. cost by note count ----------------------------------------"
puts
puts "  `count` is Notes#count (SELECT COUNT(*) FROM notes). `select 1`"
puts "  is the same round trip with no work in it -- the floor #80 cannot"
puts "  go below. `data_version` and `File.size` are the two neighbours"
puts "  in the same per-frame block, for scale."
puts
printf("  %8s  %10s  %10s  %10s  %10s   %s\n",
  "notes", "count", "select 1", "data_ver", "File.size", "count as share of a frame")
SIZES.each do |n|
  db, path = open_seeded(n, SMALL_BODY)
  notes = Burl::Notes.new(db.db)

  count_us = timed_us(SAMPLES) { notes.count }
  one_us   = timed_us(SAMPLES) { db.db.scalar("SELECT 1").as(Int64) }
  dv_us    = timed_us(SAMPLES) { db.data_version }
  size_us  = timed_us(SAMPLES) { File.size(path) }

  printf("  %8d  %8.1fus  %8.1fus  %8.1fus  %8.1fus   %s\n",
    n, count_us, one_us, dv_us, size_us, pct_frame(count_us))
  db.close
  File.delete(path)
end
puts

puts "-- 3. the control: same row count, a 32x heavier table -----------"
puts
puts "  If `COUNT(*)` scanned the table it would read every body. Same"
puts "  10k rows, ~12-byte bodies vs ~2KB bodies:"
puts
[{SMALL_BODY, "~12B bodies"}, {BIG_BODY, "~2KB bodies"}].each do |body, label|
  db, path = open_seeded(10_000, body)
  notes = Burl::Notes.new(db.db)
  count_us = timed_us(SAMPLES) { notes.count }
  # The table really is 32x heavier -- otherwise the control proves
  # nothing about scanning it. An earlier draft of this comment claimed
  # 100x, which the run it ships with contradicts (1.20 MB -> 39.15 MB);
  # the control's force never depended on the multiplier being large,
  # only on its being real and on the count not moving with it.
  table_bytes = db.db.scalar("SELECT SUM(pgsize) FROM dbstat WHERE name = 'notes'").as(Int64?) rescue nil
  printf("  10000 notes, %-12s  count %8.1fus   notes b-tree %s\n",
    label, count_us, table_bytes ? "#{(table_bytes / 1024.0 / 1024.0).round(2)} MB" : "(no dbstat)")
  db.close
  File.delete(path)
end
puts

puts "-- 4. the harness proving it can report slow --------------------"
puts
puts "  A timing loop reporting ~0us for everything is indistinguishable"
puts "  from one reporting a genuinely fast call, so the *same* `timed_us`"
puts "  is pointed at the query #80 assumed it was already measuring: a"
puts "  predicate on `body`, which no index can answer and which really"
puts "  does scan the table. Same connection, same loop, same warm cache,"
puts "  at the top of the range the file format permits."
puts
db, path = open_seeded(CEILING, SMALL_BODY)
notes = Burl::Notes.new(db.db)
ceiling_us = timed_us(500) { notes.count }
scan_us = timed_us(20) { db.db.scalar("SELECT COUNT(*) FROM notes WHERE body LIKE '%zz%'").as(Int64) }
printf("  %6d notes: COUNT(*)          %9.1fus   %s of a frame\n", CEILING, ceiling_us, pct_frame(ceiling_us))
printf("  %6d notes: a real table scan %9.1fus   %s of a frame\n", CEILING, scan_us, pct_frame(scan_us))
printf("  Same harness, same rows: the scan costs %.0fx the count.\n", scan_us / ceiling_us)
db.close
File.delete(path)
puts

puts "-- 5. the same frame's other reads, for scale -------------------"
puts
puts "  #80 calls `COUNT(*)` \"the app's last per-frame table scan\". It is"
puts "  worth knowing what the app spends on reads it makes *anyway*, on"
puts "  the same database, so the number above has something to be small"
puts "  against. `Notes#all` is the one that matters: `App` calls"
puts "  `@tree.replace_items(@notes.all)` after every body-autosave flush"
puts "  (ui/src/burl_ui/app.cr:1069) and again on every external-change"
puts "  reload (:1154), and unlike `COUNT(*)` it really does read every"
puts "  row and every body. That is per *edit*, not per frame -- but it is"
puts "  the same table, in the same app, at the same note count."
puts
[1_000, 10_000, CEILING].each do |n|
  db, path = open_seeded(n, SMALL_BODY)
  notes = Burl::Notes.new(db.db)
  count_us = timed_us(200) { notes.count }
  all_us = timed_us(20) { notes.all }
  printf("  %6d notes:  count %8.1fus   Notes#all %9.1fus  (%.0fx)\n",
    n, count_us, all_us, all_us / count_us)
  db.close
  File.delete(path)
end
puts

puts "-- 6. what makes it cheap, removed ------------------------------"
puts
puts "  The ticket's premise is not absurd, it is just not what the"
puts "  schema does: `COUNT(*)` genuinely would scan the table if there"
puts "  were no narrow index to scan instead. Same database, same query,"
puts "  with `notes_parent_id_idx` and `notes_title_nocase_idx` dropped --"
puts "  which is the one change that could turn this verdict around, and"
puts "  therefore the invariant worth writing down."
puts
db, path = open_seeded(CEILING, SMALL_BODY)
notes = Burl::Notes.new(db.db)
with_idx = timed_us(500) { notes.count }
db.db.exec "DROP INDEX notes_parent_id_idx"
db.db.exec "DROP INDEX notes_title_nocase_idx"
db.db.query("EXPLAIN QUERY PLAN SELECT COUNT(*) FROM notes") do |rs|
  rs.each { rs.read(Int32); rs.read(Int32); rs.read(Int32); puts "  plan without indexes: #{rs.read(String)}" }
end
without_idx = timed_us(500) { notes.count }
printf("  %6d notes: with indexes    %9.1fus   %s of a frame\n", CEILING, with_idx, pct_frame(with_idx))
printf("  %6d notes: without indexes %9.1fus   %s of a frame\n", CEILING, without_idx, pct_frame(without_idx))
printf("  Dropping them costs %.0fx.\n", without_idx / with_idx)
db.close
File.delete(path)
puts
