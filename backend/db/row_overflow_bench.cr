# What it costs to read the columns declared *after* `notes.body`
# (ticket #68, and the shared overflow-chain question behind #65).
#
# SQLite stores a row's columns in declaration order, and a row too big
# for one page spills into a **singly linked** overflow chain with no
# seek. Reaching column K means walking every page before it. `notes`
# declares:
#
#   id, parent_id, sort_key, title, body, icon, created_at, updated_at,
#   format, rich_spans, stable_id
#
# and `Merkle::ROW_COLUMNS` (`merkle.cr:623`) asks for
# `id, parent_id, stable_id, sort_key, title, format, icon, rich_spans`
# -- four of which (`icon`, `format`, `rich_spans`, and `stable_id`,
# which is the table's *last* column) sit after `body`. It never asks for
# `body` itself. So `#note_row` (`merkle.cr:627`) walks a payload it does
# not want, once per `#recompute!`, and `#touch!` ascends, so every
# ancestor pays too.
#
# **The control has to hold column count fixed as well as position.** A
# first draft of this bench compared four pre-body columns against the
# eight of `ROW_COLUMNS`, which conflates two variables -- eight columns
# cost more to decode than four however they are laid out, so a positive
# reading would not have isolated the chain walk. The control here is
# **one column against one column**, differing only in where it sits:
#
#   SELECT sort_key  FROM notes WHERE id = ?   -- column 3, before body
#   SELECT stable_id FROM notes WHERE id = ?   -- column 11, after body
#
# Same row, same index seek, same decode work, one variable. The real
# `ROW_COLUMNS` select is timed **separately**: the pair establishes the
# mechanism, `ROW_COLUMNS` establishes what it costs burl. They are not
# merged, and a number from the second means nothing without the first.
#
# Block count is held constant and only line length varies, so N is not
# the axis. The shape to look for is the pre-body column staying flat as
# the body grows while the post-body one climbs -- that is the mechanism
# confirmed regardless of absolutes, which is what makes it robust to
# whatever else the machine is doing.
#
#   cd backend && crystal run db/row_overflow_bench.cr --release
#
# Takes body sizes in bytes as arguments, to bracket a knee:
#
#   crystal run db/row_overflow_bench.cr --release -- 200000 400000 600000

require "../src/burl"

BLOCKS  =   20
SAMPLES = 3000
SIZES   = (ARGV.empty? ? [1_000, 45_000, 200_000, 1_000_000] : ARGV.map(&.to_i))

ROW_COLS = "id, parent_id, stable_id, sort_key, title, format, icon, rich_spans"

def timed(samples : Int32, &) : Float64
  start = Time.instant
  samples.times { yield }
  (Time.instant - start).total_milliseconds / samples
end

path = File.join(Dir.tempdir, "burl-overflow-#{Random.rand(1_000_000)}.burl")
db = Burl::Database.create(path)
sql = db.db
notes = Burl::Notes.new(sql)

puts "Reading past `notes.body` to reach the columns after it."
puts "#{BLOCKS} blocks per note throughout -- only line length varies, so"
puts "block count is not the axis. #{SAMPLES} samples per figure."
puts
puts "-- the control: one column, varying only in position ------------"
puts
printf "  %10s  %12s  %12s  %11s  %7s\n",
  "body bytes", "sort_key(3)", "stable_id(11)", "difference", "ratio"
puts "  " + "-" * 60

ids = [] of {Int64, Int64}
SIZES.each do |target|
  width = target // BLOCKS
  body = Array.new(BLOCKS) { |i| ("line #{i} " * (width // 8 + 1))[0, width] }.join("\n")
  note = notes.create(nil, "Overflow #{target}", body: body)
  actual = sql.scalar("SELECT length(body) FROM notes WHERE id = ?", note.id).as(Int64)
  ids << {note.id, actual}

  # Warm the page cache for this row on both shapes, so the figures are
  # about the chain walk and not about first touch.
  300.times do
    sql.query_one?("SELECT sort_key FROM notes WHERE id = ?", note.id) { |rs| rs.read(String) }
    sql.query_one?("SELECT stable_id FROM notes WHERE id = ?", note.id) { |rs| rs.read(String) }
  end

  pre = timed(SAMPLES) do
    sql.query_one?("SELECT sort_key FROM notes WHERE id = ?", note.id) { |rs| rs.read(String) }
  end
  post = timed(SAMPLES) do
    sql.query_one?("SELECT stable_id FROM notes WHERE id = ?", note.id) { |rs| rs.read(String) }
  end

  printf "  %10d  %9.1f us  %9.1f us  %8.1f us  %6.2fx\n",
    actual, pre * 1000, post * 1000, (post - pre) * 1000, post / pre
end

puts
puts "-- what it costs burl: the real ROW_COLUMNS select --------------"
puts
puts "  Only meaningful if the pair above shows the mechanism. Eight"
puts "  columns, four of them after `body`, exactly as `#note_row` asks."
puts
printf "  %10s  %12s\n", "body bytes", "ROW_COLUMNS"
puts "  " + "-" * 26
ids.each do |(id, actual)|
  300.times { sql.query_one?("SELECT #{ROW_COLS} FROM notes WHERE id = ?", id) { |rs| rs.read(Int64) } }
  full = timed(SAMPLES) do
    sql.query_one?("SELECT #{ROW_COLS} FROM notes WHERE id = ?", id) do |rs|
      rs.read(Int64); rs.read(Int64?); rs.read(String); rs.read(String)
      rs.read(String); rs.read(String); rs.read(String?); rs.read(String?)
    end
  end
  printf "  %10d  %9.1f us\n", actual, full * 1000
end

puts
puts "Sizes here are the ones burl notes actually reach -- a 1 MB note is"
puts "already far past anything the editor is pleasant on. Nothing was"
puts "inflated to make the effect look larger. #65 measured 4096x on a"
puts "60 MB `sqlar` row; the question this answers is whether the same"
puts "mechanism is worth anything at burl's note sizes."
