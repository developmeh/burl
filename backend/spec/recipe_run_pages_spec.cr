require "./spec_helper"

# Plan 430, note 2897 unit 3: a list call works on the lines of its notes in
# memory and writes each note once, at its end. The first group is what
# changes with it; the second is what has to stay as it was, and was green
# before it. Each example's prediction is written beside it.

private PG_DAY = Time.utc(2026, 12, 22)

# How often a note's lines were read from the file.
class Burl::Blocks
  class_property pg_reads = 0

  def of(session : DB::Database | DB::Connection, note_id : Int64) : Array(Block)
    Burl::Blocks.pg_reads += 1
    previous_def
  end
end

private def pg_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id)
  raise "did not plan: #{steps}" if steps.is_a?(String)
  Burl::Recipe::Run.new(notes, steps, vocabulary, PG_DAY)
end

private def pg_done(run : Burl::Recipe::Run) : Nil
  run.run!
  {run.status.to_s, run.records.flat_map(&.leaves).find(&.outcome.failed?).try(&.reason)}.should eq({"Done", nil})
end

private def pg_lines(notes : Burl::Notes, note : Burl::Note) : Array({String, String})
  notes.blocks.of(note.id).map { |block| {block.stable_id, block.text} }
end

private def pg_last(db : Burl::Database) : Int64
  db.db.scalar("SELECT MAX(seq) FROM note_log").as(Int64)
end

# The history entries since `seq`: each note's title and what it says.
private def pg_history(db : Burl::Database, seq : Int64) : Array({String, String})
  db.db.query_all("SELECT n.title, l.kind FROM note_log l JOIN notes n ON n.stable_id = l.note WHERE l.seq > ? ORDER BY n.title, l.seq",
    seq, as: {String, String})
end

private def pg_notes(notes : Burl::Notes) : {Burl::Note, Burl::Note, Burl::Note}
  {notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home\n  two sheets\nRead a book +fun\nAsk [[Ann]] +home\nPay rent +home"),
   notes.create(nil, "Today", format: "todotxt", body: "Walk +health"),
   notes.create(nil, "Filed", format: "markdown", body: "| Task | Date |\n| --- | --- |")}
end

private PG_MOVE = "Recipe: R\n  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]"

# A person's own verb that goes through a list, with `steps` for each task.
private def pg_file(steps : String) : String
  "Recipe: R\n" \
  "  Tasks of [[Inbox]] with project \"home\" as home\n" \
  "  File home\n\n" \
  "Verb: File {task: task}\n" \
  "  Doc: Files one task.\n" \
  "  task: the task\n" \
  "#{steps}\n\n" \
  "Verb: File {items: tasks}\n" \
  "  Doc: Files the first, then the rest.\n" \
  "  items: the tasks\n" \
  "  Decompose items as task and others\n" \
  "  File task\n" \
  "  File others\n\n" \
  "Verb: File {items: no tasks}\n" \
  "  Doc: Nothing is left.\n" \
  "  items: the tasks"
end

private PG_FILE = pg_file("  Move task to [[Today]]\n  Add a row to [[Filed]] from task")

# A verb whose second step for each row is no change of lines: it makes a
# note.
private PG_PAGES = "Recipe: R\n" \
                   "  Rows of [[Team]] as team\n" \
                   "  Welcome team\n\n" \
                   "Verb: Welcome {person: row}\n" \
                   "  Doc: Logs one person and makes a page.\n" \
                   "  person: the row\n" \
                   "  Add text \"{person}\" to [[Log]]\n" \
                   "  Make note \"{name}\" under [[People]] from template [[Person]] with person\n\n" \
                   "Verb: Welcome {team: rows}\n" \
                   "  Doc: The first person, then the rest.\n" \
                   "  team: the rows\n" \
                   "  Decompose team as person and others\n" \
                   "  Welcome person\n" \
                   "  Welcome others\n\n" \
                   "Verb: Welcome {team: no rows}\n" \
                   "  Doc: No one is left.\n" \
                   "  team: the rows"

