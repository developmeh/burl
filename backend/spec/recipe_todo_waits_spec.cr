require "./spec_helper"

# Which todo.txt lines start their recipe by themselves (Paul, REVIEW 2894):
# the ones a person wrote in this computer's window. Any other line that is
# due waits for a press. Each example says what was predicted.

class Burl::Recipe::TodoLines
  # Makes the upgrade pass raise an error that is not the database's.
  class_property? tw_fail = false

  def self.passed!(conn : DB::Connection, device : String) : Nil
    raise ArgumentError.new("no") if tw_fail?
    previous_def
  end
end

private TW_DAY  = "2099-01-05"
private TW_LINE = "Run [[Tidy]] due:2099-01-05 rec:1d"

private class Waits
  getter db : Burl::Database
  getter notes : Burl::Notes
  getter tidy : Burl::Note
  getter acceptance : Burl::Recipe::Acceptance
  getter device : String

  def initialize(@db, @device = "device-a")
    @notes = Burl::Notes.new(@db.db)
    @tidy = @notes.all.find { |note| note.title == "Tidy" } ||
            @notes.create(nil, "Tidy", format: "recipe", body: "Recipe: Tidy\n  Rename [[Target]] to \"Tidied\"")
    @acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes, @device)
  end

  # The notebook as a person has it: a recipe they accepted.
  def self.accepted(db : Burl::Database) : Waits
    waits = new(db)
    waits.notes.create(nil, "Target")
    waits.acceptance.accept!(waits.tidy.id)
    waits
  end

  def todo(*lines : String) : Int64
    @notes.create(nil, "Todo", format: "todotxt", body: lines.join('\n')).id
  end

  def lines(id : Int64) : Array(String)
    @notes.find(id).not_nil!.body.split('\n')
  end

  def line_id(note : Int64, row : Int32 = 0) : String
    @notes.blocks.of(note)[row].stable_id
  end

  def digest(text : String) : Bytes
    @acceptance.lines.parts(text).not_nil!.digest
  end

  # One due check on `day`: how many recipes it ran.
  def check(day : String = TW_DAY) : Int32
    now = Time.parse("#{day} 09:00", "%F %H:%M", Time::Location::UTC)
    log = Burl::Recipe::Schedule::TableRunLog.new(@db.db)
    Burl::Recipe::TodoSchedule.run_all!(@notes, @acceptance, log, now, @device).size
  end

  def press(id : String, text : String) : Bool
    Burl::Recipe::TodoSchedule.press!(@notes, @acceptance, id, digest(text))
  end

  def rows : Array(String)
    @db.db.query_all("SELECT note_stable_id FROM recipe_acceptance WHERE device = ? ORDER BY 1", @device, as: String)
  end
end

private def with_waits(&)
  with_test_db { |db| yield Waits.accepted(db) }
end

# As a notebook of the last release is, whose accept wrote no other row.
private def tw_before_upgrade!(db : Burl::Database) : Nil
  db.db.exec("DELETE FROM recipe_acceptance WHERE note_stable_id = ? OR note_stable_id LIKE 'line:%'", Burl::Recipe::TodoLines::PASSED)
end

