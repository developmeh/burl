# What a cross-note task scan costs (ticket #179) -- run it, don't read
# it, the same instruction `blocks_perf_bench.cr` and `save_perf_bench.cr`
# give about their own claims.
#
# `Burl::Tasks#all` is a full scan: one query over the todotxt notes,
# then one `Todotxt.parse_line` per non-blank line of every body it
# returns. Nothing indexes it and nothing caches it, so the question the
# ticket asks -- and the reason this file exists rather than a paragraph
# asserting it is fine -- is what that costs at the size burl says it is
# for: "a few hundred notes of a few dozen lines".
#
# Three things are timed, because they answer three different questions:
#
#   1. **The scan, by file size.** The number that decides whether #180's
#      aggregate can be built on demand or needs a cache. A view a person
#      opens can afford tens of milliseconds; sixty times a second it
#      cannot.
#   2. **The scan with a filter.** Filtering happens after the parse
#      (`Tasks.matches?` says why), so a filtered scan should cost the
#      same as an unfiltered one and this is where that is checked rather
#      than assumed -- if it does not, the filter is doing work the
#      parser already did.
#   3. **The split, against the alternative.** `notes.body` is a
#      `group_concat` over `blocks` (ADR-0016 part 3), so a reader could
#      skip the join and the concatenation by reading `blocks` a row at a
#      time instead. That trade couples this reader to the block
#      representation, and the only honest way to decide whether it is
#      worth taking is to know what the concatenated path costs and what
#      fraction of it is the query rather than the parse.
#
#   cd backend && crystal run db/tasks_scan_bench.cr --release

require "../src/burl"

# (notes, lines per note). The middle row is burl's stated target; the
# ones around it are there so the shape of the curve is visible rather
# than one point being extrapolated from.
SIZES = [
  {100, 20},
  {300, 40},
  {500, 40},
  {1000, 40},
]
SAMPLES = 20

def timed(samples : Int32, &) : Float64
  start = Time.instant
  samples.times { yield }
  (Time.instant - start).total_milliseconds / samples
end

# A body that looks like a file somebody keeps: a mix of open and done,
# priorities, two projects and two contexts, a due date on some of them,
# and a blank line every few tasks -- the blanks matter, because they are
# what makes a line index different from a parsed-array index and they
# are lines the scan still has to walk.
def body_of(lines : Int32) : String
  Array.new(lines) do |i|
    case i % 5
    when 0 then ""
    when 1 then "(A) Call somebody about thing #{i} +Family @phone due:2026-09-0#{i % 9 + 1}"
    when 2 then "x 2026-08-20 2026-08-01 Paid for thing #{i} +Home @errands"
    when 3 then "Write up the notes from meeting #{i} +Work @computer"
    else        "Look into whatever number #{i} turns out to be about"
    end
  end.join('\n')
end

path = File.join(Dir.tempdir, "burl-tasks-scan-#{Random.rand(1_000_000)}.burl")
db = Burl::Database.create(path)
notes = Burl::Notes.new(db.db)
tasks = Burl::Tasks.new(db.db)

# Half the notes are markdown, so the `WHERE format = 'todotxt'` is
# actually excluding something and the query is not trivially the whole
# table.
puts "-- 1. a full scan, by file size ---------------------------------"
puts "notes x lines  todotxt notes  tasks   scan ms  filtered ms  of_body ms"
SIZES.each do |(count, lines)|
  File.delete(path) if File.exists?(path)
  db.close
  db = Burl::Database.create(path)
  notes = Burl::Notes.new(db.db)
  tasks = Burl::Tasks.new(db.db)

  body = body_of(lines)
  # One note at a time: `Notes#create` opens its own transaction (blocks
  # and links go in with the row), so there is no outer one to wrap this
  # in. Building the fixture is not what is being measured.
  count.times do |i|
    format = i.even? ? "todotxt" : "markdown"
    notes.create(nil, "Note #{i}", body, format: format)
  end

  found = tasks.all.size
  scan = timed(SAMPLES) { tasks.all }
  filtered = timed(SAMPLES) { tasks.all(project: "Family") }
  # The parse alone, over the same bytes, with no query in it -- the
  # difference between this and `scan` is what SQLite's read and the
  # materialised concatenation cost, which is the number the
  # blocks-instead-of-body trade would be buying.
  bodies = [] of {Int64, String}
  db.db.query("SELECT id, body FROM notes WHERE format = 'todotxt'") do |rs|
    rs.each { bodies << {rs.read(Int64), rs.read(String)} }
  end
  parse = timed(SAMPLES) do
    bodies.each { |(id, text)| Burl::Tasks.of_body(id, "t", text) }
  end

  printf "%5d x %-5d %13d %7d %9.2f %12.2f %11.2f\n",
    count, lines, count // 2, found, scan, filtered, parse
end

puts
puts "-- 2. one note's tasks ------------------------------------------"
# `#of` is what the "complete the task in front of me" paths use, and it
# runs while somebody is looking at the note -- so it is the one here
# with a latency budget rather than a patience budget.
note = notes.create(nil, "One", body_of(40), format: "todotxt")
puts "  #of, 40-line note: #{timed(200) { tasks.of(note.id) }.round(3)} ms"

db.close
File.delete(path) if File.exists?(path)
