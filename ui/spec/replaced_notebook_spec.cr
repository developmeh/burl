require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# A notebook replaced on disk while it is open (plan 285, A1). Paul's
# rulings on plan 285's replaced-notebook footer review (2026-10-17): the
# footer says "replaced on disk - reopen to edit", and text typed but not
# yet written goes to a plain file in the recovered folder, which the
# footer then names.
class Burl::UI::App
  def rn_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def rn_step(step : String) : Nil
    run_script(step)
  end

  def rn_type!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def rn_poll! : Nil
    notice_replaced_on_disk!
  end

  def rn_mode : Mode
    @mode
  end

  # What the frames after a closed editor do to the typed words: the
  # window holds the tree's text again, and nothing is dirty.
  def rn_lose_window_text! : Nil
    @mode = Mode::Tree
    drop_kept_body!
  end

  def rn_body_dirty? : Bool
    @body_autosaver.dirty?
  end
end

private def with_replaced_app(body = "first line", &)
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
        note = notes.create(nil, "Typed", body, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.rn_select!(note.id)
        app.rn_step("edit-body")
        app.rn_mode.should eq(Burl::UI::App::Mode::EditBody)
        yield app, db, recovered
      end
    ensure
      # A notebook replaced or moved away leaves its -wal and -shm at the
      # old path, because SQLite's close does not checkpoint a file that
      # has moved, and `with_test_db` removes only the `.burl`.
      path.try { |p| {"#{p}-wal", "#{p}-shm"}.each { |f| File.delete(f) if File.exists?(f) } }
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

# Renames a second notebook onto the open one's path.
private def replace_on_disk(db : Burl::Database) : Nil
  other = "#{db.path}.y"
  Burl::Database.create(other).close
  File.rename(other, db.path)
end

private def files_in(dir : String) : Array(String)
  Dir.exists?(dir) ? Dir.children(dir).map { |name| File.join(dir, name) } : [] of String
end

describe "a notebook replaced on disk, in the window" do
  it "keeps an unwritten body edit in a recovered file, titled, and names the folder in the footer" do
    with_replaced_app do |app, db, recovered|
      app.rn_type!("unsaved words ")
      app.rn_poll!
      app.replaced_on_disk?.should be_false # nothing replaced yet
      files_in(recovered).should be_empty

      replace_on_disk(db)
      app.rn_poll!

      app.replaced_on_disk?.should be_true
      files = files_in(recovered)
      files.size.should eq(1)
      text = File.read(files.first)
      text.should start_with("# Unsaved text from #{File.basename(db.path)}\n")
      text.should contain(%(## The text of "Typed"))
      text.should contain("unsaved words first line")
      app.recovered_path.should eq(files.first)

      app.rn_mode.should eq(Burl::UI::App::Mode::Tree)
      app.rn_body_dirty?.should be_false
      app.footer_save_state.should eq(Burl::UI::Footer.replaced_kept(Burl::UI::Recovered.dir_for_footer))
      app.footer_read_only?.should be_true
    end
  end

  # plan 285, NEWERQUITLOSS-R1: a rename whose keep failed stays open, so
  # the quit can try again; the control is the same rename with a keep that
  # lands, which closes it as before.
  it "leaves a rename open when the keep's write fails, and closes it when the keep lands" do
    with_replaced_app do |app, db, recovered|
      app.rn_step("rename,type:Renamed")
      app.rn_mode.should eq(Burl::UI::App::Mode::Rename) # the fixture fired
      replace_on_disk(db)
      app.rn_poll!
      app.replaced_on_disk?.should be_true
      files_in(recovered).size.should eq(1) # the keep landed
      app.rn_mode.should eq(Burl::UI::App::Mode::Tree)
    end
  end

  it "leaves a rename open when the replaced keep's write fails (R1)" do
    with_replaced_app do |app, db, recovered|
      blocker = File.join(File.dirname(recovered), "a-file")
      File.write(blocker, "not a folder")
      ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
      app.rn_step("rename,type:Renamed")
      replace_on_disk(db)
      app.rn_poll!
      app.replaced_on_disk?.should be_true
      File.exists?(File.join(blocker, "recovered")).should be_false # the fixture fired: the write failed
      app.recovered_path.should be_nil
      app.rn_mode.should eq(Burl::UI::App::Mode::Rename)
    end
  end

  # plan 285, NEWERQUITLOSS-R2, replaced arm: the quit retries the keep,
  # and when it fails again is refused once.
  it "refuses a quit once when the replaced keep's write fails, and lets the second go through" do
    with_replaced_app do |app, db, recovered|
      blocker = File.join(File.dirname(recovered), "a-file")
      File.write(blocker, "not a folder")
      ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
      app.rn_type!("unsaved words ")
      replace_on_disk(db)
      app.rn_poll!
      # The body editor stays open too, or the frames after it adopt the
      # replacement over the typed words (measured in the render harness).
      app.rn_mode.should eq(Burl::UI::App::Mode::EditBody)
      app.ready_to_quit?.should be_false
      app.link_status_refusal.should eq(Burl::UI::Footer::QUIT_NOT_KEPT)
      app.ready_to_quit?.should be_true
    end
  end

  # burl-support's Q2: the person closes the editor after the failed keep,
  # and the frames after it adopt the replacement over the typed words
  # (measured in the render harness). The quit still has the text: it is
  # tried again from what the failed keep held, and written once the disk
  # has room.
  it "keeps trying a failed keep's text after the window has lost it" do
    with_replaced_app do |app, db, recovered|
      blocker = File.join(File.dirname(recovered), "a-file")
      File.write(blocker, "not a folder")
      ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
      app.rn_type!("unsaved words ")
      replace_on_disk(db)
      app.rn_poll!
      app.rn_lose_window_text!
      app.rn_body_dirty?.should be_false # the fixture fired: the window holds nothing
      app.ready_to_quit?.should be_false # refused, not silently let go
      app.link_status_refusal.should eq(Burl::UI::Footer::QUIT_NOT_KEPT)
      ENV[Burl::UI::Recovered::DIR_ENV] = recovered
      app.ready_to_quit?.should be_true
      files_in(recovered).size.should eq(1)
      File.read(files_in(recovered).first).should contain("unsaved words")
    end
  end

  it "leaves no file when nothing was unwritten, and says only that the file was replaced" do
    with_replaced_app do |app, db, recovered|
      replace_on_disk(db)
      app.rn_poll!

      app.replaced_on_disk?.should be_true
      files_in(recovered).should be_empty
      app.recovered_path.should be_nil
      app.footer_save_state.should eq(Burl::UI::Footer::REPLACED_ON_DISK)
    end
  end

  it "writes nothing to the replacement when the window quits" do
    with_replaced_app do |app, db, _recovered|
      app.rn_type!("unsaved words ")
      replace_on_disk(db)
      before = File.read(db.path).to_slice.dup
      app.rn_poll!
      app.ready_to_quit?.should be_true
      app.close_database!
      File.read(db.path).to_slice.should eq(before)
    end
  end
end

# A read during the draw, refused because the notebook was replaced on
# disk (burl-ff's pass, F3). No spec here opens a window, so `#draw` is
# replaced outright by a stand-in, a real read through the window's
# database. Outright rather than falling back to the real one: a local
# `just spec ui` on this file links no raygui (the nix check does), and
# referencing the real `#draw` breaks that link. No other spec under
# `ui/spec` calls `#draw` (grep, 2026-10-17).
#
# The draw modes are reset by raylib calls a spec cannot make without a
# window, so `#reset_draw_modes!` is replaced by a counter: the spec shows
# it is called, not what raylib does with it.
class Burl::UI::App
  class_property draw_for_spec : Proc(Nil)? = nil
  class_property draw_mode_resets = 0

  def draw : Nil
    Burl::UI::App.draw_for_spec.try &.call
  end

  private def reset_draw_modes! : Nil
    Burl::UI::App.draw_mode_resets += 1
  end

  def rn_next_frame! : Nil
    @frame += 1
  end
end

describe "drawing a window whose notebook was replaced on disk" do
  it "skips a frame whose draw read is refused, instead of raising out of the frame loop" do
    with_replaced_app do |app, db, _recovered|
      replace_on_disk(db)
      app.rn_poll!
      # The window's connection gone, a read needs a new one, which would
      # open the replacement and is refused.
      db.db.close
      # The control: well past the frame the replacement was seen, a
      # window with nothing else pending is idle.
      3.times { app.rn_next_frame! }
      app.repaint_hint?.should be_false
      called = false
      read = false
      resets = Burl::UI::App.draw_mode_resets
      Burl::UI::App.draw_for_spec = -> do
        called = true
        Burl::Notes.new(db.db).all
        read = true
        nil
      end
      begin
        app.draw_guarded
        called.should be_true # the draw ran its read
        read.should be_false  # and the read raised
        app.draws_refused.should eq(1)
        Burl::UI::App.draw_mode_resets.should eq(resets + 1)
        # The next frame redraws rather than re-presenting a partial one.
        app.rn_next_frame!
        app.repaint_hint?.should be_true
      ensure
        Burl::UI::App.draw_for_spec = nil
      end
    end
  end
end

# F4 on BUG note 666: the notebook moved away, not replaced. A read that
# needs a new connection finds nothing at the path, and the pool no
# longer creates a file there; the frame is skipped the same way.
describe "drawing a window whose notebook is not at its path" do
  it "skips a frame whose draw read finds nothing at the path, and creates no file there" do
    with_replaced_app do |app, db, _recovered|
      away = "#{db.path}.away"
      File.rename(db.path, away)
      begin
        # The window's connection gone, a read needs a new one.
        db.db.close
        read = false
        Burl::UI::App.draw_for_spec = -> do
          Burl::Notes.new(db.db).all
          read = true
          nil
        end
        begin
          app.draw_guarded
          read.should be_false # the read raised
          app.draws_refused.should eq(1)
          File.exists?(db.path).should be_false
          app.replaced_on_disk?.should be_false
        ensure
          Burl::UI::App.draw_for_spec = nil
        end
      ensure
        File.rename(away, db.path)
      end
    end
  end
end

# lane-awaysave, on BUG note 666's backlog: the notebook moved away (or
# deleted) while the window has edits owed. A save there raised
# `Database::NotFoundError`, which the autosave's rescue does not catch,
# and a commit landed in the old path's `-wal`, which the moved file never
# reads.
class Burl::UI::App
  # One autosave tick, long enough that the body's debounce is due.
  def rn_autosave! : Nil
    @write_retry_frame = @frame
    write_to_database!(10.0)
  end

  # The tail's save, announced and due now, as a later frame would run it.
  def rn_save_now! : Nil
    @write_retry_frame = @frame
    @saving = true
    @save_announced_frame = @frame - SAVE_ANNOUNCE_FRAMES
    write_to_database!(0.0)
  end

  def rn_tail_dirty? : Bool
    @tail_autosaver.dirty?
  end
end

private def wal_size(path : String) : Int64
  wal = "#{path}-wal"
  File.exists?(wal) ? File.size(wal).to_i64 : 0_i64
end

describe "a window whose notebook is not at its path" do
  it "keeps an edit and survives a save while the notebook is away, and writes both once it is back" do
    with_replaced_app do |app, db, recovered|
      id = Burl::Notes.new(db.db).all.find! { |note| note.title == "Typed" }.id
      # Flushed while the file is there, so a save is owed and nothing else.
      app.rn_type!("here ")
      app.rn_autosave!
      app.rn_body_dirty?.should be_false
      app.rn_tail_dirty?.should be_true
      away = "#{db.path}.away"
      File.rename(db.path, away)
      begin
        wal_before = wal_size(db.path)
        app.rn_save_now! # raised NotFoundError out of the window
        app.rn_tail_dirty?.should be_true
        app.rn_type!("away ")
        app.rn_autosave!
        app.rn_body_dirty?.should be_true # kept, for when the file is back
        wal_size(db.path).should eq(wal_before)
        File.exists?(db.path).should be_false
        app.replaced_on_disk?.should be_false
        # And in a recovered file, so a crash before the file is back loses
        # nothing (W2).
        files_in(recovered).size.should eq(1)
      ensure
        File.rename(away, db.path)
      end

      app.rn_autosave!
      app.rn_body_dirty?.should be_false
      app.rn_save_now!
      app.rn_tail_dirty?.should be_false
      Burl::Notes.new(db.db).find(id).not_nil!.body.should eq("here away first line")
    end
  end

  it "closes without a save, and without raising, when a save is owed and the notebook is away" do
    with_replaced_app do |app, db, recovered|
      app.rn_type!("here ")
      app.rn_autosave!
      app.rn_tail_dirty?.should be_true
      away = "#{db.path}.away"
      File.rename(db.path, away)
      begin
        app.ready_to_quit?.should be_true
        # The edit is committed but no save took it, so it is only in the
        # WAL at the old path: kept, though nothing was left to write
        # (BUG KEEPEDITS, the stranded frames).
        files = files_in(recovered)
        files.size.should eq(1)
        File.read(files.first).should contain("here first line")
        app.close_database! # its save raised NotFoundError
        File.exists?(db.path).should be_false
      ensure
        File.rename(away, db.path)
      end
    end
  end

  {"moved away" => false, "deleted" => true}.each do |how, delete|
    it "keeps an owed edit in a recovered file and quits without waiting, when the notebook is #{how}" do
      with_replaced_app do |app, db, recovered|
        away = "#{db.path}.away"
        File.rename(db.path, away)
        begin
          bytes = File.read(away).to_slice.dup
          File.delete(away) if delete
          wal_before = wal_size(db.path)
          app.rn_type!("owed words ")

          app.ready_to_quit?.should be_true
          files = files_in(recovered)
          files.size.should eq(1)
          File.read(files.first).should contain("owed words first line")
          app.close_database!

          wal_size(db.path).should eq(wal_before)
          File.exists?(db.path).should be_false
          File.read(away).to_slice.should eq(bytes) unless delete
        ensure
          File.rename(away, db.path) if File.exists?(away)
        end
      end
    end
  end
end

describe "quitting from the guidance editor while the notebook is away" do
  # A refused guidance write that is not a busy lock is swallowed, with the
  # text left in a box that is about to close, so the quit asks about the
  # path before it writes anything.
  it "keeps the guidance being typed in a recovered file" do
    with_replaced_app do |app, db, recovered|
      app.rn_step("escape")
      app.rn_step("edit-guidance")
      app.rn_mode.should eq(Burl::UI::App::Mode::EditGuidance) # the door opened
      app.rn_step("type:GUIDE")
      away = "#{db.path}.away"
      File.rename(db.path, away)
      begin
        app.ready_to_quit?.should be_true
        files = files_in(recovered)
        files.size.should eq(1)
        text = File.read(files.first)
        text.should contain(%(## The guidance being edited on "Typed"))
        text.should contain("GUIDE")
      ensure
        File.rename(away, db.path)
      end
    end
  end
end

# burl-ff's pass on lane-awaysave, W1: the move lands during the quit's
# garbage walk, after `#close_database!` asked whether the path was empty.
# The hook moves the file from inside the walk and answers that a
# compaction is due, so `#compact!` meets nothing at the path.
class Burl::Database
  class_property rn_during_walk : Proc(Nil)? = nil

  def needs_compaction?(min_bytes : Int64 = COMPACT_MIN_BYTES,
                        min_ratio : Float64 = COMPACT_MIN_RATIO,
                        at : Time = Time.utc,
                        walk : Bool = true) : Bool
    result = previous_def
    if hook = Burl::Database.rn_during_walk
      Burl::Database.rn_during_walk = nil
      hook.call
      return true
    end
    result
  end
end

describe "a notebook moved away during the quit's garbage walk" do
  it "closes the notebook without raising, and writes nothing" do
    with_replaced_app do |app, db, _recovered|
      app.rn_type!("here ")
      app.rn_autosave!
      app.rn_tail_dirty?.should be_true
      away = "#{db.path}.away"
      moved = false
      Burl::Database.rn_during_walk = -> do
        File.rename(db.path, away)
        moved = true
        nil
      end
      begin
        app.ready_to_quit?.should be_true
        app.close_database!  # raised PathEmptyRefused, skipping @db.close
        moved.should be_true # the hook ran, inside the walk
        # `@db.close` ran: it is what forgets the pool's path, which is
        # otherwise reported empty while the file is away.
        Burl::Replacement.empty_path(db.db).should be_nil
        File.exists?(db.path).should be_false
      ensure
        Burl::Database.rn_during_walk = nil
        File.rename(away, db.path) if File.exists?(away)
      end
    end
  end
end

# burl-ff's pass on lane-awaysave, W2: while the notebook is away, an edit
# lives only in the window, so a crash or a kill before quit lost it. The
# first refused flush writes the recovered file, each later refused one
# overwrites it, and the quit refreshes the same file.
describe "an edit refused because the notebook is away" do
  it "is in a recovered file from the first refused flush, kept current, and refreshed at quit" do
    with_replaced_app do |app, db, recovered|
      away = "#{db.path}.away"
      File.rename(db.path, away)
      begin
        app.rn_type!("one ")
        app.rn_autosave!
        app.rn_body_dirty?.should be_true # still owed to the notebook
        files = files_in(recovered)
        files.size.should eq(1)
        File.read(files.first).should contain("one first line")

        # A new file is named by the second it is written in, so without the
        # wait a second write could land on the same name and pass for an
        # overwrite.
        sleep 1.1.seconds
        app.rn_type!("two ")
        app.rn_autosave!
        files_in(recovered).should eq(files)
        File.read(files.first).should contain("one two first line")

        sleep 1.1.seconds
        app.rn_type!("three ")
        app.ready_to_quit?.should be_true
        files_in(recovered).should eq(files)
        File.read(files.first).should contain("one two three first line")
      ensure
        File.rename(away, db.path) if File.exists?(away)
      end
    end
  end
end

# The keep's table-cell arm, which BUG NEWERQUITLOSS's fix for burl-support's
# K1 changed for every reason: a cell being typed is put into the buffer
# without the flush, which a replacement refuses.
describe "a table cell being typed in when the notebook is replaced" do
  it "is kept in the recovered file" do
    with_replaced_app("| A | B |\n| --- | --- |\n| one | two |\n") do |app, db, recovered|
      app.rn_step("escape")
      app.rn_step(Burl::UI::App.table_cell_action(2))
      app.table_cell_focused?.should be_true # the fixture fired
      app.rn_step("type:typed into a cell")

      replace_on_disk(db)
      app.rn_poll!

      app.replaced_on_disk?.should be_true
      files = files_in(recovered)
      files.size.should eq(1)
      File.read(files.first).should contain("typed into a cell")
    end
  end
end
