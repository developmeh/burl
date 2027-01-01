require "./spec_helper"
require "../src/burl_ui/*"

# The bell's To accept tab (REVIEW 3022): what a press on it does and when
# its list is read. What the frames draw is in the render scenarios
# `bell-to-accept-*`. Helpers are prefixed `bta`, since every ui spec
# shares one binary.
class Burl::UI::App
  def bta_refresh! : Nil
    refresh_seen!
    bta_settle!
  end

  def bta_refresh_only! : Nil
    refresh_seen!
  end

  def bta_open_tab! : Nil
    @actions["open-bell"].call
    press_bell_target!(BellTarget::Tab, BellFace::Tab::ToAccept.value.to_i64)
    bta_settle!
  end

  def bta_tab : BellFace::Tab
    @bell_tab
  end

  def bta_rows : Array(String)
    to_accept_items.map { |item| item.kind.row? ? "#{item.text}|#{item.word}" : item.text }
  end

  # Every target the tab's rows add, at a fixed place: its kind and note.
  def bta_targets : Array({BellTarget, Int64?})
    to_accept_targets(0, 0, 440).map { |(kind, _, id)| {kind, id} }
  end

  def bta_press_row!(id : Int64) : Nil
    press_bell_target!(BellTarget::Row, id)
  end

  def bta_note_id : Int64?
    @body_note_id
  end

  def bta_press!(kind : BellTarget, payload : Int64? = nil) : Nil
    press_bell_target!(kind, payload)
    bta_settle!
  end

  # Not now on the first row drawn, as its target carries it.
  def bta_not_now! : Nil
    press_bell_target!(BellTarget::NotNow, bta_not_now_of_first)
    bta_settle!
  end

  def bta_not_now_of_first : Int64?
    bta_targets.find { |(kind, _)| kind.not_now? }.try(&.[1])
  end

  def bta_hint? : Bool
    to_accept_hint_h > 0
  end

  def bta_marks! : Nil
    refresh_guidance_marks!
    bta_settle!
  end

  def bta_failed? : Bool
    @to_accept_failed
  end

  # The list is read off the frame: asks for it as the popup's draw does, and lets
  # a read that is not held land.
  def bta_settle! : Nil
    to_accept_ask!
    @jobs.drain
  end

  def bta_hold! : Nil
    @jobs.hold(TO_ACCEPT_JOB)
  end

  def bta_release! : Nil
    @jobs.release(TO_ACCEPT_JOB)
    @jobs.drain
    bta_settle!
  end

  # An answer lands for `db`, asked `ahead` turns from now, saying nothing waits.
  def bta_land_nothing!(db : Burl::Database, ahead : Int32) : Nil
    none = [] of Burl::ToAccept::Row
    empty = Burl::ToAccept::List.new(none, none, none)
    to_accept_landed!(db, @to_accept_turn + ahead, {empty, Burl::ToAccept::Visible.new(empty, none, [] of Burl::ToAccept::NotNow::Entry)})
  end

  # `read` lands as the answer of a read of `db`, asked `ahead` turns from now.
  def bta_land!(db : Burl::Database, ahead : Int32, read : {Burl::ToAccept::List, Burl::ToAccept::Visible}?) : Nil
    to_accept_landed!(db, @to_accept_turn + ahead, read)
  end

  # What the tab says in place of rows, as the manifest names it.
  def bta_words : Array(String)
    to_accept_row_words
  end

  # A second has gone by since a read failed.
  def bta_retry_due! : Nil
    @to_accept_retry_at = 0.0
    bta_settle!
  end

  def bta_put_off : Int32
    to_accept_put_off
  end

  def bta_bell : Burl::Bell::Summary
    @bell.not_nil!
  end
end

# A read that cannot be started (the notebook does not say its id), and one
# that fails, each while its switch is on.
class Burl::Database
  class_property bta_no_id = false

  def notebook_id : String
    raise "bta: the notebook does not say its id" if Database.bta_no_id
    previous_def
  end
end

