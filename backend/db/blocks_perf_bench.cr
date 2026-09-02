# What blocks-as-truth costs (ADR-0016 part 3, ticket #40) -- run it,
# don't read it, the same instruction `save_perf_bench.cr` and
# `merkle_perf_bench.cr` give about their own claims.
#
# The number that matters is the **materialisation**: `notes.body` is now
# a `group_concat` of a note's blocks, rewritten by a trigger after every
# block write, and that is per-save work this codebase did *never* before
# #40. Three questions, in the order they bite:
#
#   1. **What does one edited line cost**, at several note sizes? This is
#      the steady state -- every autosave flush, on a note somebody has a
#      caret in -- and it is the one that has to stay cheap.
#   2. **What does a thousand-line note cost when everything changes?**
#      The triggers are FOR EACH ROW (SQLite has no statement-level
#      trigger), so N rows written is N whole-note concatenations unless
#      something stops them. `Blocks#deferring` is that something, and
#      this is where its factor is measured rather than claimed.
#   3. **What does `Notes#set_body`'s identity rule cost?** It preserves a
#      block where the line at that index is textually unchanged, so
#      typing inside a line touches one block and inserting a line at the
#      top touches every block below it. Both are timed, because the gap
#      between them is the argument for ticket #46's editor.
#
# Plus what all of it does to the object store, since a note object now
# names one block object per line.
#
#   cd backend && crystal run db/blocks_perf_bench.cr --release
#
# ## The counted half of this page is a gate now (#306)
#
# Nothing here fails. It is a program that prints numbers, no check runs
# it, and every figure quoted above came from a run somebody did once --
# which is the whole of ticket #306. What that ticket moved is only the
# *countable* claims: block rows written, identities kept, and objects
# and `object_edges` rows minted are asserted as exact integers in
# `backend/spec/counted_work_spec.cr`, where `just check` runs them. The
# numbers in section 3b are that spec's numbers, and one of them changed
# on the way -- see the note there about #295's "1 of 6".
#
# What stays here is the clock, and it stays because it answers a
# question no count can: is this fast enough for a person. A millisecond
# threshold was deliberately *not* added -- several `nix flake check`
# runs share this machine by design, and #233 is the scar about a check
# that passed and failed the identical tree under load.

require "../src/burl"

SIZES        = [10, 100, 1000]
LINE         = "A line of a note, with enough prose on it to be worth indexing."
EDIT_SAMPLES = 20

def timed(samples : Int32, &) : Float64
  start = Time.instant
  samples.times { |i| yield i }
  (Time.instant - start).total_milliseconds / samples
end

def body_of(lines : Int32) : String
  Array.new(lines) { |i| "#{i}. #{LINE}" }.join('\n')
end

path = File.join(Dir.tempdir, "burl-blocks-perf-#{Random.rand(1_000_000)}.burl")
db = Burl::Database.create(path)
notes = Burl::Notes.new(db.db)
blocks = notes.blocks

