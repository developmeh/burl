require "./spec_helper"

# A merge and a revert make every note's links again. `#relink_all!` does
# each piece of that once; these hold that it answers as a `#sync_links!`
# of every note does, and that its work per note does not grow with the
# number of notes.

private RA_TABLE = "## Filed calls\n| Task | Date |\n|---|---|\n| Call the bank @calls | 2026-12-08 |"

private def ra_note(notes : Burl::Notes, title : String, body : String = "text", format : String = "markdown") : Burl::Note
  notes.create(nil, title, format: format, body: body)
end

private def ra_first_line(notes : Burl::Notes, note : Burl::Note) : String
  notes.blocks.of(note.id).first.stable_id
end

# A notebook as a merge can leave it: bodies final, the link rows missing
# or wrong, and a heading renamed with its recipes not yet told.
private def ra_build(path : String) : Nil
  created = Burl::Database.create(path)
  notes = Burl::Notes.new(created.db)
  dup = ra_note(notes, "Dup", "older")
  ra_note(notes, "Dup", "newer")
  ra_note(notes, "Asks", "[[Dup]] and [[dup]] and [[Arrives]] and [[Dup::#{dup.stable_id}]]")
  ra_note(notes, "Arrives")

  source = ra_note(notes, "Source", "moved line\nstays")
  target = ra_note(notes, "Destination", "there")
  moved = ra_first_line(notes, source)
  ra_note(notes, "Holds", "![[Source::#{moved}]]")

  deep = ra_note(notes, "Deep", "the line")
  middle = ra_note(notes, "Middle", "![[Deep::#{ra_first_line(notes, deep)}]]")
  ra_note(notes, "Outer", "![[Middle::#{ra_first_line(notes, middle)}]] and [[Deep]]")

  back = ra_note(notes, "Restored")
  ra_note(notes, "Points back", "[[Restored::#{back.stable_id}]] [[Restored]]")
  Burl::Deleted.trash!(notes, back.id)
  Burl::Deleted.restore!(notes, back.id)

  log = ra_note(notes, "Calls log", RA_TABLE)
  heading = ra_first_line(notes, log)
  step = %(Find table named "Filed calls::#{heading}" in [[Calls log]] as filed)
  week = ra_note(notes, "Calls this week", "Recipe: Calls this week\n  #{step}", "recipe")
  ra_note(notes, "Calls in a page", "see [[Calls log]]\n\n```recipe\nRecipe: In a page\n  #{step}\n```")
  away = ra_note(notes, "Calls put away", "Recipe: Put away\n  #{step}", "recipe")
  Burl::Deleted.trash!(notes, away.id)
  ra_note(notes, "Calls of its own", RA_TABLE.sub("Filed", "Own") + "\n\n```recipe\nRecipe: Own\n  Find table named \"Old own::x\" in [[Calls of its own]] as own\n```")

  # A step that remembers the line id of a heading in a relinked note, and one
  # accept each for it and for the recipe that pins a table's name.
  plan = ra_note(notes, "Plan", "## Costs\n\ntext")
  costs = ra_first_line(notes, plan)
  step = %(Add text "New" to heading named "Costs" in [[Plan]])
  bound = Burl::Recipe::PlaceRefs.bind(notes, "Recipe: Spend\n  #{step}") || raise "the heading was not remembered"
  raise "no id in #{bound}" unless bound.includes?(costs)
  spend = ra_note(notes, "Spend", bound, "recipe")
  acceptance = Burl::Recipe::Acceptance.new(created.db, notes)
  [spend, week].each { |recipe| raise "#{recipe.title} was not accepted" unless acceptance.accept!(recipe.id) }

  conn = created.db
  own = notes.blocks.of(notes.all.find!(&.title.==("Calls of its own")).id).first.stable_id
  conn.exec "UPDATE blocks SET text = replace(text, 'Old own::x', ?) WHERE text LIKE '%Old own::x%'", "Old own::#{own}"
  conn.exec "UPDATE notes SET body = replace(body, 'Old own::x', ?) WHERE body LIKE '%Old own::x%'", "Old own::#{own}"
  # The line moves under its embed, and the heading is renamed, both behind the links' back.
  conn.exec "UPDATE blocks SET note_id = ?, ordinal = 'zzzz' WHERE stable_id = ?", target.id, moved
  conn.exec "UPDATE notes SET body = 'stays' WHERE id = ?", source.id
  conn.exec "UPDATE notes SET body = 'there\nmoved line' WHERE id = ?", target.id
  conn.exec "UPDATE blocks SET text = '## Calls filed' WHERE stable_id = ?", heading
  conn.exec "UPDATE notes SET body = replace(body, '## Filed calls', '## Calls filed') WHERE id = ?", log.id
  conn.exec "UPDATE blocks SET text = '## Spend' WHERE stable_id = ?", costs
  conn.exec "UPDATE notes SET body = replace(body, '## Costs', '## Spend') WHERE id = ?", plan.id
  conn.exec "DELETE FROM links"
  conn.exec "INSERT INTO links (src_id, dst_id, kind) VALUES (?, ?, 'ref')", dup.id, log.id
  created.save