# `db` saved, closed and opened again, as this computer's own (`DeviceId`).
private def tw_reopened(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield Waits.new(db, Burl::DeviceId.current)
  ensure
    db.close
  end
end

describe "a due todo.txt line" do
  # Predicted: nothing runs, the line stays as it was, and it is still due.
  it "waits when no person wrote it on this computer" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE)
      waits.check.should eq 0
      waits.lines(todo).should eq [TW_LINE]
      Burl::Recipe::TodoSchedule.due_lines(waits.notes, waits.acceptance, TW_DAY).size.should eq 1
      Burl::Recipe::TodoSchedule.entries(waits.notes, waits.acceptance, TW_DAY).should be_empty
    end
  end

  it "runs by itself when a person wrote it, and so does the next one it writes" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE)
      spec_typed!(waits.notes, waits.acceptance, todo)
      waits.check.should eq 1
      waits.check("2099-01-06").should eq 1
      waits.lines(todo).size.should eq 3
    end
  end

  # Predicted: another computer's record says nothing here.
  it "waits on another computer than the one it was written on" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE)
      spec_typed!(waits.notes, waits.acceptance, todo)
      other = Waits.new(waits.db, "device-b")
      other.acceptance.accept!(other.tidy.id)
      other.check.should eq 0
    end
  end

  # Predicted: each of the three parts, changed by another writer under the
  # line's own id, makes it wait. Any other word does not.
  it "waits once its recipe, its date or its rec: was changed by someone else" do
    {TW_LINE.sub("[[Tidy]]", "[[Other]]")            => 0,
     TW_LINE.sub("due:2099-01-05", "due:2099-01-04") => 0,
     TW_LINE.sub("rec:1d", "rec:+1d")                => 0,
     TW_LINE.sub("Run", "Please run")                => 1}.each do |changed, runs|
      with_waits do |waits|
        other = waits.notes.create(nil, "Other", format: "recipe", body: "Recipe: Other\n  Rename [[Target]] to \"Other's\"")
        waits.acceptance.accept!(other.id)
        todo = waits.todo(TW_LINE)
        spec_typed!(waits.notes, waits.acceptance, todo)
        waits.notes.set_body_lines(todo, [{waits.line_id(todo).as(String?), changed}])
        waits.check.should eq runs
      end
    end
  end

  # Predicted: the link names another recipe after the renames, so it waits.
  it "waits once its link names another recipe" do
    with_waits do |waits|
      todo = waits.todo("Run [[Later]] due:2099-01-05")
      spec_typed!(waits.notes, waits.acceptance, todo)
      later = waits.notes.create(nil, "Later", format: "recipe", body: "Recipe: Later\n  Rename [[Target]] to \"Later on\"")
      waits.acceptance.accept!(later.id)
      waits.check.should eq 0
    end
  end
end

describe "a press on a waiting line" do
  it "makes the line the person's, so the next check runs it, and its next line too" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE)
      waits.press(waits.line_id(todo), TW_LINE).should be_true
      waits.check.should eq 1
      waits.check("2099-01-06").should eq 1
    end
  end

  # Predicted: three days are due. One press runs one of them, and the next
  # line waits for its own press.
  it "starts one run, however many days the line is behind" do
    with_waits do |waits|
      todo = waits.todo("Run [[Tidy]] due:2099-01-03 rec:+1d")
      waits.press(waits.line_id(todo), waits.lines(todo)[0]).should be_true
      waits.check.should eq 1
      3.times { waits.check.should eq 0 }
      waits.lines(todo)[1].should eq "Run [[Tidy]] due:2099-01-04 rec:+1d"
      waits.press(waits.line_id(todo, 1), waits.lines(todo)[1]).should be_true
      waits.check.should eq 1
    end
  end

  # Predicted: the control for the example above. A person's own line catches
  # up by itself, a day at each check, as it always did.
  it "is not needed for the days a person's own line is behind" do
    with_waits do |waits|
      todo = waits.todo("Run [[Tidy]] due:2099-01-03 rec:+1d")
      spec_typed!(waits.notes, waits.acceptance, todo)
      4.times.map { waits.check }.sum.should eq 3
    end
  end

  # Predicted: refused, and nothing recorded, for each.
  it "does nothing when the line is gone, ticked, or asks for something else by now" do
    {TW_LINE.sub("rec:1d", "rec:9d"), "x 2099-01-05 #{TW_LINE}", nil}.each do |now|
      with_waits do |waits|
        todo = waits.todo(TW_LINE)
        id = waits.line_id(todo)
        shown = waits.digest(TW_LINE)
        waits.notes.set_body_lines(todo, now ? [{id.as(String?), now}] : [{nil.as(String?), "Walk"}])
        Burl::Recipe::TodoSchedule.press!(waits.notes, waits.acceptance, id, shown).should be_false
        waits.acceptance.lines.stored(id).should be_nil
      end
    end
  end
end