class Burl::UI::App
  class_property bta_read_fails = false

  def self.to_accept_read(db, guided : Set(Int64), today : String, book : String,
                          store : Burl::ToAccept::NotNow) : {Burl::ToAccept::List, Burl::ToAccept::Visible}
    raise "bta: the list cannot be read" if bta_read_fails
    previous_def
  end

  # Asks as the popup's draw does, three frames of it, while no read can be
  # started.
  def bta_settle_unstartable! : Nil
    Burl::Database.bta_no_id = true
    begin
      3.times { bta_settle! }
    ensure
      Burl::Database.bta_no_id = false
    end
  end
end

# What the reads said in the log while the block ran, a line each.
private def bta_logged(&) : Array(String)
  log = IO::Memory.new
  Burl::UI::App.to_accept_log = log
  begin
    yield
  ensure
    Burl::UI::App.to_accept_log = STDERR
  end
  log.to_s.lines
end

private BTA_SCHEDULED = "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]"
private BTA_BY_HAND   = "Recipe: r\n  Archive [[Inbox]]"

private def bta_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  state = ENV["XDG_STATE_HOME"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["XDG_STATE_HOME"] = File.join(dir, "state")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox")
        tidy = notes.create(nil, "Tidy", body: BTA_SCHEDULED, format: "recipe")
        notes.create(nil, "By hand", body: BTA_BY_HAND, format: "recipe")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.bta_refresh_only!
        yield app, notes, db, tidy
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      state ? (ENV["XDG_STATE_HOME"] = state) : ENV.delete("XDG_STATE_HOME")
    end
  end
end

describe "REVIEW 3022: the bell's To accept tab" do
  # REVIEW 3101: the link under the hint opens the To accept page, and
  # accepts nothing.
  it "opens the To accept page from the link under the hint, and has no link when no text waits" do
    bta_app do |app, notes, db, tidy|
      app.bta_open_tab!
      app.to_accept_page_count.should eq(1)
      Burl::UI::ToAcceptFace.read_and_accept(app.to_accept_page_count).should eq("Read and accept (1)...")
      app.bta_press!(Burl::UI::App::BellTarget::OpenToAccept)
      app.mode.bell?.should be_false
      app.to_accept_page_shown?.should be_true
      db.db.scalar("SELECT COUNT(*) FROM recipe_acceptance").should eq(0)
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(tidy.id).should be_true
      app.close_to_accept_page!
      app.bta_refresh!
      app.bta_open_tab!
      app.to_accept_page_count.should eq(0)
      app.bta_targets.should be_empty
    end
  end

  it "lists a scheduled recipe that is not accepted here, and not one that runs by hand" do
    bta_app do |app, _notes, _db, _tidy|
      app.bta_open_tab!
      app.mode.bell?.should be_true
      app.bta_tab.should eq(Burl::UI::BellFace::Tab::ToAccept)
      app.to_accept_count.should eq(1)
      app.bta_rows.should eq(["RECIPES THAT START BY THEMSELVES", "Tidy|schedule"])
    end
  end

  it "opens the row's note and accepts nothing" do
    bta_app do |app, notes, db, tidy|
      app.bta_open_tab!
      app.bta_targets.should eq([{Burl::UI::App::BellTarget::Row, tidy.id.as(Int64?)},
                                 {Burl::UI::App::BellTarget::NotNow, (tidy.id * 4 + Burl::ToAccept::Kind::Recipe.value).as(Int64?)},
                                 {Burl::UI::App::BellTarget::OpenToAccept, nil.as(Int64?)}])
      app.bta_press_row!(tidy.id)
      app.mode.bell?.should be_false
      app.bta_note_id.should eq(tidy.id)
      Burl::Recipe::Acceptance.new(db.db, notes).accepted?(tidy.id).should be_false
      db.db.scalar("SELECT COUNT(*) FROM recipe_acceptance").should eq(0)
    end
  end

  it "does not count in the bell's summary, and the popup never opens on it by itself" do
    bta_app do |app, _notes, _db, _tidy|
      app.bta_settle!
      app.to_accept_count.should eq(1)
      bell = app.bta_bell
      {bell.open, bell.remarks}.should eq({0, 0})
      app.bta_open_tab!
      app.close_bell!
      app.reset_bell_tab!
      app.bta_tab.should_not eq(Burl::UI::BellFace::Tab::ToAccept)
    end
  end

  it "reads the list when the popup asks, and again only after the notebook is refreshed or the popup reopens" do
    bta_app do |app, notes, _db, _tidy|
      app.bta_open_tab!
      app.to_accept_count.should eq(1)
      notes.create(nil, "Sweep", body: BTA_SCHEDULED, format: "recipe")
      app.to_accept_count.should eq(1)
      app.bta_refresh!
      app.to_accept_count.should eq(2)
      notes.create(nil, "Dust", body: BTA_SCHEDULED, format: "recipe")
      app.to_accept_count.should eq(2)
      app.close_bell!
      app.bta_open_tab!
      app.to_accept_count.should eq(3)
    end
  end

  it "says nothing waits once the recipe is accepted" do
    bta_app do |app, notes, db, tidy|
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(tidy.id).should be_true
      app.bta_open_tab!
      app.to_accept_count.should eq(0)
      app.bta_rows.should be_empty
    end
  end

  it "puts a row off with Not now: in burl's state folder, not in the notebook, and never as an accept" do
    bta_app do |app, notes, db, tidy|
      app.bta_open_tab!
      before = db.db.scalar("SELECT total_changes()").as(Int64)
      app.bta_not_now!
      app.mode.bell?.should be_true
      {app.to_accept_count, app.to_accept_put_off}.should eq({0, 1})
      app.bta_rows.should be_empty
      app.bta_targets.should eq([{Burl::UI::App::BellTarget::ShowPutOff, nil.as(Int64?)}])
      app.bta_failed?.should be_false
      File.file?(File.join(ENV["XDG_STATE_HOME"], "burl", "to-accept-not-now")).should be_true
      db.db.scalar("SELECT total_changes()").as(Int64).should eq(before)
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      acceptance.accepted?(tidy.id).should be_false
      Burl::Recipe::Schedule.unaccepted(notes, acceptance).map(&.id).should eq([tidy.id])
    end
  end

  it "keeps the row off when the popup opens again, and shows it again when its text changes" do
    bta_app do |app, notes, _db, tidy|
      app.bta_open_tab!
      app.bta_not_now!
      app.close_bell!
      app.bta_open_tab!
      {app.to_accept_count, app.to_accept_put_off}.should eq({0, 1})
      notes.set_body(tidy.id, BTA_SCHEDULED + "\n  Archive [[Inbox]]")
      app.bta_refresh!
      {app.to_accept_count, app.to_accept_put_off}.should eq({1, 0})
    end
  end

  it "lists the rows put off with Show them, until the popup opens again" do
    bta_app do |app, _notes, _db, _tidy|
      app.bta_open_tab!
      app.bta_not_now!
      app.bta_press!(Burl::UI::App::BellTarget::ShowPutOff)
      {app.to_accept_count, app.to_accept_put_off}.should eq({1, 0})
      app.bta_rows.should eq(["RECIPES THAT START BY THEMSELVES", "Tidy|schedule"])
      app.close_bell!
      app.bta_open_tab!
      {app.to_accept_count, app.to_accept_put_off}.should eq({0, 1})
    end
  end

  it "still opens the note from the row's own band after Show them" do
    bta_app do |app, _notes, _db, tidy|
      app.bta_open_tab!
      app.bta_not_now!
      app.bta_press!(Burl::UI::App::BellTarget::ShowPutOff)
      app.bta_press_row!(tidy.id)
      app.bta_note_id.should eq(tidy.id)
    end
  end

  it "says so and keeps the row when the state folder cannot be written" do
    bta_app do |app, _notes, _db, _tidy|
      blocked = File.join(ENV["XDG_STATE_HOME"], "blocked")
      Dir.mkdir_p(ENV["XDG_STATE_HOME"])
      File.write(blocked, "a file where a folder is wanted")
      ENV["XDG_STATE_HOME"] = blocked
      app.bta_open_tab!
      app.bta_not_now!
      app.bta_failed?.should be_true
      {app.to_accept_count, app.to_accept_put_off}.should eq({1, 0})
    end
  end

  it "does nothing for a Not now whose row is not there" do
    bta_app do |app, _notes, _db, _tidy|
      app.bta_open_tab!
      app.bta_press!(Burl::UI::App::BellTarget::NotNow, 999_999_i64)
      {app.to_accept_count, app.to_accept_put_off}.should eq({1, 0})
    end
  end

  it "lists a note whose guidance is not accepted when the tab is the first thing asked of a new window" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      rules = notes.create(nil, "Rules")
      Burl::Guidance.new(db.db, writer: nil).set(rules.id, ["Write plainly."])
      db.save
      app = Burl::UI::App.new(notes, db)
      app.bta_open_tab!
      app.bta_rows.should eq(["GUIDANCE", "Rules|"])
    end
  end

  it "lists a second note as soon as it gets guidance, without the popup opening again" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      rules = notes.create(nil, "Rules")
      Burl::Guidance.new(db.db, writer: nil).set(rules.id, ["Write plainly."])
      db.save
      app = Burl::UI::App.new(notes, db)
      app.bta_open_tab!
      app.to_accept_count.should eq(1)
      more = notes.create(nil, "More rules")
      Burl::Guidance.new(db.db, writer: nil).set(more.id, ["Write briefly."])
      db.save
      app.bta_marks!
      app.to_accept_count.should eq(2)
    end
  end

  it "lists a note that is not selected when its guidance text changes under the name stored for it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox")
      rules = notes.create(nil, "Rules")
      guidance = Burl::Guidance.new(db.db)
      guidance.set(rules.id, ["Write plainly."])
      guidance.accept!(rules.id)
      db.save
      app = Burl::UI::App.new(notes, db)
      app.bta_refresh!
      app.bta_open_tab!
      app.mode.bell?.should be_true
      app.bta_note_id.should_not eq(rules.id)
      app.bta_rows.should be_empty
      app.close_bell!
      store = Burl::Merkle.new(db.db)
      key = Burl::Guidance.new(db.db).object_for(rules.id).not_nil!.blocks.first
      block = store.block_object(key)
      body = Burl::Merkle.serialize_block(block.stable_id, "Write at length.", block.rich_spans)
      db.db.exec("UPDATE objects SET body = ?, size = ? WHERE hash = ?", body, body.bytesize, Burl::Merkle.bin(key))
      app.bta_open_tab!
      app.mode.bell?.should be_true
      app.bta_rows.should eq(["GUIDANCE", "Rules|"])
    end
  end

  it "puts off the row that was drawn under Not now, also when another row arrives ahead of it before the press" do
    bta_app do |app, notes, db, _tidy|
      app.bta_open_tab!
      drawn = app.bta_not_now_of_first
      inbox = notes.all.find! { |note| note.title == "Inbox" }
      Burl::Guidance.new(db.db, writer: nil).set(inbox.id, ["Write plainly."])
      db.save
      app.bta_marks!
      app.bta_rows.should eq(["GUIDANCE", "Inbox|", "RECIPES THAT START BY THEMSELVES", "Tidy|schedule"])
      app.bta_press!(Burl::UI::App::BellTarget::NotNow, drawn)
      app.bta_rows.should eq(["GUIDANCE", "Inbox|"])
      app.to_accept_put_off.should eq(1)
    end
  end

  it "shows the hint about a row only while a row is drawn" do
    bta_app do |app, _notes, _db, _tidy|
      app.bta_open_tab!
      app.bta_hint?.should be_true
      app.bta_not_now!
      app.to_accept_put_off.should eq(1)
      app.bta_hint?.should be_false
      app.bta_press!(Burl::UI::App::BellTarget::ShowPutOff)
      app.bta_hint?.should be_true
    end
    with_test_db do |db|
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.bta_open_tab!
      app.to_accept_count.should eq(0)
      app.bta_hint?.should be_false
    end
  end
