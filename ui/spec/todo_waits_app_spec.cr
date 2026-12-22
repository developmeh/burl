require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"
require "./support/todo_lines"

# The window's half of REVIEW 2894: a due todo.txt line a person wrote here
# starts its recipe by itself, and any other waits, drawn with a run button.
# What a record says is `recipe_todo_waits_spec.cr`'s, in the backend's
# suite. Each `twa_` helper is this file's own.
class Burl::UI::App
  def twa_due_check! : Nil
    @schedule_checked = nil
    run_due_recipes!
  end

  # Buffer row `row` as a person's edit leaves it, not saved yet.
  def twa_edit!(row : Int32, text : String) : Nil
    replace_body_row!(row, text)
    @body_autosaver.edited
  end

  # Types `text` at a place in the buffer, as the editor's keys do.
  def twa_type!(row : Int32, col : Int32, text : String) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, col))
    text == "\n" ? @body_editor.insert_newline : @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def twa_reload! : Nil
    @tree.replace_items(@notes.all)
    reload_body_from_tree!
  end

  def twa_sync! : Nil
    sync_body_to_selection!
  end

  def twa_save! : Nil
    flush_body!
  end

  def twa_waiting : Array(Int32)
    todo_marks_of(body_text).select(&.waits).map(&.line)
  end

  def twa_clear_status! : Nil
    @link_status = nil
  end

  def twa_status : String?
    @link_status
  end

  def twa_probe! : Nil
    @elapsed += HELD_PROBE_SECONDS
    poll_held_elsewhere!
    drain_queue!
  end
end

private TWA_LINE = "Run [[Tidy]] due:2026-01-05"

private record TwaWindow, app : Burl::UI::App, db : Burl::Database, notes : Burl::Notes, todo : Int64 do
  def lines : Array(String)
    notes.find(todo).not_nil!.body.split('\n')
  end

  def inbox_archived? : Bool
    notes.all.find! { |note| note.title == "Inbox" }.archived?
  end

  def line_id(row : Int32 = 0) : String
    notes.blocks.of(todo)[row].stable_id
  end

  # Another program's write to the todo.txt note.
  def elsewhere!(text : String) : Nil
    other = Burl::Database.open(db.path)
    begin
      Burl::Notes.new(other.db).set_body_lines(todo, [{line_id.as(String?), text}])
    ensure
      other.close
    end
    app.spec_detect_external_change!
  end
end

