require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 285, BUG KEEPEDITS (note 804): what a person was typing is kept,
# at quit and while the notebook is away.
#
# 1. A remark being typed -- the open editor, focused or not, and every
#    draft parked by leaving its line -- goes to the recovered folder at
#    quit, on every path. It is never committed: nothing is written to a
#    note until [add] (coordinator ruling, 2026-10-06), and a quit is not
#    an [add] (burl-fb, 2026-10-17).
# 2. A rename or a guidance edit refused because the notebook is away is
#    in the recovered folder from that refusal on, as a refused body
#    flush already is (`#keep_away_edits!`), not only at quit.
class Burl::UI::App
  def ke_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def ke_step(step : String) : Nil
    run_script(step)
  end

  # The frame loop's backstop for a refused write (`ui.cr`), which the
  # scripted steps here would otherwise raise through.
  def ke_gesture(step : String) : Nil
    run_script(step)
  rescue Burl::WriteRefused | Burl::PathEmptyRefused | Burl::Database::CheckpointBusy
    note_refused_write!
  end

  def ke_poll! : Nil
    notice_replaced_on_disk!
  end

  def ke_mode : Mode
    @mode
  end

  def ke_open_remark!(row : Int32, text : String) : String
    begin_remark_at_row!(row)
    @remark_editor.insert_text(text)
    @remark_line.not_nil!
  end

  def ke_remark_line : String?
    @remark_line
  end

  def ke_type_body!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def ke_refresh_file_size! : Nil
    refresh_db_file_size
  end

  def ke_next_frames!(n : Int32) : Nil
    @frame += n
  end

  def ke_advance!(seconds : Float64) : Nil
    @elapsed += seconds
  end

  def ke_autosave! : Nil
    @write_retry_frame = @frame
    write_to_database!(10.0)
  end
end