private PG_CLOSE = "Recipe: R\n" \
                   "  Notes of [[Box]] as kids\n" \
                   "  Close kids\n\n" \
                   "Verb: Close {kid: note}\n" \
                   "  Doc: Closes one note.\n" \
                   "  kid: the note\n" \
                   "  Add text \"Closed\" to kid\n" \
                   "  Archive kid\n\n" \
                   "Verb: Close {kids: notes}\n" \
                   "  Doc: Closes the first, then the rest.\n" \
                   "  kids: the notes\n" \
                   "  Decompose kids as kid and others\n" \
                   "  Close kid\n" \
                   "  Close others\n\n" \
                   "Verb: Close {kids: no notes}\n" \
                   "  Doc: Nothing is left.\n" \
                   "  kids: the notes"

private def pg_team(notes : Burl::Notes, second : String) : {Burl::Note, Burl::Note}
  notes.create(nil, "Team", format: "markdown",
    body: "| name | due |\n| --- | --- |\n| Ana | 2026-12-01 |\n| #{second} | 2026-12-02 |\n| Cy | 2026-12-03 |")
  notes.create(nil, "Person", format: "markdown", body: "Due: {due}")
  {notes.create(nil, "Log", format: "markdown", body: "Start"), notes.create(nil, "People", format: "markdown", body: "")}
end

describe "a list call writes each note once (note 2897 unit 3)" do
  # Predicted: three tasks move, and each of the two notes has one new
  # entry. Before, each had three.
  it "gives each note one history entry" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, today, _ = pg_notes(notes)
      run = pg_run(notes, PG_MOVE)
      since = pg_last(db)
      pg_done(run)
      notes.find(inbox.id).not_nil!.body.should eq("Read a book +fun")
      notes.find(today.id).not_nil!.body.should eq("Walk +health\nBuy stamps +home\n  two sheets\nAsk [[Ann]] +home\nPay rent +home")
      pg_history(db, since).should eq([{"Inbox", "save"}, {"Today", "save"}])
    end
  end

  # Predicted: the same for a person's own verb of two steps, whose three
  # notes have one entry each.
  it "gives each note one history entry for a person's own verb" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, _, filed = pg_notes(notes)
      run = pg_run(notes, PG_FILE)
      since = pg_last(db)
      pg_done(run)
      notes.find(filed.id).not_nil!.body.lines.size.should eq(5)
      pg_history(db, since).should eq([{"Filed", "save"}, {"Inbox", "save"}, {"Today", "save"}])
    end
  end

  # Predicted: undo gives back every line under its own id, and is one
  # entry in each note's history too.
  it "undoes in one write for each note, with every line's own id" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      all = pg_notes(notes).to_a
      before = all.map { |note| pg_lines(notes, note) }
      run = pg_run(notes, PG_FILE)
      pg_done(run)
      since = pg_last(db)
      run.undo!
      all.map { |note| pg_lines(notes, note) }.should eq(before)
      pg_history(db, since).should eq([{"Filed", "save"}, {"Inbox", "save"}, {"Today", "save"}])
    end
  end

  # Predicted: what a scheduled run writes with a step (its count) is
  # written once for the list call, inside its write, and counts that call
  # and not the step after it. Before, it was written for each of the six
  # steps in it.
  it "counts a list call once, in its own write" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, today, _ = pg_notes(notes)
      run = pg_run(notes, PG_FILE.sub("  File home\n", "  File home\n  Add text \"After\" to [[Today]]\n"))
      seen = [] of {Int32, Int32}
      run.landing = ->(conn : DB::Connection) do
        moved = conn.scalar("SELECT COUNT(*) FROM blocks WHERE note_id = ? AND text LIKE '%+home'", today.id).as(Int64)
        seen << {run.steps_written(landing: true), moved.to_i}
        nil
      end
      pg_done(run)
      seen.should eq([{1, 3}, {2, 3}])
    end
  end
end

# How often lines are read when `count` tasks are moved, previewed or run.
private def pg_reads(count : Int32, body : String, run : Bool) : Int32
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox", format: "todotxt", body: (1..count).join('\n') { |i| "Task #{i} +home" })
    notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
    made = pg_run(notes, body)
    Burl::Blocks.pg_reads = 0
    run ? pg_done(made) : made.preview.size.should(eq(2))
    Burl::Blocks.pg_reads
  end