describe "a line that was ticked" do
  # Predicted: unticked by anyone but the person, it waits. The date has a
  # run already, so before this the line was ticked again and its next line
  # written again.
  it "waits when someone else unticks it" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE)
      spec_typed!(waits.notes, waits.acceptance, todo)
      waits.check.should eq 1
      first = waits.line_id(todo)
      waits.notes.set_body_lines(todo, [{first.as(String?), TW_LINE}])
      waits.check.should eq 0
      waits.lines(todo).should eq [TW_LINE]
    end
  end

  it "has its record back when the person unticks it in the window" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE)
      id = waits.line_id(todo)
      spec_typed!(waits.notes, waits.acceptance, todo)
      waits.acceptance.lines.ticked!(id)
      waits.check.should eq 0
      waits.acceptance.lines.unticked!(id, TW_LINE.sub("rec:1d", "rec:2d"))
      waits.check.should eq 0
      waits.acceptance.lines.unticked!(id, TW_LINE)
      waits.check.should eq 1
    end
  end

  it "gets no record from an untick when it never had one" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE)
      waits.acceptance.lines.unticked!(waits.line_id(todo), TW_LINE)
      waits.check.should eq 0
    end
  end

  # Predicted: a line someone put there under the id the next line would
  # have is not the person's.
  it "gives no record to a next line that was there already" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE)
      spec_typed!(waits.notes, waits.acceptance, todo)
      id = Burl::Recipe::TodoSchedule.next_line_id(waits.tidy, TW_DAY, waits.line_id(todo))
      waits.notes.set_body_lines(todo, [{waits.line_id(todo).as(String?), TW_LINE}, {id.as(String?), "Run [[Tidy]] due:2099-01-04"}])
      waits.check.should eq 1
      waits.acceptance.lines.stored(id).should be_nil
      waits.check("2099-01-06").should eq 0
    end
  end
end

describe "the upgrade, for the todo.txt lines already in a notebook (choice B)" do
  # Predicted: the line that was there runs. One written after the opening
  # waits, and so does one that came in with a merge.
  it "counts the lines that were there as the person's, and none that come later" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      waits = Waits.new(db, Burl::DeviceId.current)
      waits.notes.create(nil, "Target")
      waits.acceptance.accept!(waits.tidy.id)
      todo = waits.todo(TW_LINE, "x 2099-01-02 Run [[Tidy]] due:2099-01-02", "Walk due:2099-01-05")
      tw_before_upgrade!(db)
      db.save
      with_scratch_path do |copy_path|
        db.publish_copy_to(copy_path)
        db.close
        # The copy, changed elsewhere: a line of its own, dated yesterday.
        copy = Burl::Database.open(copy_path)
        theirs = Burl::Notes.new(copy.db)
        theirs.create(nil, "Theirs", format: "todotxt", body: "Run [[Tidy]] due:2099-01-04")
        copy.save
        copy.close
        tw_reopened(path) do |mine|
          mine.rows.should contain("line:#{mine.line_id(todo)}")
          mine.rows.count(&.starts_with?("line:")).should eq 1
          mine.db.import_from!(copy_path)
          mine.notes.all.count { |note| note.title == "Theirs" }.should eq 1
          mine.check.should eq 1
          mine.lines(todo)[0].should start_with "x "
          mine.notes.all.find! { |note| note.title == "Theirs" }.body.should eq "Run [[Tidy]] due:2099-01-04"
        end
      end
    end
  end

  # Predicted: the copy has this computer's accept and no pass, so opening
  # it records its lines there. No row comes over with the merge, and its
  # line waits here.
  it "leaves no record here for the lines of a copy the merge opened" do
    with_scratch_path do |path|
      with_scratch_path do |copy_path|
        db = Burl::Database.create(path)
        waits = Waits.new(db, Burl::DeviceId.current)
        waits.notes.create(nil, "Target")
        waits.acceptance.accept!(waits.tidy.id)
        db.save
        db.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        Burl::Notes.new(copy.db).create(nil, "Theirs", format: "todotxt", body: "Run [[Tidy]] due:2099-01-04")
        tw_before_upgrade!(copy)
        copy.save
        copy.close
        before = waits.rows
        db.import_from!(copy_path)
        waits.rows.should eq before
        waits.check.should eq 0
        db.close
      end
    end
  end

  # Predicted: a line an agent wrote before the first accept waits after it.
  it "passes no line in a notebook whose first accept comes later" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      waits = Waits.new(db, Burl::DeviceId.current)
      waits.notes.create(nil, "Target")
      waits.todo(TW_LINE)
      db.save
      db.close
      tw_reopened(path) do |mine|
        mine.rows.should be_empty # an opening alone writes nothing
        mine.acceptance.accept!(mine.tidy.id)
      end
      tw_reopened(path, &.check.should(eq(0)))
    end
  end

  # Predicted: the pass is each computer's own. This one's accept is not in
  # the notebook, so it writes nothing.
  it "writes nothing where only another computer accepted a recipe" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      waits = Waits.new(db, "device-b")
      waits.notes.create(nil, "Target")
      waits.acceptance.accept!(waits.tidy.id)
      waits.todo(TW_LINE)
      tw_before_upgrade!(db)
      db.save
      db.close
      tw_reopened(path, &.rows.should(be_empty))
    end
  end

  # Predicted: before the pass, a check that only reads counts them, so the
  # timer opens the notebook and the pass is made. Nothing runs on that count:
  # what starts a recipe asks for the record.
  it "is counted ahead by a check that only reads, and starts nothing before it is made" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE)
      tw_before_upgrade!(waits.db)
      Burl::Recipe::TodoSchedule.expected(waits.notes, waits.acceptance, TW_DAY).size.should eq 1
      Burl::Recipe::TodoSchedule.entries(waits.notes, waits.acceptance, TW_DAY).should be_empty
      waits.check.should eq 0
      waits.lines(todo).should eq [TW_LINE]
    end
  end

  # Predicted: a pass that cannot be made leaves no row, the notebook opens
  # and its lines wait, one written after it too. The next opening makes it.
  {"the database's" => "SELECT RAISE(ABORT, 'no')", "another" => nil}.each do |whose, body|
    it "leaves every line waiting when it fails with #{whose} error, and opens the notebook" do
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        waits = Waits.new(db, Burl::DeviceId.current)
        waits.notes.create(nil, "Target")
        waits.acceptance.accept!(waits.tidy.id)
        todo = waits.todo(TW_LINE)
        tw_before_upgrade!(db)
        db.db.exec("CREATE TRIGGER tw_no BEFORE INSERT ON recipe_acceptance WHEN new.note_stable_id LIKE 'line:%' BEGIN #{body}; END") if body
        db.save
        db.close
        pass = Burl::Migrate.opening
        begin
          Burl::Recipe::TodoLines.tw_fail = body.nil?
          tw_reopened(path) do |mine|
            mine.rows.any?(&.starts_with?("line:")).should be_false
            mine.check.should eq 0
            mine.lines(todo).should eq [TW_LINE]
            mine.db.db.exec("DROP TRIGGER tw_no") if body
            mine.db.save
          end
        ensure
          Burl::Recipe::TodoLines.tw_fail = false
          Burl::Migrate.opening = pass
        end
        tw_reopened(path, &.check.should(eq(1)))
      end
    end
  end

  # Predicted: every program of the desktop that opens a notebook makes the
  # pass, because each requires the whole backend, which sets it. The phone's
  # engine does not, and runs no recipe.
  it "is made by each desktop program" do
    Burl::Migrate.opening.should_not be_nil
    root = File.join(__DIR__, "..", "src")
    File.read(File.join(root, "burl.cr")).should contain %(require "./burl/recipe"\n)
    {"backend.cr", "mcp.cr"}.each { |entry| File.read(File.join(root, entry)).should contain %(require "./burl"\n) }
  end

  # Predicted: a second opening finds the pass done and writes no row.
  it "is made once" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      waits = Waits.new(db, Burl::DeviceId.current)
      waits.notes.create(nil, "Target")
      waits.acceptance.accept!(waits.tidy.id)
      db.save
      db.close
      tw_reopened(path) { |mine| mine.todo(TW_LINE); mine.db.save }
      tw_reopened(path, &.check.should(eq(0)))
    end
  end
