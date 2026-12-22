require "../backend/src/burl"

# How long the pass that reads a recipe's names takes (plan 430, slice
# NAMES), over a made-up notebook in a temp file. It gives way only before
# a step, so the number that matters is `longest`: the longest time between
# two of those moments, which is how long a preview, an export or a sync
# somebody asked for can be made to wait.
#
#   namespass [tasks in the big note] [other notes] [passes]
tasks = (ARGV[0]? || "20000").to_i
others = (ARGV[1]? || "5000").to_i
passes = (ARGV[2]? || "20").to_i

path = File.tempname("burl-namespass", ".burl")
db = Burl::Database.create(path)
begin
  notes = Burl::Notes.new(db.db)
  inbox = Array.new(tasks) { |i| "#{i.odd? ? "x " : ""}Task number #{i} +home due:2026-08-#{(i % 28 + 1).to_s.rjust(2, '0')}" }
  notes.create(nil, "Inbox", inbox.join('\n'), format: "todotxt")
  notes.create(nil, "Today", "", format: "todotxt")
  others.times { |i| notes.create(nil, "Note #{i}", "A line about note #{i}.\n\nAnother, with [[Inbox]].") }
  read = %(  Tasks of [[Inbox]] with status "open" as late\n)
  bodies = {
    "one read"      => "Recipe: R\n#{read}",
    "three reads"   => "Recipe: R\n#{read}#{read.sub("late", "b")}#{read.sub("late", "c")}",
    "a list's call" => "Recipe: R\n#{read}  Move late to [[Today]]\n",
  }
  recipe = notes.create(nil, "R", "", format: "recipe").id
  db.save

  puts "#{tasks} tasks in Inbox, #{others} other notes, #{passes} passes each, milliseconds"
  bodies.each do |name, body|
    totals = [] of Float64
    longest = [] of Float64
    steps = 0
    passes.times do
      steps = 0
      gap = 0.0
      start = last = Time.instant
      before = -> : Nil do
        now = Time.instant
        gap = {gap, (now - last).total_milliseconds}.max
        last = now
        steps += 1
      end
      reader = Burl::Database.open_reader(path)
      begin
        Burl::Recipe::NamePass.known(Burl::Notes.new(reader.db), body, "recipe", recipe, Time.utc(2026, 8, 23), before)
      ensure
        reader.close
      end
      stop = Time.instant
      totals << (stop - start).total_milliseconds
      longest << {gap, (stop - last).total_milliseconds}.max
    end
    totals.sort!
    longest.sort!
    puts "#{name.ljust(14)} moments #{steps}  pass median #{totals[passes // 2].round(1)} max #{totals.last.round(1)}  " \
         "longest median #{longest[passes // 2].round(1)} max #{longest.last.round(1)}"
  end
ensure
  db.close
  File.delete?(path)
end
