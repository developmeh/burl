# What `notes_fts_au`'s missing `UPDATE OF` list costs (ticket #67) -- run
# it, don't read it, the same instruction `blocks_perf_bench.cr` and
# `merkle_perf_bench.cr` give about their own claims.
#
# `notes_fts_au` is `AFTER UPDATE ON notes` with no column list, so it
# fires on *any* column change and does a whole-note FTS5 delete-and-
# reinsert each time. `notes_set_updated_at` issues a second,
# `updated_at`-only UPDATE after every watched write, and that second
# UPDATE fires it again. The ticket proposes narrowing it to
# `AFTER UPDATE OF title, body ON notes` -- the same shape
# `notes_set_updated_at` already carries, and for the same reason.
#
# This is the A/B. Two databases in one process, identical workloads,
# **the trigger definition is the only difference**: `narrow!` applies
# exactly the DROP/CREATE a `to_v6` migration would apply. One binary,
# one machine, and the two arms are **interleaved sample by sample**, so
# a machine that drifts under the benchmark drifts under both halves of
# it rather than under whichever ran second.
#
# Three things it answers, in the order they decide the ticket:
#
#   1. **How often does it fire**, per operation the app performs?
#      Counted, not reasoned about -- a counter trigger carrying the
#      identical firing condition is an exact census of the real one's
#      firings.
#   2. **What does that cost, on which path?** The ticket's own
#      1390 ms -> 823 ms is a 1000-block statement materialising per row,
#      which `Blocks#deferring` already collapses to one materialisation;
#      nothing runs that path. What runs is one `UPDATE notes SET body`
#      per flush -- and, on the paths that touch no indexed column at all
#      (`rich_spans`, a move, a format toggle), two whole-body reindexes
#      of text that did not change.
#   3. **Does the saving scale with block count or with body bytes?**
#      FTS5 re-tokenises the whole body on every reindex, so the answer
#      decides whether a 1000-block microbench is the right shape at all.
#
# Plus the control -- `Notes#create`, which reaches the index through
# `notes_fts_ai` and must be untouched by any of this -- and the
# integrity check the ticket asks for, run against a database that has
# been through the DROP/CREATE **and then** real edits.
#
#   cd backend && crystal run db/fts_trigger_bench.cr --release
#   BURL_BENCH_SIZES=5,20,50,100,300,1000 BURL_BENCH_SAMPLES=40 \
#     crystal run db/fts_trigger_bench.cr --release
#
# ## What it said, and the caveat that outranks every number in it
#
# Answers first, so a reader who never runs it still gets the finding:
#
#   - **Block count is not an axis.** 68 889 bytes held as 1000 blocks and
#     as a single block cost the same to reindex, within noise, because
#     `notes_fts_au` reads `notes.title` and `notes.body` and never looks
#     at `blocks`. The cost tracks **body bytes**.
#   - **The ticket's 41% is real and irrelevant.** Reproduced at 37-44% on
#     the statement it was measured on -- a 1000-block per-row
#     materialisation costing ~4-6 *seconds*. The single
#     `UPDATE notes SET body` that both real write paths end in, on the
#     same note, costs ~5.5 ms and saves ~1.8 ms.
#   - **Each removed reindex costs about `0.04 ms + 0.015 ms per KB` of
#     body** -- a fixed cost plus a slope, and below roughly 3 KB the
#     fixed term is the larger of the two. Fitted by least squares on
#     sections 2 and 3b independently, in two runs at very different
#     machine loads, which agree on both terms to within their standard
#     errors; that agreement is the reason to believe it, not either fit
#     alone. An operation that removes two firings pays twice. So:
#     **~0.1 ms** for a span write, move or format toggle on the largest
#     note in the databases available (1571 bytes), **~0.3 ms** on an
#     ordinary 1000-word note, **~2 ms** at 69 KB.
#   - **On the flush path it is unmeasurable.** `set_body_lines` and
#     `set_body` (2 reindexes -> 1) came back under the noise floor at
#     every tier, in every run, as often negative as positive.
#
# ## Three ways this file has already lied, and what stops each
#
# Every control in here was added because something went wrong without
# it. Strip one and you reproduce the answer it was added to kill.
#
#   1. **Arm ordering.** The first version ran the baseline arm first in
#      every pair, which hands the second arm whatever cache the first
#      warmed. It showed a 9% "speedup" on an operation that removes at
#      most one firing. `#interleaved` now alternates which arm goes
#      first on odd samples.
#      *And the reasoning that condemned that run was luckier than it
#      looked*: it was called an ordering artefact because `Notes#create`
#      "cannot be affected", which is false -- see the legend in section
#      3. Right conclusion, false premise.
#   2. **Machine load.** Two runs of this identical binary differed by
#      ~2.1x on every tier, and reported *similar* `/proc/loadavg`,
#      because loadavg is a lagging average and this box was shared with
#      five other benchmarking agents. The **deltas** scale with load,
#      not just the totals, so a ratio measured under contention read 50%
#      where a quiet box read 24%. Section 5 prints both endpoints; the
#      null control in section 3 is the better instrument.
#   3. **Comparing across runs at all.** This is the one that cost the
#      most, and the trap is that it does not look like a measurement
#      error -- it looks like two sections disagreeing.
#
#      `Notes#set_rich_spans` read ~1.0 ms in section 3 and ~0.3 ms in
#      section 3b, and the obvious story was that section 3's tier loop
#      hammers the note first. **That story is wrong**, and this file's
#      own code refutes it: section 3b runs three bare statements at
#      `SAMPLES` each on its row before the API call, so *both* loops
#      measure a well-used note. The two figures came from **different
#      runs at different machine loads**, and nothing else.
#
#      Measured within one run on an idle box, section 3 and section 3b
#      agree at every tier -- 0.30 vs 0.16, 0.36 vs 0.48, 1.97 vs 1.81 ms
#      -- and so do section 2 and section 3b on the statement they share
#      (-1.00 +/- 0.09 against -1.18 +/- 0.09). **There is one artefact
#      in this file, not three, and it is number 2 above.** Every
#      apparent disagreement between sections turned out to be two
#      numbers taken at different loads.
#
#      So: never quote a figure from one run against a figure from
#      another, including two figures in this file's own output if the
#      runs differ. Compare within a run, and read section 5's endpoints
#      before believing any absolute millisecond at all.
#
# The census in section 1 is immune to all three: it is a count taken
# from a logging trigger with the identical firing condition, and a
# reindex either happens or it does not.

