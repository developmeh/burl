# What one autosave flush *does*, counted rather than timed (ticket #68).
#
# The companion to `recompute_perf_bench.cr`, and the one to trust when
# the machine is busy. #68's claim is comparative -- that the
# `object_edges` rows are the dominant cost of a flush -- and a
# comparative claim between a CPU-bound step (SHA-256) and two
# lock-taking SQLite writes does not survive an oversubscribed host,
# because those classes do not degrade by the same factor. Counts do
# survive: statements, rows, parameter bytes and digest bytes are
# properties of the work, identical on an idle laptop and a box at load
# 43.
#
# It counts by **redefining** the three private steps of `#recompute!`
# with byte-identical bodies plus a counter. Redefinition rather than a
# wrapper because they are private and `#recompute!` calls them directly.
# If `merkle.cr` changes, this file has to change with it -- the copies
# are marked, and a drift check at the end re-derives the `objects` and
# `object_edges` row counts from the database itself, so a census that
# has fallen out of step with the real statements shows up as a
# mismatch rather than as a confident wrong number.
#
# Run it at several line widths, because the answer changes with them:
# an edge row is a fixed ~136 bytes of parameters (two 64-char hex hashes
# and an integer) while a leaf row carries the block's actual text, so
# which of the two moves more bytes depends entirely on how long a line
# is. A 44-character line and a 200-character line give opposite answers
# and only one of them resembles prose.
#
#   cd backend && crystal run db/recompute_census_bench.cr --release
#
# Takes an optional line width, default 44:
#
#   crystal run db/recompute_census_bench.cr --release -- 120

require "../src/burl"

LINES = 1000

class Burl::Merkle
  # note: census counters, not part of the shipped class.
  @@census = Hash(String, Int64).new(0_i64)

  def self.census : Hash(String, Int64)
    @@census
  end

  def self.census_reset : Nil
    @@census = Hash(String, Int64).new(0_i64)
  end

  def self.bytes_of(args : Array(DB::Any)) : Int64
    args.sum do |a|
      case a
      when String then a.bytesize.to_i64
      when Int64  then 8_i64
      else             8_i64
      end
    end
  end

  # --- copy of merkle.cr:248, plus two counters -----------------------
  def self.block_blob(block : Blocks::Block) : Blob
    text = serialize_block(block.stable_id, block.text, block.rich_spans)
    census["a.block_sha256_calls"] += 1
    census["a.block_sha256_bytes"] += text.bytesize
    Blob.new(digest(text), "block", text, [] of String)
  end

  # --- copy of merkle.cr:612, plus counters ---------------------------
  private def store_leaves(blobs : Array(Blob)) : Nil
    return if blobs.empty?
    blobs.each_slice(BATCH_ROWS) do |chunk|
      args = [] of DB::Any
      chunk.each { |blob| args << blob.hash << blob.kind << blob.text.bytesize.to_i64 << blob.text }
      result = @db.exec(
        "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES " +
        Array.new(chunk.size, "(?, ?, ?, ?)").join(", "), args: args)
      Burl::Merkle.census["b.leaf_statements"] += 1
      Burl::Merkle.census["b.leaf_rows_sent"] += chunk.size
      Burl::Merkle.census["b.leaf_rows_written"] += result.rows_affected
      Burl::Merkle.census["b.leaf_param_bytes"] += Burl::Merkle.bytes_of(args)
    end
  end

  # --- copy of merkle.cr:594, plus counters ---------------------------
  private def store_edges(blob : Blob) : Nil
    seq = 0
    blob.children.each_slice(BATCH_ROWS) do |chunk|
      args = [] of DB::Any
      chunk.each do |child|
        args << blob.hash << seq.to_i64 << child
        seq += 1
      end
      @db.exec(
        "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES " +
        Array.new(chunk.size, "(?, ?, ?)").join(", "), args: args)
      Burl::Merkle.census["c.edge_statements"] += 1
      Burl::Merkle.census["c.edge_rows_written"] += chunk.size
      Burl::Merkle.census["c.edge_param_bytes"] += Burl::Merkle.bytes_of(args)
    end
  end

  # --- copy of merkle.cr:583, plus counters ---------------------------
  private def store(blob : Blob) : String
    result = @db.exec(
      "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (:hash, :kind, :size, :body)",
      blob.hash, blob.kind, blob.text.bytesize, blob.text)
    Burl::Merkle.census["n.#{blob.kind}_object_statements"] += 1
    Burl::Merkle.census["n.#{blob.kind}_object_rows_written"] += result.rows_affected
    Burl::Merkle.census["n.#{blob.kind}_object_body_bytes"] += blob.text.bytesize
    store_edges(blob) if result.rows_affected > 0
    blob.hash
  end
