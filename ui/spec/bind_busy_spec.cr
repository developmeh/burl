require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 186's backlog (burl-ff, note 390, on lane-decorate 4ec26913): Bind in
# Decorate mode, while another process holds the file's write lock, froze
# the window for about 5 s before saying "binding not saved: the file is
# busy" -- the same in-frame `busy_timeout` wait lane-busyfreeze removed
# for remark writes (plan 185, note 379). Ruled: Bind and unbind refuse at
# once, so the window keeps drawing and the refusal shows on the next frame.
#
# The instrument is `busy_freeze_spec.cr`'s: the freeze IS the frame loop
# blocked inside one synchronous write, so headless the measure is how long
# that write call blocks. The lock is a second connection's
# `BEGIN IMMEDIATE`, as another burl or the MCP holds it.
class Burl::UI::App
  # The bind panel open on `region` with `selected` chosen, as
  # `#decorate_pick!` leaves it. Set directly: a headless app has drawn no
  # frame, so there are no regions for the pick to read.
  def bb_open_bind!(region : String, selected : String?) : Nil
    @mode = Mode::DecorateBind
    @decorate_picked = region
    @bind_rows = [nil.as(String?)] + ShaderInventory.inventory(@db).keys.sort!.map(&.as(String?))
    @bind_selected = @bind_rows.index(selected) || 0
  end

  def bb_step(step : String) : Nil
    run_script(step)
  end

  def bb_mode : Mode
    @mode
  end

  def bb_status : String?
    link_status_text
  end

  def bb_tail_armed? : Bool
    @tail_autosaver.dirty?
  end

  def bb_saved! : Nil
    @tail_autosaver.saved
  end
end

# A frame at 60 fps is ~16 ms; the bound leaves room for a slow machine
# and is still two orders under the 5 s it replaces.
# "Refused at once", without a clock (plan 281 LOADBOUNDS): the frame's
# write began at busy_timeout 0, on WriteTransaction's own witness
# (`.last_scoped_begin`). It was `< 100` ms, which flaked under box load;
# a write that began at 0 cannot have waited, however loaded the machine.
private def began_at_zero(&) : Nil
  Burl::WriteTransaction.forget_last_scoped_begin!
  yield
  Burl::WriteTransaction.last_scoped_begin.should eq({Fiber.current, 0})
end

private def with_shader_file(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "A note", "a line", format: "markdown")
        Burl::Shaders.new(db.db).create("grain", "#version 330")
        db.save
        yield Burl::UI::App.new(notes, db), db, Burl::Bindings.new(db.db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# The lock held by a second connection for the block's length.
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

describe "Bind under a held lock refuses at once (plan 186, note 390)" do
  it "refuses a bind inside a frame, keeps the panel open and writes nothing" do
    with_shader_file do |app, db, bindings|
      app.bb_open_bind!("divider", "grain")
      holding_lock(db) { began_at_zero { app.bb_step("bind-commit") } }
      app.bb_status.should eq("binding not saved: the file is busy")
      app.bb_mode.should eq(Burl::UI::App::Mode::DecorateBind)
      bindings.find("divider").should be_nil
    end
  end

  it "refuses an unbind (\"none\") inside a frame and keeps the binding" do
    with_shader_file do |app, db, bindings|
      bindings.set("divider", "grain")
      app.bb_open_bind!("divider", nil)
      holding_lock(db) { began_at_zero { app.bb_step("bind-commit") } }
      app.bb_status.should eq("binding not saved: the file is busy")
      bindings.find("divider").try(&.shader).should eq("grain")
    end
  end

  # The accepted cost, as for remarks: a brief hold is refused rather than
  # waited for, and the second Bind -- once the lock is free -- writes.
  it "binds on the second try once a brief hold has ended" do
    with_shader_file do |app, db, bindings|
      app.bb_open_bind!("divider", "grain")
      holding_lock(db) { app.bb_step("bind-commit") }
      app.bb_step("bind-commit")

      bindings.find("divider").try(&.shader).should eq("grain")
      app.bb_mode.should eq(Burl::UI::App::Mode::Decorate)
    end
  end

  # Found beside it, as lane-busyfreeze found it for remarks: nothing in
  # Bind arms the tail save, so the footer said "saved" over a write the
  # file's tail (ADR-0011) had not taken in.
  {"a bind" => "grain", "an unbind" => nil}.each do |label, selected|
    it "arms the tail save after #{label}" do
      with_shader_file do |app, _, bindings|
        bindings.set("divider", "grain") unless selected
        app.bb_open_bind!("divider", selected)
        app.bb_saved!
        app.bb_step("bind-commit")
        app.bb_tail_armed?.should be_true
      end
    end
  end

  # The no-write control for the arm above: a refused Bind changed
  # nothing, so it must not claim the file needs saving.
  it "does not arm the tail save when the bind is refused" do
    with_shader_file do |app, db, _|
      app.bb_open_bind!("divider", "grain")
      app.bb_saved!
      holding_lock(db) { app.bb_step("bind-commit") }
      app.bb_tail_armed?.should be_false
    end
  end
end