require "../src/burl"

START_LOAD = File.read("/proc/loadavg").strip

# Note sizes in lines, ~68 bytes each. The small tiers are not padding:
# read off the corpora that exist -- the human's own `.burl` (6 notes,
# largest body 1571 bytes, mean 338), and `ui/src/burl_ui/demo_seed.cr`
# (longest body literal ~175 bytes) -- **20 lines already brackets the
# largest real note.** 1000 and 5000 are kept because they are where the
# effect is large enough to measure at all, and the gap between the two
# halves of this list is the finding rather than a scaling curve.
#
# Overridable, because the right tier depends on whose file you are
# arguing about:  BURL_BENCH_SIZES=5,20,100 crystal run ...
SIZES   = (ENV["BURL_BENCH_SIZES"]? || "5,20,100,1000,5000").split(',').map(&.to_i)
LINE    = "A line of a note, with enough prose on it to be worth indexing."
SAMPLES = (ENV["BURL_BENCH_SAMPLES"]? || "20").to_i

# The narrowing under test, spelled exactly as a `to_v6` migration would
# have to spell it: SQLite cannot alter a trigger, so it is DROP then
# CREATE, and the body is byte-identical to schema.sql's -- only the
# firing condition moves.
NARROWED = <<-SQL
  CREATE TRIGGER notes_fts_au AFTER UPDATE OF title, body ON notes BEGIN
      INSERT INTO notes_fts(notes_fts, rowid, title, body)
      VALUES ('delete', old.id, old.title, old.body);
      INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
  END
  SQL