end

describe "a list is planned with each note read once (note 2897 unit 3)" do
  # Predicted: as many reads for 40 tasks as for 10. Planning read both
  # notes again for every task, five times for a Move, before the run began.
  {"burl's": PG_MOVE, "a person's": pg_file("  Move task to [[Today]]")}.each do |whose, body|
    {preview: false, run: true}.each do |what, run|
      it "in the #{what} of #{whose} verb" do
        few = pg_reads(10, body, run)
        few.should be > 0
        pg_reads(40, body, run).should eq(few)
      end
    end
  end

  # Predicted: the same for a list that also makes a note for each task, whose
  # preview changes more than lines: planning writes nothing, so it keeps the
  # lines it has read.
  it "in the preview of a list that also makes notes" do
    body = pg_file("  Make markdown note \"{task}\" under [[Today]]\n  Move task to [[Today]]")
    few = pg_reads(10, body, false)
    few.should be > 0
    pg_reads(40, body, false).should eq(few)
  end

  # Predicted: what is changed between the plan and the next one is seen, and
  # a preview leaves no pages behind.
  it "and read again for the next plan" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, today, _ = pg_notes(notes)
      made = pg_run(notes, PG_MOVE)
      made.preview
      notes.pages.should be_nil
      notes.set_body(today.id, "Walk +health\nPay rent +home")
      pg_done made
      notes.find(inbox.id).not_nil!.body.should eq("Read a book +fun\nPay rent +home")
      notes.find(today.id).not_nil!.body.should eq("Walk +health\nPay rent +home\nBuy stamps +home\n  two sheets\nAsk [[Ann]] +home")
    end
  end
end

# Everything a note holds that a Move could touch: its text, each line with
# its id, and each remark as it stands.
private def pg_whole(db : Burl::Database, id : Int64) : {String, Array({String, String}), Array(String), Array(Int64)}
  notes = Burl::Notes.new(db.db)
  note = notes.find(id).not_nil!
  remarks = notes.annotations(id).map(&.inspect).sort!
  {note.body, pg_lines(notes, note), remarks, notes.links_out(id).map(&.id).sort!}
end

describe "a list call over 2,000 tasks (note 2897 unit 3)" do
  # Predicted: after the Move the Inbox keeps its one other line. After the
  # undo both notes are as before it: every line under its own id, the
  # remark on a task that moved, on one that stayed and on one in the target,
  # and the link in a moved task. Asked of the file on a fresh handle.
  it "is taken back whole by its undo: lines, ids, remarks and links" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Ann")
      tasks = (1..2000).map { |i| i % 100 == 0 ? "Ask [[Ann]] #{i} +home\n  about #{i}" : "Task #{i} +home" }
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Read a book +fun\n#{tasks.join('\n')}").id
      today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health").id
      { {inbox, 0}, {inbox, 700}, {inbox, 2020}, {today, 0} }.each do |id, line|
        notes.annotate(id, notes.blocks.of(id)[line].stable_id, "Remark on line #{line}")
      end
      before = {pg_whole(db, inbox), pg_whole(db, today)}
      before.map(&.[2].size).should eq({3, 1})
      run = pg_run(notes, PG_MOVE)
      pg_done run
      after = {pg_whole(db, inbox), pg_whole(db, today)}
      after[0][0].should eq("Read a book +fun")
      after[1][1].size.should eq(2021)
      run.undo!
      {pg_whole(db, inbox), pg_whole(db, today)}.should eq(before)
    end
  end
end

