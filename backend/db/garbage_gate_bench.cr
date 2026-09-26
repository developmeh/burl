# What `Database#needs_compaction?` costs as a notebook grows (#573).
#
#   cd backend && crystal run db/garbage_gate_bench.cr -- DIR [SIZES...]
#
# Seeds one notebook per size into DIR the way #569's
# `ui/spec/realdisplay/seed_large.cr` does (groups of 50 under one root
# each, 40 body lines, a wiki link per line), reusing a seed already in
# DIR. Then, for each, it times the gate and its two terms separately, and
# each of `Merkle#garbage_bytes`'s three subtractions on its own. Every
# line is labelled with the size and the table counts it was taken
# against, so a number cannot be read without what it is a number of.
require "../src/burl"

dir = ARGV[0]? || abort "usage: garbage_gate_bench.cr DIR [SIZES...]"
sizes = ARGV.size > 1 ? ARGV[1..].map(&.to_i) : [250, 500, 1000, 2000, 4000]
Dir.mkdir_p(dir)

def seed(path : String, count : Int32, lines : Int32 = 40) : Nil
  db = Burl::Database.create(path)
  notes = Burl::Notes.new(db.db)
  group = nil
  count.times do |i|
    group = notes.create(nil, "Group #{i // 50}").id if i % 50 == 0
    body = String.build do |io|
      lines.times do |line|
        io << "- line " << line << " of note " << i << ", [[Note " << (i * 7) % count << "]] and some prose to wrap\n"
      end
    end
    notes.create(group, "Note #{i}", body: body)
  end
  db.save
  db.close
end

# Median of `samples` runs, in ms.
def timed(samples : Int32, &) : Float64
  runs = Array(Float64).new(samples) do
    start = Time.instant
    yield
    (Time.instant - start).total_milliseconds
  end
  runs.sort[samples // 2]
end

cte = Burl::Merkle::REACHABLE_CTE
parts = {
  "objects total (no CTE)"   => "SELECT (SELECT COALESCE(SUM(size), 0) FROM objects), (SELECT COUNT(*) FROM objects), (SELECT COUNT(*) FROM object_edges)",
  "reachable count alone"    => "#{cte} SELECT COUNT(*) FROM reachable",
  "reachable JOIN objects"   => "#{cte} SELECT COALESCE(SUM(o.size), 0) FROM reachable r JOIN objects o ON o.hash = r.hash",
  "object_edges JOIN reach." => "#{cte} SELECT COUNT(*) FROM object_edges e JOIN reachable r ON e.parent_hash = r.hash",
}

sizes.each do |n|
  path = File.join(dir, "seed-#{n}.burl")
  unless File.exists?(path)
    t = Time.instant
    seed(path, n)
    puts "[n=#{n}] seeded #{path} in #{(Time.instant - t).total_seconds.round(1)} s"
  end
  db = Burl::Database.open(path)
  merkle = Burl::Notes.new(db.db).merkle
  c = db.db
  objects = c.scalar("SELECT COUNT(*) FROM objects").as(Int64)
  edges = c.scalar("SELECT COUNT(*) FROM object_edges").as(Int64)
  roots = c.scalar("SELECT COUNT(*) FROM merkle_roots").as(Int64)
  reach = c.scalar("#{cte} SELECT COUNT(*) FROM reachable").as(Int64)
  tag = "[n=#{n} file=#{(File.size(path) / 1_048_576.0).round(1)}MB objects=#{objects} edges=#{edges} roots=#{roots} reachable=#{reach}]"
  samples = n >= 2000 ? 3 : 5
  puts "#{tag} reclaimable_bytes      #{timed(samples) { db.reclaimable_bytes }.round(2)} ms"
  puts "#{tag} garbage_bytes          #{timed(samples) { merkle.garbage_bytes }.round(2)} ms  (= #{merkle.garbage_bytes} bytes)"
  puts "#{tag} needs_compaction?      #{timed(samples) { db.needs_compaction? }.round(2)} ms  (= #{db.needs_compaction?})"
  parts.each do |label, sql|
    ms = timed(samples) { c.query(sql) { |rs| rs.each { rs.column_count.times { rs.read } } } }
    puts "#{tag}   part: #{label.ljust(24)} #{ms.round(2)} ms"
  end
  # The autosave shape (#573): the gate asked, a note edited, the gate
  # asked again -- on a copy, so the seed stays what the other lines were
  # measured on. The first ask is whatever this tree does cold; the
  # second is what every later autosave pays.
  copy = File.join(dir, "work-#{n}.burl")
  File.copy(path, copy)
  wdb = Burl::Database.open(copy)
  wnotes = Burl::Notes.new(wdb.db)
  first = timed(1) { wdb.needs_compaction? }
  target = wdb.db.scalar("SELECT MAX(id) FROM notes").as(Int64)
  after_edit = Array(Float64).new(samples) do |i|
    wnotes.set_body(target, "edited #{i}")
    start = Time.instant
    wdb.needs_compaction?
    (Time.instant - start).total_milliseconds
  end.sort[samples // 2]
  exact = Burl::Merkle.new(wdb.db).garbage_bytes == wdb.garbage_bytes
  puts "#{tag} autosave shape: first ask #{first.round(2)} ms, ask after one edit #{after_edit.round(2)} ms (median of #{samples}), agrees with a fresh full walk: #{exact}"
  wdb.close
  File.delete(copy)

  if n == sizes.max
    puts "#{tag} EXPLAIN QUERY PLAN of garbage_bytes' query:"
    c.query_each("EXPLAIN QUERY PLAN #{cte} SELECT (SELECT COALESCE(SUM(size), 0) FROM objects) - (SELECT COALESCE(SUM(o.size), 0) FROM reachable r JOIN objects o ON o.hash = r.hash), (SELECT COUNT(*) FROM objects) - (SELECT COUNT(*) FROM reachable r JOIN objects o ON o.hash = r.hash), (SELECT COUNT(*) FROM object_edges) - (SELECT COUNT(*) FROM object_edges e JOIN reachable r ON e.parent_hash = r.hash)") do |rs|
      _id, parent, _notused, detail = rs.read(Int64, Int64, Int64, String)
      puts "    #{parent} #{detail}"
    end
  end
  db.close
end
