require "./spec_helper"
require "./support/app_helpers"

# Plan 430, slice OWNRECIPE: which saves of the window vouch for a recipe
# (security-coordinator's condition a on note 2979). Every `vouchwin_` name is
# this file's own.
class Burl::UI::App
  def vouchwin_open!(id : Int64) : Nil
    reload_from_disk!
    @tree.select_item(id)
    reload_body_from_tree!
    @mode = Mode::EditBody
  end

  # The window's own loop over the characters a person typed.
  def vouchwin_type!(text : String) : Nil
    text.each_char { |ch| ch == '\n' ? as_typed { insert_newline! } : typed_char!(ch) }
  end

  # A change to the buffer that no key of a person made.
  def vouchwin_insert!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def vouchwin_save! : Nil
    flush_body!
  end

  def vouchwin_script_paste! : Nil
    @actions["paste"].call
  end
end

private record VouchWin, app : Burl::UI::App, db : Burl::Database, notes : Burl::Notes do
  def recipe : Burl::Note
    notes.create(nil, "Count", body: "", format: "recipe")
  end

  def accepted?(note : Burl::Note) : Bool
    Burl::Recipe::Acceptance.new(db.db, notes).accepted?(note.id)
  end
end

private def vouch_window(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Log")
    db.save
    app = Burl::UI::App.new(notes, db)
    begin
      yield VouchWin.new(app, db, notes)
    ensure
      app.close_database!
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

private VOUCHWIN_TEXT = "Recipe: Count\n"

describe "which saves of the window vouch for a recipe" do
  it "vouches for what a person types, save after save" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!(VOUCHWIN_TEXT)
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_true
      win.app.vouchwin_type!("Doc: Counts.")
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_true
    end
  end

  it "vouches for nothing put into the buffer another way, though a person types after it" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_insert!(VOUCHWIN_TEXT)
      win.app.vouchwin_type!("Doc: Counts.")
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_false
    end
  end

  # The test harness's script calls an action by its name: no person's key.
  it "vouches for nothing an action fired by name put there" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!(VOUCHWIN_TEXT)
      RaylibWidgets::Clipboard.write("Doc: Pasted by a script.")
      win.app.vouchwin_script_paste!
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_false
    end
  end
end
