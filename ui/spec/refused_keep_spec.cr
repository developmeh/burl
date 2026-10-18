require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# BUG REFUSEDKEEP (plan 285, note 822): typing in a note that another
# program archives is refused, and the window used to keep it only on the
# clipboard. On X11 the clipboard dies with the process, so a person who
# quit after the footer said so lost the text: measured on a real display
# on master 74a56012 (the clipboard held it while burl ran, and after
# Ctrl+Q the clipboard, the recovered folder and every note were empty of
# it). The text now also goes to the recovered folder, as a notebook
# replaced or moved away already does (ec518733), and the footer names it.
class Burl::UI::App
  def rk_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def rk_step(step : String) : Nil
    run_script(step)
  end

  def rk_type!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  # The next frame's poll, which adopts the archive and flushes the
  # typing into the refusal.
  def rk_detect! : Nil
    detect_external_change!
  end

  # Quit's keep, for the refusal met by quit's own flush.
  def rk_keep_for_quit : Bool
    keep_edits_for_quit
  end

  def rk_footer : String?
    @link_status
  end
end

private def with_typed_note(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    recovered = File.join(dir, "recovered")
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = recovered
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Typed", "first line", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.rk_select!(note.id)
        app.rk_step("edit-body")
        app.rk_type!("unsaved words ")
        yield app, db, note.id, recovered
      end
    ensure
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
      RaylibWidgets::Clipboard.reset!
    end
  end
end

# Another program archives the note, through a second connection, as
# burl-mcp's burl_note_archive does.
private def archive_elsewhere(db : Burl::Database, id : Int64) : Nil
  other = Burl::Database.open(db.path)
  begin
    Burl::Archive.archive!(Burl::Notes.new(other.db), id)
  ensure
    other.close
  end
end

private def files_in(dir : String) : Array(String)
  Dir.exists?(dir) ? Dir.children(dir).map { |name| File.join(dir, name) } : [] of String
end

private def kept_file(recovered : String, db : Burl::Database) : String
  files = files_in(recovered)
  files.size.should eq(1)
  # The name says why (KEEPEDITS' `fresh_path`), so a keep for another
  # reason in the same second cannot take this one's name.
  File.basename(files.first).should end_with("-archived.md")
  text = File.read(files.first)
  text.should start_with("# Unsaved text from #{File.basename(db.path)}\n")
  text.should contain(%(the note "Typed" was archived))
  text.should contain(%(## The text of "Typed"))
  text.should contain("unsaved words first line")
  text
end

describe "typing in a note archived by another program (BUG REFUSEDKEEP)" do
  it "keeps the text in the recovered folder, and the footer names it, when the next frame adopts the archive" do
    with_typed_note do |app, db, id, recovered|
      archive_elsewhere(db, id)
      files_in(recovered).should be_empty
      app.rk_detect!
      kept_file(recovered, db)
      app.rk_footer.should eq(Burl::UI::Footer.archived_unsaved("Typed", Burl::UI::Recovered.dir_for_footer))
      # The clipboard copy stays, for a paste while burl is open.
      RaylibWidgets::Clipboard.read.should eq("unsaved words first line")
    end
  end

  it "keeps the text in the recovered folder when quit's own flush meets the archive" do
    with_typed_note do |app, db, id, recovered|
      archive_elsewhere(db, id)
      app.rk_keep_for_quit.should be_true
      kept_file(recovered, db)
    end
  end

  # The control: with nothing archived, the typing reaches the note and
  # nothing is kept.
  it "keeps nothing when the note was not archived" do
    with_typed_note do |app, db, id, recovered|
      app.rk_keep_for_quit.should be_true
      files_in(recovered).should be_empty
      Burl::Notes.new(db.db).find(id).not_nil!.body.should eq("unsaved words first line")
    end
  end
end
