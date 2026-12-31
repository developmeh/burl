require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"
require "./support/write_causes"

# Plan 280 (lane-unreadactions). A note whose live object does not parse
# opens, and its selection names it in the footer (frame A of REVIEW note
# 989). The actions that reach the object did not name it. Measured on
# master eaf0d3c7: opening the conflict panel and taking a side raised a
# bare `Merkle::Error`, so the footer said `resolve-conflicts failed - see
# stderr`; accepting the note's guidance did nothing and said nothing; and
# a drain said `could not use copy.burl: block count 3 is not between 0
# and the 0 edge(s) there are`. Each now says the selection's sentence, in
# the shape its failure line already had.
#
# Helpers prefixed `uact_`: every UI spec compiles into one binary, so a
# reopened `App` method shares one namespace with every other spec's.
class Burl::UI::App
  def uact_select!(id : Int64) : Bool
    run_script("expand-all")
    @tree.select_item(id)
    @tree.selected_row.try(&.item.id) == id
  end

  def uact_step!(step : String) : Nil
    run_script_step(step)
  end

  def uact_footer_status : String?
    @link_status
  end

  # Picks `name` in an Import-from-a-copy browser over `dir`, as Enter
  # would, and returns the browser's error line.
  def uact_drain_through_browser!(dir : String, name : String) : String?
    open_file_browser!(BrowsePurpose::ImportCopy, dir)
    browser = @file_browser.not_nil!
    index = (0..64).find { |i| browser.select_index(i); browser.selected_entry.try(&.name) == name }
    raise "no #{name} in #{dir}" unless index
    activate_browser_selection
    @browse_error
  end
end

# Swaps `note_id`'s live object for its edge-less twin and republishes the
# live root, so the tree a drain walks names it too.
private def uact_damage!(db : Burl::Database, note_id : Int64) : Nil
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

private def uact_sentence(id : Int64, title : String) : String
  %(note #{id} #{title.inspect} is stored in a form this burl cannot read)
end

private def uact_settings(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      yield dir
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# Home with "Alpha" and "Other", published to `dir/copy.burl`; both sides
# rename Alpha and rewrite its first line. Yields before any drain.
private def uact_diverged(&)
  uact_settings do |dir|
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      other = notes.create(nil, "Other", body: "o")
      home.save
      copy_path = File.join(dir, "copy.burl")
      home.publish_copy_to(copy_path)
      sid = Burl::Blocks.new(home.db).of(alpha.id)[0].stable_id
      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_notes.rename(copy_notes.all.find! { |n| n.title == "Alpha" }.id, "Alpha theirs")
        Burl::Blocks.new(copy.db).set_text(sid, "THEIRS on the train")
      ensure
        copy.save
        copy.close
      end
      notes.rename(alpha.id, "Alpha mine")
      Burl::Blocks.new(home.db).set_text(sid, "MINE at the desk")
      home.save
      yield home, dir, alpha.id, other.id
    end
  end
end

private def uact_app(db : Burl::Database) : Burl::UI::App
  app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
  app.action_failure_io = IO::Memory.new
  app
end

describe "an action on a note burl cannot read" do
  it "names it when its guidance is accepted, and accepts nothing" do
    uact_settings do |_dir|
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Parent", "line one")
        Burl::Guidance.new(db.db).set(parent.id, ["be brief"])
        db.save
        uact_damage!(db, parent.id)
        app = uact_app(db)
        app.uact_select!(parent.id).should be_true
        # The press accepts only what the box shows, so the box is open.
        app.uact_step!("toggle-guidance-box")
        app.uact_step!("accept-guidance")
        app.uact_footer_status.should eq("accept-guidance failed - #{uact_sentence(parent.id, "Parent")}")
        db.db.scalar("SELECT COUNT(*) FROM guidance_acceptance").should eq(0)
      end
    end
  end

  it "names it when the conflict panel opens over its rows" do
    uact_diverged do |home, dir, alpha_id, _other_id|
      home.import_from!(File.join(dir, "copy.burl")).conflict_count.should eq(2)
      uact_damage!(home, alpha_id)
      app = uact_app(home)
      app.uact_step!("resolve-conflicts")
      app.uact_footer_status.should eq("resolve-conflicts failed - #{uact_sentence(alpha_id, "Alpha mine")}")
    end
  end

  it "names it when a side is taken on a panel opened before the damage, and resolves nothing" do
    uact_diverged do |home, dir, alpha_id, _other_id|
      home.import_from!(File.join(dir, "copy.burl")).conflict_count.should eq(2)
      app = uact_app(home)
      app.uact_step!("resolve-conflicts")
      uact_damage!(home, alpha_id)
      app.uact_step!("conflict-take-theirs")
      app.uact_footer_status.should eq("conflict-take-theirs failed - #{uact_sentence(alpha_id, "Alpha mine")}")
      home.db.scalar("SELECT COUNT(*) FROM merge_conflicts WHERE resolution IS NULL").should eq(2)
    end
  end

  it "names it when a drain is refused for it, though the drain never touches it" do
    uact_diverged do |home, dir, _alpha_id, other_id|
      uact_damage!(home, other_id)
      app = uact_app(home)
      app.uact_drain_through_browser!(dir, "copy.burl").should eq(
        "could not use copy.burl: #{uact_sentence(other_id, "Other")}")
      home.db.scalar("SELECT COUNT(*) FROM merge_conflicts").should eq(0)
    end
  end

  it "still points at stderr for any other failure (the absence control)" do
    uact_settings do |_dir|
      with_test_db do |db|
        app = uact_app(db)
        app.uact_step!("action-fails:create-sibling")
        app.uact_step!("create-sibling")
        app.uact_footer_status.should eq("create-sibling failed - see stderr")
      end
    end
  end
end

# Plan 3242: what taking a side of a merge conflict says when it is not saved.
describe "a merge conflict's answer that cannot be written" do
  {"a held lock", "a table from outside"}.each do |cause|
    it "says it could not resolve, after #{cause}" do
      uact_diverged do |home, dir, _alpha_id, _other_id|
        home.import_from!(File.join(dir, "copy.burl")).conflict_count.should eq(2)
        app = uact_app(home).spec_without_queue!
        app.uact_step!("resolve-conflicts")
        if cause == "a held lock"
          wc_holding_lock(home) { app.uact_step!("conflict-take-theirs") }
        else
          wc_add_unknown_table(home)
          app.uact_step!("conflict-take-theirs")
        end
        app.uact_footer_status.should eq("could not resolve - another program is writing")
        home.db.scalar("SELECT COUNT(*) FROM merge_conflicts WHERE resolution IS NULL").should eq(2)
      end
    end
  end
end