end

width = (ARGV[0]?.try(&.to_i)) || 44

def line_text(index : Int32, revision : Int32, width : Int32) : String
  base = "Line #{index} revision #{revision} "
  (base * ((width // base.size) + 1))[0, width]
end

path = File.join(Dir.tempdir, "burl-recompute-census-#{Random.rand(1_000_000)}.burl")
db = Burl::Database.create(path)
sql = db.db
notes = Burl::Notes.new(sql)
blocks = Burl::Blocks.new(sql)

body = Array.new(LINES) { |i| line_text(i, 0, width) }.join("\n")
note = notes.create(nil, "Census note", body: body)
id = note.id

lines = Array.new(LINES) { |i| {nil.as(String?), line_text(i, 0, width)} }
ids = notes.set_body_lines(id, lines)
lines = Array.new(LINES) { |i| {ids[i].as(String?), line_text(i, 0, width)} }
notes.set_body_lines(id, lines)

objects_before = sql.scalar("SELECT count(*) FROM objects").as(Int64)
edges_before = sql.scalar("SELECT count(*) FROM object_edges").as(Int64)

# The measured flush: exactly one line of the thousand retyped. It must
# be genuinely new text -- a flush whose bytes did not change is one
# `#store`'s `rows_affected` guard makes free, and censusing that would
# count the guard rather than the work.
Burl::Merkle.census_reset
lines[LINES // 2] = {ids[LINES // 2].as(String?), line_text(LINES // 2, 7, width)}
notes.set_body_lines(id, lines)
census = Burl::Merkle.census

objects_after = sql.scalar("SELECT count(*) FROM objects").as(Int64)
edges_after = sql.scalar("SELECT count(*) FROM object_edges").as(Int64)

puts "ONE FLUSH of a #{LINES}-line note, one line retyped."
puts "Line width #{width} chars; body #{body.bytesize} bytes. Note is top-level,"
puts "so `touch!` ascends one level and then publishes the root."
puts
puts "Counts are properties of the work, not of the machine: identical"
puts "at any load, on any host."
puts
census.keys.sort.each do |k|
  printf "  %-34s %10d\n", k, census[k]
end
puts

printf "  %-34s %10d\n", "objects rows actually added", objects_after - objects_before
printf "  %-34s %10d\n", "object_edges rows actually added", edges_after - edges_before
puts
puts "-- drift check -------------------------------------------------"
puts
puts "If these disagree, the copies above have fallen out of step with"
puts "merkle.cr and every number in this file is suspect."
ok_edges = (edges_after - edges_before) == census["c.edge_rows_written"]
ok_objects = (objects_after - objects_before) ==
             (census["b.leaf_rows_written"] + census["n.note_object_rows_written"] +
              census["n.root_object_rows_written"])
puts "  edge rows   census vs database: #{ok_edges ? "agree" : "DISAGREE"}"
puts "  object rows census vs database: #{ok_objects ? "agree" : "DISAGREE"}"
puts
puts "-- what #68 turns on -------------------------------------------"
puts
leaf_b = census["b.leaf_param_bytes"]
edge_b = census["c.edge_param_bytes"]
note_b = census["n.note_object_body_bytes"]
sha_b = census["a.block_sha256_bytes"]
printf "  bytes SHA-256'd over every block   (a) %10d\n", sha_b
printf "  bytes sent as leaf parameters      (b) %10d\n", leaf_b
printf "  bytes sent as edge parameters      (c) %10d\n", edge_b
printf "  bytes of note-object body stored   (n) %10d\n", note_b
puts
printf "  edge bytes as a share of (a+b+c+n)     %9.1f%%\n",
  100.0 * edge_b / (sha_b + leaf_b + edge_b + note_b)
puts
puts "  Rows are the other half of the story and they point the other"
puts "  way: (b) sends every block text and writes almost none of them,"
puts "  because the blocks did not change and `OR IGNORE` suppresses"
puts "  them; (c) writes every row it sends, because the parent hash is"
puts "  new by construction whenever the guard at merkle.cr:590 lets it"
puts "  through. Read `leaf_rows_written` against `edge_rows_written`."
