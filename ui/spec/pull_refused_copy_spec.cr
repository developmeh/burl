require "./spec_helper"
require "./support/app_helpers"
require "../src/burl_ui/*"

# REVIEW note 1024, I7 (plan 280; lane-pullrescue). The Serve panel's Pull
# fetches a copy to disk and hands it to `#preview_copy!`, as File > Import
# from a copy does. The File-menu path catches a refusal and shows it in
# the browser's hint line. The Pull's handoff runs from the frame loop
# (`#update_serve`), outside the action rescue, and caught nothing, so a
# fetched file the drain refuses ended burl-ui: a copy whose object store
# is damaged (#432), or a home holding a note burl cannot read. It now
# says the File menu's line under the panel, and the window stays open.
#
# Helpers prefixed `upr_`: every UI spec compiles into one binary.
class Burl::UI::App
  # The state a finished fetch leaves: the copy is on disk at `path`.
  def upr_fetched!(path : String) : Nil
    @mode = Mode::Serve
    @pull_stage = "fetching"
    @pull_done = true
    @pull_failed = nil
    @pull_via_link = false
    @pull_destination = path
  end

  def upr_handoff! : Bool
    pull_handoff?
  end

  def upr_mode : Mode
    @mode
  end

  def upr_pull_stage : String
    @pull_stage
  end

  def upr_pull_error : String?
    @pull_error
  end

  # Unsaved typing in note `id`, as the body editor holds it.
  def upr_type_in_body!(id : Int64, text : String) : Nil
    run_script("expand-all")
    @tree.select_item(id)
    sync_body_to_selection!
    @body_note_id.should eq(id)
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end
end

# Swaps `note_id`'s live object for its edge-less twin and republishes the
# live root, so the tree a drain walks names it.
private def upr_damage!(db : Burl::Database, note_id : Int64) : Nil
  body = db.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                         "WHERE nh.note_id = ?", note_id, as: String)
  hash = Burl::Merkle.digest(Burl::Merkle.preimage(body, [] of String))
  db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
    Burl::Merkle.bin(hash), body.bytesize, body
  db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(hash), note_id
  db.merkle.update_root!
  db.save
  # The fixture fired.
  db.merkle.unreadable_note_reason(hash).not_nil!.should contain("edge(s)")
end

# Home with "Alpha" and "Other", published to `dir/copy.burl`, where the
# copy then rewrites Alpha's first line: a copy with something to drain.
private def upr_fetched_copy(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        alpha = notes.create(nil, "Alpha", body: "one\ntwo")
        other = notes.create(nil, "Other", body: "o")
        home.save
        copy_path = File.join(dir, "copy.burl")
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          sid = Burl::Blocks.new(copy.db).of(alpha.id)[0].stable_id
          Burl::Blocks.new(copy.db).set_text(sid, "one, on the train")
        ensure
          copy.save
          copy.close
        end
        app = Burl::UI::App.new(notes, home).spec_without_queue!
        app.action_failure_io = IO::Memory.new
        yield app, home, copy_path, other.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the Serve panel's Pull handing over a fetched copy the drain refuses" do
  it "says the File menu's line under the panel for a copy with a damaged store, and stays open" do
    upr_fetched_copy do |app, home, copy_path, other_id|
      copy = Burl::Database.open(copy_path)
      begin
        upr_damage!(copy, other_id)
      ensure
        copy.close
      end
      root_before = home.merkle.root_hash
      app.upr_fetched!(copy_path)
      app.upr_handoff!.should be_false
      app.upr_mode.should eq(Burl::UI::App::Mode::Serve)
      app.upr_pull_stage.should eq("related")
      app.upr_pull_error.not_nil!.should start_with(
        "could not use copy.burl: the source's object store is damaged, so nothing was drained")
      home.merkle.root_hash.should eq(root_before)
    end
  end

  it "names the note for a home holding a note burl cannot read" do
    upr_fetched_copy do |app, home, copy_path, other_id|
      upr_damage!(home, other_id)
      app.upr_fetched!(copy_path)
      app.upr_handoff!.should be_false
      app.upr_mode.should eq(Burl::UI::App::Mode::Serve)
      app.upr_pull_error.should eq(
        %(could not use copy.burl: note #{other_id} "Other" is stored in a form this burl cannot read))
    end
  end

  it "still opens the preview for a copy the drain accepts (the absence control)" do
    upr_fetched_copy do |app, _home, copy_path, _other_id|
      app.upr_fetched!(copy_path)
      app.upr_handoff!.should be_true
      app.upr_mode.should eq(Burl::UI::App::Mode::MergePreview)
      app.upr_pull_error.should be_nil
    end
  end
end

describe "the Serve panel's Pull flushing the open notebook before the handoff" do
  # The flush writes the OPEN notebook, so its failure is not a fault of
  # the fetched file: a lock another program holds reaches the frame loop,
  # which answers it with its own line, rather than becoming "could not
  # use copy.burl: ..." under the panel (burl-support's break pass).
  it "lets a refused flush of the open notebook through, as the loop answers it" do
    upr_fetched_copy do |app, home, copy_path, other_id|
      copy = Burl::Database.open(copy_path)
      begin
        upr_damage!(copy, other_id)
      ensure
        copy.close
      end
      app.upr_type_in_body!(other_id, "unsaved ")
      app.upr_fetched!(copy_path)
      holder = Burl::Database.open(home.path)
      begin
        holder.db.exec "BEGIN IMMEDIATE"
        expect_raises(Burl::WriteRefused) { app.upr_handoff! }
      ensure
        holder.db.exec "ROLLBACK"
        holder.close
      end
      app.upr_pull_error.should be_nil
      # As on master: the handoff is not retried every frame under the lock.
      app.upr_pull_stage.should eq("ask")
    end
  end
end