describe "a list call reads and leaves what it did before (note 2897 unit 3)" do
  # Predicted: the second list is what the first left in Today, the line that
  # was there and the three that came, though the plan was made before either
  # ran. A subtask goes with its task and is no row of its own. The last two
  # steps read Filed as the second list left it, so nothing is left to move.
  it "gives a later step the notes as the run has changed them" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, today, filed = pg_notes(notes)
      pg_done pg_run(notes, "#{PG_MOVE}\n  Tasks of [[Today]] as now\n  Add rows to [[Filed]] from now\n  Tasks of now not in [[Filed]] as left\n  Move left to [[Inbox]]")
      notes.find(inbox.id).not_nil!.body.should eq("Read a book +fun")
      notes.find(today.id).not_nil!.body.lines.first.should eq("Walk +health")
      notes.find(filed.id).not_nil!.body.lines.skip(2).map(&.split(" | ").first.lchop("| ")).should eq(
        ["Walk +health", "Buy stamps +home", "Ask [[Ann]] +home", "Pay rent +home"])
    end
  end

  # Predicted: each task's third step reads Today with that task in it, and
  # moves it on, so all three end in Done, in order, and Today is as it was.
  it "shows a later step what an earlier one in the list did" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, today, _ = pg_notes(notes)
      done = notes.create(nil, "Done", format: "todotxt", body: "")
      pg_done pg_run(notes, pg_file("  Move task to [[Today]]\n  Tasks of [[Today]] with project \"home\" as here\n  Move here to [[Done]]"))
      notes.find(done.id).not_nil!.body.should eq("Buy stamps +home\n  two sheets\nAsk [[Ann]] +home\nPay rent +home")
      notes.find(today.id).not_nil!.body.should eq("Walk +health")
    end
  end

  # Predicted: the second of two tasks with one text finds the first in
  # Today, beside the one that was there, and stays in the Inbox.
  it "finds a task an earlier item moved already there" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Call Mom +home\n(A) Call Mom +home")
      today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
      pg_done pg_run(notes, PG_MOVE)
      notes.find(inbox.id).not_nil!.body.should eq("(A) Call Mom +home")
      notes.find(today.id).not_nil!.body.should eq("Walk +health\nCall Mom +home")
    end
  end

  # Predicted: the first "Call Mom" goes through Today to Done. The second
  # finds Today without it, so it gets there, and stays, since Done has it.
  it "forgets a task that left a note again" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Call Mom +home\n(A) Call Mom +home")
      today = notes.create(nil, "Today", format: "todotxt", body: "")
      done = notes.create(nil, "Done", format: "todotxt", body: "")
      pg_done pg_run(notes, pg_file("  Move task to [[Today]]\n  Tasks of [[Today]] with project \"home\" as here\n  Move here to [[Done]]"))
      {inbox, today, done}.map { |note| notes.find(note.id).not_nil!.body }.should eq({"", "(A) Call Mom +home", "Call Mom +home"})
    end
  end

  # Predicted: each note gets its line and is archived after it. Written
  # later, the line would meet an archived note, which takes none.
  it "writes a note's lines before a step that archives it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box")
      kids = %w(One Two).map { |title| notes.create(box.id, title, format: "markdown", body: "Text") }
      pg_done pg_run(notes, PG_CLOSE)
      kids.each do |kid|
        after = notes.find(kid.id).not_nil!
        {after.archived?, after.body.lines.reject(&.empty?)}.should eq({true, ["Text", "Closed"]})
      end
    end
  end

  # Predicted: a heading an earlier step wrote is found by its line's id, so
  # each task's text goes under its own heading.
  it "writes under a heading the same item made" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      pg_notes(notes)
      log = notes.create(nil, "Log", format: "markdown", body: "Start")
      pg_done pg_run(notes, pg_file("  Add text \"# {task}\" to [[Log]]\n  Add text \"Under {task}\" to heading named \"{task}\" in [[Log]]"))
      notes.find(log.id).not_nil!.body.lines.reject(&.empty?).should eq(["Start", "# Buy stamps +home", "Under Buy stamps +home",
                                                                         "# Ask [[Ann]] +home", "Under Ask [[Ann]] +home", "# Pay rent +home", "Under Pay rent +home"])
    end
  end

  # Predicted: the day a note was changed is the day of the line the list
  # gave it, not the one the file had.
  it "reads the day a note was changed after an earlier step changed it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box")
      %w(One Two).each { |title| notes.create(box.id, title, format: "markdown", body: "Text") }
      log = notes.create(nil, "Log", format: "markdown", body: "")
      db.db.exec "UPDATE notes SET updated_at = '2020-01-05T12:00:00.000Z'"
      pg_done pg_run(notes, PG_CLOSE.sub("  Archive kid", "  Add text \"{kid.updated}\" to [[Log]]"))
      days = notes.find(log.id).not_nil!.body.lines.reject(&.empty?)
      {days.size, days.any?(&.starts_with?("2020"))}.should eq({2, false})
    end
  end

  # Predicted: each row goes under the last one of the first table, above
  # the text and the table after it, and a task the table had, or got from
  # an earlier item, is not added again. A pipe in a task is one cell.
  it "adds rows to the end of the right table, and none twice" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox", format: "todotxt", body: "Pay rent +home\nTea | milk +home\n(A) Tea | milk +home\nCall Mom +home")
      filed = notes.create(nil, "Filed", format: "markdown",
        body: "Kept:\n\n| Task | Date |\n| --- | --- |\n| Pay rent +home | 2026-12-01 |\n\nOther text\n\n| Who |\n| --- |\n| Ana |")
      pg_done pg_run(notes, pg_file("  Add a row to [[Filed]] from task"))
      notes.find(filed.id).not_nil!.body.should eq(
        "Kept:\n\n| Task | Date |\n| --- | --- |\n| Pay rent +home | 2026-12-01 |\n| Tea \\| milk +home | 2026-12-22 |\n" \
        "| Call Mom +home | 2026-12-22 |\n\nOther text\n\n| Who |\n| --- |\n| Ana |")
    end
  end

  # Predicted: two lines above the table before each row move it down, and
  # the next row still goes under the last: the rows stand together.
  it "finds the table again after another step changed its note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      pg_notes(notes)
      made = notes.create(nil, "Log", format: "markdown", body: "# Rows\n\n| Task |\n| --- |")
      pg_done pg_run(notes, pg_file("  Add text before heading named \"Rows\" in [[Log]]:\n    \"\"\"\n    Before {task}\n    and after\n    \"\"\"\n  Add a row to [[Log]] from task"))
      log = notes.find(made.id).not_nil!
      log.body.lines.select(&.starts_with?('|')).should eq(["| Task |", "| --- |", "| Buy stamps +home |", "| Ask [[Ann]] +home |", "| Pay rent +home |"])
      log.body.lines.count(&.starts_with?("Before")).should eq(3)
    end
  end

  # Predicted: a link in a moved task leaves with it.
  it "leaves the links of both notes right" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      ann = notes.create(nil, "Ann")
      pg_notes(notes)
      run = pg_run(notes, PG_MOVE)
      notes.backlinks(ann.id).map(&.title).should eq(["Inbox"])
      pg_done(run)
      notes.backlinks(ann.id).map(&.title).should eq(["Today"])
      run.undo!
      notes.backlinks(ann.id).map(&.title).should eq(["Inbox"])
    end
  end

  # Predicted: a list whose steps also make a note leaves the same lines
  # and the same pages, and one undo takes both back.
  it "runs a step that makes a note between steps that write lines" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      log, people = pg_team(notes, "Ben")
      before = pg_lines(notes, log)
      run = pg_run(notes, PG_PAGES)
      pg_done(run)
      notes.find(log.id).not_nil!.body.lines.reject(&.empty?).should eq(["Start", "Ana", "Ben", "Cy"])
      notes.children(people.id).map { |page| {page.title, page.body} }
        .should eq([{"Ana", "Due: 2026-12-01"}, {"Ben", "Due: 2026-12-02"}, {"Cy", "Due: 2026-12-03"}])
      run.undo!
      pg_lines(notes, log).should eq(before)
      notes.children(people.id).should be_empty
    end
  end

  # Predicted: the second row has no name, so its page is not allowed. The
  # list keeps nothing: no line in Log, no page, and no history entry.
  it "leaves nothing when an item fails, in the notes or their history" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      log, people = pg_team(notes, "")
      before = pg_lines(notes, log)
      run = pg_run(notes, PG_PAGES)
      since = pg_last(db)
      run.run!
      run.status.failed?.should be_true
      run.wrote?.should be_false
      notes.pages.should be_nil
      pg_lines(notes, log).should eq(before)
      notes.children(people.id).should be_empty
      pg_history(db, since).should be_empty
    end
  end
end