private def with_keep_app(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    recovered = File.join(dir, "recovered")
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = recovered
    path = nil
    begin
      with_test_db do |db|
        path = db.path
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Typed", "first line\nsecond line", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.ke_select!(note.id)
        app.ke_step("edit-body")
        app.ke_mode.should eq(Burl::UI::App::Mode::EditBody)
        yield app, db, recovered, note
      end
    ensure
      # An example that moves or replaces the notebook leaves its -wal and
      # -shm at the old path, because SQLite's close does not checkpoint a
      # file that has moved, and `with_test_db` removes only the `.burl`.
      path.try { |p| {"#{p}-wal", "#{p}-shm"}.each { |f| File.delete(f) if File.exists?(f) } }
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

private def files_in(dir : String) : Array(String)
  Dir.exists?(dir) ? Dir.children(dir).sort.map { |name| File.join(dir, name) } : [] of String
end

private def all_text(dir : String) : String
  files_in(dir).map { |f| File.read(f) }.join("\n")
end

private def remark_count(db : Burl::Database) : Int64
  db.db.scalar("SELECT COUNT(*) FROM annotations").as(Int64)
end

# Renames a second notebook onto the open one's path.
private def replace_on_disk(db : Burl::Database) : Nil
  other = "#{db.path}.y"
  Burl::Database.create(other).close
  File.rename(other, db.path)
end

private def away(db : Burl::Database, &)
  moved = "#{db.path}.away"
  File.rename(db.path, moved)
  begin
    yield
  ensure
    File.rename(moved, db.path) if File.exists?(moved)
  end
end

private def holding_lock(db : Burl::Database, &)
  other = Burl::Database.open(db.path)
  begin
    other.db.exec "BEGIN IMMEDIATE"
    yield
  ensure
    other.db.exec "ROLLBACK"
    other.close
  end
end

describe "a remark being typed when the window quits" do
  it "leaves no recovered file when no remark is being typed (the absence control)" do
    with_keep_app do |app, _db, recovered, _note|
      app.ready_to_quit?.should be_true
      files_in(recovered).should be_empty
    end
  end

  it "is kept in the recovered folder, under its note and line, and is not written to the note" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_open_remark!(1, "a thought about line two")
      app.ke_mode.should eq(Burl::UI::App::Mode::EditRemark)

      app.ready_to_quit?.should be_true
      files = files_in(recovered)
      files.size.should eq(1)
      text = File.read(files.first)
      text.should contain(%(A remark on "Typed", under "second line"))
      text.should contain("a thought about line two")
      remark_count(db).should eq(0)
    end
  end

  it "is kept when the editor is open but has lost the keyboard to a click outside" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_open_remark!(0, "unfocused draft")
      app.blur_remark!
      app.ke_mode.should eq(Burl::UI::App::Mode::EditBody)
      app.ke_remark_line.should_not be_nil # still open, still holding the text

      app.ready_to_quit?.should be_true
      all_text(recovered).should contain("unfocused draft")
      remark_count(db).should eq(0)
    end
  end

  it "keeps a draft parked by leaving its line, with that line's note and text" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_open_remark!(0, "parked draft")
      app.park_remark!
      app.ke_remark_line.should be_nil # the editor is closed; only the draft is left
      app.ke_open_remark!(1, "open draft")

      app.ready_to_quit?.should be_true
      text = all_text(recovered)
      text.should contain(%(A remark on "Typed", under "first line"))
      text.should contain("parked draft")
      text.should contain(%(A remark on "Typed", under "second line"))
      text.should contain("open draft")
      remark_count(db).should eq(0)
    end
  end

  it "keeps nothing for a draft that is only whitespace" do
    with_keep_app do |app, _db, recovered, _note|
      app.ke_open_remark!(0, "  \n ")
      app.ready_to_quit?.should be_true
      files_in(recovered).should be_empty
    end
  end

  it "writes one file however many times the quit keeps" do
    with_keep_app do |app, _db, recovered, _note|
      app.ke_open_remark!(0, "kept once")
      app.keep_open_edits!
      sleep 1.1.seconds # a new file is named by the second, so a second write would show
      app.keep_open_edits!
      files_in(recovered).size.should eq(1)
    end
  end

  it "is kept when the notebook was replaced on disk" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_open_remark!(0, "typed before the replacement")
      replace_on_disk(db)
      app.ke_poll!
      app.replaced_on_disk?.should be_true

      app.ready_to_quit?.should be_true
      all_text(recovered).should contain("typed before the replacement")
    end
  end

  it "is kept when the notebook is away" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_open_remark!(0, "typed while away")
      away(db) do
        app.ready_to_quit?.should be_true
        all_text(recovered).should contain("typed while away")
      end
    end
  end

  # burl-support's Q3: a remark draft is kept first, on every path, and its
  # failed write used to be dropped with no word. A writable notebook has
  # nothing else to refuse the quit.
  it "refuses a quit once when a remark draft could not be kept, and lets the second go through" do
    with_keep_app do |app, _db, recovered, _note|
      blocker = File.join(File.dirname(recovered), "a-file")
      File.write(blocker, "not a folder")
      ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
      app.ke_open_remark!(0, "a draft with nowhere to go")
      app.ready_to_quit?.should be_false
      File.exists?(File.join(blocker, "recovered")).should be_false # the fixture fired: the write failed
      app.link_status_refusal.should eq(Burl::UI::Footer::QUIT_NOT_KEPT)
      app.ke_remark_line.should_not be_nil # the draft is still in the window
      app.ready_to_quit?.should be_true
    end
  end

  # plan 285, NEWERQUITLOSS-R2: the keep's write failed (a recovered
  # folder that cannot be made stands for a full disk), so the quit is
  # refused once, the footer says so, and the second quit goes through.
  it "refuses a quit once when the notebook is away and the keep's write fails" do
    with_keep_app do |app, db, recovered, _note|
      blocker = File.join(File.dirname(recovered), "a-file")
      File.write(blocker, "not a folder")
      ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
      app.ke_type_body!("typed while away, disk full")
      away(db) do
        app.ready_to_quit?.should be_false
        File.exists?(File.join(blocker, "recovered")).should be_false # the fixture fired: the write failed
        app.link_status_refusal.should eq(Burl::UI::Footer::QUIT_NOT_KEPT)
        app.ready_to_quit?.should be_true
      end
    end
  end

  # burl-support's D1: a refusal is about one failure. Between two quits a
  # write lands (the notebook came back), so a later failure is refused
  # again rather than silently let through.
  it "refuses again after a write landed between two failed quits" do
    with_keep_app do |app, db, recovered, _note|
      blocker = File.join(File.dirname(recovered), "a-file")
      File.write(blocker, "not a folder")
      ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
      app.ke_type_body!("first, while away")
      away(db) { app.ready_to_quit?.should be_false } # refused: the once is spent
      app.ke_autosave!                                # the notebook is back; the text is written
      app.ke_type_body!(" and second, away again")
      away(db) do
        app.ready_to_quit?.should be_false # a new failure, refused again
      end
    end
  end

  # burl-support's D2: what the first failure held must not outlive it. The
  # text was written once the notebook came back, so a later quit while
  # away, with nothing unwritten, has nothing to lose and is not refused.
  it "does not refuse a quit for text a later write already landed" do
    with_keep_app do |app, db, recovered, _note|
      blocker = File.join(File.dirname(recovered), "a-file")
      File.write(blocker, "not a folder")
      ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
      app.ke_type_body!("written later")
      away(db) { app.ready_to_quit?.should be_false }
      app.ke_autosave!
      db.save # the committed text is in the file too, so nothing is stranded
      away(db) { app.ready_to_quit?.should be_true }
    end
  end

  # burl-support's D3: a draft and a body that both failed are one refusal,
  # not two. The second quit goes through.
  it "refuses once, not twice, when a draft and the text both failed to keep" do
    with_keep_app do |app, db, recovered, _note|
      blocker = File.join(File.dirname(recovered), "a-file")
      File.write(blocker, "not a folder")
      ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
      app.ke_type_body!("body that cannot be kept")
      app.ke_open_remark!(0, "a draft that cannot be kept")
      replace_on_disk(db)
      app.ke_poll!
      app.replaced_on_disk?.should be_true
      app.ready_to_quit?.should be_false
      app.ready_to_quit?.should be_true
    end
  end

  it "is kept when the note was archived underneath it" do
    with_keep_app do |app, db, recovered, note|
      app.ke_open_remark!(0, "on an archived note")
      db.db.exec("UPDATE notes SET archived = 1 WHERE id = ?", note.id)

      app.ready_to_quit?.should be_true
      all_text(recovered).should contain("on an archived note")
      remark_count(db).should eq(0)
    end
  end

  it "is kept at once, without waiting, when another program holds the lock" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_open_remark!(0, "while it is busy")
      holding_lock(db) do
        # Not timed (plan 281 LOADBOUNDS-3; LOADBOUNDS-2 had it under half
        # of BUSY_TIMEOUT_MS). The lock is held throughout, and only a
        # write waits on it (WAL readers never do), so "without waiting"
        # is "began no write": WriteTransaction's count of windows begun
        # does not move. A draft goes to the recovered folder, never the
        # notebook.
        begun = Burl::WriteTransaction.windows_begun
        app.ready_to_quit?.should be_true
        Burl::WriteTransaction.windows_begun.should eq(begun)
      end
      all_text(recovered).should contain("while it is busy")
    end
  end
end

describe "an edit refused because the notebook is away, with the body clean" do
  it "keeps a refused rename in a recovered file before quit" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_step("escape")
      app.ke_step("rename")
      app.ke_mode.should eq(Burl::UI::App::Mode::Rename)
      app.ke_step("type:Renamed while away")
      away(db) do
        app.ke_gesture("rename-commit")
        app.ke_mode.should eq(Burl::UI::App::Mode::Rename) # refused: the field keeps the text
        all_text(recovered).should contain("Renamed while away")
      end
    end
  end

  it "keeps a refused guidance edit in a recovered file before quit, and refreshes it" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_step("escape")
      app.ke_step("edit-guidance")
      app.ke_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      app.ke_step("type:GUIDE")
      away(db) do
        app.ke_gesture("escape")
        app.ke_mode.should eq(Burl::UI::App::Mode::EditGuidance) # refused: the box keeps the text
        files = files_in(recovered)
        files.size.should eq(1)
        File.read(files.first).should contain("GUIDE")

        sleep 1.1.seconds
        app.ke_step("type: MORE")
        app.ke_gesture("escape")
        files_in(recovered).should eq(files)
        File.read(files.first).should contain("GUIDE MORE")
      end
    end
  end
end

# BUG KEEPEDITS, second commit (burl-fb, 2026-10-17): [add] on a notebook
# that cannot take the remark says why in the words burl already uses for
# that state, not "the file is busy".
describe "adding a remark the notebook cannot take" do
  it "says the notebook was replaced on disk, in the replaced footer's words, and keeps the text" do
    with_keep_app do |app, db, _recovered, _note|
      app.ke_open_remark!(0, "after the replacement")
      replace_on_disk(db)
      app.ke_poll!
      app.replaced_on_disk?.should be_true

      app.commit_remark!.should be_false
      app.remark_notice.should eq("remark not added: #{Burl::UI::Footer::REPLACED_ON_DISK} - your text is kept")
      app.ke_remark_line.should_not be_nil # the editor is still open, with the text
    end
  end

  it "says the notebook is not at its path, in the away footer's words, and keeps the text" do
    with_keep_app do |app, db, _recovered, _note|
      app.ke_open_remark!(0, "while it is away")
      away(db) do
        app.ke_poll!
        app.commit_remark!.should be_false
        app.remark_notice.should eq("remark not added: not at its path - put it back to save - your text is kept")
        app.ke_remark_line.should_not be_nil
      end
    end
  end
end

# BUG KEEPEDITS, second commit: while the notebook is away, the
# crash-safety file (`#keep_away_edits!`) carries the remark drafts too,
# not only the file written at quit.
describe "a remark draft while the notebook is away" do
  it "is in the away recovered file from the next frame, before any quit" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_open_remark!(0, "typed while away, never quit")
      away(db) do
        app.ke_poll!
        all_text(recovered).should contain("typed while away, never quit")
      end
    end
  end

  it "is in the file a refused body flush writes, beside the body" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_open_remark!(0, "parked before the move")
      app.park_remark!
      app.ke_type_body!("owed ")
      away(db) do
        app.ke_autosave!
        files = files_in(recovered)
        files.size.should eq(1)
        text = File.read(files.first)
        text.should contain("owed first line")
        text.should contain("parked before the move")
      end
    end
  end

  it "writes no file while away when there is no draft and nothing owed (the absence control)" do
    with_keep_app do |app, db, recovered, _note|
      away(db) do
        app.ke_poll!
        files_in(recovered).should be_empty
      end
    end
  end
end

# burl-fb's K1: two keeps in one second used to build one name, and the
# second write replaced the first.
describe "the recovered folder never replaces a file it did not mean to" do
  it "keeps both a rename and a remark draft when the window quits while away" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_open_remark!(0, "remark beside a rename")
      app.park_remark!
      app.ke_step("escape")
      app.ke_step("rename")
      app.ke_step("type:Title being typed")
      app.ke_mode.should eq(Burl::UI::App::Mode::Rename)
      away(db) do
        app.ready_to_quit?.should be_true
        text = all_text(recovered)
        text.should contain("Title being typed")
        text.should contain("remark beside a rename")
      end
    end
  end

  it "gives a second file written in the same second its own name" do
    with_test_dir do |dir|
      previous = ENV[Burl::UI::Recovered::DIR_ENV]?
      ENV[Burl::UI::Recovered::DIR_ENV] = dir
      begin
        now = Time.local
        entry = ->(text : String) { [Burl::UI::Recovered::Entry.new("x", text)] }
        a = Burl::UI::Recovered.write!("/n/notes.burl", entry.call("first"), now, why: Burl::UI::Recovered::Why::Away)
        b = Burl::UI::Recovered.write!("/n/notes.burl", entry.call("second"), now, why: Burl::UI::Recovered::Why::Away)
        a.should_not eq(b)
        File.read(a.not_nil!).should contain("first")
        File.read(b.not_nil!).should contain("second")
      ensure
        previous ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
      end
    end
  end
end

# burl-fb's K2: drafts parked in one notebook outlived a switch to another.
describe "switching to another notebook with a remark draft parked" do
  it "keeps the draft under the notebook it was typed in, and not under the next" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_open_remark!(0, "typed in the first notebook")
      app.park_remark!
      other = "#{db.path}.other.burl"
      Burl::Database.create(other).close
      begin
        app.open_database!(other)
        files = files_in(recovered)
        files.size.should eq(1)
        text = File.read(files.first)
        text.should start_with("# Unsaved text from #{File.basename(db.path)}\n")
        text.should contain(%(A remark on "Typed", under "first line"))
        text.should contain("typed in the first notebook")

        app.ready_to_quit?.should be_true
        files_in(recovered).should eq(files) # nothing kept again, under the second notebook
      ensure
        # The switch leaves the window on a connection only this closes,
        # and `other` sits beside the fixture's file in the temp dir
        # rather than in a test directory that is removed whole.
        app.db.close unless app.db.same?(db)
        {other, "#{other}-wal", "#{other}-shm"}.each { |f| File.delete(f) if File.exists?(f) }
      end
    end
  end
end

# burl-fb: edits committed before the move and not yet saved are only in
# the WAL at the old path (note 804), so the away file says where.
describe "the away recovered file, when edits are stranded in the old WAL" do
  it "says the old path's -wal holds edits from before the move" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_type_body!("flushed ")
      app.ke_autosave! # in the WAL, not yet saved into the file
      away(db) do
        app.ke_type_body!("owed ")
        app.ready_to_quit?.should be_true
        all_text(recovered).should contain("#{db.path}-wal holds edits made before the move; put the notebook back at #{db.path} before opening it elsewhere.")
      end
    end
  end

  it "says nothing about the WAL when nothing was committed since the last save (the absence control)" do
    with_keep_app do |app, db, recovered, _note|
      away(db) do
        app.ke_type_body!("owed ")
        app.ready_to_quit?.should be_true
        text = all_text(recovered)
        text.should contain("owed first line") # the file was written
        text.should_not contain("holds edits made before the move")
      end
    end
  end
end

# BUG A1-A3's backlog (burl-fb, 2026-10-17): edits committed before a move
# and not yet saved are only in the old path's WAL, which `#close` does not
# checkpoint into a moved file. The window still reads them, so the first
# frame that sees the notebook away writes them to the recovered folder.
private def deleted(db : Burl::Database, &)
  moved = "#{db.path}.gone"
  File.rename(db.path, moved)
  File.delete(moved)
  begin
    yield
  ensure
    File.write(db.path, "") unless File.exists?(db.path) # with_test_db deletes the path
  end
end

describe "edits committed before the notebook went away, never saved into it" do
  it "are in the recovered folder from the first frame that sees it deleted" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_type_body!("committed ")
      app.ke_autosave! # committed, in the WAL; no save has taken it
      app.ke_step("escape")
      deleted(db) do
        app.ke_poll!
        text = all_text(recovered)
        text.should contain(%(The text of "Typed", written before the move))
        text.should contain("committed first line")
      end
    end
  end

  it "are in the file a quit writes, with no frame between" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_type_body!("committed ")
      app.ke_autosave!
      app.ke_step("escape")
      deleted(db) do
        app.ready_to_quit?.should be_true
        all_text(recovered).should contain("committed first line")
      end
    end
  end

  it "include a guidance edit and a remark added before the move" do
    with_keep_app do |app, db, recovered, note|
      app.ke_step("escape")
      Burl::Guidance.new(db.db).set(note.id, ["a committed rule"])
      line = Burl::Blocks.new(db.db).of(note.id).last.stable_id
      Burl::Notes.new(db.db).annotate(note.id, line, "a committed remark", "spec")
      deleted(db) do
        app.ke_poll!
        text = all_text(recovered)
        text.should contain(%(The guidance on "Typed", written before the move))
        text.should contain("a committed rule")
        text.should contain(%(The remarks on "Typed", written before the move))
        text.should contain("a committed remark")
        text.should_not contain(%(The text of "Typed", written before the move)) # the body did not change
      end
    end
  end

  it "keeps nothing for an edit a save already took (the absence control)" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_type_body!("committed ")
      app.ke_autosave!
      db.save
      app.ke_step("escape")
      deleted(db) do
        app.ke_poll!
        files_in(recovered).should be_empty
      end
    end
  end
end

# Paul's answer to the REVIEW on BUG A1-A3 (note 666), 2026-10-17: (b).
# While nothing is at the notebook's path the save zone says so, with no
# read-only chip (typing is still accepted), below "replaced on disk" and
# above `waiting N s`, and only while it lasts.
describe "the footer while the notebook is not at its path" do
  it "says \"not at its path - put it back to save\", with no read-only chip" do
    with_keep_app do |app, db, _recovered, _note|
      away(db) do
        app.ke_poll!
        app.footer_save_state.should eq("not at its path - put it back to save")
        app.footer_read_only?.should be_false
      end
    end
  end

  it "ranks above `waiting N s` for a write the absence refused" do
    with_keep_app do |app, db, _recovered, _note|
      away(db) do
        app.ke_type_body!("owed ")
        app.ke_autosave!
        app.ke_advance!(30.0)
        app.ke_poll!
        app.footer_save_state.should eq("not at its path - put it back to save")
      end
    end
  end

  it "keeps the file zone naming the notebook, not \"no file - in-memory\"" do
    with_keep_app do |app, db, _recovered, _note|
      app.ke_step("escape")
      before = app.footer_file_details
      before.should start_with("#{File.basename(db.path)} - ")
      away(db) do
        app.ke_poll!
        app.ke_refresh_file_size!
        app.footer_file_details.should eq(before)
      end
    end
  end

  it "goes the frame the file is back" do
    with_keep_app do |app, db, _recovered, _note|
      away(db) do
        app.ke_poll!
      end
      app.ke_poll!
      app.footer_save_state.should_not eq("not at its path - put it back to save")
    end
  end
end

# burl-ff's pass on 58a079ea: the away line arrives on a `stat`, not on
# input, so an idle composited window must be told to draw the frame it
# changes in, as a replacement already is.
describe "the frame the notebook goes away or comes back" do
  it "asks for a repaint, and only around the change" do
    with_keep_app do |app, db, _recovered, _note|
      app.ke_step("escape")
      app.ke_poll!
      app.repaint_hint?.should be_false # the absence control: nothing changed
      away(db) do
        app.ke_poll!
        app.repaint_hint?.should be_true # the line appears
        app.ke_next_frames!(2)
        app.ke_poll!
        app.repaint_hint?.should be_false # still away, nothing new to draw
      end
      app.ke_poll!
      app.repaint_hint?.should be_true # the line goes
    end
  end
end

# burl-fb's ruling on burl-ff's pass: Ctrl+S while the notebook is away
# opens nothing (Save As would, and the open after it meets a refused
# switch), and says the away line again, which is Paul's answer to what
# fixes it.
describe "Ctrl+S while the notebook is not at its path" do
  it "opens nothing, and says to put it back" do
    with_keep_app do |app, db, recovered, _note|
      app.ke_type_body!("owed ")
      away(db) do
        app.ke_poll!
        app.save_now!
        app.ke_mode.should_not eq(Burl::UI::App::Mode::FileBrowser)
        app.footer_file_details.should eq("not at its path - put it back to save")
        all_text(recovered).should contain("owed first line") # and the edit is kept
      end
    end
  end

  it "opens no Save As when there is nothing to flush" do
    with_keep_app do |app, db, _recovered, _note|
      app.ke_step("escape")
      away(db) do
        app.ke_poll!
        app.ke_refresh_file_size! # as every frame does: nothing at the path
        app.save_now!
        app.ke_mode.should_not eq(Burl::UI::App::Mode::FileBrowser)
        app.footer_file_details.should eq("not at its path - put it back to save")
      end
    end
  end
end
