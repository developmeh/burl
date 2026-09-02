# What one autosave flush of a *large* note actually costs, and which of
# `Merkle#recompute!`'s four O(note-size) steps the wall clock is in
# (ticket #68) -- run it, don't read it, the same instruction
# `merkle_perf_bench.cr` and `save_perf_bench.cr` give about their own
# claims.
#
# #68 says a flush rewrites one `object_edges` row per block and that
# this is why per-block writes (#46) did not make a flush faster. The
# first half is true and the second does not follow, and the only way to
# tell those apart is to remove the edge writes and watch the flush not
# get faster. So this bench has two halves:
#
#   1. **Isolated timing** of each O(N) step against a seeded 1000-line
#      note: the block read, the SHA-256 of every block, the note-object
#      serialisation, `store_leaves`' batch, `store_edges`' batch, the
#      `group_concat` body materialisation and the `notes_fts` reindex.
#      Attribution, not proof -- a sum of parts can miss a cost that is
#      only there when the parts run together.
#   2. **Ablation**, which is the proof. Compile-time flags no-op one
#      step of `#recompute!` and the identical end-to-end workload runs
#      against a genuinely different binary. That is the A/B: baseline
#      tree vs one-step-removed tree, not the same tree measured twice.
#
#      The ablated builds write a deliberately inconsistent object store
#      (edges missing, or leaves missing). That is fine and it is the
#      point -- nothing reads it here, and an ablation that stayed
#      consistent would not have removed the cost.
#
#      **No ablation here is a candidate fix, and none of their numbers
#      is an available saving.** Every one of them is a ceiling: the most
#      any legal change to that step could possibly recover. `-Dablate_edges`
#      in particular deletes the reachability edges `#gc!` walks, so a
#      build shipping it collects live block objects out from under the
#      notes that name them. Read every ablated figure as "not more than
#      this", never as "this much is on the table".
#
#   cd backend
#   crystal run db/recompute_perf_bench.cr --release
#   crystal run db/recompute_perf_bench.cr --release -Dablate_edges
#   crystal run db/recompute_perf_bench.cr --release -Dablate_leaves
#   crystal run db/recompute_perf_bench.cr --release -Dablate_blocks
#
# ## The edge-per-block claim is a gate now (#306)
#
# "A flush rewrites one `object_edges` row per block" is an integer, and
# since #306 it is asserted as one:
# `backend/spec/counted_work_spec.cr` -> "objects minted" fixes the edge
# count for a one-line edit at three note sizes, and for a rename that
# touches no block at all. The half of this page that cannot be counted
# -- which of the four O(N) steps the wall clock is actually in, and the
# ablation that proves it -- is the half that keeps a clock, and it keeps
# it without a threshold: #233 is the scar about a load-sensitive check
# on a machine where several `nix flake check` runs share the store by
# design.
#
# `-Dablate_blocks` removes all four block-shaped costs at once by
# hashing every note as if it had no blocks. It is not a candidate fix --
# it computes wrong hashes -- it is the *ceiling*: no scheme that keeps
# blocks in the hash can save more than the gap between it and baseline.

require "../src/burl"

LINES      = 1000
LINE_WIDTH =   44
SAMPLES    =   40
WARMUP     =    5

# ------------------------------------------------------------ ablations
#
# Each reopens `Burl::Merkle` and replaces exactly one private step with
# a no-op. Redefinition, not a subclass: `#recompute!` calls these
# directly and a subclass would not be what `Burl::Notes` constructs.

{% if flag?(:ablate_edges) %}
  class Burl::Merkle
    private def store_edges(blob : Blob) : Nil
    end
  end
{% end %}

{% if flag?(:ablate_leaves) %}
  class Burl::Merkle
    private def store_leaves(blobs : Array(Blob)) : Nil
    end
  end
{% end %}

{% if flag?(:ablate_blocks) %}
  class Burl::Merkle
    private def blocks_of(note_id : Int64) : Array(Blocks::Block)
      [] of Blocks::Block
    end
  end
{% end %}

