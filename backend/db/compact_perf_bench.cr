# Ticket #15's open question, answered by running it rather than by
# reasoning about it: what does reclaiming a removed attachment's space
# actually cost, and how much does it actually give back?
#
# `Database#compact!` is a full `VACUUM` plus the ordinary `#save`
# sequence. `VACUUM` rewrites every page of the database through a
# temporary file, so its cost is a function of the *surviving* content,
# not of the hole being closed -- which is the number that decides
# whether this can run inside a 60fps frame loop at all, and the reason
# `ui/src/burl_ui/app.cr` hangs it off the announced autosave write
# rather than off Ctrl+S.
#
# Two shapes, because they answer different questions:
#
#   1. A realistic `.burl` that just lost one large attachment -- the
#      ticket's actual case, and the one the trigger is tuned for.
#   2. The same database with nothing to reclaim -- what compaction
#      would cost if it ran unconditionally, i.e. what
#      `#needs_compaction?` is buying by refusing.
#
#   cd backend && crystal run db/compact_perf_bench.cr --release

require "../src/burl"

NOTE_COUNT             =        500
NOTE_BODY_REPEATS      =         20
SMALL_ATTACHMENT_COUNT =        200
SMALL_ATTACHMENT_BYTES =     50_000 # ~10 MB of sqlar blobs
BIG_ATTACHMENT_BYTES   = 40_000_000 # the one that gets removed

def mb(bytes)
  (bytes / 1_000_000.0).round(1)
end

path = File.join(Dir.tempdir, "burl-compact-perf-#{Random.rand(1_000_000)}.burl")
db = Burl::Database.create(path)
sql = db.db
notes = Burl::Notes.new(sql)
attachments = Burl::Attachments.new(sql)

puts "Seeding #{NOTE_COUNT} notes..."
root = notes.create(nil, "Bench root")
note_ids = [root.id]
(NOTE_COUNT - 1).times do |i|
  parent = note_ids[Random.rand(note_ids.size)]
  note_ids << notes.create(parent, "Note #{i}", body: "Body text for note #{i}. " * NOTE_BODY_REPEATS).id
end

# Real random bytes, not a pattern: `Attachments#add_sqlar` deflates
# what it is given and keeps the smaller of the two, so patterned
# filler would occupy a fraction of its nominal size and this whole
# bench would measure the compressor instead of the vacuum.
puts "Seeding #{SMALL_ATTACHMENT_COUNT} small attachments (~#{mb(SMALL_ATTACHMENT_COUNT.to_i64 * SMALL_ATTACHMENT_BYTES)} MB)..."
random = Random.new(1337)
SMALL_ATTACHMENT_COUNT.times do |i|
  attachments.add(note_ids[Random.rand(note_ids.size)], "small-#{i}.bin",
    random.random_bytes(SMALL_ATTACHMENT_BYTES))
end

db.save
baseline = File.size(path)
puts "Baseline (no big attachment yet): #{mb(baseline)} MB"

puts "Adding one #{mb(BIG_ATTACHMENT_BYTES)} MB attachment..."
big = attachments.add(note_ids.first, "big.bin", random.random_bytes(BIG_ATTACHMENT_BYTES))
db.save
with_big = File.size(path)
puts "With it: #{mb(with_big)} MB"

attachments.remove(big)
start = Time.monotonic
db.save
plain_save = Time.monotonic - start
after_remove = File.size(path)
puts ""
puts "-- after removing it, with a plain #save --"
puts "  save:      #{plain_save.total_milliseconds.round(1)} ms"
puts "  file:      #{mb(after_remove)} MB  (#{mb(after_remove - baseline)} MB of nothing)"
puts "  freelist:  #{mb(db.reclaimable_bytes)} MB reclaimable"
puts "  needs_compaction?: #{db.needs_compaction?}"

start = Time.monotonic
db.compact!
compaction = Time.monotonic - start
compacted = File.size(path)
puts ""
puts "-- then #compact! (VACUUM + save) --"
puts "  compact!:  #{compaction.total_milliseconds.round(1)} ms"
puts "  file:      #{mb(compacted)} MB  (#{mb(after_remove - compacted)} MB given back)"
puts "  freelist:  #{mb(db.reclaimable_bytes)} MB reclaimable"
puts "  needs_compaction?: #{db.needs_compaction?}"

# What the guard is worth: the same call on a database with nothing to
# reclaim still pays the whole rewrite.
start = Time.monotonic
db.compact!
wasted = Time.monotonic - start
puts ""
puts "-- #compact! again, with nothing to reclaim --"
puts "  compact!:  #{wasted.total_milliseconds.round(1)} ms for #{mb(File.size(path) - compacted)} MB"
puts "  (this is the cost #needs_compaction? refuses to pay on every autosave)"

db.close
File.delete(path)
