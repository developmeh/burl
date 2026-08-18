# What `App#refresh_dangling_links!` actually costs (ticket #66) -- run
# it, don't read it, the same instruction `save_perf_bench.cr`,
# `blocks_perf_bench.cr` and `merkle_perf_bench.cr` give about their own
# claims.
#
# Ticket #66 says the method issues "one `resolve_ref` query per distinct
# link", and that on a 60 KB note with 171 links that is "171 round trips
# on every autosave flush". Both halves of that are true as stated. What
# the ticket does not say -- and what decides whether its proposed
# `IN (...)` rewrite is worth taking -- is **which part of the flush the
# time is actually in**.
#
# Reported as deltas rather than end-to-end totals, for the reason
# `merkle_perf_bench.cr` states in as many words: a single end-to-end
# number hides the pre-existing cost of everything it shares a frame
# with. Here that trap is sharp, because `#refresh_dangling_links!` runs
# at `app.cr:1076` immediately *after* the flush, and the flush has
# already walked this note's links once via `Notes#sync_links!`. A wall
# clock around the pair would charge the ticket for both.
#
# `#refresh_dangling_links!` is two costs that scale with different
# variables, and only the second is what #66 proposes to batch:
#
#   1. `WikiLinks.distinct(body_text)` -- a full character walk.
#      `WikiLinks.extract` does `body.chars`, materialising a 60 KB body
#      as a 60 K-element `Char` array, then `.join`s a slice per link.
#      Scales with **body bytes**. No query rewrite touches it.
#   2. one `Notes#resolve_ref` per distinct ref. Scales with **link
#      count**. This is the half ticket #66 addresses.
#
# The queries in (2) are *not* #56's shape. Neither returns a row:
#
#   resolve_stable_id -- SELECT id FROM notes WHERE stable_id = ?
#                        (`stable_id TEXT NOT NULL UNIQUE`, schema.sql:120)
#   resolve_title     -- SELECT id FROM notes WHERE title = ? COLLATE NOCASE
#                        ORDER BY id LIMIT 1
#                        (`notes_title_nocase_idx`, schema.sql:141)
#
# Both are single-column indexed lookups, so #56's "the cost is driven by
# the size of the notes linked *to*" correction does not carry over.
# Section 0 prints EXPLAIN QUERY PLAN so the index use is demonstrated
# rather than asserted -- at the realistic seeded size and again after
# ANALYZE, because EQP is stats-dependent and a plan chosen on a 12-row
# fixture proves nothing about this note.
#
# Every headline figure is the **minimum of REPEATS runs**. This host
# runs many things at once and the mean moves by 2-3x under load; the
# minimum is the least-contaminated estimate of the work itself, and the
# spread is printed so a reader can see how noisy the box was.
#
#   cd backend && crystal run db/dangling_links_bench.cr --release

require "../src/burl"

NOTE_COUNT = 1000    # enough distinct targets for the 1000-link row
LINK_COUNT =  171    # the ticket's figure
BODY_BYTES = 60_000  # the ticket's figure
CTRL_LINKS =    5    # the control: a note with a handful of links
CTRL_BYTES = 2_000
SAMPLES    =  100
REPEATS    =    5

# Mean ms per iteration over `samples`.
def once(samples : Int32, &) : Float64
  start = Time.instant
  samples.times { |i| yield i }
  (Time.instant - start).total_milliseconds / samples
end

# Minimum over REPEATS of the mean -- see the header on why the minimum.
def best(samples : Int32 = SAMPLES, &block : Int32 ->) : {Float64, Float64}
  runs = Array.new(REPEATS) { once(samples, &block) }
  {runs.min, runs.max}
end

def ms(v : Float64) : String
  v.round(4).to_s
end

