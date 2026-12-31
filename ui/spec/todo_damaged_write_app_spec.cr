require "./spec_helper"
require "./support/app_helpers"
require "../src/burl_ui/*"
require "./support/draw_stub"
require "./support/bad_bytes"

# A todo.txt line that is not UTF-8 is no task (`Burl::Tasks`): the context
# panel, a matrix drag and the creation-date stamp leave its bytes as they
# are. Helpers are prefixed `dw_`.

class Burl::UI::App
  def dw_show!(id : Int64) : Nil
    @tree.select_item(id)
    3.times do
      update_guarded
      draw_guarded
    end
  end

  def dw_step(step : String) : Nil
    run_script(step)
  end

  # Every write the context panel makes goes through one of these.
  def dw_panel_writes! : Nil
    set_todo_priority_index!(1)
    set_todo_ike!("do")
    set_todo_due!("2026-03-04")
  end

  def dw_panel_task? : Bool
    !todo_line.nil?
  end

  def dw_drag!(index : Int32) : Nil
    assign_matrix_task!(index, "do")
  end

  def dw_insert(text : String) : Nil
    @body_editor.insert_text(text)
  end

  def dw_leave! : Nil
    leave_body_editor!
  end

  def dw_text : String
    @body_editor.text
  end
end

private def dw_app(body : String, &)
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
        app.dw_show!(note.id)
        yield app
      end
    ensure
      {"-wal", "-shm"}.each { |side| File.delete?(left + side) }
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "writes beside a damaged todo.txt line" do
  it "leaves it alone under the context panel, open or done" do
    BAD_SEQUENCES.each do |bad|
      {"bad #{bad}line", "x 2026-01-01 done #{bad}"}.each do |damaged|
        body = "milk\n#{damaged}"
        dw_app(body) do |app|
          ["edit-body", "editor-down"].each { |step| app.dw_step(step) }
          app.dw_panel_task?.should be_false
          app.dw_panel_writes!
          app.dw_text.to_slice.should eq(body.to_slice)
        end
      end
    end
  end

  it "leaves it alone under a matrix drag, and moves the line beside it" do
    BAD_SEQUENCES.each do |bad|
      body = "milk\nbad #{bad}line"
      dw_app(body) do |app|
        app.dw_drag!(1)
        app.dw_text.to_slice.should eq(body.to_slice)
        app.dw_drag!(0)
        app.dw_text.should_not eq(body)
        app.dw_text.to_slice[-"bad #{bad}line".bytesize..].should eq("bad #{bad}line".to_slice)
      end
    end
  end

  it "stamps no creation date on a new damaged line" do
    dw_app("milk") do |app|
      ["edit-body", "editor-end"].each { |step| app.dw_step(step) }
      app.dw_insert("\nbad \xFF line")
      app.dw_leave!
      app.dw_text.lines.last.to_slice.should eq("bad \xFF line".to_slice)
    end
  end
end
