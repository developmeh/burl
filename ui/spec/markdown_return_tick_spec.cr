require "./spec_helper"
require "./support/app_helpers"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# A click on a box in a note with a carriage return inside a line ticks that
# box's line.

class Burl::UI::App
  def mrt_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def mrt_tick!(index : Int32) : Nil
    sync_body_to_selection!
    toggle_markdown_task!(index)
  end

  def mrt_lines : Array(String)
    (0...@body_editor.line_count).map { |row| @body_editor.line(row) }
  end
end

describe "a box ticked in a note with a carriage return inside a line" do
  it "ticks its own line" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Return", "alpha\rbeta\n\n- [ ] one\n- [ ] two", format: "markdown")
          db.save
          app = Burl::UI::App.new(notes, db).spec_without_queue!
          app.mrt_select!(note.id)
          app.mrt_tick!(0)
          app.mrt_lines[2..].map(&.gsub(/\d{4}-\d{2}-\d{2} /, "")).should eq(["- [x] one", "- [ ] two"])
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end
