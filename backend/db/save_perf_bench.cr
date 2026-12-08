# ADR-0011's still-open perf question, answered by running it, not
# reading the code -- run this, don't just read it (same instruction
# polyglot_proof.py gives for the polyglot write rule itself).
#
# `Burl::Database#save` walks every note to rebuild the lean-tail ZIP
# (`backend/src/burl/database.cr`), so its cost as a function of *note*
# count is obvious by inspection. What was NOT measured before this
# session is what happens once a `.burl` file actually holds realistic
# attachment volume -- the tail itself doesn't include attachments (they
# stay recoverable via `sqlar`/the chunked-file tables directly, per the
# ADR's file-format section), but `save`'s WAL checkpoint has to flush
# every dirty page, attachment blobs included, and the file
# truncate+append happens against however large the database file has
# grown.
#
# Seeds a `.burl` with a mid-size personal knowledge base's worth of
# notes and attachments, then times `save` in the two shapes that
# actually matter for `ui/src/burl_ui/autosaver.cr`'s two-tier policy:
# the first save after a big bulk load, and a save after one small
# incremental edit -- the latter is what the "every 15-60s while the app
# is open" steady-state case looks like, not the former.
#
#   cd backend && crystal run db/save_perf_bench.cr --release

require "../src/burl"

NOTE_COUNT             =       500
SMALL_ATTACHMENT_COUNT =       200 # tier 1: sqlar, embedded whole-file blobs
SMALL_ATTACHMENT_BYTES =    50_000 # ~50 KB each -> ~10 MB total
LARGE_ATTACHMENT_COUNT =        10 # tier 2: files/file_chunks, chunked
LARGE_ATTACHMENT_BYTES = 3_000_000 # ~3 MB each -> ~30 MB total
CHUNK_SIZE             =   256_000

path = File.join(Dir.tempdir, "burl-save-perf-#{Random.rand(1_000_000)}.burl")
db = Burl::Database.create(path)
sql = db.db

puts "Seeding #{NOTE_COUNT} notes..."
notes = Burl::Notes.new(sql)
root = notes.create(nil, "Bench root")
note_ids = [root.id]
(NOTE_COUNT - 1).times do |i|
  parent = note_ids[Random.rand(note_ids.size)]
  n = notes.create(parent, "Note #{i}", body: "Body text for note #{i}. " * 20)
  note_ids << n.id
end

puts "Seeding #{SMALL_ATTACHMENT_COUNT} tier-1 (sqlar) attachments (~#{SMALL_ATTACHMENT_COUNT * SMALL_ATTACHMENT_BYTES / 1_000_000} MB)..."
random_bytes = Bytes.new(SMALL_ATTACHMENT_BYTES) { |i| (i % 256).to_u8 }
SMALL_ATTACHMENT_COUNT.times do |i|
  note_id = note_ids[Random.rand(note_ids.size)]
  filename = "attachment-#{i}.bin"
  sql.exec(
    "INSERT INTO sqlar (name, note_id, filename, sz, data) VALUES (:name, :note_id, :filename, :sz, :data)",
    "notes/#{note_id}/#{filename}", note_id, filename, random_bytes.size, random_bytes
  )
end

puts "Seeding #{LARGE_ATTACHMENT_COUNT} tier-2 (chunked) attachments (~#{LARGE_ATTACHMENT_COUNT * LARGE_ATTACHMENT_BYTES / 1_000_000} MB)..."
large_chunk = Bytes.new(CHUNK_SIZE) { |i| (i % 256).to_u8 }
chunks_per_file = LARGE_ATTACHMENT_BYTES // CHUNK_SIZE
LARGE_ATTACHMENT_COUNT.times do |i|
  file_id = sql.scalar(
    "INSERT INTO files (content_hash, name_hint, size_raw, size_stored, codec) " \
    "VALUES (:hash, :name, :raw, :stored, 'stored') RETURNING id",
    "hash-#{i}", "large-#{i}.bin", LARGE_ATTACHMENT_BYTES, LARGE_ATTACHMENT_BYTES
  ).as(Int64)
  chunks_per_file.times do |seq|
    sql.exec "INSERT INTO file_chunks (file_id, seq, data) VALUES (:file_id, :seq, :data)", file_id, seq, large_chunk
  end
  note_id = note_ids[Random.rand(note_ids.size)]
  sql.exec "INSERT INTO note_files (note_id, file_id, filename) VALUES (:note_id, :file_id, :name)", note_id, file_id, "large-#{i}.bin"
end

file_size_mb = File.size(path) / 1_000_000.0
puts "Seeded. File size before first save: #{file_size_mb.round(1)} MB"

start = Time.monotonic
db.save
first_save = Time.monotonic - start
puts "First save (after bulk load): #{first_save.total_milliseconds.round(1)} ms"
puts "File size after: #{(File.size(path) / 1_000_000.0).round(1)} MB"

# Steady-state case: one small edit, then save -- what the autosaver's
# tail-save debounce actually triggers on during normal use, not a bulk
# load.
notes.set_body(note_ids.sample, "An incremental edit for the steady-state timing.")
start = Time.monotonic
db.save
steady_state_save = Time.monotonic - start
puts "Steady-state save (one edit since last save): #{steady_state_save.total_milliseconds.round(1)} ms"

db.close
File.delete(path)
