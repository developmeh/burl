require "./spec_helper"

# Undoing a run whose steps build on each other (note 2883; burl-writequeue
# and burl-recipeiter, 2026-12-22). A note's hash covers the notes under
# it, so a run that makes a note and then writes under it changes a hash an
# earlier step of its own recorded. That was taken for somebody's edit, and
# the undo was not allowed. Somebody's edit still stops it. Each example's
# comment says what was predicted before it first ran.

private RRU_DAY = Time.utc(2026, 12, 22)

private def rru_run(notes : Burl::Notes, steps : Array(String)) : Burl::Recipe::Run
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan("Recipe: r\n#{steps.map { |step| "  #{step}" }.join('\n')}", "recipe", vocabulary, nil)
  raise "did not plan: #{plan}" if plan.is_a?(String)
  Burl::Recipe::Run.new(notes, plan, vocabulary, RRU_DAY)
end

# The root hash, and every note as a person reads it.
private def rru_state(db : Burl::Database, notes : Burl::Notes)
  {db.merkle.root_hash, notes.all.map { |n| {n.id, n.title, n.body, n.parent_id, n.archived?} }.sort_by!(&.[0])}
end

private def rru_find(notes : Burl::Notes, title : String) : Burl::Note
  notes.all.find! { |note| note.title == title }
end

# Projects with one note under it, an Inbox of two tasks, an empty Today
# an Archive and a Deleted, so that no step has to make the section.
private def rru_notebook(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    projects = notes.create(nil, "Projects")
    notes.create(projects.id, "Garden", body: "Dig")
    notes.create(nil, "Inbox", "Buy soil\nRead [[Page]] again", format: "todotxt")
    notes.create(nil, "Today", format: "todotxt")
    notes.archive_section!
    notes.deleted_section!
    yield db, notes
  end
end

private RRU_HOME = %(Make markdown note "Home" under [[Projects]] as home)
private RRU_PAGE = %(Make markdown note "Page" under home as page)

describe "undoing a run whose steps build on each other" do
  # Predicted: each run does what it says, and its undo leaves the root
  # hash and every note as they were.
  {
    "makes a note under one it made"            => [RRU_HOME, RRU_PAGE],
    "makes two notes under one it made"         => [RRU_HOME, RRU_PAGE, %(Make plain note "Two" under home)],
    "makes a note three deep"                   => [RRU_HOME, RRU_PAGE, %(Make plain note "Deep" under page)],
    "renames a note, then makes one under it"   => [%(Rename [[Projects]] to "Work" as work), %(Make plain note "Page" under work)],
    "renames a note under one it made"          => [RRU_HOME, RRU_PAGE, %(Rename page to "Leaf")],
    "archives a note out of one it made"        => [RRU_HOME, RRU_PAGE, "Archive page"],
    "moves a note out of one it made"           => [RRU_HOME, RRU_PAGE, "Move page under [[Today]]"],
    "deletes a note out of one it made"         => [RRU_HOME, RRU_PAGE, "Delete page"],
    "moves tasks into a note under one it made" => [RRU_HOME, %(Make todo.txt note "List" under home as list),
                                                    "Move tasks from [[Inbox]] to list"],
    # The make binds the link in the line the first step moved.
    "makes a note that a line it moved links"      => ["Move tasks from [[Inbox]] to [[Today]]", %(Make plain note "Page" under [[Projects]])],
    "copies a template that a line it moved links" => ["Move tasks from [[Inbox]] to [[Today]]", %(Make note "Page" under [[Projects]] from template [[Garden]])],
  }.each do |what, steps|
    it "takes back a run that #{what}" do
      rru_notebook do |db, notes|
        before = rru_state(db, notes)
        run = rru_run(notes, steps)
        run.run!
        run.records.compact_map(&.reason).should be_empty
        run.status.done?.should be_true
        rru_state(db, notes).should_not eq(before)
        run.undo!
        rru_state(db, notes).should eq(before)
        db.merkle.consistent?.should be_true
      end
    end
  end

  # Predicted: an edit made between the two makes was not the run's. The
  # first make's own check finds it, and nothing is undone, the second
  # make included, though its turn came first.
  {
    "edits the note"       => ->(notes : Burl::Notes, home : Int64) { notes.append_body(home, "Mine"); nil },
    "adds a note under it" => ->(notes : Burl::Notes, home : Int64) { notes.create(home, "Mine"); nil },
    "renames it"           => ->(notes : Burl::Notes, home : Int64) { notes.rename(home, "Mine"); nil },
  }.each do |what, edit|
    it "is not allowed when somebody #{what} between the two makes" do
      rru_notebook do |db, notes|
        run = rru_run(notes, [RRU_HOME, RRU_PAGE])
        run.step!
        edit.call(notes, rru_find(notes, "Home").id)
        run.step!
        run.status.done?.should be_true
        after = rru_state(db, notes)
        error = expect_raises(Burl::Verbs::Refused, "changed since the run wrote it") { run.undo! }
        error.message.to_s.should start_with("Line 2 (Make markdown note) could not be undone, so nothing was: ")
        rru_state(db, notes).should eq(after)
      end
    end

    # Predicted: the same after the run, found before any step is undone.
    it "is not allowed when somebody #{what} after the run" do
      rru_notebook do |db, notes|
        run = rru_run(notes, [RRU_HOME, RRU_PAGE])
        run.run!
        edit.call(notes, rru_find(notes, "Home").id)
        after = rru_state(db, notes)
        error = expect_raises(Burl::Verbs::Refused, "changed since the run wrote it") { run.undo! }
        error.message.to_s.should_not contain("Line ")
        rru_state(db, notes).should eq(after)
      end
    end
  end

  # Predicted: a note the run only made something under is not the run's, so
  # an edit to it, or to a note beside the new one, does not stop the undo.
  it "leaves alone what somebody did to a note the run did not write" do
    rru_notebook do |db, notes|
      run = rru_run(notes, [RRU_HOME, RRU_PAGE])
      run.run!
      notes.append_body(rru_find(notes, "Projects").id, "Mine")
      notes.append_body(rru_find(notes, "Garden").id, "Mine")
      run.undo!
      notes.all.map(&.title).should_not contain("Home")
      rru_find(notes, "Projects").body.should contain("Mine")
      rru_find(notes, "Garden").body.should contain("Mine")
      db.merkle.consistent?.should be_true
    end
  end
end

describe "the links a make bound" do
  # Predicted: the make bound the link in Inbox, which the run did not
  # write. Somebody adds a line there. The undo is allowed, the link waits
  # for a Page again, and the new line stays.
  {
    "note.make_markdown" => %(Make markdown note "Page" under [[Projects]]),
    "note.from_template" => %(Make note "Page" under [[Projects]] from template [[Garden]]),
  }.each do |verb, step|
    it "are taken back with it, by #{verb}" do
      rru_notebook do |_db, notes|
        inbox = rru_find(notes, "Inbox")
        run = rru_run(notes, [step])
        run.run!
        run.records.compact_map(&.reason).should be_empty
        notes.find(inbox.id).not_nil!.body.should contain("[[Page::")
        notes.append_body(inbox.id, "Mine")
        run.undo!
        body = notes.find(inbox.id).not_nil!.body
        body.should start_with("Buy soil\nRead [[Page]] again\n")
        body.should contain("Mine")
      end
    end
  end
end

# burl-writequeue, 2026-12-22: a step by hand that the lock refuses is
# refused, not queued. Queued, it was not counted as done, and pressing
# again made a second note.
describe "a Make note step while another program holds the lock" do
  # Predicted: the step raises, the queue holds nothing and no note is
  # there; run again once the lock is gone, it makes one note. Without
  # `atomically` the make goes in the queue.
  it "is refused, and makes one note when it is run again" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        notes = Burl::Notes.new(db.db)
        notes.show_waiting!
        notes.create(nil, "Projects")
        queue = Burl::WriteQueue.attach(db.db, path)
        run = rru_run(notes, [RRU_HOME])
        refused = holding_the_write_lock(path) do
          Burl::WriteTransaction.with_busy_timeout(0) { expect_raises(SQLite3::Exception) { run.step! } }
        end
        refused.should_not be_a(Burl::Queued)
        queue.waiting?.should be_false
        file = Burl::WriteQueue.path_for(path)
        Burl::WriteQueue.read(file).lines.should be_empty if File.exists?(file)
        notes.all.map(&.title).should eq(["Projects"])

        run.step!
        run.records.compact_map(&.reason).should be_empty
        run.status.done?.should be_true
        notes.all.count(&.title.== "Home").should eq(1)
      ensure
        Burl::WriteQueue.detach(db.db)
        db.close
        File.delete?(Burl::WriteQueue.path_for(path))
      end
    end
  end
end
