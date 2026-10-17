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

  def rn_body_dirty? : Bool
    @body_autosaver.dirty?
  end
end

private def with_replaced_app(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    recovered = File.join(dir, "recovered")
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = recovered
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Typed", "first line", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.rn_select!(note.id)
        app.rn_step("edit-body")
        app.rn_mode.should eq(Burl::UI::App::Mode::EditBody)
        yield app, db, recovered
      end
    ensure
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