end

describe "what a person's edit in the window records" do
  # Predicted: only the lines they changed. The one someone else wrote is in
  # both lists, and stays without a record.
  it "is for the lines the edit changed" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE, "Water plants")
      theirs, mine = waits.line_id(todo), waits.line_id(todo, 1)
      now = "Water plants [[Tidy]] due:2099-01-05"
      waits.acceptance.lines.edited!([{theirs, TW_LINE}, {mine, "Water plants"}], [{theirs, TW_LINE}, {mine, now}])
      waits.acceptance.lines.stored(theirs).should be_nil
      waits.acceptance.lines.yours?(mine, now).should be_true
    end
  end

  # Predicted: another word of a waiting line is no change to what it asks
  # for, and its date is.
  it "is for what the line asks for, not for its other words" do
    with_waits do |waits|
      id = waits.line_id(waits.todo(TW_LINE))
      waits.acceptance.lines.wrote!(id, TW_LINE, "(A) #{TW_LINE}")
      waits.acceptance.lines.stored(id).should be_nil
      later = TW_LINE.sub("01-05", "01-06")
      waits.acceptance.lines.wrote!(id, TW_LINE, later)
      waits.acceptance.lines.yours?(id, later).should be_true
    end
  end

  # Predicted: Enter before a waiting line, or moving it, puts its words
  # under another id. They are still not the person's. Their own line keeps
  # its record's effect when it moves the same way.
  it "does not come from moving a waiting line onto another id" do
    with_waits do |waits|
      id = waits.line_id(waits.todo(TW_LINE))
      moved = "0" * 32
      lines = waits.acceptance.lines
      lines.edited!([{id, TW_LINE}], [{id, ""}, {moved, TW_LINE}])
      lines.stored(moved).should be_nil
      lines.record!(id, TW_LINE)
      lines.edited!([{id, TW_LINE}], [{id, ""}, {moved, TW_LINE}])
      lines.yours?(moved, TW_LINE).should be_true
    end
  end

  # Predicted: the person's own line runs after each of the ways they can
  # rearrange it: other words, Enter before it, Enter after it, moved down, and
  # moved past a line that asks for the same and waits.
  it "is kept by a line of the person's through other words, Enter and a move" do
    spare = "f" * 32
    {
      "other words"         => ->(id : String) { [{id, "(A) Please run [[Tidy]] today due:2099-01-05 rec:1d +home"}] },
      "Enter before it"     => ->(id : String) { [{id, ""}, {spare, TW_LINE}] },
      "Enter after it"      => ->(id : String) { [{id, TW_LINE}, {spare, ""}] },
      "its end split off"   => ->(id : String) { [{id, "Run [[Tidy]] due:2099-01-05"}, {spare, "rec:1d"}] },
      "its start split off" => ->(id : String) { [{id, "Please"}, {spare, "run [[Tidy]] due:2099-01-05 rec:1d"}] },
      "moved down"          => ->(id : String) { [{spare, "Walk"}, {id, TW_LINE}] },
    }.each do |how, edit|
      with_waits do |waits|
        todo = waits.todo(TW_LINE)
        spec_typed!(waits.notes, waits.acceptance, todo)
        id = waits.line_id(todo)
        after = edit.call(id)
        waits.notes.set_body_lines(todo, after.map { |line, text| {line.as(String?), text} })
        waits.acceptance.lines.edited!([{id, TW_LINE}], after)
        {how, waits.check}.should eq({how, 1})
      end
    end
  end

  it "is kept by a line of the person's moved past one that asks for the same and waits" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE, TW_LINE)
      mine, theirs, moved = waits.line_id(todo), waits.line_id(todo, 1), "f" * 32
      lines = waits.acceptance.lines
      lines.record!(mine, TW_LINE)
      lines.edited!([{mine, TW_LINE}, {theirs, TW_LINE}], [{theirs, TW_LINE}, {moved, TW_LINE}])
      lines.yours?(moved, TW_LINE).should be_true
      lines.yours?(theirs, TW_LINE).should be_false
    end
  end

  # Predicted: a tick uses the record up, an untick gives it back, and an
  # untick that also changes the date records the new one.
  it "follows a tick and an untick" do
    with_waits do |waits|
      id = waits.line_id(waits.todo(TW_LINE))
      lines = waits.acceptance.lines
      ticked = "x 2099-01-05 #{TW_LINE}"
      lines.record!(id, TW_LINE)
      lines.wrote!(id, TW_LINE, ticked)
      lines.yours?(id, TW_LINE).should be_false
      lines.wrote!(id, ticked, TW_LINE)
      lines.yours?(id, TW_LINE).should be_true
      lines.wrote!(id, TW_LINE, ticked)
      later = TW_LINE.sub("01-05", "01-06")
      lines.wrote!(id, ticked, later)
      lines.yours?(id, later).should be_true
    end
  end

  # Predicted: a line ticked by another program has its record used up at the
  # next due check, so the untick after it makes the line wait.
  it "is used up at a due check when someone else ticked the line" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE)
      spec_typed!(waits.notes, waits.acceptance, todo)
      id = waits.line_id(todo).as(String?)
      waits.notes.set_body_lines(todo, [{id, "x #{TW_LINE}"}])
      waits.check.should eq 0
      waits.notes.set_body_lines(todo, [{id, TW_LINE}])
      waits.check.should eq 0
      waits.lines(todo).should eq [TW_LINE]
    end
  end
