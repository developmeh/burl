require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Ctrl+F's matches follow the note while the bar is open (plan 410,
# burl-3a's N1 on lane-find). They are recomputed only when what they
# were computed from moves, and that used to be the body's SIZE, with the
# whole text only while hide-done was on -- so an edit of the same length
# left the count, the bands and the steps on text that was gone. The path
# is Paul's own: an agent rewrites the note over the MCP while he has the
# bar open. So the edit here comes from a second connection, as the MCP's
# does, and reaches the app through its own per-frame poll.
class Burl::UI::App
  def spec_note_find_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def spec_note_find_step(step : String) : Nil
    run_script(step)
  end

  def spec_note_find_query(text : String) : Nil
    @note_find_field.set(text)
  end

  def spec_note_find_poll! : Nil
    detect_external_change!
  end

  # The matches as the frame would leave them: the frame refreshes before
  # it draws.
  def spec_note_find_matches : Array(NoteFind::Match)
    refresh_note_find!
    @note_find_matches
  end
end

private def with_open_note(format : String, body : String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Find me", body, format: format)
        app = Burl::UI::App.new(notes, db)
        app.spec_note_find_select!(note.id)
        yield app, db, note.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# The MCP's write: another connection, so the app sees it only by polling.
private def write_elsewhere(db : Burl::Database, id : Int64, body : String) : Nil
  other = Burl::Database.open(db.path)
  begin
    Burl::Notes.new(other.db).set_body(id, body)
  ensure
    other.close
  end
end

describe "Ctrl+F while the note changes under it (plan 410, N1)" do
  # The reading view (markdown) and the source view (plain text), since
  # each builds its matches from a different text.
  {"markdown", "plain"}.each do |format|
    it "moves the #{format} note's matches when an edit elsewhere keeps the body's length" do
      with_open_note(format, "alpha beta\n") do |app, db, id|
        app.spec_note_find_step("note-find")
        app.spec_note_find_query("beta")
        before = app.spec_note_find_matches
        before.size.should eq(1)

        after_body = "beta alpha\n"
        after_body.size.should eq("alpha beta\n".size) # the case that was missed
        write_elsewhere(db, id, after_body)
        app.spec_note_find_poll!

        after = app.spec_note_find_matches
        after.size.should eq(1)
        after.first.should_not eq(before.first)
        after.first[0].should eq(0)
      end
    end

    it "drops the #{format} note's match when an edit elsewhere removes it at the same length" do
      with_open_note(format, "alpha beta\n") do |app, db, id|
        app.spec_note_find_step("note-find")
        app.spec_note_find_query("beta")
        app.spec_note_find_matches.size.should eq(1)

        write_elsewhere(db, id, "alpha gamm\n")
        app.spec_note_find_poll!

        app.spec_note_find_matches.should be_empty
      end
    end
  end
end
