# Ticket #65's number, answered by running it rather than by reading the
# code -- the same instruction `db/save_perf_bench.cr` and
# `ui/bench/body_frame_bench.cr` carry, and the same reason: a perf claim
# nobody can reproduce is worth less than no claim.
#
#   cd backend && crystal run db/attachments_list_bench.cr --release
#
# (needs a vendored `backend/lib`: `shards install --skip-postinstall`
# plus the two `libcmark-gfm*.a` out of `nixpkgs#cmark-gfm` into
# `lib/cmark/ext/` -- see CLAUDE.md. Or run it inside `nix develop`.)
#
# ## What #65 asked, and what running it found instead
#
# `App#refresh_attachments` (`ui/src/burl_ui/app_attachments.cr`) is the
# CONTEXT column's last unconditional per-frame SQLite query: #56 moved
# BACKLINKS and LINKS OUT onto `ContextMemo` and this one was left on the
# old rule. #65 asked whether it should be memoised too, and everyone who
# looked at it -- the ticket, the owner's comment, and
# `app_attachments.cr`'s own header -- answered from the same premise:
#
#   > `Attachments#list` is a `UNION ALL` that never selects `data`, so
#   > it materialises no blobs... listing a note with a 60 MiB attachment
#   > reads the same handful of bytes as listing one with none.
#
# **The first clause is true and the conclusion does not follow.** The
# control in `#blob_size_curve` below was written to confirm the premise
# and refuted it by 4096x. `sqlar` is declared
# `name, note_id, filename, mime_type, mode, mtime, sz, data BLOB,
# created_at` (`db/schema.sql`), and `#list` selects `created_at` --
# which is positioned **after** the blob. SQLite stores a record's column
# values in declaration order and spills an oversized record into a
# singly-linked chain of overflow pages with no seek, so reading any
# column behind a 60 MB blob walks that whole chain. *Not selecting
# `data` was never sufficient; what matters is whether anything selected
# sits behind it.*
#
# So the cost is linear in attached blob bytes, not in frame count, and a
# memo -- correctly keyed or not -- would cache the stall rather than
# remove it, and would still pay it on every miss. `#covering_index`
# prices the fix that does remove it.
#
# ## What is deliberately in the fixture
#
#   * **A zero-attachment note**, which is what most notes are and the
#     only case a per-frame memo could ever have helped.
#   * **Realistic surrounding volume** (500 notes, 200 other
#     attachments), so the three tables are not one page each.
#   * **Incompressible blobs.** `#add_sqlar` stores raw bytes only when
#     deflating made them bigger, so a fixture of zeroes would be a few
#     kilobytes on disk and every size below would measure nothing.
#   * **A round-robin pass** over several attached notes, because a
#     per-size loop lets one blob sit resident in the 2 MB page cache and
#     a real session moving between notes does not.
#   * `Notes#backlinks`/`#links_out`, the two queries #56 actually
#     memoised, on the same database -- a number with nothing beside it
#     cannot answer "is this worth fixing".

require "../src/burl"

NOTE_COUNT   =      500
OTHER_ATTACH =      200
FRAME_US     = 16_667.0 # one frame at the 60 fps `ui.cr` sets

# One untimed pass first, so crystal-db's prepared-statement cache is
# warm: a frame loop never pays the first-compile cost, so timing it
# would measure something the app does exactly once.
def timed(label : String, iterations : Int32, & : -> _) : Float64
  yield
  start = Time.monotonic
  iterations.times { yield }
  per = (Time.monotonic - start).total_microseconds / iterations
  puts "  #{label.ljust(48)}#{per.round(2).to_s.rjust(10)} us  #{(per / FRAME_US * 100).round(3).to_s.rjust(8)}% of a frame"
  per
end

def plan_of(sql, query, *args) : Array(String)
  lines = [] of String
  sql.query("EXPLAIN QUERY PLAN " + query, *args) do |rs|
    rs.each { rs.read(Int32); rs.read(Int32); rs.read(Int32); lines << rs.read(String) }
  end
  lines
end

# The three-arm query `Attachments#list` runs, copied here only so
# `EXPLAIN QUERY PLAN` can be asked about the *whole* statement rather
# than about one arm in isolation -- the outer `ORDER BY filename` is
# exactly the kind of thing that could quietly defeat a covering index,
# and "should not" is not evidence.
# Since #65 landed this is `Burl::Attachments::LIST_SQL` -- the query was
# made a constant precisely so a spec or a bench can plan the *same*
# string the app runs, rather than a copy that drifts out of the index's
# coverage while still passing. Aliased so the `plan_of` calls read.
LIST_SQL = Burl::Attachments::LIST_SQL