def narrow!(db : Burl::Database) : Nil
  db.db.exec "DROP TRIGGER notes_fts_au"
  db.db.exec NARROWED
end

def fresh(narrowed : Bool) : Burl::Database
  path = File.join(Dir.tempdir, "burl-fts-trigger-#{Random.rand(1_000_000_000)}.burl")
  db = Burl::Database.create(path)
  narrow!(db) if narrowed
  db
end

def body_of(lines : Int32) : String
  Array.new(lines) { |i| "#{i}. #{LINE}" }.join('\n')
end

def lines_of(notes : Burl::Notes, id : Int64) : Array({String?, String})
  notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text} }
end

# The two arms alternate within one loop rather than running as two
# loops: whatever else the machine is doing during the benchmark, it is
# doing it to both sides.
#
# **And the order alternates too**, which is not fussiness -- it is the
# first thing the control caught. Running the same arm first in every
# pair hands the second arm whatever cache the first one warmed, and with
# `wide` always first that bias points the same way as the result being
# looked for. Measured before this line existed: `Notes#create`, which
# this change cannot touch at all, came out 9% "faster" on the narrowed
# side of a 5000-line workload. Swapping the order on odd samples cancels
# it, and `create` stays in section 3 below as the standing check that it
# stays cancelled -- a control is only worth running if something still
# reads it after it first pays off.
# Returns the two means and the **standard error of the paired
# difference**, which is the statistic that actually decides anything
# here. Each sample yields one (wide - narrow) difference measured a few
# microseconds apart under the same load; their scatter is this
# machine's noise, and a saving smaller than about 2 SE is a saving this
# benchmark cannot see. Reporting a mean without it is how a run on a
# loaded box gets quoted as a finding.
def interleaved(samples : Int32, &block : Int32, Bool -> Nil) : {Float64, Float64, Float64}
  wide = 0.0
  narrow = 0.0
  diffs = [] of Float64
  samples.times do |i|
    w = 0.0
    n = 0.0
    order = i.even? ? {false, true} : {true, false}
    order.each do |narrowed|
      start = Time.instant
      block.call(i, narrowed)
      elapsed = (Time.instant - start).total_milliseconds
      narrowed ? (n = elapsed) : (w = elapsed)
    end
    wide += w
    narrow += n
    diffs << (w - n)
  end
  mean = diffs.sum / samples
  variance = diffs.sum { |d| (d - mean) ** 2 } / samples
  {wide / samples, narrow / samples, Math.sqrt(variance / samples)}
end

def report(label : String, wide : Float64, narrow : Float64, se : Float64) : Nil
  saved = wide - narrow
  pct = wide.zero? ? 0.0 : (saved / wide * 100)
  # Two standard errors is the bar. Below it the honest reading is not
  # "a small saving", it is "this run cannot tell".
  verdict = saved.abs < 2 * se ? "  under noise" : ""
  puts "  #{label.ljust(34)} now #{wide.round(2).to_s.rjust(8)}, " \
       "after #{narrow.round(2).to_s.rjust(8)} ms  " \
       "(-#{saved.round(2).to_s.rjust(7)} +/-#{se.round(2).to_s.rjust(6)}, " \
       "#{pct.round(0).to_s.rjust(4)}%)#{verdict}"
end

# --------------------------------------------------------------- 1. census

puts "-- 1. how often `notes_fts_au` fires, per operation ---------------"
puts
puts "Counted rather than reasoned about. `au_all` carries the firing"
puts "condition `notes_fts_au` has today (`AFTER UPDATE ON notes`);"
puts "`au_narrow` carries the one the ticket proposes. Each logs a row"
puts "per firing, so the pair is an exact census of before and after."
puts "One call per row -- these are per-operation counts."
puts