ensure
  created.try &.close
end

private def ra_state(notes : Burl::Notes) : Array(String)
  state = [] of String
  notes.session.query("SELECT src_id, dst_id, kind FROM links ORDER BY 1, 2, 3") do |rs|
    rs.each { state << "#{rs.read(Int64)} -> #{rs.read(Int64)} #{rs.read(String)}" }
  end
  notes.all(including_views: true).sort_by!(&.id).each { |note| state << "#{note.id} #{note.title}: #{note.body}" }
  notes.session.query("SELECT note_stable_id, hex(recipe_hash), accepted_at FROM recipe_acceptance ORDER BY 1") do |rs|
    rs.each { state << "accept #{rs.read(String)} #{rs.read(String)} #{rs.read(String)}" }
  end
  state
end

# The notebook at *path* copied, opened, and yielded.
private def ra_copy(path : String, name : String, &) : Array(String)
  copy = "#{path}.#{name}"
  File.copy(path, copy)
  db = Burl::Database.open(copy)
  begin
    notes = Burl::Notes.new(db.db)
    yield notes
    ra_state(notes)
  ensure
    db.close
  end
end

lib LibSQLite3
  fun progress_handler = sqlite3_progress_handler(db : SQLite3, instructions : Int32, callback : Void* -> Int32, data : Void*)
end

# The virtual machine instructions SQLite runs for a relink of *count*
# pages, an index note that links them all and embeds one, and a recipe,
# for each page. A count of work, the same on a loaded machine.
private def ra_work_per_note(count : Int32) : Float64
  steps = 0_i64
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    count.times { |i| ra_note(notes, "Page #{i}") }
    ra_note(notes, "Index", String.build { |io| count.times { |i| io << "- [[Page " << i << "]]\n" }; io << "![[Page 0]]" })
    log = ra_note(notes, "Calls log", RA_TABLE)
    ra_note(notes, "Calls", "Recipe: Calls\n  Find table named \"Filed calls::#{ra_first_line(notes, log)}\" in [[Calls log]] as filed", "recipe")
    handle = db.db.using_connection(&.as(SQLite3::Connection).to_unsafe)
    counter = Box.box(pointerof(steps))
    LibSQLite3.progress_handler(handle, 1, ->(data : Void*) { Box(Pointer(Int64)).unbox(data).value &+= 1; 0 }, counter)
    notes.relink_all!
    LibSQLite3.progress_handler(handle, 0, ->(_data : Void*) { 0 }, Pointer(Void).null)
  end
  steps.to_f / count
end

describe "Notes#relink_all!" do
  it "answers as a sync of every note does" do
    path = File.tempname("burl-relink-all", ".burl")
    begin
      ra_build(path)
      before = ra_copy(path, "before") { }
      each = ra_copy(path, "each") do |notes|
        2.times { notes.all(including_views: true).each { |n| notes.sync_links!(n.id, notes.find(n.id).not_nil!.body) } }
      end
      whole = ra_copy(path, "whole", &.relink_all!)
      whole.should eq each
      whole.should_not eq before
      # The recipe and the fence follow the heading; the recipe in Deleted keeps its text.
      whole.count(&.includes?("Calls filed::")).should eq 2
      whole.count(&.includes?("\"Own calls::")).should eq 1
      whole.count(&.includes?(%(heading named "Spend::))).should eq 1
      # The two recipes' rows, and the mark `accept!` leaves for dated lines.
      whole.count(&.starts_with?("accept ")).should eq 3
      whole.count { |line| line.starts_with?("accept ") && !before.includes?(line) }.should eq 2
    ensure
      Dir.glob("#{path}*").each { |file| File.delete(file) }
    end
  end

  it "does work per note that does not grow with the number of notes" do
    small = ra_work_per_note(100)
    large = ra_work_per_note(400)
    large.should be <= small * 1.5
  end
end