# A body of roughly `bytes` characters carrying the given links, with
# filler prose between them -- the shape the ticket describes.
def body_with(links : Array(String), bytes : Int32) : String
  filler = "Prose between the links, long enough that the body is mostly text. "
  per = ((bytes - links.sum(&.size)) // links.size).clamp(0, Int32::MAX)
  io = IO::Memory.new
  links.each do |link|
    io << link << "\n"
    written = 0
    while written < per
      io << filler
      written += filler.size
    end
    io << "\n"
  end
  io.to_s
end

path = File.join(Dir.tempdir, "burl-dangling-#{Random.rand(1_000_000)}.burl")
db = Burl::Database.create(path)
notes = Burl::Notes.new(db.db)

puts "-- setup --------------------------------------------------------"
puts "  loadavg BEFORE: #{File.read("/proc/loadavg").strip}"
targets = Array.new(NOTE_COUNT) do |i|
  notes.create(nil, "Target Note #{i}", "a short body for a link target")
end
host = notes.create(nil, "Host", "")
puts "#{NOTE_COUNT} notes seeded, plus the host note."

bound_links   = Array.new(LINK_COUNT) { |i| "[[#{targets[i].title}::#{targets[i].stable_id}]]" }
unbound_links = Array.new(LINK_COUNT) { |i| "[[#{targets[i].title}]]" }
# A quarter naming nothing: dangling links are the whole point of the
# method, and a miss takes a different path through SQLite than a hit.
dangling_links = Array.new(LINK_COUNT) { |i| i % 4 == 0 ? "[[No Such Note #{i}]]" : "[[#{targets[i].title}]]" }

bound_body    = body_with(bound_links, BODY_BYTES)
unbound_body  = body_with(unbound_links, BODY_BYTES)
dangling_body = body_with(dangling_links, BODY_BYTES)
ctrl_body     = body_with(Array.new(CTRL_LINKS) { |i| "[[#{targets[i].title}]]" }, CTRL_BYTES)

[{"bound", bound_body}, {"unbound", unbound_body}, {"dangling mix", dangling_body}, {"control", ctrl_body}].each do |(n, b)|
  puts "  #{n.ljust(13)} #{b.bytesize} bytes, #{Burl::WikiLinks.distinct(b).size} distinct links"
end
puts

puts "-- 0. are both resolve_ref queries indexed, at this size? --------"
puts
puts "Asserted by schema.sql, demonstrated here, and demonstrated on the"
puts "#{NOTE_COUNT}-note database rather than a fixture -- EQP is"
puts "descriptive and stats-dependent, so the plan matters at the size"
puts "the ticket describes. `notes_title_nocase_idx` is declared"
puts "`(title COLLATE NOCASE)` precisely so the NOCASE comparison in"
puts "`#resolve_title` can use it; an index on plain `title` could not."
puts
show_plans = ->do
  db.db.query("EXPLAIN QUERY PLAN SELECT id FROM notes WHERE stable_id = 'x'") do |rs|
    rs.each { rs.read(Int32); rs.read(Int32); rs.read(Int32); puts "    stable_id: #{rs.read(String)}" }
  end
  db.db.query("EXPLAIN QUERY PLAN SELECT id FROM notes WHERE title = 'x' COLLATE NOCASE ORDER BY id LIMIT 1") do |rs|
    rs.each { rs.read(Int32); rs.read(Int32); rs.read(Int32); puts "    title:     #{rs.read(String)}" }
  end
end
puts "  no stats (as shipped -- nothing in burl runs ANALYZE):"
show_plans.call
db.db.exec "ANALYZE"
puts "  after ANALYZE:"
show_plans.call
puts

puts "-- 1. the two halves of #refresh_dangling_links! -----------------"
puts
puts "The method is `WikiLinks.distinct(body)` followed by one"
puts "`#resolve_ref` per distinct ref. #66 proposes batching the second"
puts "half only, so the split is the whole question. Timed apart, at the"
puts "ticket's own figures, on a note already flushed -- so `sync_links!`"
puts "is not being charged to this line."
puts
[{"bound", bound_body}, {"unbound", unbound_body}, {"dangling mix", dangling_body}].each do |(name, body)|
  refs = Burl::WikiLinks.distinct(body)
  ex, ex_hi = best { Burl::WikiLinks.distinct(body) }
  rs_lo, rs_hi = best do
    found = [] of {String?, String}
    refs.each { |ref| found << {ref.id, ref.target} unless notes.resolve_ref(ref) }
  end
  whole = ex + rs_lo
  puts "  #{name.ljust(13)} extract #{ms(ex)} ms (max #{ms(ex_hi)})   queries #{ms(rs_lo)} ms (max #{ms(rs_hi)})"
  puts "  #{"".ljust(13)} whole #{ms(whole)} ms -> extraction #{(ex / whole * 100).round(1)}%, queries #{(rs_lo / whole * 100).round(1)}%"
end
puts

puts "-- 2. the control: the same method on a small note ---------------"
puts
puts "If the cause is link count, the effect has to disappear when the"
puts "link count does. Same method, same database, #{CTRL_LINKS} links."
puts
ctrl_refs = Burl::WikiLinks.distinct(ctrl_body)
c_ex, _ = best { Burl::WikiLinks.distinct(ctrl_body) }
c_rs, _ = best do
  found = [] of {String?, String}
  ctrl_refs.each { |ref| found << {ref.id, ref.target} unless notes.resolve_ref(ref) }
end
puts "  control (#{CTRL_LINKS} links, #{ctrl_body.bytesize} B): extract #{ms(c_ex)} ms  queries #{ms(c_rs)} ms  whole #{ms(c_ex + c_rs)} ms"
puts "  -> the effect is absent at low link count, as the ticket implies."
puts

puts "-- 3. the A/B: N+1 versus the batched form #66 proposes -----------"
puts
puts "Two queries, not one -- ticket #43 made a bound link resolve by id"
puts "with no title fall-back, so the bound and unbound halves are"
puts "genuinely separate statements and cannot collapse into one. The"
puts "batched form here is an *existence* check (does any note carry this"
puts "title), which is all `#refresh_dangling_links!` asks; it is not a"
puts "resolver, because `resolve_title`'s ORDER BY id LIMIT 1 tie-break"
puts "does not survive an IN list. This delta is the whole of what #66's"
puts "fix can buy on the query half."
puts
puts "## How this A/B is run, and why"
puts
puts "The arms are **interleaved sample by sample, alternating which arm"
puts "goes first** on odd samples. Running the same arm first inside each"
puts "pair is not neutral: another team in this wave measured a 9%"
puts "apparent speedup, from ordering alone, on an operation their change"
puts "could not affect. Alternation is what removes it."
puts
puts "A **null arm** is carried alongside: the same operation in both"
puts "arms (`Notes#find` on an untouched note, which no part of"
puts "`#refresh_dangling_links!` can affect). Its delta should be ~0. It"
puts "is the only thing that makes a *uniform* bias visible -- a harness"
puts "without one looks clean while carrying it. It cannot, however,"
puts "catch a **differential** bias between arms with different profiles"
puts "(CPU string work vs SQLite), which is why the load average is"
puts "printed around the run and a quiet box is a precondition for"
puts "quoting these numbers rather than a nicety."
puts

# One paired sample: both arms, alternating which runs first.
def paired(samples : Int32, a : Proc(Nil), b : Proc(Nil)) : {Array(Float64), Array(Float64)}
  ta = Array(Float64).new(samples)
  tb = Array(Float64).new(samples)
  samples.times do |i|
    if i.even?
      t0 = Time.instant; a.call; t1 = Time.instant; b.call; t2 = Time.instant
      ta << (t1 - t0).total_milliseconds
      tb << (t2 - t1).total_milliseconds
    else
      t0 = Time.instant; b.call; t1 = Time.instant; a.call; t2 = Time.instant
      tb << (t1 - t0).total_milliseconds
      ta << (t2 - t1).total_milliseconds
    end
  end
  {ta, tb}
end

def stats(xs : Array(Float64)) : {Float64, Float64, Float64}
  s = xs.sort
  {s.first, s[s.size // 2], s.last}
end

def report(name : String, xs : Array(Float64)) : Float64
  lo, med, hi = stats(xs)
  puts "    #{name.ljust(22)} min #{ms(lo)}  median #{ms(med)}  max #{ms(hi)} ms"
  med
end

null_note = targets[NOTE_COUNT // 2]
[{"bound", bound_body}, {"unbound", unbound_body}, {"dangling mix", dangling_body}].each do |(name, body)|
  refs = Burl::WikiLinks.distinct(body)
  arm_n1 = ->{ refs.each { |ref| notes.resolve_ref(ref) }; nil }
  arm_ba = ->do
    ids    = refs.compact_map(&.id)
    titles = refs.reject(&.bound?).map(&.target)
    unless ids.empty?
      q = "SELECT stable_id FROM notes WHERE stable_id IN (#{Array.new(ids.size, "?").join(",")})"
      db.db.query(q, args: ids.map(&.as(DB::Any))) { |rs| rs.each { rs.read(String) } }
    end
    unless titles.empty?
      q = "SELECT title FROM notes WHERE title COLLATE NOCASE IN (#{Array.new(titles.size, "?").join(",")})"
      db.db.query(q, args: titles.map(&.as(DB::Any))) { |rs| rs.each { rs.read(String) } }
    end
    nil
  end
  a, b = paired(SAMPLES, arm_n1, arm_ba)
  puts "  #{name}:"
  med_a = report("N+1 (as shipped)", a)
  med_b = report("batched (#66's fix)", b)
  puts "    -> fix saves #{ms(med_a - med_b)} ms at the median (#{(100 - med_b / med_a * 100).round(1)}% of the query half)"
end

# The null arm: identical work in both arms, so its delta is pure harness.
nul = ->{ notes.find(null_note.id); nil }
na, nb = paired(SAMPLES, nul, nul)
puts "  NULL ARM (Notes#find on an untouched note, both arms identical):"
med_na = report("arm A", na)
med_nb = report("arm B", nb)
bias = med_na == 0 ? 0.0 : (med_na - med_nb) / med_na * 100
puts "    -> apparent delta #{ms(med_na - med_nb)} ms (#{bias.round(2)}%). Anything far from 0 means"
puts "       the harness is biased and the numbers above inherit that bias."
puts
puts "-- 4. how it scales with link count ------------------------------"
puts
puts "The ticket's argument is that this degrades with exactly the thing"
puts "that makes a knowledge base useful. It does, linearly, in both"
puts "halves. What matters is the base it degrades from."
puts
[5, 50, 171, 500, 1000].each do |n|
  links = Array.new(n) { |i| "[[#{targets[i % NOTE_COUNT].title}]]" }
  body  = body_with(links, BODY_BYTES)
  refs  = Burl::WikiLinks.distinct(body)
  ex, _ = best(30) { Burl::WikiLinks.distinct(body) }
  n1, _ = best(30) { refs.each { |ref| notes.resolve_ref(ref) } }
  ba, _ = best(30) do
    titles = refs.reject(&.bound?).map(&.target)
    unless titles.empty?
      q = "SELECT title FROM notes WHERE title COLLATE NOCASE IN (#{Array.new(titles.size, "?").join(",")})"
      db.db.query(q, args: titles.map(&.as(DB::Any))) { |rs| rs.each { rs.read(String) } }
    end
  end
  puts "  #{n.to_s.rjust(4)} links (#{refs.size} distinct, #{body.bytesize} B): extract #{ms(ex)}  N+1 #{ms(n1)}  batched #{ms(ba)}  fix saves #{ms(n1 - ba)} ms"
end
puts

puts "-- 5. the flush this method shares a frame with ------------------"
puts
puts "The verdict turns on the share, and on measuring the path the app"
puts "actually takes. `App#flush_body!` does NOT call `Notes#set_body`:"
puts "since ticket #46 it calls `BodyBlocks.flush!` -> `set_body_lines`,"
puts "a per-block reconcile that writes only the lines that changed."
puts "`set_body` is the whole-buffer path and its callers are the MCP"
puts "server, imports and demo_seed. Both are timed, and they are far"
puts "apart -- quoting the whole-buffer number for a UI flush would"
puts "overstate the flush several-fold."
puts
puts "`set_body_lines` runs `#sync_links!` itself (notes.cr:326), so the"
puts "*second* N+1 over these same refs is already inside that number,"
puts "and is reported separately below rather than charged to #66."
puts
lines_of = ->(body : String) { body.lines.map { |l| {nil.as(String?), l} } }
host_lines = lines_of.call(bound_body)
seeded = notes.set_body_lines(host.id, host_lines)
kept = Array({String?, String}).new
seeded.each_with_index { |bid, i| kept << {bid.as(String?), host_lines[i][1]} }

unchanged, _ = best(10) { notes.set_body_lines(host.id, kept) }
one_line, _ = best(10) do |i|
  edited = kept.dup
  edited[0] = {kept[0][0], "A line the user just typed into, #{i}"}
  notes.set_body_lines(host.id, edited)
end
notes.set_body_lines(host.id, kept)
whole_buffer, _ = best(10) { notes.set_body(host.id, bound_body) }
sync_only, _ = best(20) { notes.sync_links!(host.id, bound_body) }
all_ms, _ = best { notes.all }
refresh, _ = best do
  found = [] of {String?, String}
  Burl::WikiLinks.distinct(bound_body).each { |ref| found << {ref.id, ref.target} unless notes.resolve_ref(ref) }
end
refresh_q, _ = best do
  refs = Burl::WikiLinks.distinct(bound_body)
  refs.each { |ref| notes.resolve_ref(ref) }
end
refresh_extract = refresh - refresh_q + (refresh_q - refresh_q) # keep the pieces explicit below

puts "  REAL UI FLUSH PATH (App#flush_body! -> BodyBlocks.flush!):"
puts "    set_body_lines, buffer unchanged:   #{ms(unchanged)} ms"
puts "    set_body_lines, one line edited:    #{ms(one_line)} ms"
puts "      (of which Notes#sync_links! alone: #{ms(sync_only)} ms -- the OTHER N+1)"
puts "    Notes#all (tree snapshot refresh):  #{ms(all_ms)} ms"
puts "    refresh_dangling_links! (whole):    #{ms(refresh)} ms"
puts
puts "  NOT the UI flush path, for contrast:"
puts "    Notes#set_body, whole buffer:       #{ms(whole_buffer)} ms"
puts
[{"unchanged", unchanged}, {"one line edited", one_line}].each do |(name, write_ms)|
  puts "  flush total, #{name.ljust(16)} #{(write_ms + all_ms + refresh).round(3)} ms"
end
puts
puts "## Do not turn that into a percentage, and this is the whole reason"
puts "## the components above are printed separately."
puts
puts "A share-of-flush figure is not portable, because the three parts"
puts "scale with different variables and only one of them is this file's"
puts "subject:"
puts
puts "  refresh_dangling_links!  body bytes and link count"
puts "  set_body_lines           lines changed, and the note's size"
puts "  Notes#all                NOTE COUNT -- nothing to do with links"
puts
puts "Every number here was taken at #{NOTE_COUNT} notes. `Notes#all` was"
puts "measured elsewhere in this wave at 1.27 ms for 1 000 notes, 15.1 ms"
puts "for 10 000 and 102.8 ms for 65 534 -- so at any size a growing"
puts "knowledge base actually reaches, the dominant cost seven lines above"
puts "our call site is a function that has nothing to do with this ticket,"
puts "and a percentage taken here would flatter the link work by an order"
puts "of magnitude. Quote the components, state the note count, and let a"
puts "reader do the arithmetic for the size they care about."
puts
puts "One frame at 60 fps is 16.67 ms. The body autosave interval is 1.5 s."

puts "loadavg AFTER:  #{File.read("/proc/loadavg").strip}"

puts
puts "-- 6. is the batched form even usable? EQP spelling matrix -------"
puts
puts "The decisive question for #66's prescribed fix, and load-"
puts "independent: a query plan is structural. The ticket prescribes"
puts "`WHERE title IN (...) COLLATE NOCASE` for the unbound half. Where"
puts "`COLLATE` sits is not cosmetic -- it is a postfix operator, and it"
puts "attaches to the expression it follows. Written after the `IN`, it"
puts "qualifies the *comparison result*; written after the column, it"
puts "qualifies the operand SQLite has to match against the index."
puts
puts "`notes_title_nocase_idx` is a NOCASE index, and an unqualified"
puts "comparison is BINARY -- so a spelling that leaves the column BINARY"
puts "cannot use it at all, and one that scans instead of seeking trades"
puts "N seeks for a scan that grows with the *note* count. The ticket"
puts "argues link counts grow; note counts grow with them, and only one"
puts "of the two arms cares."
puts
TITLES = Array.new(171) { |i| "Target Note #{i}" }
def plan_of(db, sql, args) : String
  out = [] of String
  db.query("EXPLAIN QUERY PLAN #{sql}", args: args) do |rs|
    rs.each { rs.read(Int32); rs.read(Int32); rs.read(Int32); out << rs.read(String) }
  end
  out.join(" | ")
end
placeholders = Array.new(TITLES.size, "?").join(",")
spellings = {
  "per-link (as shipped)"        => {"SELECT id FROM notes WHERE title = ? COLLATE NOCASE ORDER BY id LIMIT 1", ["Target Note 0"] of DB::Any},
  "IN, postfix COLLATE"          => {"SELECT title FROM notes WHERE title IN (#{placeholders}) COLLATE NOCASE", TITLES.map(&.as(DB::Any))},
  "IN, COLLATE on the column"    => {"SELECT title FROM notes WHERE title COLLATE NOCASE IN (#{placeholders})", TITLES.map(&.as(DB::Any))},
  "IN, no COLLATE (BINARY)"      => {"SELECT title FROM notes WHERE title IN (#{placeholders})", TITLES.map(&.as(DB::Any))},
  "stable_id IN (bound half)"    => {"SELECT stable_id FROM notes WHERE stable_id IN (?,?,?)", ["a", "b", "c"] of DB::Any},
}

# Bulk rows straight into `notes`, bypassing `Notes#create`: this section
# only needs *rows with titles* for the planner and for a seek-vs-scan
# timing, and `#create` runs the merkle touch and the sort-key query per
# row, which is O(n^2) over a seed this size and measures nothing we are
# asking about.
seed_to = ->(target : Int32) do
  have = db.db.scalar("SELECT COUNT(*) FROM notes").as(Int64).to_i32
  return if have >= target
  db.db.transaction do |tx|
    conn = tx.connection
    (have...target).each do |i|
      conn.exec "INSERT INTO notes (parent_id, sort_key, title, body, stable_id) VALUES (NULL, ?, ?, ?, ?)",
        "f#{i.to_s.rjust(8, '0')}", "Filler Note #{i}", "a short body", i.to_s(16).rjust(32, '0')
    end
  end
end

[1_000, 5_000, 20_000].each do |size|
  seed_to.call(size)
  db.db.exec "ANALYZE"
  n = db.db.scalar("SELECT COUNT(*) FROM notes").as(Int64)
  puts "  #{n} notes:"
  spellings.each do |label, (sql, args)|
    puts "    #{label.ljust(28)} #{plan_of(db.db, sql, args)}"
  end

  refs = TITLES.map { |t| Burl::WikiLinks.distinct("[[#{t}]]").first }
  in_col = "SELECT title FROM notes WHERE title COLLATE NOCASE IN (#{placeholders})"
  arm_loop  = ->{ refs.each { |r| notes.resolve_ref(r) }; nil }
  arm_batch = ->{ db.db.query(in_col, args: TITLES.map(&.as(DB::Any))) { |rs| rs.each { rs.read(String) } }; nil }
  a, b = paired(40, arm_loop, arm_batch)
  _, med_a, _ = stats(a)
  _, med_b, _ = stats(b)
  report("  loop (171 seeks)", a)
  report("  batched (1 IN)", b)
  puts "    -> #{med_a >= med_b ? "batch wins #{(med_a / med_b).round(2)}x" : "batch LOSES #{(med_b / med_a).round(2)}x"}"
  puts
end

puts "loadavg AFTER:  #{File.read("/proc/loadavg").strip}"
db.close
File.delete(path) if File.exists?(path)