end

describe "a line the person deleted" do
  # Predicted: its record goes with it, so the same line back under its id by
  # another writer waits. One that only moved to another note keeps its own.
  it "has no record when it comes back some other way" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE, "Walk")
      spec_typed!(waits.notes, waits.acceptance, todo)
      id, walk = waits.line_id(todo), waits.line_id(todo, 1)
      waits.acceptance.lines.edited!([{id, TW_LINE}, {walk, "Walk"}], [{walk, "Walk"}])
      waits.acceptance.lines.stored(id).should_not be_nil # still in the notebook
      waits.notes.set_body_lines(todo, [{walk.as(String?), "Walk"}])
      waits.acceptance.lines.edited!([{id, TW_LINE}, {walk, "Walk"}], [{walk, "Walk"}])
      waits.acceptance.lines.stored(id).should be_nil
      waits.notes.set_body_lines(todo, [{walk.as(String?), "Walk"}, {id.as(String?), TW_LINE}])
      waits.check.should eq 0
    end
  end
end

describe "Burl::Recipe::TodoLint.waiting" do
  # Predicted: the due line with no record, alone. Not the person's own, not
  # one due later, not a ticked one, not one with no saved id.
  it "marks the due lines that wait, with no word underlined" do
    with_waits do |waits|
      lines = [TW_LINE, "Mine [[Tidy]] due:2099-01-05", "Later [[Tidy]] due:2099-01-06",
               "x Done [[Tidy]] due:2099-01-05", "Unsaved [[Tidy]] due:2099-01-05"]
      todo = waits.notes.create(nil, "Todo", format: "todotxt", body: lines.join('\n')).id
      ids = waits.notes.blocks.of(todo).map(&.stable_id.as(String?))
      waits.acceptance.lines.record!(ids[1].not_nil!, lines[1])
      ids[4] = nil
      marks = Burl::Recipe::TodoLint.waiting(lines.join('\n'), ids, waits.notes, waits.acceptance, TW_DAY)
      marks.map { |mark| {mark.line, mark.start, mark.stop, mark.message, mark.waits} }.should eq [
        {1, 4, 4, "This computer has no record that you wrote this line, so it waits for you.", true},
      ]
    end
  end