end

describe "the To accept tab's list, read off the frame" do
  it "shows no number and says it is looking until the first read lands" do
    bta_app do |app, _notes, _db, _tidy|
      app.bta_hold!
      app.bta_open_tab!
      app.mode.bell?.should be_true
      app.to_accept_count.should be_nil
      app.to_accept_looking?.should be_true
      app.bta_rows.should be_empty
      Burl::UI::BellFace.tab_label(Burl::UI::BellFace::Tab::ToAccept, true, 0, 0, 0, app.to_accept_count).should eq("To accept")
      app.bta_release!
      app.to_accept_count.should eq(1)
      app.to_accept_looking?.should be_false
      app.bta_rows.should eq(["RECIPES THAT START BY THEMSELVES", "Tidy|schedule"])
    end
  end

  it "keeps the last list, and says it is looking, while a newer read is out" do
    bta_app do |app, notes, _db, _tidy|
      app.bta_open_tab!
      app.to_accept_looking?.should be_false
      app.bta_hold!
      notes.create(nil, "Sweep", body: BTA_SCHEDULED, format: "recipe")
      app.bta_refresh!
      app.to_accept_count.should eq(1)
      app.to_accept_looking?.should be_true
      app.bta_rows.should eq(["RECIPES THAT START BY THEMSELVES", "Tidy|schedule"])
      app.bta_release!
      app.to_accept_count.should eq(2)
      app.to_accept_looking?.should be_false
    end
  end

  it "keeps the last list and the File menu's row when a read fails, and reads again by itself" do
    bta_app do |app, notes, db, _tidy|
      app.bta_open_tab!
      app.to_accept_count.should eq(1)
      app.accept_menu_count.should eq(1)
      notes.create(nil, "Sweep", body: BTA_SCHEDULED, format: "recipe")
      app.bta_refresh_only!
      app.bta_land!(db, 0, nil)
      app.to_accept_count.should eq(1)
      app.accept_menu_count.should eq(1)
      app.bta_rows.should eq(["RECIPES THAT START BY THEMSELVES", "Tidy|schedule"])
      app.to_accept_looking?.should be_true
      app.bta_retry_due!
      app.to_accept_count.should eq(2)
      app.accept_menu_count.should eq(2)
      app.to_accept_looking?.should be_false
    end
  end

  it "says the list could not be read when the first read fails, never that nothing waits, and reads again by itself" do
    bta_app do |app, _notes, db, _tidy|
      app.bta_hold!
      app.bta_open_tab!
      app.bta_land!(db, 0, nil)
      app.to_accept_count.should be_nil
      app.accept_menu_count.should eq(0)
      app.bta_words.should eq(["burl could not read what waits for your accept.", "It is trying again."])
      app.bta_release!
      app.bta_retry_due!
      app.to_accept_count.should eq(1)
      app.bta_words.should eq(["RECIPES THAT START BY THEMSELVES", "Tidy schedule"])
    end
  end

  it "waits its second after a read that could not be started, and says it once" do
    bta_app do |app, notes, _db, _tidy|
      app.bta_open_tab!
      app.to_accept_count.should eq(1)
      notes.create(nil, "Sweep", body: BTA_SCHEDULED, format: "recipe")
      app.bta_refresh_only!
      lines = bta_logged do
        app.bta_settle_unstartable!
        app.bta_settle!
      end
      lines.size.should eq(1)
      app.to_accept_count.should eq(1)
      app.to_accept_looking?.should be_true
      app.bta_retry_due!
      app.to_accept_count.should eq(2)
    end
  end

  it "says a read that keeps failing once, and reads again by itself" do
    bta_app do |app, notes, _db, _tidy|
      app.bta_open_tab!
      notes.create(nil, "Sweep", body: BTA_SCHEDULED, format: "recipe")
      app.bta_refresh_only!
      lines = bta_logged do
        Burl::UI::App.bta_read_fails = true
        begin
          app.bta_settle!
          app.bta_retry_due!
          app.bta_retry_due!
        ensure
          Burl::UI::App.bta_read_fails = false
        end
      end
      lines.size.should eq(1)
      app.to_accept_count.should eq(1)
      app.bta_retry_due!
      app.to_accept_count.should eq(2)
    end
  end

  it "puts a row off at once on Not now, while the read that follows is out" do
    bta_app do |app, _notes, _db, _tidy|
      app.bta_open_tab!
      app.bta_hold!
      app.bta_not_now!
      app.bta_failed?.should be_false
      app.bta_rows.should be_empty
      app.bta_put_off.should eq(1)
      app.bta_release!
      app.bta_rows.should be_empty
      app.bta_put_off.should eq(1)
      app.to_accept_looking?.should be_false
    end
  end

  # A row of a list being read again can name a text that has changed since.
  it "does nothing on Not now while it is looking, and puts the row off once the read lands" do
    bta_app do |app, notes, _db, tidy|
      app.bta_open_tab!
      app.bta_hold!
      notes.set_body(tidy.id, BTA_SCHEDULED + "\n  Archive [[Inbox]]")
      app.bta_refresh!
      app.to_accept_looking?.should be_true
      app.bta_not_now!
      app.bta_failed?.should be_false
      app.bta_rows.should eq(["RECIPES THAT START BY THEMSELVES", "Tidy|schedule"])
      app.bta_put_off.should eq(0)
      File.exists?(File.join(ENV["XDG_STATE_HOME"], "burl", "to-accept-not-now")).should be_false
      app.bta_release!
      app.bta_put_off.should eq(0)
      app.bta_not_now!
      app.bta_rows.should be_empty
      app.bta_put_off.should eq(1)
    end
  end

  it "drops an answer for a notebook that is no longer the open one" do
    bta_app do |app, _notes, _db, _tidy|
      app.bta_open_tab!
      with_test_db do |other|
        app.bta_land_nothing!(other, 3)
      end
      app.to_accept_count.should eq(1)
    end
  end

  it "drops an answer older than the one it shows, and takes a newer one" do
    bta_app do |app, _notes, db, _tidy|
      app.bta_open_tab!
      app.bta_land_nothing!(db, -1)
      app.to_accept_count.should eq(1)
      app.bta_refresh_only!
      app.bta_land_nothing!(db, 0)
      app.to_accept_count.should eq(0)
    end
  end

  it "reads nothing while the popup is closed, whatever changes" do
    bta_app do |app, notes, _db, _tidy|
      app.bta_open_tab!
      app.close_bell!
      notes.create(nil, "Sweep", body: BTA_SCHEDULED, format: "recipe")
      app.bta_refresh_only!
      app.jobs.busy?(Burl::UI::App::TO_ACCEPT_JOB).should be_false
    end
  end
