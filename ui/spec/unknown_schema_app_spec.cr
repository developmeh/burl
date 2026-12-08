require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# UNKNOWNSCHEMA (plan 285). A notebook whose schema holds tables or
# columns this build does not know was written by a newer burl, and every
# write to it is refused (`Burl::UnknownSchemaRefused`). burl-ui opened it
# as if it could write: no read-only notice, typing accepted, the save
# refused with "escape failed", and the same refusal raised again at quit,
# where nothing caught it and the window came down with a crash report.
#
# The same gesture as the compat rig that found it (lane-importspec):
# select a note, `edit-body`, type, `escape`, then the quit path. The
# control is the same steps on a notebook this build does know.

# A spec-only seam: the body editor open on the selected note, with text
# typed and not yet saved, reached without the gestures that refuse on such
# a file. It stands for any future way into a dirty body that forgets to
# refuse, so the quit flush's rescue has an example that needs it.
class Burl::UI::App
  def us_force_dirty_body!(text : String) : Nil
    sync_body_to_selection!
    @mode = Mode::EditBody
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end
end

private def us_unknown_schema_db(&)
  with_test_dir do |dir|
    path = File.join(dir, "newer.burl")
    seed = Burl::Database.create(path)
    Burl::Notes.new(seed.db).create(nil, "Alpha", body: "alpha text")
    seed.save
    copy_path = File.join(dir, "copy.burl")
    seed.publish_copy_to(copy_path)
    seed.close
    copy = Burl::Database.open(copy_path)
    Burl::Notes.new(copy.db).create(nil, "From the copy", body: "x")
    copy.save
    copy.close
    raw = DB.open("sqlite3://#{URI.encode_path(path)}")
    begin
      # The shape a newer burl's file has: one column and one table this
      # build's schema.sql does not name. Made-up names, because a real
      # version can come to own one: v31 owns the two first used here.
      raw.exec "ALTER TABLE imports ADD COLUMN mystery_column TEXT"
      raw.exec "CREATE TABLE mystery_table (token TEXT PRIMARY KEY)"
    ensure
      raw.close
    end
    db = Burl::Database.open(path)
    # And no write log this build can use (WLOG-8): with one, the window
    # keeps its saves there instead (`kept_while_open_spec.cr`). This spec
    # holds the read-only branch. Dropped after the open, whose migration
    # makes a missing log again, and the open's answers asked again, as a
    # render seed's are.
    DB.open("sqlite3://#{URI.encode_path(path)}") { |drop| drop.exec "DROP TABLE write_log" }
    Burl::SchemaKnowledge.remember!(db.db)
    begin
      yield db, path, copy_path
    ensure
      db.close
    end
  end
end

