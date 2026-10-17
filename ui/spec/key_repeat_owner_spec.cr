require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# A held key acts only for the keyboard owner it was pressed under
# (plan 285, BUG MENUTIDY item 3). `App#tick_key_repeat!` forgets the
# held key when the owner changes, and the owner is more than `@mode`:
# the link picker opens inside EditBody, note-find inside Tree and
# EditBody, and the tree's submenu inside ContextMenu, each without a
# mode change, and each reads Down for a list of its own. The submenu
# is not here: opening it takes a right-click on a tree row, and a spec
# has no window to lay one out in (`App#recompute_layout!` reads the
# size from raylib). Its check is the real-display rig on note 756.
#
# Each example ticks once to settle the owner, presses Down, opens the
# new owner (or not, for the control), holds Down past
# `KeyRepeat::DELAY_SECONDS`, and asks whether Down repeats. A real
# frame answers "still held" with `Raylib.key_down?`; here the block
# answers it, so the hold is exact.
class Burl::UI::App
  def kro_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  # A step, then what a real frame does after a keystroke and a script
  # step does not until the next one: offer the link picker.
  def kro_step(step : String) : Nil
    run_script(step)
    sync_link_picker! if @mode == Mode::EditBody
  end

  def kro_tick!(held : Bool) : Nil
    tick_key_repeat! { held }
  end

  def kro_press_down! : Nil
    @key_repeat.repeated?(Raylib::KeyboardKey::Down.to_i, true, @elapsed)
  end

  def kro_hold_past_delay! : Nil
    @elapsed += RaylibWidgets::KeyRepeat::DELAY_SECONDS + 0.1
    tick_key_repeat! { true }
  end

  def kro_down_repeats? : Bool
    @key_repeat.repeated?(Raylib::KeyboardKey::Down.to_i, false, @elapsed)
  end

  def kro_mode : Mode
    @mode
  end
end

private def with_kro_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Typed", "first line", format: "markdown")
        notes.create(nil, "Other", "other line", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.kro_select!(note.id)
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# Settle the owner, press Down, run `opener`, and hold Down past the
# delay. The answer is whether Down repeats in the frame after.
private def held_down_repeats_after(app, opener : String?) : Bool
  app.kro_tick!(true)
  app.kro_press_down!
  app.kro_step(opener) if opener
  app.kro_hold_past_delay!
  app.kro_down_repeats?
end

describe "a held key across a change of keyboard owner (plan 285, MENUTIDY item 3)" do
  it "repeats while the owner stays the same (the control)" do
    with_kro_app do |app|
      app.kro_step("edit-body")
      held_down_repeats_after(app, nil).should be_true
    end
  end

  it "stops when the link picker opens inside EditBody" do
    with_kro_app do |app|
      app.kro_step("edit-body")
      repeats = held_down_repeats_after(app, "type:[[Oth")
      app.link_picker_open?.should be_true
      app.kro_mode.should eq(Burl::UI::App::Mode::EditBody)
      repeats.should be_false
    end
  end

  it "stops when note-find opens inside Tree" do
    with_kro_app do |app|
      repeats = held_down_repeats_after(app, "note-find")
      app.note_find_open?.should be_true
      app.kro_mode.should eq(Burl::UI::App::Mode::Tree)
      repeats.should be_false
    end
  end

  it "stops when note-find opens inside EditBody" do
    with_kro_app do |app|
      app.kro_step("edit-body")
      repeats = held_down_repeats_after(app, "note-find")
      app.note_find_open?.should be_true
      app.kro_mode.should eq(Burl::UI::App::Mode::EditBody)
      repeats.should be_false
    end
  end
end
