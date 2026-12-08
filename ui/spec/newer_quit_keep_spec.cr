require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# BUG NEWERQUITLOSS (plan 285; Paul's answer on REVIEW 1083). A notebook
# whose live tree a newer burl wrote opens with its editor live (#563), and
# each save is refused with a flash. Text typed there used to be dropped at
# quit, with nothing said: it reached neither the note nor the recovered
# folder. It is kept there now, under `Recovered::Why::Newer`.
#
# The unknown-schema half is in unknown_schema_app_spec.cr, through that
# file's seam, because no real gesture into an editor opens on such a file.

NQ_SENTENCE = "was written by a newer burl, so burl opened it read-only and could not write this text to it. " \
              "burl kept it here, and wrote it to no note.\n"

NQ_TABLE = "| A | B |\n| --- | --- |\n| one | two |\n"

# A notebook whose "Beta" note a newer burl wrote: its live-tree object is
# spelled in a note tag one past this build's, which is all
# `Merkle#live_tree_from_the_future?` looks for (migrate_spec's
# `wind_tree_forward`, for one note). "Alpha" is left in this build's tag.
private def nq_newer_db(alpha_body = "alpha text", &)
  with_test_dir do |dir|
    path = File.join(dir, "ahead.burl")
    seed = Burl::Database.create(path)
    notes = Burl::Notes.new(seed.db)
    notes.create(nil, "Alpha", body: alpha_body)
    beta = notes.create(nil, "Beta", body: "beta text")
    seed.save
    seed.close
    raw = DB.open("sqlite3://#{URI.encode_path(path)}")
    begin
      future = "burl-note-v#{Burl::Merkle.note_tags.max_of { |t| Burl::Merkle.split_tag(t).not_nil![1] } + 1}"
      hex, body = raw.query_one("SELECT hex(o.hash), o.body FROM objects o JOIN note_hashes h ON h.hash = o.hash WHERE h.note_id = ?",
        beta.id, as: {String, String})
      ahead = "#{future.bytesize}:#{future}," + body.byte_slice(body.index(',').not_nil! + 1)
      hash = Burl::Merkle.digest(ahead)
      raw.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
        Burl::Merkle.bin(hash), ahead.bytesize, ahead
      raw.exec "UPDATE note_hashes SET hash = ? WHERE hex(hash) = ?", Burl::Merkle.bin(hash), hex
    ensure
      raw.close
    end
    db = Burl::Database.open(path)
    # And no write log this build can use (WLOG-8): with one, the window
    # keeps its saves there instead (`kept_while_open_spec.cr`). This spec
    # holds the read-only branch. Dropped after the open, whose migration
    # makes a missing log again, and the open's answers asked again, as a
    # render seed's are. A missing table is not an unknown object, so the
    # file stays a pure tag bump.
    DB.open("sqlite3://#{URI.encode_path(path)}") { |drop| drop.exec "DROP TABLE write_log" }
    Burl::SchemaKnowledge.remember!(db.db)
    begin
      yield db, path
    ensure
      db.close
    end
  end
end

private def nq_app(db : Burl::Database, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    recovered = File.join(dir, "recovered")
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = recovered
    begin
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.action_failure_io = IO::Memory.new
      yield app, recovered
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

private def nq_files(recovered : String) : Array(String)
  Dir.exists?(recovered) ? Dir.children(recovered).sort.map { |name| File.join(recovered, name) } : [] of String
end

private def nq_body(db : Burl::Database, title : String) : String
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }.body
end

private def nq_select(app : Burl::UI::App, db : Burl::Database, title : String) : Nil
  app.spec_select!(Burl::Notes.new(db.db).all.find! { |n| n.title == title }.id)
end