puts "-- 1. one line edited, by note size -----------------------------"
puts
puts "The steady state: an autosave flush while somebody is typing. Both"
puts "routes are timed -- `Blocks#set_text`, which is what the editor will"
puts "call once it holds block ids (#46), and `Notes#set_body`, which is"
puts "the transitional whole-buffer path and has to diff to find the line."
puts
puts "`bare` is the pre-#40 shape of `set_body` reproduced exactly -- the"
puts "raw UPDATE (which fires `notes_set_updated_at` and both `notes_fts_au`"
puts "passes) plus the link reconciliation, and no blocks and no hash. The"
puts "difference is what blocks-as-truth costs per flush."
puts
SIZES.each do |size|
  note = notes.create(nil, "Edit #{size}", body: body_of(size))
  lines = Burl::Blocks.split(notes.find(note.id).not_nil!.body)

  bare = timed(EDIT_SAMPLES) do |i|
    lines[size // 2] = "#{i}. edited the old way"
    body = Burl::Blocks.join(lines)
    db.db.exec "UPDATE notes SET body = :body WHERE id = :id", body, note.id
    notes.sync_links!(note.id, body)
  end
  # That went round the triggers, so put the blocks back before timing
  # anything that reads them.
  blocks.replace_all(note.id, Burl::Blocks.join(lines))

  # Re-read: `#replace_all` gives a changed line a new `stable_id`, which
  # is the identity rule doing exactly what it says, and a benchmark
  # holding the old one would be naming a block that is gone.
  middle = blocks.of(note.id)[size // 2]
  direct = timed(EDIT_SAMPLES) { |i| blocks.set_text(middle.stable_id, "#{i}. edited line") }

  lines = Burl::Blocks.split(notes.find(note.id).not_nil!.body)
  whole = timed(EDIT_SAMPLES) do |i|
    lines[size // 2] = "#{i}. edited through set_body"
    notes.set_body(note.id, Burl::Blocks.join(lines))
  end

  puts "  #{size.to_s.rjust(4)} lines: bare #{bare.round(2).to_s.rjust(6)} ms, " \
       "Blocks#set_text #{direct.round(2).to_s.rjust(6)} ms, " \
       "Notes#set_body #{whole.round(2).to_s.rjust(6)} ms"
end

puts
puts "-- 2. a thousand lines, all of them, with and without deferral --"
puts
puts "SQLite has no statement-level trigger, so a statement touching N"
puts "blocks materialises the note N times. `Blocks#deferring` suspends"
puts "that for one note and materialises once at the end; the resting"
puts "state of `blocks_deferred` is empty, so an edit from stock sqlite3"
puts "still materialises."
puts
big = notes.create(nil, "Thousand", body: body_of(1000))
big_blocks = blocks.of(big.id)

start = Time.instant
db.db.exec "UPDATE blocks SET text = text || ' x' WHERE note_id = :id", big.id
naive_ms = (Time.instant - start).total_milliseconds

start = Time.instant
blocks.deferring(big.id) do |conn|
  conn.exec "UPDATE blocks SET text = text || ' y' WHERE note_id = :id", big.id
end
deferred_ms = (Time.instant - start).total_milliseconds

puts "  1000 blocks rewritten in one statement:"
puts "    materialising per row:  #{naive_ms.round(1).to_s.rjust(8)} ms"
puts "    inside a deferral:      #{deferred_ms.round(1).to_s.rjust(8)} ms " \
     "(#{(naive_ms / deferred_ms).round(0)}x)"
# Both of those went round `Burl::Blocks` on purpose -- they are timing
# the *triggers*, not the API -- which means neither hashed. Put the tree
# back before section 5 asks whether it is true, or the answer measures
# this file rather than the code.
notes.merkle.rebuild!

puts
puts "-- 3. what Notes#set_body's identity rule costs ------------------"
puts
puts "Identity is kept where the line at an index is textually unchanged."
puts "Typing inside a line therefore touches one block; inserting a line"
puts "at the top shifts every index below it and touches all of them --"
puts "and re-mints their ids. That gap was the argument for #46."
puts
[100, 1000].each do |size|
  note = notes.create(nil, "Shift #{size}", body: body_of(size))
  lines = Burl::Blocks.split(notes.find(note.id).not_nil!.body)

  inside = timed(5) do |i|
    lines[size - 1] = "#{size - 1}. edited in place #{i}"
    notes.set_body(note.id, Burl::Blocks.join(lines))
  end

  shifting = timed(5) do |i|
    lines.unshift("inserted line #{i}")
    notes.set_body(note.id, Burl::Blocks.join(lines))
  end

  puts "  #{size.to_s.rjust(4)} lines: one line retyped #{inside.round(2).to_s.rjust(7)} ms, " \
       "one line inserted at the top #{shifting.round(2).to_s.rjust(7)} ms"
end

puts
puts "-- 3b. the same two edits through the editor's path (#46) --------"
puts
puts "`Notes#set_body_lines` is what `App#flush_body!` calls now: the"
puts "buffer arrives as {block id, text} per line, so nothing is inferred"
puts "and nothing is re-minted. Same two edits as section 3, on the same"
puts "note sizes, plus the count of rows each one actually writes -- which"
puts "is the number the ticket is about and the one that does not depend"
puts "on this machine."
puts
[100, 1000].each do |size|
  note = notes.create(nil, "Editor #{size}", body: body_of(size))
  # What the editor holds: one id per line, seeded from the blocks. Kept
  # in step by hand here exactly as `RaylibWidgets::TextEditor` keeps it
  # in step for real -- a split keeps the id on the upper half and the
  # lower half arrives as nil.
  buffer = notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text} }

  inside = timed(5) do |i|
    buffer[size - 1] = {buffer[size - 1][0], "#{size - 1}. edited in place #{i}"}
    ids = notes.set_body_lines(note.id, buffer)
    ids.each_with_index { |id, j| buffer[j] = {id.as(String?), buffer[j][1]} }
  end

  shifting = timed(5) do |i|
    buffer.unshift({nil.as(String?), "inserted line #{i}"})
    ids = notes.set_body_lines(note.id, buffer)
    ids.each_with_index { |id, j| buffer[j] = {id.as(String?), buffer[j][1]} }
  end

  # Rows of `blocks` written, counted rather than timed -- the number the
  # ticket is about, and the only one on this page that is a property of
  # the code rather than of this machine.
  #
  # Counted by comparing the whole table before and after, not with
  # `total_changes()`: that counter is cumulative over everything one call
  # touches, and a note rehash writes an `object_edges` row per block, so
  # it answers a different (and much larger) question than "how many
  # blocks did this edit rewrite".
  snapshot = -> { notes.blocks.of(note.id).map { |b| {b.id, b.stable_id, b.ordinal, b.text} } }
  # A row is "written" if it is not in the before-image byte for byte (so
  # an insert and an update each count once, not twice), plus one for
  # every rowid that stopped existing.
  touched = ->(before : typeof(snapshot.call), after : typeof(snapshot.call)) do
    (after - before).size + (before.map(&.[0]) - after.map(&.[0])).size
  end

  buffer = notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text} }
  buffer[size // 2] = {buffer[size // 2][0], "counted edit"}
  before_rows = snapshot.call
  notes.set_body_lines(note.id, buffer)
  editor_rows = touched.call(before_rows, snapshot.call)

  flat = Burl::Blocks.split(notes.find(note.id).not_nil!.body)
  flat[size // 2] = "counted edit, again"
  before_rows = snapshot.call
  notes.set_body(note.id, Burl::Blocks.join(flat))
  set_body_rows = touched.call(before_rows, snapshot.call)

  flat.unshift("counted insertion")
  before_rows = snapshot.call
  notes.set_body(note.id, Burl::Blocks.join(flat))
  set_body_shift_rows = touched.call(before_rows, snapshot.call)

  buffer = notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text} }
  buffer.unshift({nil.as(String?), "counted insertion, editor"})
  before_rows = snapshot.call
  notes.set_body_lines(note.id, buffer)
  editor_shift_rows = touched.call(before_rows, snapshot.call)

  puts "  #{size.to_s.rjust(4)} lines: one line retyped #{inside.round(2).to_s.rjust(7)} ms, " \
       "one line inserted at the top #{shifting.round(2).to_s.rjust(7)} ms"
  puts "             block rows written, one line retyped:  " \
       "set_body #{set_body_rows.to_s.rjust(5)}, set_body_lines #{editor_rows.to_s.rjust(5)}"
  puts "             block rows written, insert at the top: " \
       "set_body #{set_body_shift_rows.to_s.rjust(5)}, set_body_lines #{editor_shift_rows.to_s.rjust(5)}"