end

describe "a date that is not a date, on a line no person wrote here" do
  # Predicted: `BadDates` marks each, and none waits, also where another
  # `due:` on the line is a date that has come. A `t:` is not the date the
  # line waits for, so that line has both: it is due, and only a press runs it.
  it "has its own mark for a due:, and never the one of a line that waits" do
    with_waits do |waits|
      lines = {"Run [[Tidy]] due:2098-02-30", "Run [[Tidy]] due:tomorrow", "Run [[Tidy]] due:tomorrow due:2099-01-05",
               "Run [[Tidy]] due:2099-01-05 due:tomorrow", "Run [[Tidy]] due:2098-02-30 due:2099-01-05", TW_LINE,
               "Run [[Tidy]] t:2098-02-30 due:2099-01-05"}
      todo = waits.todo(*lines)
      ids = waits.notes.blocks.of(todo).map(&.stable_id.as(String?))
      waiting = Burl::Recipe::TodoLint.waiting(lines.join('\n'), ids, waits.notes, waits.acceptance, TW_DAY).map(&.line)
      bad = (1..lines.size).select { |i| Burl::BadDates.of(Todotxt.parse_line(lines[i - 1])).any?(&.key.==("due")) }
      (waiting & bad).should be_empty
      waiting.should contain 6
      waiting.should contain 7
      bad.should contain 1
      bad.should contain 2
    end
  end
end

# What burl 1.84.0 asks of `recipe_acceptance`, word for word (its
# acceptance.cr): it opens the same notebook, whose format did not change.
describe "burl 1.84.0 and the rows for lines" do
  it "reads a recipe's own row, and never one of a line" do
    with_waits do |waits|
      todo = waits.todo(TW_LINE)
      spec_typed!(waits.notes, waits.acceptance, todo)
      waits.rows.size.should eq 3
      {"SELECT accepted_at FROM recipe_acceptance WHERE note_stable_id = ? AND device = ?",
       "SELECT reach FROM recipe_acceptance WHERE note_stable_id = ? AND device = ?"}.each do |sql|
        waits.db.db.query_all(sql, waits.tidy.stable_id, "device-a", as: String).size.should eq 1
        todo_note = waits.notes.find(todo).not_nil!
        waits.db.db.query_all(sql, todo_note.stable_id, "device-a", as: String).should be_empty
      end
      # Its accept, taken back and given again, leaves the lines' rows.
      waits.acceptance.accept!(waits.tidy.id)
      waits.notes.set_body(waits.tidy.id, "Recipe: Tidy\n  Archive [[Target]]")
      waits.acceptance.accepted?(waits.tidy.id).should be_false
      waits.rows.size.should eq 3
      # A purged recipe or todo.txt note takes no other row with it.
      Burl::Deleted.trash!(waits.notes, todo)
      waits.rows.size.should eq 3
    end
  end
end