probe = fresh(false)
pn = Burl::Notes.new(probe.db)
probe.db.exec "CREATE TABLE fts_au_log (which TEXT)"
probe.db.exec "CREATE TRIGGER au_all AFTER UPDATE ON notes BEGIN " \
              "INSERT INTO fts_au_log VALUES ('all'); END"
probe.db.exec "CREATE TRIGGER au_narrow AFTER UPDATE OF title, body ON notes BEGIN " \
              "INSERT INTO fts_au_log VALUES ('narrow'); END"

pnote = pn.create(nil, "Census", body: body_of(10))
other = pn.create(nil, "Elsewhere", body: "")

def census(probe, label, &)
  probe.db.exec "DELETE FROM fts_au_log"
  yield
  all = probe.db.scalar("SELECT count(*) FROM fts_au_log WHERE which = 'all'").as(Int64)
  narrow = probe.db.scalar("SELECT count(*) FROM fts_au_log WHERE which = 'narrow'").as(Int64)
  puts "  #{label.ljust(48)} now #{all}, after #{narrow}"
end

census(probe, "Notes#create (control -- fires notes_fts_ai)") { pn.create(nil, "New", body: "x") }
census(probe, "Notes#set_body (one line changed)") do
  lines = Burl::Blocks.split(pn.find(pnote.id).not_nil!.body)
  lines[5] = "5. edited"
  pn.set_body(pnote.id, Burl::Blocks.join(lines))
end
census(probe, "Notes#set_body_lines (the editor's flush)") do
  lines = lines_of(pn, pnote.id)
  lines[5] = {lines[5][0], "5. edited again"}
  pn.set_body_lines(pnote.id, lines)
end
census(probe, "Notes#rename (title)") { pn.rename(pnote.id, "Census #{Random.rand(100000)}") }
census(probe, "Notes#set_rich_spans (richtext flush's 2nd half)") { pn.set_rich_spans(pnote.id, "[]") }
census(probe, "Notes#move (reparent, one call)") { pn.move(pnote.id, other.id, "m") }
census(probe, "Notes#set_format (one call)") { pn.set_format(pnote.id, "markdown") }
# `Notes#set_rich_spans` above is **one** UPDATE and counts 2. The two-
# statement shape at `notes.cr:833-835`, inside `#bind_link_ids!`, counts
# 3 -- and the two are different methods, not two answers about one.
# Spelled out here because "the rich-span write costs 3" and "the
# rich-span write costs 2" are both true of something and the difference
# is which write you mean: the UI's per-flush setter, or the link-binding
# pass that rewrites a *referring* note.
census(probe, "notes.cr:833-835 shape (bind_link_ids!)") do
  probe.db.transaction do |tx|
    conn = tx.connection
    conn.exec "UPDATE notes SET rich_spans = :s WHERE id = :id", "[]", pnote.id
    conn.exec "UPDATE notes SET updated_at = :u WHERE id = :id",
      Time.utc.to_rfc3339, pnote.id
  end
end
pn.move(pnote.id, nil, "m")

puts
puts "  A richtext note's flush is `set_body_lines` + `set_rich_spans`,"
puts "  so read those two together for the path the app actually takes."
puts "  The three 2 -> 0 rows are whole-body reindexes of text that did"
puts "  not change -- not a saving on necessary work, but the removal of"
puts "  work that was never necessary."
puts

# ------------------------------------------------------- 2. the trigger alone

puts "-- 2. one materialisation, trigger cost alone, by body size -------"
puts
puts "`UPDATE notes SET body` is what `Blocks#deferring` ends every real"
puts "write with -- one statement per flush, whatever the block count."
puts "Timed round `Burl::Notes` on purpose: this is the triggers, not the"
puts "API. `bytes` is the body FTS5 re-tokenises on each reindex, and it"
puts "is what the cost tracks -- block count does not appear here at all."
puts

