require "../backend/src/burl"

# What Find costs over many notes (epic RECIPES 2, note 2883): a contents
# table reads the level 2 headings of every page under a note, and a trigger
# to come runs it after a save. One query for every note is what it must
# never be, so that is timed beside it.
#
#   findpass [pages] [other notes] [passes]
pages = (ARGV[0]? || "1000").to_i
others = (ARGV[1]? || "5000").to_i
passes = (ARGV[2]? || "20").to_i

path = File.tempname("burl-findpass", ".burl")
db = Burl::Database.create(path)
begin
  notes = Burl::Notes.new(db.db)
  # A page: 6 level 2 headings, each over 10 lines and a small table.
  body = Array.new(6) { |h| "## Part #{h}\n\n#{Array.new(10) { |i| "Line #{i} of part #{h}, with some words in it." }.join('\n')}\n\n| Who | Due |\n|---|---|\n| Ana | 2026-12-24 |\n" }.join('\n')
  parent = notes.create(nil, "Pages", "").id
  ids = Array.new(pages) { |i| notes.create(parent, "Page #{i}", body).id }
  others.times { |i| notes.create(nil, "Note #{i}", "A line about note #{i}.\n\nAnother.") }
  db.save

  reader = Burl::Database.open_reader(path)
  begin
    host = Burl::Recipe::Run::VerbsHost.new(Burl::Notes.new(reader.db), Burl::Recipe::Vocabulary.of(Burl::Notes.new(reader.db)))
    ask = ->(query : String) { BurlRecipe::Run::Ask.new(ids[0], query: BurlRecipe::Filled.typed(query)) }
    list = Burl::Notes.new(reader.db)
    work = {
      "the lines alone"        => -> { list.blocks.of(ids).size },
      "headings, one read"     => -> { host.things(ids, ask.call("h2")).size },
      "tables, one read"       => -> { host.things(ids, ask.call("h2 > table")).size },
      "headings, note by note" => -> { ids.sum { |id| host.things([id], ask.call("h2")).size } },
      "links of the pages"     => -> { ids.count { |id| host.field(id, "link") } },
      "one page"               => -> { host.things(ids.first(1), ask.call("h2")).size },
    }
    puts "#{pages} pages of #{body.lines.size} lines, #{others} other notes, #{passes} passes each, milliseconds"
    work.each do |name, call|
      gave = 0
      took = Array.new(passes) do
        start = Time.instant
        gave = call.call
        (Time.instant - start).total_milliseconds
      end
      first = took[0]
      took.sort!
      puts "#{name.ljust(24)} gave #{gave.to_s.rjust(6)}  first #{first.round(1)}  median #{took[passes // 2].round(1)}  max #{took.last.round(1)}"
    end
  ensure
    reader.close
  end
ensure
  db.close
  File.delete?(path)
end
