require "./spec_helper"
require "./support/app_helpers"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/draw_stub"

# A line that is not UTF-8, in a note that is not shown and in the one that
# is, leaves the window running. Helpers are prefixed `bw_`.

class Burl::UI::App
  def bw_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def bw_frames!(steps : String = "") : Nil
    run_script(steps) unless steps.empty?
    3.times do
      update_guarded
      draw_guarded
    end
  end
end

private def bw_app(format : String, body : String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Plain", "text", format: "markdown")
        note = notes.create(nil, "Bytes", body, format: format)
        db.save
        yield Burl::UI::App.new(notes, db).spec_without_queue!, note
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the window over a line that is not UTF-8" do
  { {"todotxt", "a\xFF\nbuy milk"}, {"markdown", "- [ ] a\xFF\n- [ ] two"} }.each do |format, body|
    {"", "tasks", "search"}.each do |step|
      it "runs with the #{format} note not shown, #{step.empty? ? "idle" : step}" do
        bw_app(format, body) do |app, _|
          app.bw_frames!(step)
        end
      end
    end

    it "shows the #{format} note" do
      bw_app(format, body) do |app, note|
        app.bw_select!(note.id)
        app.bw_frames!
      end
    end
  end
end