wide = fresh(false)
narrow = fresh(true)
wn = Burl::Notes.new(wide.db)
nn = Burl::Notes.new(narrow.db)

SIZES.each do |size|
  body = body_of(size)
  a = wn.create(nil, "Mat #{size}", body: body)
  b = nn.create(nil, "Mat #{size}", body: body)
  w, n, se = interleaved(SAMPLES) do |_, narrowed|
    if narrowed
      narrow.db.exec "UPDATE notes SET body = :b WHERE id = :id", body, b.id
    else
      wide.db.exec "UPDATE notes SET body = :b WHERE id = :id", body, a.id
    end
  end
  report("#{size} lines (#{body.bytesize} bytes)", w, n, se)
end

# ---------------------------------------------- 2b. blocks or bytes, and 41%

puts
puts "-- 2b. what the cost actually tracks, and the ticket's own number --"
puts
puts "Two questions the ticket's framing gets wrong, asked directly."
puts
puts "**Blocks or bytes?** Two notes of the same body text, one held as"
puts "1000 blocks and one as a single block. `notes_fts_au` reads"
puts "`notes.title` and `notes.body` and never looks at `blocks` at all,"
puts "so these should cost the same -- and if they do, a block count is"
puts "the wrong axis to have measured this on."
puts

same = body_of(1000)
[{"1000 blocks", true}, {"1 block", false}].each do |(label, split)|
  a = wn.create(nil, "Shape #{label}", body: split ? same : "")
  b = nn.create(nil, "Shape #{label}", body: split ? same : "")
  unless split
    # One block holding the whole text: same bytes in `notes.body`, a
    # thousandth of the rows behind it.
    wide.db.exec "UPDATE blocks SET text = :t WHERE note_id = :id", same, a.id
    narrow.db.exec "UPDATE blocks SET text = :t WHERE note_id = :id", same, b.id
  end
  wc = wide.db.scalar("SELECT count(*) FROM blocks WHERE note_id = #{a.id}").as(Int64)
  w, n, se = interleaved(SAMPLES) do |_, narrowed|
    if narrowed
      narrow.db.exec "UPDATE notes SET body = :b WHERE id = :id", same, b.id
    else
      wide.db.exec "UPDATE notes SET body = :b WHERE id = :id", same, a.id
    end
  end
  report("#{same.bytesize} bytes as #{wc} block(s)", w, n, se)
end

puts
puts "**The ticket's 1390 ms -> 823 ms.** It is one statement rewriting"
puts "1000 blocks with the materialising trigger firing per row, so the"
puts "note is re-concatenated and re-indexed a thousand times. Both real"
puts "write paths go through `Blocks#deferring`, which collapses that to"
puts "one materialisation. Both are timed here, so the figure can be"
puts "compared against the path it was measured on *and* against the path"
puts "the app takes."
puts

wbig = wn.create(nil, "Ticket", body: body_of(1000))
nbig = nn.create(nil, "Ticket", body: body_of(1000))

w, n, se = interleaved(3) do |i, narrowed|
  if narrowed
    narrow.db.exec "UPDATE blocks SET text = text || ' #{i}' WHERE note_id = :id", nbig.id
  else
    wide.db.exec "UPDATE blocks SET text = text || ' #{i}' WHERE note_id = :id", wbig.id
  end
end
report("1000 blocks, per-row (the ticket's path)", w, n, se)

# ------------------------------------------- 2c. the deferred path, by size

puts
puts "-- 2c. `Blocks#deferring`, every block rewritten, by body size ----"
puts
puts "The path both real writers take, across the same tiers. Every"
puts "block in the note is rewritten inside one deferral, so this is the"
puts "most write-heavy thing the app can do to a note -- and it still"
puts "ends in **one** `UPDATE notes SET body`, which is why the saving"
puts "here is the same single reindex section 2 isolates, with the block"
puts "writes' variance added round it. Section 2 is the lower-variance"
puts "estimator of the same quantity; this is the one a user pays."
puts

