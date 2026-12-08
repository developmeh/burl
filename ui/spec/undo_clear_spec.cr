require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 285, BUG UNDOCLEAR: an outside write to note Y used to throw away
# every undo step, so with agents writing every few seconds Ctrl+Z after
# a delete brought back nothing (burl-history, 2026-12-02, measured on
# 1.80.2). Now only the steps naming a note the write changed, or a
# parent of one, go. The write comes from a second connection, as the
# MCP's does, and reaches the app through its own per-frame poll.
class Burl::UI::App
  def ucl_select!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def ucl_step(step : String) : Nil
    run_script(step)
  end

  def ucl_poll! : Nil
    detect_external_change!
  end

  def ucl_trash!(id : Int64) : Nil
    @ctl.trash_note!(@notes.find(id).not_nil!)
  end

  def ucl_rename!(id : Int64, title : String) : Nil
    @tree.select_item(id)
    @ctl.rename_selected(title)
  end

  # A recipe run's step: it names no notes.
  def ucl_push_run! : Nil
    @ctl.push_run("run", -> { nil }, -> { nil })
  end

  def ucl_undo! : Nil
    @actions["undo"].call
  end

  def ucl_can_undo? : Bool
    @ctl.can_undo?
  end

  def ucl_status : String?
    @link_status
  end

  def ucl_type!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def ucl_editor_can_undo? : Bool
    @body_editor.can_undo?
  end

  def ucl_editor_undo! : Nil
    @body_editor.undo
  end

  def ucl_body : String
    body_text
  end
end

private def with_undo_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        app = Burl::UI::App.new(notes, db)
        yield app, db, notes
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# A note made by another program before the step under test, so it pushes
# no undo step of its own; the app adopts it on its next poll.
private def ucl_root(app, db : Burl::Database, title : String, parent : Int64? = nil) : Int64
  id = 0_i64
  ucl_elsewhere(db) { |other| id = other.create(parent, title, "#{title} body").id }
  app.ucl_poll!
  id
end

# The MCP's write: another connection.
private def ucl_elsewhere(db : Burl::Database, &)
  other = Burl::Database.open(db.path)
  begin
    yield Burl::Notes.new(other.db)
  ensure
    other.close
  end
end

describe "an outside write and the undo history (plan 285, BUG UNDOCLEAR)" do
  it "keeps the undo of a delete when another program writes a different note" do
    with_undo_app do |app, db, notes|
      x = ucl_root(app, db, "X")
      y = ucl_root(app, db, "Y")
      app.ucl_trash!(x)
      Burl::Deleted.deleted?(notes, x).should be_true

      ucl_elsewhere(db) { |other| other.set_body(y, "agent wrote this") }
      app.ucl_poll!

      app.ucl_can_undo?.should be_true
      app.ucl_undo!
      Burl::Deleted.deleted?(notes, x).should be_false
      notes.find(x).not_nil!.parent_id.should be_nil
      notes.find(y).not_nil!.body.should eq("agent wrote this")
    end
  end

  it "drops the undo of a rename when another program writes that note, and says why" do
    with_undo_app do |app, db, notes|
      x = ucl_root(app, db, "X")
      app.ucl_rename!(x, "X2")

      ucl_elsewhere(db) { |other| other.set_body(x, "agent wrote this") }
      app.ucl_poll!

      app.ucl_can_undo?.should be_false
      app.ucl_undo!
      app.ucl_status.should eq(Burl::UI::Footer::NOTHING_TO_UNDO_DROPPED)
      notes.find(x).not_nil!.title.should eq("X2")
    end
  end

  it "drops the undo of a delete when another program adds a note under its old parent" do
    with_undo_app do |app, db, notes|
      parent = ucl_root(app, db, "P")
      x = ucl_root(app, db, "X", parent)
      app.ucl_trash!(x)

      ucl_elsewhere(db) { |other| other.create(parent, "Arrived") }
      app.ucl_poll!

      app.ucl_can_undo?.should be_false
    end
  end

  it "keeps the other steps in order when one is dropped" do
    with_undo_app do |app, db, notes|
      a = ucl_root(app, db, "A")
      b = ucl_root(app, db, "B")
      app.ucl_rename!(a, "A2")
      app.ucl_rename!(b, "B2")

      ucl_elsewhere(db) { |other| other.set_body(b, "agent wrote this") }
      app.ucl_poll!

      app.ucl_undo!
      notes.find(a).not_nil!.title.should eq("A")
      notes.find(b).not_nil!.title.should eq("B2")
      app.ucl_can_undo?.should be_false
    end
  end

  it "drops a step that names no notes on any outside write" do
    with_undo_app do |app, db, notes|
      y = ucl_root(app, db, "Y")
      app.ucl_push_run!

      ucl_elsewhere(db) { |other| other.set_body(y, "agent wrote this") }
      app.ucl_poll!

      app.ucl_can_undo?.should be_false
    end
  end

  describe "the body editor's own undo" do
    it "keeps it when another program writes a different note" do
      with_undo_app do |app, db, notes|
        a = ucl_root(app, db, "A")
        b = ucl_root(app, db, "B")
        app.ucl_select!(a)
        app.ucl_step("edit-body")
        app.ucl_type!("typed ")

        ucl_elsewhere(db) { |other| other.set_body(b, "agent wrote this") }
        app.ucl_poll!

        app.ucl_editor_can_undo?.should be_true
        app.ucl_editor_undo!
        app.ucl_body.should eq("A body")
      end
    end

    it "drops it when another program writes the open note" do
      with_undo_app do |app, db, notes|
        a = ucl_root(app, db, "A")
        app.ucl_select!(a)
        app.ucl_step("edit-body")
        app.ucl_type!("typed ")

        ucl_elsewhere(db) { |other| other.set_body(a, "A body\nagent line") }
        app.ucl_poll!

        app.ucl_body.should contain("agent line")
        app.ucl_editor_can_undo?.should be_false
      end
    end
  end
end
