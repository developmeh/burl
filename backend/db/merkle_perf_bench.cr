# What the Merkle tree costs (ADR-0016 part 5, ticket #45) -- run it,
# don't read it, the same instruction `save_perf_bench.cr` and
# `polyglot_proof.py` give about their own claims.
#
# Three numbers matter, and every one of them is work this codebase did
# *never* before #45:
#
#   1. **Hashing on save is O(depth)** up the path from the changed note.
#      That is the claim ADR-0016 makes and the one nobody had measured.
#      Measured as a *delta*: the same mutation with and without the
#      hash, at several depths, because a single end-to-end number hides
#      the pre-existing cost of the UPDATE and its two triggers.
#   2. **`Database#needs_compaction?` is no longer two header PRAGMAs.**
#      It asks `Merkle#garbage_bytes` as well, and it is asked once per
#      autosave tick, so it needs a number rather than a shrug.
#   3. **What collection costs and what it gives back**, since that is
#      what decides whether the store's growth matters at all.
#
#   cd backend && crystal run db/merkle_perf_bench.cr --release
#
# ## What of this is gated, and what is not (#306)
#
# The O(depth) claim in (1) is countable and is asserted as one now:
# `backend/spec/counted_work_spec.cr` -> "the ascent" fixes the number of
# `objects` rows an edit at depth 1..4 mints, which is one note object
# per level plus one root. What is *not* countable, and stays here, is
# `#transactional`'s single commit -- worth 2 ms against 120 ms on a deep
# note and worth exactly zero rows, being a statement about fsyncs. So is
# every number in (2) and (3).
#
# No millisecond threshold was added, deliberately: several
# `nix flake check` runs share this machine by design, and #233 is the
# scar about a check that passed and failed the identical tree under
# load.

require "../src/burl"

NOTE_COUNT   = 500
BODY         = "Body text for this note. " * 20
DEPTHS       = [1, 4, 8, 16, 32]
EDIT_SAMPLES = 100

def timed(samples : Int32, &) : Float64
  start = Time.instant
  samples.times { |i| yield i }
  (Time.instant - start).total_milliseconds / samples
end

path = File.join(Dir.tempdir, "burl-merkle-perf-#{Random.rand(1_000_000)}.burl")
db = Burl::Database.create(path)
notes = Burl::Notes.new(db.db)
merkle = notes.merkle

puts "Seeding #{NOTE_COUNT} notes in a bushy tree..."
ids = [notes.create(nil, "Bench root", body: BODY).id]
(NOTE_COUNT - 1).times do |i|
  parent = ids[Random.rand(ids.size)]
  ids << notes.create(parent, "Note #{i}", body: BODY).id
end

puts "Building a deliberately deep spine, #{DEPTHS.max} levels..."
spine = [] of Int64
parent = nil.as(Int64?)
DEPTHS.max.times do |level|
  note = notes.create(parent, "Spine #{level}", body: BODY)
  spine << note.id
  parent = note.id
end

puts
puts "-- 1. hashing on save, by depth --------------------------------"
puts
puts "`set_body` end to end, against the same UPDATE plus `sync_links!`"
puts "with no hash on it. The difference is what #45 costs per edit."
puts
DEPTHS.each do |depth|
  note_id = spine[depth - 1]

  # The pre-#45 shape of `Notes#set_body`, reproduced exactly: the UPDATE
  # (which fires `notes_set_updated_at` and both `notes_fts_au` passes)
  # and the link reconciliation, and nothing else.
  bare = timed(EDIT_SAMPLES) do |i|
    body = "#{BODY}bare#{i}"
    db.db.exec "UPDATE notes SET body = :body WHERE id = :id", body, note_id
    notes.sync_links!(note_id, body)
  end
  hashed = timed(EDIT_SAMPLES) { |i| notes.set_body(note_id, "#{BODY}hashed#{i}") }

  puts "  depth #{depth.to_s.rjust(2)}: #{bare.round(2).to_s.rjust(6)} ms without, " \
       "#{hashed.round(2).to_s.rjust(6)} ms with, " \
       "+#{(hashed - bare).round(2)} ms for #{depth} level(s) of hashing"
end

puts
puts "-- 2. the compaction gate --------------------------------------"
puts
objects = merkle.object_count
garbage = merkle.garbage_bytes
puts "Store: #{objects} objects, #{(garbage / 1_000_000.0).round(2)} MB of them unreachable"
puts "  Merkle#garbage_bytes:       #{timed(20) { merkle.garbage_bytes }.round(2)} ms"
puts "  Database#reclaimable_bytes: #{timed(20) { db.reclaimable_bytes }.round(2)} ms  (two header PRAGMAs)"
puts "  Database#needs_compaction?: #{timed(20) { db.needs_compaction? }.round(2)} ms  (once per autosave tick)"

puts
puts "-- 3. collection ------------------------------------------------"
puts
puts "File before: #{(File.size(path) / 1_000_000.0).round(2)} MB " \
     "(the store lives in the WAL until something checkpoints)"
db.save
puts "File after a plain save: #{(File.size(path) / 1_000_000.0).round(2)} MB"

start = Time.instant
collected = merkle.gc!
gc_ms = (Time.instant - start).total_milliseconds
puts "Merkle#gc!: #{collected} objects in #{gc_ms.round(1)} ms " \
     "(#{(gc_ms * 1000 / collected).round(1)} us each, #{merkle.object_count} left live)"

start = Time.instant
db.compact!
compact_ms = (Time.instant - start).total_milliseconds
puts "Database#compact! afterwards (nothing left to collect, so VACUUM + save): " \
     "#{compact_ms.round(1)} ms"
puts "File after: #{(File.size(path) / 1_000_000.0).round(2)} MB"
# The two above are one operation in real use: `#compact!` collects and
# *then* vacuums, inside one lock. Timed apart only because a store can
# be collected once.
puts "So one real #compact! over this store: #{(gc_ms + compact_ms).round(1)} ms, " \
     "dominated by the collection"

# A full rehash from the rows: what a migration pays once, and what
# `#consistent?` pays every time a spec asks it. The honest upper bound on
# everything above.
start = Time.instant
merkle.compute
compute_ms = (Time.instant - start).total_milliseconds
puts
puts "Merkle#compute (rehash every note from the rows): #{compute_ms.round(1)} ms " \
     "for #{notes.count} notes"

db.close
File.delete(path)
