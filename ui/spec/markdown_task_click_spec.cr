require "./spec_helper"
require "./support/app_helpers"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# A click on a box ticks that box's line. Helpers are prefixed `mtc_`.

class Burl::UI::App
  def mtc_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def mtc_tick!(index : Int32) : Nil
    sync_body_to_selection!
    toggle_markdown_task!(index)
  end

  def mtc_lines : Array(String)
    (0...@body_editor.line_count).map { |row| @body_editor.line(row) }
  end
end

# The body after a click on the box numbered *index*, each line without dates.
private def mtc_after(body : String, index : Int32) : Array(String)
  previous = ENV["BURL_UI_SETTINGS"]?
  lines = [] of String
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Click", body, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db).spec_without_queue!
        app.mtc_select!(note.id)
        app.mtc_tick!(index)
        lines = app.mtc_lines.map(&.gsub(/\d{4}-\d{2}-\d{2} /, ""))
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
  lines
end

describe "a box clicked in a note" do
  it "ticks its own line after an item whose box is on a later line" do
    mtc_after("- > q\n      - [ ] ```\n- [ ] two", 0).should eq(["- > q", "      - [ ] ```", "- [x] two"])
  end
end