private def us_app(db : Burl::Database, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["BURL_UI_RECOVERED_DIR"] = File.join(dir, "recovered")
    begin
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.action_failure_io = IO::Memory.new
      yield app
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      ENV.delete("BURL_UI_RECOVERED_DIR")
    end
  end
end

private def us_alpha_body(db : Burl::Database) : String
  Burl::Notes.new(db.db).all.find! { |n| n.title == "Alpha" }.body
end

private def us_select_alpha(app : Burl::UI::App, db : Burl::Database) : Nil
  app.spec_select!(Burl::Notes.new(db.db).all.find! { |n| n.title == "Alpha" }.id)
end

describe "a notebook whose schema this build does not know (UNKNOWNSCHEMA)" do
  it "is open read-only, and the footer says why" do
    us_unknown_schema_db do |db, _, _|
      Burl::SchemaKnowledge.unknown_objects_for(db.db).should_not be_empty # the fixture fired
      us_app(db) do |app|
        app.read_only?.should be_true
        app.footer_save_state.should eq("read-only: written by a newer burl, upgrade to edit")
      end
    end
  end

  it "does not open the editor, so nothing typed is lost and quitting does not crash" do
    us_unknown_schema_db do |db, path, _|
      before = File.read(path)
      us_app(db) do |app|
        us_select_alpha(app, db)
        # One script, as the render harness runs it: the sync between steps
        # is where a refused editor is closed, as the end of `#update` closes
        # it in a real frame.
        app.spec_step("edit-body,type:typed after the open")
        app.mode.should_not eq(Burl::UI::App::Mode::EditBody)
        app.spec_step("escape")
        app.ready_to_quit?.should be_true
        app.shutdown!
      end
      us_alpha_body(db).should eq("alpha text")
      File.read(path).should eq(before)
    end
  end

  it "does not start a rename either, so no title is typed to be lost" do
    us_unknown_schema_db do |db, path, _|
      before = File.read(path)
      us_app(db) do |app|
        us_select_alpha(app, db)
        app.spec_step("rename,type:Renamed,rename-commit")
        app.mode.should_not eq(Burl::UI::App::Mode::Rename)
        app.read_only_message.should eq("! older burl -- nothing was changed")
        app.ready_to_quit?.should be_true
        app.shutdown!
      end
      Burl::Notes.new(db.db).all.map(&.title).should contain("Alpha")
      File.read(path).should eq(before)
    end
  end

  # The quit, reached past every refused gesture: a dirty body on such a
  # file quits without a crash, writes nothing, and keeps the text in the
  # recovered folder under the newer-burl sentence (Paul, REVIEW 1083). In
  # practice nothing can be typed, because every gesture into an editor
  # refuses.
  it "keeps a dirty body that cannot be written, and quits without a crash" do
    us_unknown_schema_db do |db, path, _|
      before = File.read(path)
      us_app(db) do |app|
        us_select_alpha(app, db)
        app.us_force_dirty_body!("typed past the refusal")
        app.mode.should eq(Burl::UI::App::Mode::EditBody) # the seam fired
        app.ready_to_quit?.should be_true
        app.shutdown!
        recovered = ENV["BURL_UI_RECOVERED_DIR"]
        files = Dir.exists?(recovered) ? Dir.children(recovered).map { |name| File.join(recovered, name) } : [] of String
        files.size.should eq(1)
        text = File.read(files.first)
        text.should contain("#{path} was written by a newer burl, so burl opened it read-only and could not write this text to it. " \
                            "burl kept it here, and wrote it to no note.\n")
        text.should contain("typed past the refusal")
      end
      us_alpha_body(db).should eq("alpha text")
      File.read(path).should eq(before)
    end
  end

  # The control: the same steps on a notebook this build knows open the
  # editor and keep what was typed.
  it "leaves a notebook this build knows editable" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Alpha", body: "alpha text")
      us_app(db) do |app|
        app.read_only?.should be_false
        us_select_alpha(app, db)
        app.spec_step("edit-body")
        app.mode.should eq(Burl::UI::App::Mode::EditBody)
        app.spec_step("type:typed")
        app.spec_step("escape")
        us_alpha_body(db).should contain("typed")
      end
    end
  end
end

# Import from a copy and the Serve panel's Pull both open the preview
# through `#preview_copy!`. Its report works on a temporary copy of home,
# and refuses because the import it previews would be refused, with the
# same class the frame loop flashes as read-only. The preview never opens, so Apply
# (`Database#import_from!`) cannot be reached from here; the backend's
# drain_write_guard_spec refuses it at that seam.
describe "Import from a copy into a notebook whose schema this build does not know (UNKNOWNSCHEMA)" do
  it "refuses at the preview, opens nothing, and changes nothing" do
    us_unknown_schema_db do |db, _, copy_path|
      root_before = db.merkle.root_hash
      objects_before = db.db.scalar("SELECT count(*) FROM objects").as(Int64)
      us_app(db) do |app|
        expect_raises(Burl::UnknownSchemaRefused) { app.preview_copy!(copy_path) }
        app.mode.should_not eq(Burl::UI::App::Mode::MergePreview)
      end
      db.merkle.root_hash.should eq(root_before)
      db.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(objects_before)
      Burl::Notes.new(db.db).all.map(&.title).should_not contain("From the copy")
    end
  end
end
