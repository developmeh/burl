require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/app_helpers"

# BUG STRANDATTACH (plan 285's backlog, burl-ff's KEEPEDITS pass): a
# notebook moved away strands what was committed after its last save in
# the WAL at the old path, and the away file kept only text. An
# attachment added before the move, and a move, archive or formatting
# change, went unmentioned, so a notebook that never came back lost them
# silently. The away file now names every attachment committed since the
# last save, and says which notes had changes it does not keep.
class Burl::UI::App
  # The frame's poll, which finds the notebook away and keeps.
  def sa_poll! : Nil
    notice_replaced_on_disk!
  end
end

private def with_saved_note(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    recovered = File.join(dir, "recovered")
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = recovered
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Shelf", "a parent", format: "markdown")
        note = notes.create(nil, "Typed", "first line\nsecond line", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.spec_select!(note.id)
        yield app, db, notes, note.id, parent.id, recovered, dir
      end
    ensure
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

private def away(db : Burl::Database, &)
  moved = "#{db.path}.away"
  File.rename(db.path, moved)
  begin
    yield moved
  ensure
    File.rename(moved, db.path) if File.exists?(moved)
  end
end

private def all_text(dir : String) : String
  Dir.exists?(dir) ? Dir.children(dir).sort.map { |name| File.read(File.join(dir, name)) }.join("\n") : ""
end

# What the moved file holds by itself, read from a copy so this process
# opens nothing at the moved path: the old WAL is at the old path, and a
# notebook that never comes back has only this.
private def sqlar_names_in_main_file(moved : String, dir : String) : Array(String)
  copy = File.join(dir, "main-only.burl")
  File.copy(moved, copy)
  probe = DB.open("sqlite3:#{copy}")
  begin
    names = [] of String
    probe.query("SELECT filename FROM sqlar") { |rs| rs.each { names << rs.read(String) } }
    names
  ensure
    probe.close
  end
end

describe "an attachment added before the notebook went away (BUG STRANDATTACH)" do
  it "is named in the away file, with its note" do
    with_saved_note do |app, db, _notes, id, _parent, recovered, dir|
      Burl::Attachments.new(db.db).add(id, "photo.png", Bytes[1, 2, 3, 4])
      Burl::Attachments.new(db.db).add_shortcut(id, File.join(dir, "elsewhere", "talk.pdf"))
      away(db) do |moved|
        # The premise, measured: the attachment is not in the moved file,
        # and the old WAL holds what was committed after the save.
        sqlar_names_in_main_file(moved, dir).should_not contain("photo.png")
        File.size("#{db.path}-wal").should be > 0
        app.sa_poll!
        text = all_text(recovered)
        text.should contain(%("Typed": photo.png))
        text.should contain(%("Typed": talk.pdf))
      end
    end
  end

  # The control, with a positive arm so it cannot pass by naming
  # nothing: a save took the first attachment, and only the second is
  # stranded.
  #
  # An attachment made in the save's own millisecond is listed as
  # unsaved (attachments.cr:536), so photo.png is dated 1 ms back before
  # the save: "attached before the save" then holds however fast the
  # machine is (plan 281).
  it "names only what was attached after the last save" do
    with_saved_note do |app, db, _notes, id, _parent, recovered, _dir|
      Burl::Attachments.new(db.db).add(id, "photo.png", Bytes[1, 2, 3, 4])
      db.db.exec "UPDATE sqlar SET created_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-0.001 seconds') " \
                 "WHERE filename = 'photo.png'"
      db.save
      Burl::Attachments.new(db.db).add(id, "later.png", Bytes[5, 6, 7, 8])
      away(db) do
        app.sa_poll!
        text = all_text(recovered)
        text.should contain(%("Typed": later.png))
        text.should_not contain("photo.png")
      end
    end
  end

  # The bound errs wide on purpose (attachments.cr:536): an attachment
  # dated in the save's own millisecond may have landed after the save
  # read its instant, so it is listed even though this one was saved.
  it "names an attachment dated in the save's own millisecond" do
    with_saved_note do |app, db, _notes, id, _parent, recovered, _dir|
      Burl::Attachments.new(db.db).add(id, "photo.png", Bytes[1, 2, 3, 4])
      db.save
      db.db.exec "UPDATE sqlar SET created_at = ? WHERE filename = 'photo.png'", db.saved_at.not_nil!
      away(db) do
        app.sa_poll!
        all_text(recovered).should contain(%("Typed": photo.png))
      end
    end
  end
end

describe "a move, an archive or a formatting change made before the notebook went away (BUG STRANDATTACH)" do
  it "is listed in the away file as not kept" do
    with_saved_note do |app, db, notes, id, parent_id, recovered, _dir|
      notes.move(id, parent_id, "m")
      notes.set_format(id, "plain")
      Burl::Archive.archive!(notes, parent_id)
      away(db) do
        app.sa_poll!
        text = all_text(recovered)
        text.should contain(%("Typed": moved, format changed))
        # Archiving moves the note into the Archive section, too.
        text.should contain(%("Shelf": moved, archived))
        # The Archive section archiving created is a container, not text
        # somebody wrote: it gets no empty "The text of" entry.
        text.should_not contain(%(The text of "Archive"))
      end
    end
  end

  it "lists nothing when only text changed (the absence control)" do
    with_saved_note do |app, db, notes, id, _parent, recovered, _dir|
      notes.set_body(id, "first line changed\nsecond line")
      away(db) do
        app.sa_poll!
        text = all_text(recovered)
        text.should contain("first line changed") # the file was written
        text.should_not contain("this file does not keep")
      end
    end
  end
end

# The control for the Archive section's skip: a note somebody emptied on
# purpose before the move is a real change, and is still kept.
describe "a note emptied before the notebook went away (BUG STRANDATTACH)" do
  it "is still kept, as an empty text" do
    with_saved_note do |app, db, notes, id, _parent, recovered, _dir|
      notes.set_body(id, "")
      away(db) do
        app.sa_poll!
        all_text(recovered).should contain(%(The text of "Typed", written before the move))
      end
    end
  end
end