def label : String
  {% if flag?(:ablate_edges) %}
    "ABLATED: store_edges is a no-op"
  {% elsif flag?(:ablate_leaves) %}
    "ABLATED: store_leaves is a no-op"
  {% elsif flag?(:ablate_blocks) %}
    "ABLATED: notes hash as if they had no blocks (the ceiling)"
  {% else %}
    "BASELINE: unmodified #recompute!"
  {% end %}
end

def timed(samples : Int32, &) : Float64
  start = Time.instant
  samples.times { |i| yield i }
  (Time.instant - start).total_milliseconds / samples
end

def line_text(index : Int32, revision : Int32) : String
  base = "Line #{index} revision #{revision} "
  (base * ((LINE_WIDTH // base.size) + 1))[0, LINE_WIDTH]
end

path = File.join(Dir.tempdir, "burl-recompute-perf-#{Random.rand(1_000_000)}.burl")
db = Burl::Database.create(path)
sql = db.db
notes = Burl::Notes.new(sql)
blocks = Burl::Blocks.new(sql)
merkle = notes.merkle

puts "#{label}"
puts "#{LINES}-line note, one line retyped, #{SAMPLES} samples per figure."
puts

body = Array.new(LINES) { |i| line_text(i, 0) }.join("\n")
note = notes.create(nil, "Bench note", body: body)
id = note.id
puts "Seeded note #{id}: #{blocks.count(id)} blocks, #{body.bytesize} bytes of body."
puts

# ------------------------------------------------ 1. end to end, the ask
#
# The workload #68 measured: one line of a 1000-line note retyped. Each
# sample writes genuinely different text, because a flush whose bytes did
# not change is a flush `#store`'s `rows_affected` guard makes free, and
# averaging those in would measure the guard rather than the work.

puts "-- 1. one line retyped, end to end -----------------------------"
puts

lines = Array.new(LINES) { |i| {nil.as(String?), line_text(i, 0)} }
ids = notes.set_body_lines(id, lines)
lines = Array.new(LINES) { |i| {ids[i].as(String?), line_text(i, 0)} }

WARMUP.times { |r| lines[LINES // 2] = {ids[LINES // 2].as(String?), line_text(LINES // 2, 900 + r)}; notes.set_body_lines(id, lines) }

set_body_lines_ms = timed(SAMPLES) do |r|
  lines[LINES // 2] = {ids[LINES // 2].as(String?), line_text(LINES // 2, r)}
  notes.set_body_lines(id, lines)
end
printf "  set_body_lines (the editor's path, #46)  %8.2f ms\n", set_body_lines_ms

whole = Array.new(LINES) { |i| line_text(i, 0) }
set_body_ms = timed(SAMPLES) do |r|
  whole[LINES // 2] = line_text(LINES // 2, 1000 + r)
  notes.set_body(id, whole.join("\n"))
end
printf "  set_body (whole-body callers)            %8.2f ms\n", set_body_ms

# `touch!` alone: the Merkle half of the flush, with the block write and
# `sync_links!` left out. The difference against `set_body_lines` is
# everything that is *not* the hash.
touch_ms = timed(SAMPLES) { merkle.touch!(id) }
printf "  merkle.touch! alone (no-op rehash)       %8.2f ms\n", touch_ms
puts
puts "  NB `touch!` on unchanged rows re-derives the same hash, so the"
puts "  object store sees `rows_affected == 0` and the edge writes are"
puts "  skipped. It is the cost of *deciding* nothing changed."
puts

# --------------------------------------------- 2. the steps in isolation

puts "-- 2. #recompute!'s O(N) steps, timed in isolation --------------"
puts

read_ms = timed(SAMPLES) { blocks.of(id) }
printf "  (a1) blocks_of: read %4d block rows      %8.2f ms\n", LINES, read_ms

hash_ms = timed(SAMPLES) { blocks.of(id).map { |b| Burl::Merkle.block_blob(b) } }
printf "  (a2) + serialize and SHA-256 each        %8.2f ms\n", hash_ms
printf "       => hashing alone (a2 - a1)          %8.2f ms\n", hash_ms - read_ms

blobs = blocks.of(id).map { |b| Burl::Merkle.block_blob(b) }
hashes = blobs.map(&.hash)

note_text_ms = timed(SAMPLES) do
  io = String.build do |s|
    hashes.each { |h| s << h.bytesize << ':' << h << ',' }
  end
  Burl::Merkle.digest(io)
end
printf "  (n)  build the note object over %4d\n", LINES
printf "       block hashes and SHA-256 it         %8.2f ms\n", note_text_ms

# `store_leaves` and `store_edges` are private, so these replicate their
# statements exactly rather than calling them: same `BATCH_ROWS = 200`
# chunking, same column list, same `OR IGNORE` on the leaves and none on
# the edges. Against a scratch database, so the seeded one is not grown
# by the measurement.
# `store_leaves` and `store_edges` are private, so these replicate their
# statements exactly rather than calling them: same `BATCH_ROWS = 200`
# chunking, same column list, same `OR IGNORE` on the leaves and none on
# the edges.
#
# **Each sample runs inside one transaction**, and that is not a detail.
# `#recompute!` runs under `#touch!`'s `transactional`, so its statements
# share a single commit; a first draft of this bench issued them bare and
# every `exec` became its own WAL commit and its own fsync. It reported
# `store_leaves` at 24.50 ms, several times what it costs here -- a
# per-fsync cost measured as if it were per-row work, which is the exact
# mistake `#touch!`'s own comment says cost 123 ms at depth 32.
# Re-run it if you doubt the shape; the ratio is the point, not the
# absolute, and this host was running eighteen agents at the time.
#
# Against a scratch database, so the seeded one is not grown by the
# measurement. The parent objects are created up front because
# `object_edges.parent_hash REFERENCES objects(hash)` and `foreign_keys=1`
# is set on every connection -- `child_hash` has no such reference, which
# is why block objects can be named by an edge without existing.
scratch_path = File.join(Dir.tempdir, "burl-recompute-scratch-#{Random.rand(1_000_000)}.burl")
scratch = Burl::Database.create(scratch_path)
sdb = scratch.db

BATCH = 200

sdb.transaction do |tx|
  conn = tx.connection
  (SAMPLES + WARMUP).times do |r|
    conn.exec("INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'note', 0, '')", "parent-#{r}")
  end
end

leaves_ms = timed(SAMPLES) do |r|
  sdb.transaction do |tx|
    conn = tx.connection
    blobs.each_slice(BATCH) do |chunk|
      args = [] of DB::Any
      chunk.each { |b| args << "#{r}-#{b.hash}" << b.kind << b.text.bytesize.to_i64 << b.text }
      conn.exec("INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES " +
                Array.new(chunk.size, "(?, ?, ?, ?)").join(", "), args: args)
    end
  end
end
printf "  (b)  store_leaves: %4d block texts\n", LINES
printf "       as INSERT OR IGNORE params          %8.2f ms\n", leaves_ms

edges_ms = timed(SAMPLES) do |r|
  sdb.transaction do |tx|
    conn = tx.connection
    seq = 0
    hashes.each_slice(BATCH) do |chunk|
      args = [] of DB::Any
      chunk.each { |h| args << "parent-#{r}" << seq.to_i64 << h; seq += 1 }
      conn.exec("INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES " +
                Array.new(chunk.size, "(?, ?, ?)").join(", "), args: args)
    end
  end
end
printf "  (c)  store_edges: %4d edge rows          %8.2f ms   <-- what #68 blames\n", LINES, edges_ms

# (d) and (e) are triggers, so they are timed by the statement that fires
# them. `materialise!` runs exactly the `UPDATE notes SET body =
# group_concat(...)` the three `blocks_materialise_*` triggers run, and
# that UPDATE fires `notes_fts_au` behind it -- so this figure is (d)+(e)
# together and the ablation below is what splits them.
mat_ms = timed(SAMPLES) { blocks.materialise!(id) }
printf "  (d+e) group_concat body rebuild plus\n"
printf "        the notes_fts reindex behind it    %8.2f ms\n", mat_ms

concat_ms = timed(SAMPLES) do
  sql.scalar("SELECT COALESCE(group_concat(b.text, char(10)), '') FROM " \
             "(SELECT text FROM blocks WHERE note_id = ? ORDER BY ordinal) b", id)
end
printf "  (d)  the group_concat SELECT alone       %8.2f ms\n", concat_ms
printf "       => notes_fts reindex ((d+e) - (d))  %8.2f ms\n", mat_ms - concat_ms
puts

# ---------------------------------------------------------- 3. the sums

puts "-- 3. attribution ----------------------------------------------"
puts
parts = {
  "(a) read + SHA-256 every block" => hash_ms,
  "(b) store_leaves"               => leaves_ms,
  "(c) store_edges"                => edges_ms,
  "(d) group_concat body rebuild"  => concat_ms,
  "(e) notes_fts reindex"          => mat_ms - concat_ms,
  "(n) note object + digest"       => note_text_ms,
}
total = parts.values.sum
parts.each do |name, ms|
  printf "  %-34s %8.2f ms  %5.1f%% of the parts\n", name, ms, 100.0 * ms / total
end
printf "  %-34s %8.2f ms\n", "sum of the parts", total
printf "  %-34s %8.2f ms\n", "set_body_lines, end to end", set_body_lines_ms
puts
puts "  A flush runs (d) and (e) once per changed block write and again"
puts "  behind `sync_links!`, so the end-to-end figure is not required to"
puts "  equal the sum -- see #67 for the reindex running twice."
puts

sql.close rescue nil
puts "Ablation flags: -Dablate_edges, -Dablate_leaves, -Dablate_blocks."
puts "Compare line 1's `set_body_lines` figure across those builds. If"
puts "removing a step does not move it, that step was not the cost."

# ------------------------------------------------ 4. the three phases
#
# `#recompute!`'s four O(N) costs are only inside phase 3, and a split
# that stops there attributes the whole flush to a method that does not
# contain it. `Notes#set_body_lines` is:
#
#   @blocks.reconcile(id, lines)   # 1: N block rows, the materialise
#                                  #    and notes_fts triggers behind
#                                  #    them, and -- see below -- a
#                                  #    `Merkle#touch!` of its own
#   sync_links!(id, joined)        # 2: WikiLinks.distinct over the whole
#                                  #    body, then one resolve per link
#   @merkle.touch!(id)             # 3: the rehash we have been splitting
#
# **Phases 1 and 3 both rehash.** `Blocks#reconcile` ends in
# `@merkle.touch!` (`blocks.cr:528`) and `#set_body_lines` calls it again
# (`notes.cr:327`), so one flush runs `#recompute!` twice over. The
# census bench counts it directly: 2000 SHA-256 calls for 1000 blocks,
# ten `store_leaves` statements, two note-object inserts. The second pass
# re-reads and re-hashes every block and re-sends every block text, and
# only the *edge* writes are skipped -- `#store`'s `rows_affected` guard
# catches the second note object, because by then nothing has changed.
#
# `sync_links!` is private, so phase 2 is timed as `WikiLinks.distinct`,
# which is the O(body) walk inside it. The bench note contains no
# wikilinks at all, so `resolve_ref` runs zero times and this is phase 2
# entire -- and the walk still happens in full, which is the point.
puts
puts "-- 4. the three phases of one set_body_lines -------------------"
puts

joined = Burl::Blocks.join(lines.map(&.[1]))

phase1_ms = timed(SAMPLES) do |r|
  lines[LINES // 2] = {ids[LINES // 2].as(String?), line_text(LINES // 2, 2000 + r)}
  blocks.reconcile(id, lines)
end
printf "  (1) blocks.reconcile  (rows + triggers\n"
printf "      + a Merkle touch! of its own)        %8.2f ms\n", phase1_ms

phase2_ms = timed(SAMPLES) { Burl::WikiLinks.distinct(joined) }
printf "  (2) WikiLinks.distinct over the body     %8.2f ms\n", phase2_ms

phase3_ms = timed(SAMPLES) { merkle.touch!(id) }
printf "  (3) merkle.touch! (the second rehash)    %8.2f ms\n", phase3_ms

printf "      sum of the three phases              %8.2f ms\n", phase1_ms + phase2_ms + phase3_ms
printf "      set_body_lines end to end            %8.2f ms\n", set_body_lines_ms
puts
puts "  A sum that misses the whole badly means the split is not to be"
puts "  trusted, whatever the load was."