path = File.join(Dir.tempdir, "burl-attach-list-bench-#{Random.rand(1_000_000)}.burl")
db = Burl::Database.create(path)
sql = db.db

# This bench measures uncovered -> covered, so it has to start uncovered.
# On the tree that filed #65 it did by definition; since the fix landed,
# `schema.sql` creates `sqlar_list_idx` and `Database.create` therefore
# hands back a database that is *already* covered -- against which the
# whole "before" half above would silently be measuring the "after". Drop
# it and let the section below create it, so the A/B keeps its meaning on
# either tree and the `CREATE INDEX` timing stays real.
sql.exec "DROP INDEX IF EXISTS sqlar_list_idx"
notes = Burl::Notes.new(sql)
attachments = Burl::Attachments.new(sql)

def rand_bytes(n) : Bytes
  Bytes.new(n) { Random.rand(256).to_u8 }
end

puts "Seeding #{NOTE_COUNT} notes and #{OTHER_ATTACH} unrelated attachments..."
root = notes.create(nil, "Bench root")
note_ids = [root.id]
(NOTE_COUNT - 1).times do |i|
  n = notes.create(note_ids[Random.rand(note_ids.size)], "Note #{i}", body: "Body text for note #{i}. " * 20)
  note_ids << n.id
end
filler = rand_bytes(50_000)
OTHER_ATTACH.times { |i| attachments.add_sqlar(note_ids[Random.rand(note_ids.size)], "other-#{i}.bin", filler) }

# --- notes that differ only in how MANY small attachments they carry ---
small = rand_bytes(1024)
by_count = {} of Int32 => Int64
[0, 1, 3, 10, 50].each do |count|
  id = notes.create(root.id, "#{count} attachments").id
  by_count[count] = id
  count.times { |i| attachments.add_sqlar(id, "a#{i}.bin", small) }
end

# --- notes that differ only in how BIG their one attachment is ---
SIZES = [0, 100_000, 500_000, 1_000_000, 2_000_000, 4_000_000, 16_000_000, 60_000_000]
by_size = {} of Int32 => Int64
SIZES.each do |sz|
  id = notes.create(root.id, "blob #{sz}").id
  by_size[sz] = id
  attachments.add_sqlar(id, "f.bin", rand_bytes(sz)) if sz > 0
end

# --- one note with all three storage tiers on it ---
mixed = notes.create(root.id, "Mixed tiers").id
attachments.add_sqlar(mixed, "small.bin", small)
file_id = sql.scalar(
  "INSERT INTO files (content_hash, name_hint, size_raw, size_stored, codec) " \
  "VALUES (:h, :n, :r, :s, 'stored') RETURNING id", "bench-hash", "chunked.bin", 30_000_000, 30_000_000).as(Int64)