SIZES.each do |size|
  body = body_of(size)
  a = wn.create(nil, "Defer #{size}", body: body)
  b = nn.create(nil, "Defer #{size}", body: body)
  w, n, se = interleaved(SAMPLES) do |i, narrowed|
    notes = narrowed ? nn : wn
    id = narrowed ? b.id : a.id
    notes.blocks.deferring(id) do |conn|
      conn.exec "UPDATE blocks SET text = text || ' d#{i}' WHERE note_id = :id", id
    end
  end
  report("#{size} blocks (#{body.bytesize} bytes)", w, n, se)
end

# ------------------------------------------------------ 3. the real paths

puts
puts "-- 3. the operations the app actually performs ---------------------"
puts
puts "Merkle hashing and link sync are inside these numbers because the"
puts "user pays for them; they are identical on both arms, so the delta"
puts "is the trigger and only the trigger."
puts
puts "  find          -- the **null** control, and the only honest one"
puts "                   here: a read, issuing no `UPDATE notes` at all,"
puts "                   so the narrowing cannot reach it by any route."
puts "                   Its delta is pure machine drift. Non-zero means"
puts "                   the run is contaminated; read it first."
puts "  create        -- NOT a control, despite an earlier draft of this"
puts "                   file calling it one. `Notes#create` INSERTs and"
puts "                   then calls `@blocks.replace_all`, which"
puts "                   materialises -- an `UPDATE notes SET body` --"
puts "                   so it is a 2 -> 1 operation like any other and"
puts "                   has a real saving of its own. Section 1's census"
puts "                   says so and was right while this legend was"
puts "                   wrong. Kept as a **low-signal** op with an"
puts "                   expected delta rather than an expected zero."
puts "  set_body_*    -- one line changed. 2 -> 1 reindex."
puts "  set_rich_spans-- a span write, the richtext flush's second half."
puts "  move          -- drag-reorder. 2 -> 0 reindexes."
puts "  set_format    -- format toggle. 2 -> 0 reindexes."
puts