end

# The person opens the bell and at once quits, opens another notebook, or
# has the file replaced: the read is still out. It is a class method on a
# handle of its own, so it ends by itself, and what it answers is for a
# notebook that is no longer the open one.
describe "a To accept read that outlives its notebook" do
  it "closes its handle, leaves no side file, and its late answer changes nothing" do
    bta_app do |app, _notes, _db, _tidy|
      app.bta_open_tab!
      app.to_accept_count.should eq(1)
      with_test_dir do |dir|
        path = File.join(dir, "left.burl")
        left = Burl::Database.create(path)
        notes = Burl::Notes.new(left.db)
        notes.create(nil, "Inbox")
        notes.create(nil, "Sweep", body: BTA_SCHEDULED, format: "recipe")
        notes.create(nil, "Dust", body: BTA_SCHEDULED, format: "recipe")
        book = left.notebook_id
        left.close
        before = Dir.children(dir).sort
        store = Burl::ToAccept::NotNow.new(File.join(dir, "state", "not-now"))
        read = Burl::UI::App.to_accept_job(path, Set(Int64).new, "2099-01-05", book, store)
        read.not_nil![0].recipes.map(&.title).should eq(["Sweep", "Dust"])
        Dir.children(dir).sort.should eq(before)
        app.bta_land!(left, 1, read)
        app.to_accept_count.should eq(1)
        app.bta_rows.should eq(["RECIPES THAT START BY THEMSELVES", "Tidy|schedule"])
      end
    end
  end

  it "answers nothing, and makes no file, for a notebook that is gone" do
    with_test_dir do |dir|
      path = File.join(dir, "gone.burl")
      store = Burl::ToAccept::NotNow.new(File.join(dir, "state", "not-now"))
      Burl::UI::App.to_accept_job(path, Set(Int64).new, "2099-01-05", "book", store).should be_nil
      Dir.children(dir).should be_empty
    end
  end
end
