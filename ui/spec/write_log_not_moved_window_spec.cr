require "./spec_helper"
require "../src/burl_ui/*"

# WLOG-7 in the window (Paul, REVIEW 2781 item 2, 2026-12-21: "The waiting
# move's line, word for word, until your next change, as k1 draws it"): a
# kept move the notebook could not take when it was replayed is said in
# the save zone as a waiting move's is, whichever replay found it, the one
# before the window opened or the one after another program's change.

# A notebook with "Examples" holding "A nested note", and "Second root
# note" at the top, and a window's settings of its own. Yields the path
# and the three ids.
private def wlnw_notebook(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    path = File.join(dir, "n.burl")
    begin
      created = Burl::Database.create(path)
      notes = Burl::Notes.new(created.db)
      examples = notes.create(nil, "Examples", "", format: "markdown").id
      nested = notes.create(examples, "A nested note", "", format: "markdown").id
      second = notes.create(nil, "Second root note", "", format: "markdown").id
      created.save
      created.close
      yield path, examples, nested, second
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def wlnw_raw(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |raw| yield raw }
end

# What an older burl leaves in the write log: a move of `note` under
# `parent`, from `from`, written by another connection.
private def wlnw_keep_move!(path : String, note : String, parent : String, from : String) : Nil
  wlnw_raw(path) do |raw|
    raw.exec <<-SQL, note, Burl::WriteLog::Placed.new(parent, "zz").to_json, from
      INSERT INTO write_log (at, note, kind, base, change, from_parent, from_sort_key, by, writer)
      VALUES ('2026-12-20T10:00:00.000Z', ?, 'move', NULL, ?, ?, NULL, 'ui', 'burl 1.0')
      SQL
  end
end

private def wlnw_stable(db : Burl::Database, id : Int64) : String
  db.db.query_one("SELECT stable_id FROM notes WHERE id = ?", id, as: String)
end

private K1 = "A nested note was not moved: Second root note was deleted meanwhile"

describe "a kept move the notebook could not take, in the window (WLOG-7)" do
  it "says why in the save zone when the window opens on it, until the next change" do
    wlnw_notebook do |path, examples, nested, second|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        wlnw_keep_move!(path, wlnw_stable(db, nested), wlnw_stable(db, second), wlnw_stable(db, examples))
        Burl::Deleted.trash!(notes, second)
        # What ui.cr does before the window is made.
        Burl::WriteLog.replay!(db.db).should eq(1)
        app = Burl::UI::App.new(notes, db)
        app.footer_save_state.should eq(K1)
        notes.find(nested).not_nil!.parent_id.should eq(examples)
        app.spec_select!(examples)
        app.spec_step("rename,type:Samples,rename-commit")
        # The next frame: a change clears the line, as a waiting move's.
        app.update_guarded
        app.footer_save_state.should_not eq(K1)
      ensure
        db.close
      end
    end
  end

  it "says why when another program's change brings the kept move while the window is open" do
    wlnw_notebook do |path, examples, nested, second|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        app = Burl::UI::App.new(notes, db)
        Burl::Deleted.trash!(notes, second)
        wlnw_keep_move!(path, wlnw_stable(db, nested), wlnw_stable(db, second), wlnw_stable(db, examples))
        app.spec_detect_external_change!
        app.footer_save_state.should eq(K1)
        notes.find(nested).not_nil!.parent_id.should eq(examples)
      ensure
        db.close
      end
    end
  end
end
