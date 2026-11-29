# ADR-0063's measurements, on the built code, against a .backup copy of a
# notebook (never a live one). Usage:
#   measure COPY.burl VACUUMED_OUT.burl
# Prints one line per number. Timings are a debug (non-release) build.
require "../../../backend/src/burl" # run from docs/adr/0063-delta-edges-sql, or point it at backend/src/burl

copy, vacuumed = ARGV[0], ARGV[1]
abort "refusing a path outside the scratchpad" unless copy.includes?("/scratchpad/") && vacuumed.includes?("/scratchpad/")
NOTE1357 = "01a1e7ae19bc78788f9daf161d2fb952"

def ms(span : Time::Span) : String
  "%.3f" % span.total_milliseconds
end

def rows(db : DB::Database) : {Int64, Int64}
  {db.scalar("SELECT count(*) FROM object_edges").as(Int64), db.scalar("SELECT count(*) FROM edge_copies").as(Int64)}
end

# Reads through Merkle#edges_of, the production resolver: p50 and max of
# 3,000 random lists, every version of note 1357, and the whole tree at the
# newest checkpoint.
def reads(label : String, db : Burl::Database, sample : Array(String), v1357 : Array(String), tree : Array(String)) : Nil
  m = db.merkle
  { {"random", sample}, {"note1357", v1357} }.each do |name, hashes|
    hashes.each { |h| m.edges_of(h) } # warm the page cache
    times = hashes.map { |h| Time.measure { m.edges_of(h) } }.sort
    puts "#{label} #{name}: n=#{hashes.size} p50=#{ms(times[times.size // 2])} ms max=#{ms(times.last)} ms"
  end
  tree.each { |h| m.edges_of(h) }
  puts "#{label} whole tree at newest checkpoint: #{tree.size} lists in #{ms(Time.measure { tree.each { |h| m.edges_of(h) } })} ms"
end

opened = uninitialized Burl::Database
puts "open (migrates v37 to v38, probes for lost edge_copies): #{ms(Time.measure { opened = Burl::Database.open(copy) })} ms"
db = opened
raw = db.db
puts "user_version #{raw.scalar("PRAGMA user_version")}; rows before #{rows(raw)}"

parents = raw.query_all("SELECT DISTINCT parent_hash FROM object_edges", as: Bytes).map(&.hexstring)
rng = Random.new(247)
sample = parents.sample(3000, rng)
v1357 = raw.query_all("SELECT lower(hex(hash)) FROM objects WHERE kind = 'note' AND substr(body, instr(body, ',32:') + 4, 32) = ? ORDER BY rowid",
  NOTE1357, as: String)
newest_cp = raw.query_one("SELECT lower(hex(hash)) FROM merkle_roots WHERE kind = 'checkpoint' ORDER BY created_at DESC LIMIT 1", as: String)
tree = raw.query_all(<<-SQL, newest_cp.hexbytes, as: Bytes).map(&.hexstring)
  WITH RECURSIVE t(h) AS (SELECT ? UNION SELECT e.child_hash FROM object_edges e JOIN t ON e.parent_hash = t.h)
  SELECT h FROM t WHERE h IN (SELECT parent_hash FROM object_edges)
  SQL
reads("full lists (control)", db, sample, v1357, tree)

# Re-encode history as the writer would have stored it: each note version,
# in the order the store holds them, a delta of the one before it of the
# same note, under writer rules 1-4 (the production store_delta! keeps 4).
started = Time.monotonic
last = {} of String => {Bytes, Array(Bytes), String, Int32} # ident => hash, list, tag, depth
deltas = 0
raw.using_connection do |conn|
  conn.exec "BEGIN IMMEDIATE"
  objects = conn.query_all("SELECT hash, kind, substr(body, 1, instr(body, ',')), substr(body, instr(body, ',32:') + 4, 32) FROM objects " \
                           "WHERE hash IN (SELECT parent_hash FROM object_edges) ORDER BY rowid", as: {Bytes, String, String, String})
  objects.each do |(hash, kind, tag, ident)|
    list = conn.query_all("SELECT child_hash FROM object_edges WHERE parent_hash = ? ORDER BY seq", hash, as: Bytes)
    next unless kind == "note"
    depth = 0
    if prev = last[ident]?
      base, base_list, base_tag, base_depth = prev
      if base_tag == tag && base_depth < Burl::EdgeLists::MAX_DEPTH
        conn.exec "DELETE FROM object_edges WHERE parent_hash = ?", hash
        if Burl::EdgeLists.store_delta!(conn, hash, list, base, base_list)
          deltas += 1
          depth = base_depth + 1
        else
          list.each_with_index { |c, i| conn.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)", hash, i.to_i64, c }
        end
      end
    end
    last[ident] = {hash, list, tag, depth}
  end
  conn.exec "COMMIT"
end
puts "re-encoded #{deltas} versions as deltas in #{ms(Time.monotonic - started)} ms; rows after #{rows(raw)}"

# Every sampled list still digests to its object's hash: the random sample,
# every version of note 1357 and the whole tree (all of them would run
# past the three-minute ceiling on this laptop).
checked = (sample + v1357 + tree).uniq
bad = checked.count { |h| !Burl::EdgeLists.digests_to_itself?(raw, h.hexbytes) }
puts "lists that do not digest to their hash: #{bad} of #{checked.size} checked"

raw.exec "VACUUM INTO '#{vacuumed}'"
DB.open("sqlite3:#{vacuumed}?mode=ro") do |v|
  oe = v.scalar("SELECT sum(pgsize) FROM dbstat WHERE name = 'object_edges'").as(Int64)
  ec = v.scalar("SELECT sum(pgsize) FROM dbstat WHERE name = 'edge_copies'").as(Int64)
  puts "packed bytes: object_edges #{oe}, edge_copies #{ec}, together #{oe + ec}"
end
reads("deltas", db, sample, v1357, tree)

# One line appended to note 1357 through the editing path.
notes = Burl::Notes.new(raw)
id = raw.scalar("SELECT id FROM notes WHERE stable_id = ?", NOTE1357).as(Int64)
body = raw.scalar("SELECT body FROM notes WHERE id = ?", id).as(String)
before = rows(raw)
objects_before = raw.scalar("SELECT count(*) FROM objects").as(Int64)
took = Time.measure { notes.set_body(id, body + "\nmeasured append, ADR-0063") }
after = rows(raw)
new_lists = raw.query_all("SELECT hash FROM objects WHERE rowid > (SELECT max(rowid) FROM objects) - ? AND hash IN (SELECT parent_hash FROM object_edges)",
  raw.scalar("SELECT count(*) FROM objects").as(Int64) - objects_before, as: Bytes)
full = new_lists.sum { |h| Burl::EdgeLists.resolve(raw, h).size }
puts "append to note 1357: #{after[0] - before[0]} object_edges + #{after[1] - before[1]} edge_copies rows written " \
     "for #{new_lists.size} new lists of #{full} entries in all, in #{ms(took)} ms"
db.close
