require "./spec_helper"
require "../src/burl_ui/*"

# Plan 1509, the dirty switch: following a link out of a long note just
# edited took 172-186 ms in `#reload_body_from_tree!`, 151-169 of them in
# `#caret_screen_row_to_keep`, measuring where the caret sat in the note
# being LEFT -- a whole relayout after the edit -- for a screen row only a
# reload of the same note uses. These examples count those measurements:
# none when the reload moves to another note, one when it stays. Helpers
# are prefixed, since every ui spec shares one binary.
class Burl::UI::App
  class_property rm_measured = 0

  private def caret_screen_row_to_keep(note : Int64?) : Int32?
    App.rm_measured += 1
    previous_def
  end

  def rm_open!(url : String) : Nil
    follow_burl_link!(url)
  end

  def rm_note : Int64?
    @body_note_id
  end

  def rm_reload_same! : Nil
    reload_body_from_tree!
  end
end

private def rm_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        long = notes.create(nil, "Long", body: (1..200).map { |i| "- Line #{i}." }.join('\n'))
        small = notes.create(nil, "Small", body: "one line")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.rm_open!("burl://note/#{long.stable_id}")
        yield app, long, small
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "reloading the body measures the kept caret row only for the same note (plan 1509)" do
  it "does not measure the note being left when a link moves to another note" do
    rm_app do |app, long, small|
      app.rm_note.should eq long.id
      before = Burl::UI::App.rm_measured
      app.rm_open!("burl://note/#{small.stable_id}")
      app.rm_note.should eq small.id # the fixture fired: the body moved
      (Burl::UI::App.rm_measured - before).should eq 0
    end
  end

  it "still measures it when the reload stays on the same note" do
    rm_app do |app, long, _small|
      before = Burl::UI::App.rm_measured
      app.rm_reload_same!
      app.rm_note.should eq long.id
      (Burl::UI::App.rm_measured - before).should eq 1
    end
  end
end