describe "quitting a notebook a newer burl wrote, with text typed (BUG NEWERQUITLOSS)" do
  it "keeps the text in the recovered folder, under the newer-burl sentence, and writes nothing" do
    nq_newer_db do |db, path|
      Burl::SchemaKnowledge.from_the_future?(db.db).should be_true     # the fixture fired
      Burl::SchemaKnowledge.unknown_objects_for(db.db).should be_empty # and is this arm, not the schema's
      before = File.read(path)
      nq_app(db) do |app, recovered|
        nq_select(app, db, "Alpha")
        app.spec_step("edit-body,type:typed into a newer file")
        app.mode.should eq(Burl::UI::App::Mode::EditBody) # #563: the editor opens here
        app.ready_to_quit?.should be_true
        app.shutdown!

        files = nq_files(recovered)
        files.size.should eq(1)
        File.basename(files.first).should end_with("-ahead-newer.md")
        text = File.read(files.first)
        text.should start_with("# Unsaved text from ahead.burl\n\n#{path} #{NQ_SENTENCE}")
        text.should contain(%(## The text of "Alpha"))
        text.should contain("typed into a newer file")
      end
      nq_body(db, "Alpha").should eq("alpha text")
      File.read(path).should eq(before)
    end
  end

  it "keeps a title being typed, and a second keep at shutdown writes no second file" do
    nq_newer_db do |db, path|
      before = File.read(path)
      nq_app(db) do |app, recovered|
        nq_select(app, db, "Alpha")
        app.spec_step("rename,type:Renamed in a newer file")
        app.mode.should eq(Burl::UI::App::Mode::Rename) # the rename field opens here
        app.spec_step("keep-open-edits")
        app.shutdown!

        files = nq_files(recovered)
        files.size.should eq(1)
        text = File.read(files.first)
        text.should contain(NQ_SENTENCE)
        text.should contain("Renamed in a newer file")
      end
      Burl::Notes.new(db.db).all.map(&.title).should contain("Alpha")
      File.read(path).should eq(before)
    end
  end

  # burl-support's K1 on b9dc9be0: committing the cell flushed the body,
  # the flush was refused, and the refusal left the keep before it read
  # anything, so the cell's text was dropped as before.
  it "keeps text typed into a table cell" do
    nq_newer_db(NQ_TABLE) do |db, path|
      before = File.read(path)
      nq_app(db) do |app, recovered|
        nq_select(app, db, "Alpha")
        app.spec_step(Burl::UI::App.table_cell_action(2))
        app.table_cell_focused?.should be_true # the fixture fired
        app.spec_step("type:typed into a cell")
        app.ready_to_quit?.should be_true
        app.shutdown!

        files = nq_files(recovered)
        files.size.should eq(1)
        text = File.read(files.first)
        text.should contain(NQ_SENTENCE)
        text.should contain(%(## The text of "Alpha"))
        text.should contain("typed into a cell")
      end
      nq_body(db, "Alpha").should eq(NQ_TABLE)
      File.read(path).should eq(before)
    end
  end

  # burl-support's L1 on lane-keepro 904634fc: the second keep wrote its
  # text over the first's, so the first text was gone from the file.
  it "keeps the first text when more is typed after a keep and the quit keeps again" do
    nq_newer_db do |db, path|
      before = File.read(path)
      nq_app(db) do |app, recovered|
        nq_select(app, db, "Alpha")
        app.spec_step("rename,type:Renamed in a newer file")
        app.spec_step("keep-open-edits")
        nq_files(recovered).size.should eq(1) # the fixture fired: the first keep wrote
        app.spec_step("edit-body,type:typed after the first keep")
        app.mode.should eq(Burl::UI::App::Mode::EditBody)
        app.shutdown!

        files = nq_files(recovered)
        files.size.should eq(1)
        text = File.read(files.first)
        text.should contain("Renamed in a newer file")
        text.should contain("typed after the first keep")
        text.scan("Renamed in a newer file").size.should eq(1)
      end
      File.read(path).should eq(before)
    end
  end

  # burl-support's S1: the same note typed in twice. Both texts are in the
  # file, the later one under a marked label.
  it "keeps both texts when the same note is typed in before and after a keep" do
    nq_newer_db do |db, path|
      nq_app(db) do |app, recovered|
        nq_select(app, db, "Alpha")
        app.spec_step("edit-body,type:first text")
        app.spec_step("keep-open-edits")
        app.spec_step("edit-body,type:second text")
        app.shutdown!

        text = File.read(nq_files(recovered).first)
        text.should contain("first text")
        text.should contain("second text")
        text.should contain(%(## The text of "Alpha" (kept again)))
      end
    end
  end

  # plan 285, NEWERQUITLOSS third keep: a rename stays open once kept, so
  # each later keep reads it again. A text kept under a marked label
  # ("(kept again)") must still be known as kept, or the next keep writes
  # it a third time under "(kept again) (kept again)".
  it "writes a text once however many more keeps find it unchanged" do
    nq_newer_db do |db, _path|
      nq_app(db) do |app, recovered|
        nq_select(app, db, "Alpha")
        app.spec_step("rename,type:first")
        app.spec_step("keep-open-edits")
        app.spec_step("type:second")
        app.spec_step("keep-open-edits")
        app.spec_step("keep-open-edits")
        app.shutdown!

        files = nq_files(recovered)
        files.size.should eq(1)
        text = File.read(files.first)
        text.scan("firstsecond").size.should eq(1)
        text.should_not contain("(kept again) (kept again)")
      end
    end
  end

  # burl-support's F2: the file is replaced whole, never truncated in place.
  it "writes into an existing recovered file through a temp file" do
    with_test_dir do |dir|
      ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
      into = File.join(dir, "kept.md")
      File.write(into, "first keep")
      File.write("#{into}.tmp", "stale")
      Burl::UI::Recovered.write!(File.join(dir, "n.burl"), [Burl::UI::Recovered::Entry.new("L", "T")],
        into: into, why: Burl::UI::Recovered::Why::Newer).should eq(into)
      File.read(into).should contain("T")
      File.exists?("#{into}.tmp").should be_false
      # A target that cannot be replaced (a directory) leaves nothing behind.
      blocked = File.join(dir, "blocked.md")
      Dir.mkdir(blocked)
      Burl::UI::Recovered.write!(File.join(dir, "n.burl"), [Burl::UI::Recovered::Entry.new("L", "T")],
        into: blocked, why: Burl::UI::Recovered::Why::Newer).should be_nil
      File.exists?("#{blocked}.tmp").should be_false
    ensure
      ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end

  # plan 285, NEWERQUITLOSS (burl-support on lane-uibugs): the keep dropped
  # the text from the window before the write was known to have worked.
  # A recovered folder that cannot be made stands for a full disk.
  it "leaves the typed text in the window when the keep's write fails" do
    nq_newer_db do |db, _path|
      nq_app(db) do |app, recovered|
        blocker = File.join(File.dirname(recovered), "a-file")
        File.write(blocker, "not a folder")
        ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
        nq_select(app, db, "Alpha")
        app.spec_step("edit-body,type:typed while the disk is full")
        app.body_editor.text.should contain("typed while the disk is full")
        app.spec_step("keep-open-edits")
        File.exists?(File.join(blocker, "recovered")).should be_false # the fixture fired: the write failed
        app.body_editor.text.should contain("typed while the disk is full")
        app.recovered_path.should be_nil
      end
    end
  end

  # plan 285, NEWERQUITLOSS-R2 (Paul: "Refuse the quit once, say so, and
  # keep the window open"): a quit whose keep failed is refused, and the
  # footer says so; the second quit goes through.
  it "refuses a quit once when the keep's write fails, and lets the second go through" do
    nq_newer_db do |db, _path|
      nq_app(db) do |app, recovered|
        blocker = File.join(File.dirname(recovered), "a-file")
        File.write(blocker, "not a folder")
        ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
        nq_select(app, db, "Alpha")
        app.spec_step("edit-body,type:typed while the disk is full")
        app.ready_to_quit?.should be_false
        File.exists?(File.join(blocker, "recovered")).should be_false # the fixture fired: the write failed
        app.link_status_refusal.should eq(Burl::UI::Footer::QUIT_NOT_KEPT)
        app.body_editor.text.should contain("typed while the disk is full")
        app.ready_to_quit?.should be_true
      end
    end
  end

  # burl-support's Q1: one refusal must not spend "once" for the rest of the
  # session. A keep that lands re-arms it, so a later failure is refused too.
  it "refuses again when a later keep fails after one landed" do
    nq_newer_db do |db, _path|
      nq_app(db) do |app, recovered|
        blocker = File.join(File.dirname(recovered), "a-file")
        File.write(blocker, "not a folder")
        ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
        nq_select(app, db, "Alpha")
        app.spec_step("edit-body,type:first text")
        app.ready_to_quit?.should be_false # refused: the once is spent
        ENV[Burl::UI::Recovered::DIR_ENV] = recovered
        app.spec_step("keep-open-edits")
        kept = app.recovered_path.not_nil! # the fixture fired: a keep landed
        # The file can no longer be replaced, which is how a later write fails.
        File.delete(kept)
        Dir.mkdir(kept)
        app.spec_step("edit-body,type:second text")
        app.ready_to_quit?.should be_false # refused again, not spent
      end
    end
  end

  # The control: a keep that lands is not refused, and says nothing.
  it "does not refuse a quit whose keep landed" do
    nq_newer_db do |db, _path|
      nq_app(db) do |app, _recovered|
        nq_select(app, db, "Alpha")
        app.spec_step("edit-body,type:typed into a newer file")
        app.ready_to_quit?.should be_true
        app.link_status_refusal.should be_nil
      end
    end
  end

  it "keeps nothing when nothing was typed" do
    nq_newer_db do |db, path|
      before = File.read(path)
      nq_app(db) do |app, recovered|
        nq_select(app, db, "Alpha")
        app.ready_to_quit?.should be_true
        app.shutdown!
        nq_files(recovered).should be_empty
      end
      File.read(path).should eq(before)
    end
  end

  # The control: the same steps on a notebook this build wrote write the
  # text into the note and keep nothing.
  it "leaves a writable notebook's quit as it was" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Alpha", body: "alpha text")
      nq_app(db) do |app, recovered|
        app.read_only?.should be_false
        nq_select(app, db, "Alpha")
        app.spec_step("edit-body,type:typed into a writable file")
        app.ready_to_quit?.should be_true
        app.shutdown!
        nq_files(recovered).should be_empty
      end
      nq_body(db, "Alpha").should contain("typed into a writable file")
    end
  end

  it "leaves a writable notebook's table cell as it was" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Alpha", body: NQ_TABLE)
      nq_app(db) do |app, recovered|
        nq_select(app, db, "Alpha")
        app.spec_step(Burl::UI::App.table_cell_action(2))
        app.table_cell_focused?.should be_true # the fixture fired
        app.spec_step("type:typed into a writable cell")
        app.ready_to_quit?.should be_true
        app.shutdown!
        nq_files(recovered).should be_empty
      end
      nq_body(db, "Alpha").should contain("typed into a writable cell")
    end
  end
end

# The control on the sentences: the six reasons that were there before
# this one say what they said. Pinned literally, off the source at
# 6884ca2c.
describe "the recovered file's first paragraph, for the six earlier reasons" do
  now = Time.local(2026, 11, 1, 9, 30, 0)
  nb = "/n/notes.burl"
  {
    Burl::UI::Recovered::Why::Replaced => "/n/notes.burl was replaced on disk by another file at 2026-11-01 09:30:00, before this text was written to it. burl kept it here instead, and wrote it to neither file.\n",
    Burl::UI::Recovered::Why::Away     => "/n/notes.burl was not at its path at 2026-11-01 09:30:00 (it was moved or deleted), so this text could not be written to it. burl kept it here. If the notebook came back while burl was open, it may be there too.\n",
    Burl::UI::Recovered::Why::Remarks  => "burl was closed at 2026-11-01 09:30:00 while these remarks were being typed in /n/notes.burl. A remark is added to its line only with [add], so burl kept them here and wrote none of them. To add one, open the note, find the line, and add the remark again.\n",
    Burl::UI::Recovered::Why::Archived => %(/n/notes.burl: the note "T" was archived by another program at 2026-11-01 09:30:00, before this text was written to it. burl kept it here, and wrote it to no note.\n),
    Burl::UI::Recovered::Why::Deleted  => %(/n/notes.burl: the note "T" was deleted by another program at 2026-11-01 09:30:00, before this text was written to it. burl kept it here, and wrote it to no note.\n),
    Burl::UI::Recovered::Why::FromHome => %(/n/notes.burl: the guidance of "T" comes from home and is read-only in this fork, so this text could not be written to it. Something else took the window at 2026-11-01 09:30:00. burl kept it here, and wrote it to no note.\n),
  }.each do |reason, sentence|
    it "is unchanged for #{reason}" do
      Burl::UI::Recovered.render(nb, [] of Burl::UI::Recovered::Entry, now, reason, archived_title: "T")
        .should eq("# Unsaved text from notes.burl\n\n#{sentence}")
    end
  end
end
