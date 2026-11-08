require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# plan 285's backlog, "the stranded-frames keep sees nothing when no live
# merkle root was ever published" (burl-ff, KEEPEDITS pass). Measured by
# burl-3a on ac839e92: a notebook opened while another program held its
# write lock (`Database.open_or_hold`) never remembered its saved root, so
# `#saved_root` stayed nil through the upgrade and every edit after it,
# with a live root in the file all along. A move before its first save then
# kept nothing of what was committed since it opened.
class Burl::UI::App
  def hs_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def hs_poll! : Nil
    notice_replaced_on_disk!
  end
end

private def hold_lock_on(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |holder|
    holder.using_connection do |conn|
      conn.exec "BEGIN IMMEDIATE"
      begin
        yield
      ensure
        conn.exec "ROLLBACK"
      end
    end
  end
end

private def all_text(dir : String) : String
  Dir.exists?(dir) ? Dir.children(dir).sort.map { |name| File.read(File.join(dir, name)) }.join("\n") : ""
end

# A saved notebook, opened through the held path while another program
# holds its lock, then upgraded once the lock is free: what a relaunch
# during another burl's quit tail gets (Open 360).
private def with_held_then_upgraded(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    recovered = File.join(dir, "recovered")
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = recovered
    path = File.join(dir, "n.burl")
    begin
      created = Burl::Database.create(path)
      note_id = Burl::Notes.new(created.db).create(nil, "Typed", "first line", format: "markdown").id
      created.save
      created.close
      db = uninitialized Burl::Database
      hold_lock_on(path) { db = Burl::Database.open_or_hold(path) }
      db.upgrade_if_free!.should be_true
      begin
        notes = Burl::Notes.new(db.db)
        app = Burl::UI::App.new(notes, db)
        app.hs_select!(note_id)
        yield app, db, notes, note_id, recovered
      ensure
        db.close
      end
    ensure
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

# A saved notebook with two notes, opened through the held path while
# another program holds its lock. Once the lock is free that program
# edits "Theirs" and attaches a file to it, as a quitting burl's tail
# commits, and the block decides when it closes and whether this window
# upgrades.
private def with_held_by_the_other_program(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    recovered = File.join(dir, "recovered")
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = recovered
    path = File.join(dir, "n.burl")
    begin
      created = Burl::Database.create(path)
      made = Burl::Notes.new(created.db)
      mine = made.create(nil, "Mine", "first line", format: "markdown").id
      theirs = made.create(nil, "Theirs", "first line", format: "markdown").id
      created.save
      created.close
      db = uninitialized Burl::Database
      hold_lock_on(path) { db = Burl::Database.open_or_hold(path) }
      db.held?.should be_true
      begin
        other = Burl::Database.open(path)
        Burl::Notes.new(other.db).set_body(theirs, "the other program's tail edit")
        Burl::Attachments.new(other.db).add(theirs, "theirs.png", Bytes[1, 2, 3, 4])
        # Dated 5 ms back, before the instant the upgrade reads after this
        # line, however fast the machine is. An attachment in the upgrade's
        # own millisecond counts as this window's, which errs wide
        # (attachments.cr:536), and a fast machine landed this one there.
        other.db.exec "UPDATE sqlar SET created_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-0.005 seconds') " \
                      "WHERE filename = 'theirs.png'"
        yield db, other, Burl::Notes.new(db.db), mine, theirs, recovered
      ensure
        db.close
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
    yield
  ensure
    File.rename(moved, db.path) if File.exists?(moved)
  end
end

describe "a notebook opened while another program held it, edited, then moved away" do
  it "keeps the edits committed since it opened" do
    with_held_then_upgraded do |app, db, notes, id, recovered|
      notes.set_body(id, "edited after the upgrade")
      away(db) do
        app.hs_poll!
        text = all_text(recovered)
        text.should contain(%(The text of "Typed", written before the move))
        text.should contain("edited after the upgrade")
      end
    end
  end

  # burl-35's H1: the saved root is remembered at the upgrade, so what the
  # other program committed while this window was held is not called this
  # window's. Remembered at the hold, its tail edit and its attachment
  # were both kept here as "before the move". The presence arm comes
  # first, so a red on the absence arms says the file was written.
  it "keeps none of what the other program committed before the upgrade" do
    with_held_by_the_other_program do |db, other, notes, mine, _theirs, recovered|
      other.close
      db.upgrade_if_free!.should be_true
      app = Burl::UI::App.new(notes, db)
      app.hs_select!(mine)
      notes.set_body(mine, "mine, after the upgrade")
      away(db) do
        app.hs_poll!
        text = all_text(recovered)
        text.should contain("mine, after the upgrade")
        text.should_not contain("the other program's tail edit")
        text.should_not contain("theirs.png")
      end
    end
  end

  # The bound errs wide on purpose (attachments.cr:536): an attachment
  # dated in the upgrade's own millisecond may have landed after the
  # upgrade read its instant, so it is listed as this window's.
  it "names an attachment dated in the upgrade's own millisecond" do
    with_held_by_the_other_program do |db, other, _notes, _mine, _theirs, recovered|
      other.close
      db.upgrade_if_free!.should be_true
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      db.db.exec "UPDATE sqlar SET created_at = ? WHERE filename = 'theirs.png'", db.saved_at.not_nil!
      away(db) do
        app.hs_poll!
        all_text(recovered).should contain(%("Theirs": theirs.png))
      end
    end
  end

  # A window moved while still held has no edits of its own, so whatever
  # the WAL holds is the other program's.
  it "keeps nothing of the other program's when it is moved while still held" do
    with_held_by_the_other_program do |db, other, notes, _mine, theirs, recovered|
      other.close
      app = Burl::UI::App.new(notes, db)
      app.hs_select!(theirs)
      away(db) do
        app.hs_poll!
        db.held?.should be_true
        text = all_text(recovered)
        text.should_not contain("the other program's tail edit")
        text.should_not contain("theirs.png")
      end
    end
  end

  # The control: an ordinary open of the same file keeps the same edit,
  # so the held path is the only difference.
  it "keeps them after an ordinary open too (the control)" do
    previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
    with_test_dir do |dir|
      recovered = File.join(dir, "recovered")
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      ENV[Burl::UI::Recovered::DIR_ENV] = recovered
      path = File.join(dir, "n.burl")
      begin
        created = Burl::Database.create(path)
        id = Burl::Notes.new(created.db).create(nil, "Typed", "first line", format: "markdown").id
        created.save
        created.close
        db = Burl::Database.open(path)
        begin
          notes = Burl::Notes.new(db.db)
          app = Burl::UI::App.new(notes, db)
          app.hs_select!(id)
          notes.set_body(id, "edited after the upgrade")
          away(db) do
            app.hs_poll!
            all_text(recovered).should contain("edited after the upgrade")
          end
        ensure
          db.close
        end
      ensure
        previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
        previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
      end
    end
  end
end
