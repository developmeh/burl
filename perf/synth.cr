# perf/synth.cr -- plan 1509 slice 0: the synthetic large notebook.
#
#   synth PATH [NOTES] [SAVES]
#
# Writes a new notebook at PATH (refusing one that exists) and prints one
# JSON line naming the notes the harness drives:
#
#   {"path":...,"notes":N,"long":"<stable id>","table":...,"todo":...,
#    "small":...,"small_id":N,"long_id":N,"word":"..."}
#
# It is shaped after the real burl.burl as read on 2026-11-18 (`burl-backend
# stats`: 1450 notes, 82,906 blocks, 2,445 roots, 2.4M object edges), made
# larger where a larger notebook is the thing a person will grow into:
#
# - NOTES notes (default 5,000, about 3.4 times the real one), in a tree 4-5
#   levels deep under 24 top-level areas, so the tree has rows to scroll
#   and folders with hundreds of children;
# - most bodies 5-40 lines of markdown with headings, lists and a
#   `[[wiki link]]` or two to other notes, so links and backlinks exist;
# - eight long notes of 3,000 lines (the real notebook's longest is about
#   600), a 1,500-row markdown table and a 2,000-task todo.txt note;
# - SAVES rounds (default 60) of edits, each a save, so the file carries
#   checkpoints and superseded objects the way a lived-in one does.
#
# **Why 5,000 and not more:** creating a note costs more the more notes
# there are. Measured on the laptop (2026-11-18): 1,000 notes in 5.5 s,
# 2,000 in 22 s, 4,000 in 75 s, 5,000 with 60 saves in 2 min and 330 MB
# (the real file is 355 MB). 15,000 would be most of an hour, which is
# too long for a check. That growth is itself a write-path finding for
# plan 1509.
#
# Deterministic: one seeded Random, so two runs write the same notes (the
# stable ids, which are minted, differ).
require "json"
require "../backend/src/burl"

path = ARGV[0]? || abort "usage: synth PATH [NOTES] [SAVES]"
total = (ARGV[1]? || "5000").to_i
saves = (ARGV[2]? || "60").to_i
abort "synth: #{path} exists; refusing to write over it" if File.exists?(path)

rng = Random.new(1509)
WORDS = %w(burl note tree frame merge drain checkpoint render table board agent
  write commit sqlite crystal raylib glyph shader caret scroll budget latency
  notebook link backlink history snapshot attachment guidance question answer
  harness median spread performance profile span trace window idle pacer)
word = ->(r : Random) { WORDS[r.rand(WORDS.size)] }
sentence = ->(r : Random, n : Int32) { (1..n).map { word.call(r) }.join(" ") }

db = Burl::Database.create(path)
notes = Burl::Notes.new(db.db)
made = [] of Burl::Note
titles = [] of String

body_for = ->(r : Random) {
  lines = [] of String
  (5 + r.rand(36)).times do |i|
    case r.rand(10)
    when 0 then lines << "## #{sentence.call(r, 3)}"
    when 1, 2 then lines << "- #{sentence.call(r, 6 + r.rand(8))}"
    when 3
      if titles.size > 0
        lines << "See [[#{titles[r.rand(titles.size)]}]] and #{sentence.call(r, 4)}."
      else
        lines << sentence.call(r, 8)
      end
    else lines << sentence.call(r, 8 + r.rand(16)) + "."
    end
  end
  lines.join("\n")
}

# The tree: 24 areas, then children under random earlier notes, weighted
# to the recent ones so folders get deep as well as wide.
24.times do |i|
  title = "Area #{i + 1} -- #{sentence.call(rng, 2)}"
  made << notes.create(nil, title, body: body_for.call(rng))
  titles << title
end
long = [] of Burl::Note
# Each create commits, and the WAL is only checkpointed by a save: with
# no save between them, 15,000 creates grew the WAL past 8.9 GB in ten
# minutes (2026-11-18). A save every SAVE_EVERY creates keeps it bounded.
SAVE_EVERY = 250
started = Time.instant
while made.size < total - 10
  parent = made[made.size - 1 - rng.rand(Math.min(made.size, 400))]
  title = "#{sentence.call(rng, 3)} #{made.size}"
  made << notes.create(parent.id, title, body: body_for.call(rng))
  titles << title
  if made.size % SAVE_EVERY == 0
    db.save
    STDERR.puts "synth: #{made.size} notes, #{(Time.instant - started).total_seconds.round(1)} s"
  end
end
8.times do |i|
  lines = (1..3000).map { |j| j % 50 == 0 ? "## Part #{j // 50}" : "- #{sentence.call(rng, 10 + rng.rand(10))}" }
  long << notes.create(made[rng.rand(made.size)].id, "Long note #{i + 1}", body: lines.join("\n"))
end
table_rows = ["| id | name | state | owner | due | note |", "|---|---|---|---|---|---|"]
1500.times { |i| table_rows << "| #{i} | #{sentence.call(rng, 2)} | #{word.call(rng)} | #{word.call(rng)} | 2026-#{(i % 12) + 1}-#{(i % 28) + 1} | #{sentence.call(rng, 5)} |" }
table = notes.create(made[0].id, "Big table", body: table_rows.join("\n"))
todo_lines = (1..2000).map { |i| "#{i.odd? ? "x " : ""}(#{('A'.ord + i % 3).chr}) #{sentence.call(rng, 6)} +#{word.call(rng)} @#{word.call(rng)}" }
todo = notes.create(made[1].id, "Big todo", body: todo_lines.join("\n"), format: "todotxt")
small = made[5]
db.save

# Lived-in history: each round edits a handful of notes and saves.
saves.times do
  5.times do
    n = made[rng.rand(made.size)]
    notes.set_body(n.id, body_for.call(rng))
  end
  db.save
end
db.close

puts({path: path, notes: notes_count = made.size + long.size + 2,
      long: long[0].stable_id, long_id: long[0].id, table: table.stable_id,
      todo: todo.stable_id, small: small.stable_id, small_id: small.id,
      word: "checkpoint"}.to_json)