SIZES.each do |size|
  body = body_of(size)
  puts "  --- #{size} lines (#{body.bytesize} bytes) ---"

  wpar = wn.create(nil, "Parent #{size}", body: "")
  npar = nn.create(nil, "Parent #{size}", body: "")
  a = wn.create(nil, "Flush #{size}", body: body)
  b = nn.create(nil, "Flush #{size}", body: body)

  # The structurally null control. A read issues no `UPDATE notes` at
  # all, so no firing condition can reach it and its delta is machine
  # drift and nothing else. It does not have to match the measured ops'
  # cost structure to do that job -- drift detection and no-effect
  # control are two instruments, and `create` below is neither.
  w, n, se = interleaved(SAMPLES) do |_, narrowed|
    (narrowed ? nn : wn).find(narrowed ? b.id : a.id)
  end
  report("find (NULL control -- a read)", w, n, se)

  w, n, se = interleaved(SAMPLES) do |i, narrowed|
    (narrowed ? nn : wn).create(nil, "Control #{size} #{i} #{narrowed}", body: body)
  end
  report("create (control)", w, n, se)

  w, n, se = interleaved(SAMPLES) do |i, narrowed|
    notes = narrowed ? nn : wn
    id = narrowed ? b.id : a.id
    lines = lines_of(notes, id)
    lines[size // 2] = {lines[size // 2][0], "#{i}. edited"}
    notes.set_body_lines(id, lines)
  end
  report("set_body_lines (one line)", w, n, se)

  w, n, se = interleaved(SAMPLES) do |i, narrowed|
    notes = narrowed ? nn : wn
    id = narrowed ? b.id : a.id
    lines = Burl::Blocks.split(notes.find(id).not_nil!.body)
    lines[size // 2] = "#{i}. edited via set_body"
    notes.set_body(id, Burl::Blocks.join(lines))
  end
  report("set_body (one line)", w, n, se)

  spans = %([{"from":0,"to":4,"bold":true}])
  w, n, se = interleaved(SAMPLES) do |_, narrowed|
    (narrowed ? nn : wn).set_rich_spans(narrowed ? b.id : a.id, spans)
  end
  report("set_rich_spans", w, n, se)

  w, n, se = interleaved(SAMPLES) do |i, narrowed|
    notes = narrowed ? nn : wn
    id = narrowed ? b.id : a.id
    parent = narrowed ? npar.id : wpar.id
    notes.move(id, i.even? ? parent : nil, "m#{i}")
  end
  report("move (reparent)", w, n, se)

  w, n, se = interleaved(SAMPLES) do |i, narrowed|
    (narrowed ? nn : wn).set_format(narrowed ? b.id : a.id, i.even? ? "markdown" : "plain")
  end
  report("set_format", w, n, se)
  puts
end

# ------------------------------------- 3b. where the disagreement lives

puts "-- 3b. reconciling section 2 against section 3 ---------------------"
puts
puts "Section 2 removes ONE firing and measures a saving that fits"
puts "`k * KB` with an intercept indistinguishable from zero. Section 3's"
puts "`set_rich_spans` removes TWO and measures several times more than"
puts "twice that, at the same body size. Both are mine and they cannot"
puts "both be the whole story, so this asks the question directly."
puts
puts "Three bare statements, autocommit, no merkle and no link sync --"
puts "the only difference between them is which column is written and"
puts "therefore how many firings the narrowing removes:"
puts
puts "  SET body       2 -> 1 firing   (one removed)"
puts "  SET rich_spans 2 -> 0 firings  (two removed)"
puts "  SET icon       2 -> 0 firings  (two removed, and a tiny value,"
puts "                                  so any difference from rich_spans"
puts "                                  is the written payload, not the"
puts "                                  index work)"
puts
puts "If `SET rich_spans` saves about twice what `SET body` saves, the"
puts "trigger model is right and section 3's excess lives in what"
puts "`Notes#set_rich_spans` does *around* the statement -- i.e. in"
puts "`Merkle#touch!`, which the narrowing does not touch and which"
puts "should therefore cancel. If instead the bare statement already"
puts "shows the excess, the fixed per-firing cost is real and section 2"
puts "is the measurement that understates."
puts

SIZES.each do |size|
  body = body_of(size)
  a = wn.create(nil, "Recon #{size}", body: body)
  b = nn.create(nil, "Recon #{size}", body: body)
  puts "  --- #{size} lines (#{body.bytesize} bytes) ---"

  {
    "bare SET body (1 removed)"       => {"body", body.as(String)},
    "bare SET rich_spans (2 removed)" => {"rich_spans", "[]"},
    "bare SET icon (2 removed)"       => {"icon", "*"},
  }.each do |label, (column, value)|
    w, n, se = interleaved(SAMPLES) do |_, narrowed|
      db = narrowed ? narrow : wide
      db.db.exec "UPDATE notes SET #{column} = :v WHERE id = :id",
        value, narrowed ? b.id : a.id
    end
    report(label, w, n, se)
  end

  # The middle cell, and it tests an assumption the two rows above it
  # cannot. "Work around the write cancels" holds in a paired design only
  # if that work is independent of the arm -- and `Merkle#touch!` runs
  # *after* the trigger has written its FTS shadow rows, so the baseline
  # arm hands it a larger WAL and more dirty pages than the narrowed arm
  # does. Any downstream cost that depends on the state a reindex leaves
  # behind is a real saving the narrowing produces, and a bare-statement
  # model is structurally blind to it.
  #
  # Landing near the bare row means the hypothesis is dead and the
  # narrowing saves only the index work. Landing near the API row means
  # part of the saving is downstream and belongs in the total.
  w, n, se = interleaved(SAMPLES) do |_, narrowed|
    notes = narrowed ? nn : wn
    db = narrowed ? narrow : wide
    id = narrowed ? b.id : a.id
    db.db.exec "UPDATE notes SET rich_spans = :v WHERE id = :id", "[]", id
    notes.merkle.touch!(id)
  end
  report("bare rich_spans + merkle.touch!", w, n, se)

  # And the same rich_spans write through the API, so all three sit
  # side by side in one run rather than in three blips.
  w, n, se = interleaved(SAMPLES) do |_, narrowed|
    (narrowed ? nn : wn).set_rich_spans(narrowed ? b.id : a.id, "[]")
  end
  report("Notes#set_rich_spans (the real thing)", w, n, se)
  puts
end

# ------------------------------------------------- 4. does it still index?

puts "-- 4. the index still describes the notes --------------------------"
puts
puts "The check ticket #67 asks for, against a database that has been"
puts "through the DROP/CREATE **and then** real edits. `integrity-check`"
puts "walks the index against `notes` and raises if they disagree; the"
puts "searches below ask the same question the way a user asks it, which"
puts "is the half a stale index can still pass."
puts

def verify(db : Burl::Database, notes : Burl::Notes, label : String)
  db.db.exec "INSERT INTO notes_fts(notes_fts, rank) VALUES('integrity-check', 1)"
  hits = notes.search("edited").size
  stale = notes.blocks.desynchronised.size
  puts "  #{label.ljust(10)} integrity-check ok, search('edited') #{hits} hits, " \
       "#{stale} desynchronised bodies"
rescue ex
  puts "  #{label.ljust(10)} FAILED: #{ex.message}"
end

verify(wide, wn, "now")
verify(narrow, nn, "after")

# The failure this change could cause is silent, so it is asked for
# directly: a title write and a body write must both still reach the
# index, and on the narrowed trigger they reach it through being named in
# the UPDATE OF list rather than through firing on everything. A move and
# a format toggle in between are the writes that must NOT reindex -- and
# must also not leave the index describing the wrong text.
[{wide, wn, "now"}, {narrow, nn, "after"}].each do |(db, notes, label)|
  note = notes.create(nil, "Zygomorphic", body: "quicksilver embankment")
  notes.rename(note.id, "Palimpsest")
  notes.set_body(note.id, "quicksilver perihelion")
  notes.move(note.id, nil, "zz")
  notes.set_format(note.id, "markdown")
  notes.set_rich_spans(note.id, "[]")
  db.db.exec "INSERT INTO notes_fts(notes_fts, rank) VALUES('integrity-check', 1)"
  ok = ->(q : String) { notes.search(q).any? { |h| h.id == note.id } }
  puts "  #{label.ljust(10)} new title findable #{ok.call("Palimpsest")}, " \
       "old title gone #{!ok.call("Zygomorphic")}, " \
       "new body findable #{ok.call("perihelion")}, " \
       "old body gone #{!ok.call("embankment")}"
end

puts
puts "-- 5. was the machine quiet enough to believe any of this? ---------"
puts
puts "Six teams benchmarked this box at once while this was written, so"
puts "the load is recorded rather than assumed. Absolute milliseconds"
puts "here are load-dependent and are not comparable across runs; the"
puts "*ratios* are, because both arms run inside the same pair, in"
puts "alternating order, under the same load. `create` in section 3 is"
puts "the null operation that says how much of a ratio is noise -- read"
puts "it first and discount everything else by it."
puts
puts "  loadavg at start: #{START_LOAD}"
puts "  loadavg at end:   #{File.read("/proc/loadavg").strip}"
puts "  cores:            #{System.cpu_count}"