end

puts
puts "The wall-clock columns barely move, and that is worth reading rather"
puts "than glossing: what #46 removes is the *writes*, and what a flush"
puts "still pays for is per-note work neither path avoids -- the whole-note"
puts "`group_concat` materialisation, the `notes_fts` reindex behind it,"
puts "and a Merkle rehash that writes an `object_edges` row per block. On a"
puts "thousand-line note those are the whole of the 13 ms. The win here is"
puts "block *identity*, which is what the sync design needs, plus the"
puts "collapse from a thousand rewritten rows to one on the edit that used"
puts "to be worst."

puts
puts "-- 4. what it does to the object store ---------------------------"
puts
puts "A `burl-note-v2` object names one block object per line instead of"
puts "carrying the body. Block objects are tiny and dedupe hard across"
puts "revisions -- editing one line of a thousand-line note adds one, where"
puts "a v1 object added a fresh copy of the whole body -- but the note"
puts "object itself is now a list of hashes, which is bigger than the text"
puts "it replaced for any note whose lines are shorter than 64 characters."
puts
merkle = notes.merkle
total_size = db.db.scalar("SELECT COALESCE(SUM(size), 0) FROM objects").as(Int64)
by_kind = [] of {String, Int64, Int64}
db.db.query("SELECT kind, COUNT(*), COALESCE(SUM(size), 0) FROM objects GROUP BY kind ORDER BY kind") do |rs|
  rs.each { by_kind << {rs.read(String), rs.read(Int64), rs.read(Int64)} }
end
by_kind.each do |(kind, count, size)|
  puts "  #{kind.ljust(6)} #{count.to_s.rjust(7)} objects, #{(size / 1_000_000.0).round(2)} MB"
end
puts "  total  #{merkle.object_count.to_s.rjust(7)} objects, #{(total_size / 1_000_000.0).round(2)} MB"
puts
puts "  Merkle#garbage_bytes:       #{timed(10) { merkle.garbage_bytes }.round(2)} ms " \
     "(the reachable set is now notes *and* their blocks)"
puts "  Database#needs_compaction?: #{timed(10) { db.needs_compaction? }.round(2)} ms " \
     "(once per autosave tick)"

start = Time.instant
collected = merkle.gc!
gc_ms = (Time.instant - start).total_milliseconds
puts "  Merkle#gc!:                 #{gc_ms.round(1)} ms, #{collected} objects freed, " \
     "#{merkle.object_count} left live"

puts
puts "-- 5. the guard --------------------------------------------------"
puts
puts "body == blocks for every note: #{blocks.desynchronised.empty?}"
puts "the Merkle tree still describes the rows: #{merkle.consistent?}"
puts "blocks_deferred is empty at rest: " \
     "#{db.db.scalar("SELECT COUNT(*) FROM blocks_deferred").as(Int64).zero?}"

db.close
File.delete(path) if File.exists?(path)
