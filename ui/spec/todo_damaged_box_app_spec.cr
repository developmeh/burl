require "./spec_helper"
require "./support/app_helpers"
require "../src/burl_ui/*"
require "./support/draw_stub"
require "./support/bad_bytes"

# A todo.txt line that is not UTF-8 is no task (`Burl::Tasks`), so the list,
# the calendar and the matrix, which all draw a task through `#todo_spans`,
# draw its words and no box. Helpers are prefixed `db_`.

class Burl::UI::App
  # What each drawn row says, and the action its box carries.
  def db_rows : Array({String, String?})
    todotxt_lines(body_text).map do |line|
      {line.spans.map(&.text).join.scrub, line.spans.compact_map(&.action).first?}
    end
  end

  def db_show!(id : Int64) : Nil
    @tree.select_item(id)
    3.times do
      update_guarded
      draw_guarded
    end
  end

  def db_tick!(index : Int32) : Nil
    toggle_todo!(index)
  end
end

private def db_app(body : String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  left = ""
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        left = db.path
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Plain first", "text", format: "markdown")
        note = notes.create(nil, "Errands", body, format: "todotxt")
        db.save
        app = Burl::UI::App.new(notes, db).spec_without_queue!
        app.db_show!(note.id)
        yield app, notes, note
      end
    ensure
      {"-wal", "-shm"}.each { |side| File.delete?(left + side) }
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "a damaged todo.txt line" do
  it "shows no box, open or done, and the lines around it keep theirs" do
    BAD_SEQUENCES.each do |bad|
      db_app("milk\nbad #{bad}line\nx 2026-01-01 done #{bad}\neggs") do |app, _, _|
        rows = app.db_rows
        rows.map(&.[1]).should eq(["todo-toggle:0", nil, nil, "todo-toggle:3"])
        rows.map(&.[0].starts_with?("[")).should eq([true, false, false, true])
        rows[1][0].should contain("line")
      end
    end
  end

  it "is not ticked by the action a box would have carried" do
    body = "milk\nbad \xFF line"
    db_app(body) do |app, notes, note|
      app.db_tick!(1)
      notes.find(note.id).not_nil!.body.to_slice.should eq(body.to_slice)
      app.db_rows[0][1].should eq("todo-toggle:0")
    end
  end
end
