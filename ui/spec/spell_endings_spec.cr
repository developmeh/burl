require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# A personal-dictionary word's endings across the App's two other paths
# (#251): a word already stored in the file gets them when the file is
# opened again, and forgetting the word takes them away. Both go through
# `App#reopen_speller!`, which replays the `dictionary` table into a new
# checker, so neither needs the stored rows to change.
class Burl::UI::App
  def se_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def se_step(step : String) : Nil
    run_script(step)
  end

  def se_dictionary : Burl::Dictionary
    @dictionary
  end

  # nil when no dictionary is compiled in, as `Checker.open` answers.
  def se_ok?(word : String) : Bool?
    @speller.try(&.ok?(word))
  end
end

private def with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield db, Burl::Notes.new(db.db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def app_on(db : Burl::Database, notes : Burl::Notes, selected : Burl::Note) : Burl::UI::App
  db.save
  app = Burl::UI::App.new(notes, db)
  app.se_select!(selected.id)
  app
end

describe "a personal-dictionary word's endings (#251)" do
  # The row is written straight into the table, as one written before
  # this change is: the word alone, with no flags stored beside it.
  it "a word stored before the change gets -s and -'s when the file is opened" do
    with_app do |db, notes|
      note = notes.create(nil, "Doc", "body")
      Burl::Dictionary.new(db.db).learn("zzzqqq")
      app = app_on(db, notes, note)
      next if app.se_ok?("zzzqqq").nil?

      app.se_ok?("zzzqqq").should be_true
      app.se_ok?("zzzqqqs").should be_true
      app.se_ok?("zzzqqq's").should be_true
    end
  end

  # The forget gesture is two presses (arm, then remove), as the
  # dictionary-word-removed scenario drives it.
  it "forgetting a word takes its endings away with it" do
    with_app do |db, notes|
      note = notes.create(nil, "Doc", "body")
      Burl::Dictionary.new(db.db).learn("zzzqqq")
      app = app_on(db, notes, note)
      next if app.se_ok?("zzzqqq").nil?
      app.se_ok?("zzzqqq's").should be_true

      app.se_step("dictionary")
      app.se_step("dictionary-forget")
      app.se_step("dictionary-forget")
      app.se_dictionary.words.should_not contain("zzzqqq")

      app.se_ok?("zzzqqq").should be_false
      app.se_ok?("zzzqqqs").should be_false
      app.se_ok?("zzzqqq's").should be_false
    end
  end
end
