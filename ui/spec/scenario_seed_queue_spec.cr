require "./spec_helper"
require "../src/burl_ui/*"

# The render harness's queue seed (plan 2623 slice 4, frame q4-3):
# `external/<name>.queue` reaches burl-ui as `BURL_UI_SEED_QUEUE`, and the
# seed writes it through `Burl::WriteQueue` before the window attaches its
# queue, so the file's header names the scenario's own notebook.

# A notebook with note "Kept", made at a fresh path. Yields the database
# and the note's stable id.
private def ssq_notebook(&)
  with_test_dir do |dir|
    path = File.join(dir, "n.burl")
    db = Burl::Database.create(path)
    begin
      note = Burl::Notes.new(db.db).create(nil, "Kept", "first line", format: "markdown")
      yield db, note.stable_id
    ensure
      db.close
    end
  end
end

private def ssq_queue_path(db : Burl::Database) : String
  Burl::WriteQueue.path_for(db.path)
end

describe "the render harness's queue seed (plan 2623 slice 4)" do
  it "writes a rename into a queue file made for this notebook, and lets go of it for the window" do
    ssq_notebook do |db, stable|
      Burl::UI::ScenarioSeed.queue!(db, "rename:Kept:Groceries\n")
      contents = Burl::WriteQueue.read(ssq_queue_path(db))
      contents.header.notebook.should eq(Burl::Identity::Link.notebook_of(db.db))
      contents.lines.size.should eq(1)
      line = contents.lines.first
      {line.kind, line.note, line.base, line.change}.should eq({"rename", stable, "Kept".to_json, "Groceries".to_json})
      # Let go: the window attaches it, and lands it as a close left it.
      queue = Burl::WriteQueue.attach(db.db, db.path)
      begin
        queue.changes_waiting.should eq(1)
        queue.land!(Burl::Notes.new(db.db)).emptied.should be_true
      ensure
        Burl::WriteQueue.detach(db.db)
      end
      db.db.query_one("SELECT title FROM notes WHERE stable_id = ?", stable, as: String).should eq("Groceries")
    end
  end

  it "is what the seed's environment variable carries, through the seed's one entry point" do
    ssq_notebook do |db, _stable|
      previous = ENV[Burl::UI::ScenarioSeed::QUEUE_ENV_VAR]?
      ENV[Burl::UI::ScenarioSeed::QUEUE_ENV_VAR] = "-- a close left this\nrename:Kept:Groceries"
      begin
        Burl::UI::ScenarioSeed.apply!(db, nil)
      ensure
        previous ? (ENV[Burl::UI::ScenarioSeed::QUEUE_ENV_VAR] = previous) : ENV.delete(Burl::UI::ScenarioSeed::QUEUE_ENV_VAR)
      end
      Burl::WriteQueue.read(ssq_queue_path(db)).lines.map(&.kind).should eq(["rename"])
    end
  end

  it "writes an export a close left, after the rename before it, as the window keeps one" do
    ssq_notebook do |db, _stable|
      Burl::UI::ScenarioSeed.queue!(db, "rename:Kept:Groceries\naction:export-markdown:n-markdown")
      lines = Burl::WriteQueue.read(ssq_queue_path(db)).lines
      lines.map(&.kind).should eq(["rename", "action"])
      export = Burl::UI::App::QueuedExport.from_json(lines.last.change)
      {export.action, export.path}.should eq({"export-markdown", File.join(File.dirname(db.path), "n-markdown")})
    end
  end

  it "writes an import a close left, as the window keeps one" do
    ssq_notebook do |db, _stable|
      Burl::UI::ScenarioSeed.queue!(db, "action:import-copy:copy.burl")
      import = Burl::UI::App::QueuedImport.from_json(Burl::WriteQueue.read(ssq_queue_path(db)).lines.last.change)
      {import.action, import.path, import.origin, import.rebuild, import.title}.should eq({"import-copy", File.join(File.dirname(db.path), "copy.burl"), nil, false, "Import from a copy"})
    end
  end

  it "writes nothing for a line that is not a rename, or a title no note has" do
    ssq_notebook do |db, _stable|
      Burl::UI::ScenarioSeed.queue!(db, "rename:Kept:Groceries\nmove:Kept:Elsewhere")
      File.exists?(ssq_queue_path(db)).should be_false
      Burl::UI::ScenarioSeed.queue!(db, "rename:Nobody:Groceries")
      File.exists?(ssq_queue_path(db)).should be_false
      Burl::UI::ScenarioSeed.queue!(db, "action:compact:n.burl")
      File.exists?(ssq_queue_path(db)).should be_false
    end
  end

  it "writes nothing when there is no seed" do
    ssq_notebook do |db, _stable|
      Burl::UI::ScenarioSeed.queue!(db, nil)
      Burl::UI::ScenarioSeed.queue!(db, "\n-- nothing\n")
      File.exists?(ssq_queue_path(db)).should be_false
    end
  end
end