# A window on a todo.txt note that holds `body`, written by no person, and
# a recipe that is accepted here.
private def twa_window(body : String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    begin
      notes = Burl::Notes.new(db.db)
      tidy = notes.create(nil, "Tidy", format: "recipe", body: "Recipe: Tidy\n  Archive [[Inbox]]")
      notes.create(nil, "Inbox")
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(tidy.id)
      todo = notes.create(nil, "Todo", format: "todotxt", body: body)
      db.save
      app = Burl::UI::App.new(notes, db)
      app.spec_select!(todo.id)
      app.twa_sync!
      yield TwaWindow.new(app, db, notes, todo.id)
    ensure
      db.close
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# A notebook at `path` like `twa_window`'s, whose todo.txt note must have the
# id `todo`. Answers its Inbox's id.
private def twa_notebook(path : String, body : String, todo : Int64) : Int64
  db = Burl::Database.create(path)
  begin
    notes = Burl::Notes.new(db.db)
    tidy = notes.create(nil, "Tidy", format: "recipe", body: "Recipe: Tidy\n  Archive [[Inbox]]")
    inbox = notes.create(nil, "Inbox")
    Burl::Recipe::Acceptance.new(db.db, notes).accept!(tidy.id)
    notes.create(nil, "Todo", format: "todotxt", body: body).id.should eq todo
    db.save
    inbox.id
  ensure
    db.close
  end
end

describe "a due todo.txt line in the window" do
  # Predicted: marked, and nothing runs. The press runs it, ticks it, and the
  # footer has no time in it.
  it "waits when no person wrote it here, and runs at a press" do
    twa_window(TWA_LINE) do |w|
      w.app.twa_waiting.should eq [1]
      w.app.twa_due_check!
      w.inbox_archived?.should be_false
      w.app.run_waiting_todo!(0)
      w.inbox_archived?.should be_true
      w.lines[0].should start_with "x "
      w.app.twa_status.should eq "Ran Tidy"
      w.app.twa_waiting.should be_empty
    end
  end

  # Predicted: the footer says it failed, with no time in it.
  it "says at a press that its recipe failed" do
    twa_window(TWA_LINE) do |w|
      tidy = w.notes.all.find! { |note| note.title == "Tidy" }
      w.notes.set_body(tidy.id, "Recipe: Tidy\n  Archive [[Nowhere]]")
      Burl::Recipe::Acceptance.new(w.db.db, w.notes).accept!(tidy.id)
      w.app.run_waiting_todo!(0)
      w.app.twa_status.should eq "Tidy failed"
    end
  end

  # Predicted: no mark once it is saved, and the due-check runs it, with the
  # time in the footer as before.
  it "runs by itself when it was typed here" do
    twa_window("Walk") do |w|
      w.app.twa_edit!(0, TWA_LINE)
      w.app.twa_waiting.should be_empty # not saved yet
      w.app.twa_save!
      w.app.twa_waiting.should be_empty
      w.app.twa_due_check!
      w.inbox_archived?.should be_true
      w.app.twa_status.should eq "Ran Tidy (00:00)"
    end
  end

  # Predicted: a word added leaves it waiting, and a new date does not.
  it "is the person's once they change what it asks for, and not before" do
    twa_window(TWA_LINE) do |w|
      w.app.twa_edit!(0, "(A) #{TWA_LINE}")
      w.app.twa_save!
      w.app.twa_waiting.should eq [1]
      w.app.twa_edit!(0, "(A) Run [[Tidy]] due:2026-01-06")
      w.app.twa_save!
      w.app.twa_waiting.should be_empty
      w.app.twa_due_check!
      w.inbox_archived?.should be_true
    end
  end

  # Predicted: the person's own line still runs by itself after each edit of
  # the editor's that moves it or its words: typed into, pushed down by Enter
  # before it, and split so that it lost its rec:.
  it "stays the person's when they type in it, press Enter in it or move it" do
    {
      "typed in"     => {0, 3, " it"},
      "Enter before" => {0, 0, "\n"},
      "Enter after"  => {0, 34, "\n"},
      "split"        => {0, 27, "\n"},
    }.each do |how, (row, col, typed)|
      twa_window("Walk") do |w|
        w.app.twa_edit!(0, "#{TWA_LINE} rec:1d")
        w.app.twa_save!
        w.app.twa_type!(row, col, typed)
        w.app.twa_save!
        {how, w.app.twa_waiting}.should eq({how, [] of Int32})
        w.app.twa_due_check!
        {how, w.inbox_archived?}.should eq({how, true})
      end
    end
  end

  # Predicted: the button's name does nothing where no button is drawn: on
  # a line due later, and on one that is not a schedule.
  it "is run by no press where nothing waits" do
    twa_window("Run [[Tidy]] due:2999-01-05\nWalk") do |w|
      2.times { |i| w.app.run_waiting_todo!(i) }
      w.inbox_archived?.should be_false
      w.lines[0].should eq "Run [[Tidy]] due:2999-01-05"
    end
  end

  # Predicted: the line another program changed since it was drawn is not
  # run; the pane shows what it says now.
  it "is not run by a press on what it said before" do
    twa_window(TWA_LINE) do |w|
      w.app.todo_reading_marks[0].waits.should be_true
      other = Burl::Database.open(w.db.path)
      Burl::Notes.new(other.db).set_body_lines(w.todo, [{w.line_id.as(String?), "Run [[Tidy]] due:2026-01-04"}])
      other.close
      w.app.run_waiting_todo!(0)
      w.inbox_archived?.should be_false
      w.lines.should eq ["Run [[Tidy]] due:2026-01-04"]
    end
  end

  # Predicted: ticked and unticked here, it is still the person's. Ticked
  # here and unticked by another program, it waits.
  it "keeps its record through a tick and an untick here, and not through an untick elsewhere" do
    twa_window("Walk") do |w|
      w.app.twa_edit!(0, TWA_LINE)
      w.app.twa_save!
      2.times { w.app.toggle_todo!(0) }
      w.app.twa_waiting.should be_empty
      w.app.toggle_todo!(0)
      w.lines[0].should start_with "x "
      w.elsewhere!(TWA_LINE)
      w.app.twa_waiting.should eq [1]
      w.app.twa_due_check!
      w.inbox_archived?.should be_false
    end
  end

  # Predicted: another program dates line 1 while line 2 is typed here. The
  # save merges the two and the window is loaded again; the save after that
  # still leaves line 1 waiting, and line 2 is the person's.
  it "is not the person's when a save merged someone else's change into the window" do
    twa_window("Walk\nWater") do |w|
      w.app.twa_edit!(1, TWA_LINE)
      other = Burl::Database.open(w.db.path)
      ids = Burl::Notes.new(other.db).blocks.of(w.todo).map(&.stable_id.as(String?))
      Burl::Notes.new(other.db).set_body_lines(w.todo, [{ids[0], "Run [[Tidy]] due:2026-01-04"}, {ids[1], "Water"}])
      other.close
      w.app.twa_save!
      w.lines.should eq ["Run [[Tidy]] due:2026-01-04", TWA_LINE]
      w.app.twa_waiting.should eq [1]
      w.app.twa_edit!(1, "#{TWA_LINE} +home")
      w.app.twa_save!
      w.app.twa_waiting.should eq [1]
    end
  end

  # Predicted: a note put in with a body and no line rows has no base, so the
  # first save writes every line. The due one was there, and waits.
  it "is not the person's when their first save only gave it an id" do
    twa_window("Walk") do |w|
      w.db.db.exec("DELETE FROM blocks WHERE note_id = ?", w.todo)
      w.db.db.exec("UPDATE notes SET body = ? WHERE id = ?", "Walk\n#{TWA_LINE}", w.todo)
      w.app.twa_reload!
      w.app.twa_edit!(0, "Walk far")
      w.app.twa_save!
      w.lines.should eq ["Walk far", TWA_LINE]
      w.app.twa_waiting.should eq [2]
    end
  end

  # Predicted: with no upgrade pass made, the line waits and the footer says
  # why, once. With it made, the footer says nothing.
  it "waits, and the footer says so once, when the upgrade could not record it" do
    twa_window(TWA_LINE) do |w|
      w.app.twa_due_check!
      w.app.twa_status.should be_nil
      w.db.db.exec("DELETE FROM recipe_acceptance WHERE note_stable_id = ?", Burl::Recipe::TodoLines::PASSED)
      w.app.twa_due_check!
      w.app.twa_status.should eq Burl::UI::Footer::TODO_LINES_UNRECORDED
      w.inbox_archived?.should be_false
      w.app.twa_clear_status!
      w.app.twa_due_check!
      w.app.twa_status.should be_nil
    end
  end

  # Predicted: typed while another process holds the lock, the line has its
  # record once the text has landed.
  it "is the person's when its save waited in the queue" do
    twa_window("Walk") do |w|
      DB.open("sqlite3://#{URI.encode_path(w.db.path)}") do |holder|
        holder.using_connection do |conn|
          conn.exec "BEGIN IMMEDIATE"
          w.app.twa_edit!(0, TWA_LINE)
          Burl::WriteTransaction.with_busy_timeout(0) { w.app.twa_save! }
          w.app.queue_waiting?.should be_true
          conn.exec "ROLLBACK"
        end
      end
      20.times { w.app.twa_probe! if w.app.queue_waiting? }
      w.app.queue_waiting?.should be_false
      w.lines.should eq [TWA_LINE]
      w.app.spec_detect_external_change!
      w.app.twa_waiting.should be_empty
      w.app.twa_due_check!
      w.inbox_archived?.should be_true
    end
  end

  # Predicted: the line in the second notebook waits. Its todo.txt note has
  # the first one's number, and a landing there records nothing for it.
  it "is not the person's because they typed the same in another notebook" do
    twa_window("Walk") do |w|
      with_test_dir do |dir|
        path = File.join(dir, "other.burl")
        inbox = twa_notebook(path, "Walk\n#{TWA_LINE}", w.todo)
        DB.open("sqlite3://#{URI.encode_path(w.db.path)}") do |holder|
          holder.using_connection do |conn|
            conn.exec "BEGIN IMMEDIATE"
            w.app.twa_type!(0, 4, "\n")
            w.app.twa_type!(1, 0, TWA_LINE)
            Burl::WriteTransaction.with_busy_timeout(0) { w.app.twa_save! }
            w.app.queue_waiting?.should be_true
            conn.exec "ROLLBACK"
          end
        end
        w.app.open_database!(path)
        w.app.spec_select!(inbox)
        w.app.twa_sync!
        DB.open("sqlite3://#{URI.encode_path(path)}") do |holder|
          holder.using_connection do |conn|
            conn.exec "BEGIN IMMEDIATE"
            w.app.twa_edit!(0, "Later")
            Burl::WriteTransaction.with_busy_timeout(0) { w.app.twa_save! }
            w.app.queue_waiting?.should be_true
            conn.exec "ROLLBACK"
          end
        end
        20.times { w.app.twa_probe! if w.app.queue_waiting? }
        w.app.queue_waiting?.should be_false
        w.app.spec_select!(w.todo)
        w.app.twa_sync!
        w.app.twa_waiting.should eq [2]
      ensure
        # The second notebook; `twa_window` closes the first.
        w.app.db.close
      end
    end
  end

  # Predicted: the same when an action clicked after it waits behind it. The
  # landing that adds the text then stops before the action, and none that
  # empties the queue follows. (Plan 2623 slice 5b: a run or an import waits
  # so, and an export did before.)
  it "is the person's when an action waited behind its save" do
    twa_window("Walk") do |w|
      DB.open("sqlite3://#{URI.encode_path(w.db.path)}") do |holder|
        holder.using_connection do |conn|
          conn.exec "BEGIN IMMEDIATE"
          w.app.twa_edit!(0, TWA_LINE)
          Burl::WriteTransaction.with_busy_timeout(0) { w.app.twa_save! }
          # A run of a recipe that is gone by its turn: it does nothing.
          run = {action: "recipe-run", note: "gone", title: "Gone", verb: "recipe-run", planned: "", fresh: true}
          Burl::WriteQueue.for(w.db.db).not_nil!.append!("action", "", nil, run.to_json)
          conn.exec "ROLLBACK"
        end
      end
      20.times { w.app.twa_probe! if w.app.queue_waiting? }
      w.app.queue_waiting?.should be_false
      w.app.spec_detect_external_change!
      w.app.twa_waiting.should be_empty
      w.app.twa_due_check!
      w.inbox_archived?.should be_true
    end
  end
end