chunk = rand_bytes(256_000)
(30_000_000 // 256_000).times { |seq| sql.exec "INSERT INTO file_chunks (file_id, seq, data) VALUES (:f, :s, :d)", file_id, seq, chunk }
sql.exec "INSERT INTO note_files (note_id, file_id, filename) VALUES (:n, :f, :name)", mixed, file_id, "chunked.bin"
attachments.add_shortcut(mixed, "/etc/hostname", "hostname")

# --- links, so the #56 comparison below is against loaded queries ---
linker_body = (0...30).map { |i| "See [[Note #{i}]]." }.join("\n")
linker = notes.create(root.id, "Linker", body: linker_body).id
notes.sync_links!(linker, linker_body)
referrer_body = "See [[Note 0]]."
30.times do |i|
  n = notes.create(root.id, "Referrer #{i}", body: referrer_body)
  notes.sync_links!(n.id, referrer_body)
end
linked_to = note_ids[1] # "Note 0", what all 30 referrers point at

db.save # checkpoint, so nothing below is measuring an unbounded WAL
puts "Seeded. #{(File.size(path) / 1e6).round(1)} MB on disk; " \
     "page_size=#{sql.scalar("PRAGMA page_size")} cache_size=#{sql.scalar("PRAGMA cache_size")} " \
     "(the second is why the curve below has a knee where it does)."
puts

puts "== Attachments#list by ATTACHMENT COUNT (all attachments 1 KiB) =="
puts "   This is the axis #65 assumed was the only one."
[0, 1, 3, 10, 50].each { |c| timed("#{c} attachments", 20_000) { attachments.list(by_count[c]) } }
timed("3 attachments, one per tier", 20_000) { attachments.list(mixed) }
puts

puts "== Attachments#list by EMBEDDED BLOB SIZE (one tier-1 attachment) =="
puts "   The premise under test: `#list` never selects `data`, so this"
puts "   should be flat. It is not -- `created_at` is declared after the"
puts "   blob, and reaching it walks the overflow chain."
SIZES.each do |sz|
  iters = sz >= 4_000_000 ? 100 : (sz >= 2_000_000 ? 500 : 20_000)
  timed(sz == 0 ? "no attachment" : "1 x #{(sz / 1e6).round(1)} MB embedded", iters) { attachments.list(by_size[sz]) }
end
puts

puts "== Within-row control: position, not size =="
puts "   Same 60 MB row. If big rows were simply slow to fetch, every"
puts "   column would cost the same. Only the one behind the blob does."
big = by_size[60_000_000]
timed("SELECT filename   (declared BEFORE data)", 20_000) { sql.scalar("SELECT filename FROM sqlar WHERE note_id = ?", big) }
timed("SELECT sz         (declared BEFORE data)", 20_000) { sql.scalar("SELECT sz FROM sqlar WHERE note_id = ?", big) }
timed("SELECT length(data) (blob size, from header)", 20_000) { sql.scalar("SELECT length(data) FROM sqlar WHERE note_id = ?", big) }
timed("SELECT created_at (declared AFTER data)", 100) { sql.scalar("SELECT created_at FROM sqlar WHERE note_id = ?", big) }
puts

puts "== Round-robin over every attached note, so no one blob owns the cache =="
puts "   The shape a real session has: several notes with files on them,"
puts "   the user moving between them."
rr = SIZES.reject(&.zero?).map { |sz| by_size[sz] }
before_rr = timed("mean over #{rr.size} notes, round-robin", 500) { rr.each { |id| attachments.list(id) } } / rr.size
puts "  (per list() call: #{before_rr.round(2)} us, #{(before_rr / FRAME_US * 100).round(3)}% of a frame)"
puts

puts "== For scale: the two queries #56 DID memoise, same database =="
timed("Notes#backlinks (30 referrers)", 5_000) { notes.backlinks(linked_to) }
timed("Notes#links_out (30 links)", 5_000) { notes.links_out(linker) }
puts

puts "== The fix: a covering index, so the row is never fetched =="
puts "   Purely additive DDL. The index duplicates filename/mime_type/"
puts "   sz/created_at and no blob, so the planner can answer the sqlar"
puts "   arm from the index alone and never walks the chain."
puts "  plan before: #{plan_of(sql, LIST_SQL, big).select(&.includes?("sqlar")).join(" | ")}"
start = Time.monotonic
sql.exec "CREATE INDEX sqlar_list_idx ON sqlar (note_id, filename, mime_type, sz, created_at)"
build_ms = (Time.monotonic - start).total_milliseconds
grown = File.size(path)
db.save
puts "  CREATE INDEX over #{sql.scalar("SELECT count(*) FROM sqlar")} sqlar rows: " \
     "#{build_ms.round(1)} ms once; file #{(grown / 1e6).round(2)} -> #{(File.size(path) / 1e6).round(2)} MB"
puts "  plan after:  #{plan_of(sql, LIST_SQL, big).select(&.includes?("sqlar")).join(" | ")}"
SIZES.each do |sz|
  timed(sz == 0 ? "no attachment, covered" : "1 x #{(sz / 1e6).round(1)} MB embedded, covered", 20_000) { attachments.list(by_size[sz]) }
end
after_rr = timed("mean over #{rr.size} notes, round-robin, covered", 500) { rr.each { |id| attachments.list(id) } } / rr.size
puts "  (per list() call: #{after_rr.round(2)} us -- #{(before_rr / after_rr).round(1)}x faster than uncovered)"
puts

puts "== What the index costs on the write side =="
puts "   One more index maintained per attachment insert. Priced against"
puts "   the insert it rides along with, which is what decides whether it"
puts "   is worth caring about."
writes = notes.create(root.id, "write target").id
mb = rand_bytes(1_000_000)
timed("add_sqlar 1 MB, index present", 20) { attachments.add_sqlar(writes, "w#{Random.rand(1_000_000_000)}.bin", mb) }
sql.exec "DROP INDEX sqlar_list_idx"
timed("add_sqlar 1 MB, index absent", 20) { attachments.add_sqlar(writes, "w#{Random.rand(1_000_000_000)}.bin", mb) }

db.close
File.delete(path)
["#{path}-wal", "#{path}-shm"].each { |p| File.delete(p) if File.exists?(p) }
