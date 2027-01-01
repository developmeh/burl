require "./spec_helper"
require "../src/burl_ui/*"

# The To accept page (REVIEW 3101): what a press on it does, and what it
# accepts. What the frames draw is in the render scenarios
# `to-accept-page-*`. Helpers are prefixed `tpa`, since every ui spec
# shares one binary.
class Burl::UI::App
  # The page is read off the frame: asks as the page's draw does, and lets
  # the read land, and the one a landing asks for.
  def tpa_settle! : Nil
    3.times do
      accept_page_ask!
      @jobs.drain
    end
  end

  def tpa_open! : Nil
    @actions["open-to-accept"].call
    tpa_settle!
  end

  # The notebook moved, as after a sync or another program's write.
  def tpa_moved! : Nil
    refresh_seen!
    refresh_guidance_marks!
    tpa_settle!
  end

  def tpa_rows : Array(String)
    accept_page_entries.map do |entry|
      changed = @accept_page_changed.has_key?(to_accept_press_of(entry.row))
      "#{entry.row.title} | #{changed ? ToAcceptPageFace::CHANGED : ToAcceptPageFace.meta(entry.row, entry.about)}"
    end
  end

  def tpa_key(note : Burl::Note, kind : Burl::ToAccept::Kind) : Int64
    note.id * 4 + kind.value
  end

  def tpa_press!(target : AcceptPageTarget, key : Int64? = nil) : Nil
    press_accept_page_target!(target, key)
    tpa_settle!
  end

  def tpa_said : String?
    @accept_page_said.try(&.[0])
  end

  def tpa_button : String?
    count = accept_page_button_entries.size
    count.zero? ? nil : ToAcceptPageFace.button(count)
  end

  def tpa_text : Array(String)
    accept_page_lines.select(&.kind.text?).map(&.text)
  end

  def tpa_seen?(recipe : Burl::Note) : Bool
    trigger_seen.read.has_key?(recipe.stable_id)
  end

  def tpa_action_names : Array(String)
    names = [] of String
    @actions.each_key { |name| names << name if name.includes?("to-accept") }
    names
  end

  def tpa_escape! : Nil
    @actions["escape"].call
  end

  # A read is asked for and kept from landing until `tpa_release!`.
  def tpa_hold_read! : Nil
    @jobs.hold(ACCEPT_PAGE_JOB)
    refresh_seen!
    accept_page_ask!
  end

  def tpa_release! : Nil
    @jobs.release(ACCEPT_PAGE_JOB)
    tpa_settle!
  end

  # What opening another notebook does to the lists of this one.
  def tpa_notebook_gone! : Nil
    forget_bell!
  end

  def tpa_note_id : Int64?
    @body_note_id
  end

  # A press at the middle of the page's button, as the window routes it.
  def tpa_click_button! : Nil
    x, y, w, h = accept_page_button_rect
    handle_click(x + w // 2, y + h // 2)
    tpa_settle!
  end

  def tpa_button_on_run_bar? : Bool
    x, y, w, h = accept_page_button_rect
    top = content_h - RUN_BAR_H
    recipe_bar? && y + h // 2 >= top && x + w // 2 >= @body_pane_x
  end
end

# The two reads the page makes, each made to fail while its switch is on.
class Burl::UI::App
  class_property tpa_read_fails = false
  class_property tpa_count_fails = false

  def self.accept_page_read(db, guided : Set(Int64), today : String, book : String,
                            store : Burl::ToAccept::NotNow, all : Bool) : AcceptPageRead
    raise "tpa: the list cannot be read" if tpa_read_fails
    previous_def
  end

  private def accept_page_holds_accept?(entry : Burl::ToAccept::Entry) : Bool
    raise "tpa: the accepts cannot be read" if App.tpa_count_fails
    previous_def
  end

  def tpa_under : Array(String)
    accept_page_under[0]
  end

  # A second has gone by since a read failed.
  def tpa_retry_due! : Nil
    @accept_page_retry_at = 0.0
    tpa_settle!
  end
end

# A read that cannot be started: the notebook does not say its id while
# the switch is on.
class Burl::Database
  class_property tpa_no_id = false

  def notebook_id : String
    raise "tpa: the notebook does not say its id" if Database.tpa_no_id
    previous_def
  end
end

class Burl::UI::App
  # Asks as the page's draw does while no read can be started; `due` when a
  # second has gone by since a read failed.
  def tpa_settle_unstartable!(due : Bool = false) : Nil
    @accept_page_retry_at = 0.0 if due
    Burl::Database.tpa_no_id = true
    begin
      tpa_settle!
    ensure
      Burl::Database.tpa_no_id = false
    end
  end

  # The notebook moved, with nothing asked yet.
  def tpa_moved_only! : Nil
    refresh_seen!
    refresh_guidance_marks!
  end
end

# What the reads said in the log while the block ran, a line each.
private def tpa_logged(&) : Array(String)
  log = IO::Memory.new
  Burl::UI::App.to_accept_log = log
  begin
    yield
  ensure
    Burl::UI::App.to_accept_log = STDERR
  end
  log.to_s.lines
end

private TPA_SCHEDULED = "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]"
private TPA_TRIGGERED = "Recipe: r\n  Trigger: the notes under [[Inbox]] change\n  Archive [[Inbox]]"
private TPA_GUIDANCE  = Burl::ToAccept::Kind::Guidance
private TPA_RECIPE    = Burl::ToAccept::Kind::Recipe
private alias TpaTarget = Burl::UI::App::AcceptPageTarget

private record TpaCase, app : Burl::UI::App, notes : Burl::Notes, db : Burl::Database, work : Burl::Note, tidy : Burl::Note do
  def guidance : Burl::Guidance
    Burl::Guidance.new(db.db)
  end

  def guidance_accepted?(note : Burl::Note) : Bool
    hash = guidance.hash_for(note.id) || return false
    guidance.accepted?(note.stable_id, hash)
  end

  def recipe_accepted?(note : Burl::Note) : Bool
    Burl::Recipe::Acceptance.new(db.db, notes).accepted?(note.id)
  end

  def accepts : Int64
    db.db.scalar("SELECT (SELECT count(*) FROM guidance_acceptance) + (SELECT count(*) FROM recipe_acceptance)").as(Int64)
  end
end

# A notebook with guidance on Work and a scheduled recipe Tidy, neither
# accepted here.
private def tpa_app(recipe : String = TPA_SCHEDULED, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  state = ENV["XDG_STATE_HOME"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["XDG_STATE_HOME"] = File.join(dir, "state")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox")
        work = notes.create(nil, "Work")
        Burl::Guidance.new(db.db).set(work.id, ["Ask before you push.", "Then push."])
        tidy = notes.create(nil, "Tidy", body: recipe, format: "recipe")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.tpa_moved!
        yield TpaCase.new(app, notes, db, work, tidy)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      state ? (ENV["XDG_STATE_HOME"] = state) : ENV.delete("XDG_STATE_HOME")
    end
  end
end

private def tpa_keys(keys : Burl::AcceptSignature::Keys, &)
  saved = Burl::AcceptSignature.keys
  Burl::AcceptSignature.keys = keys
  begin
    yield
  ensure
    Burl::AcceptSignature.keys = saved
  end
end

describe "REVIEW 3101: the To accept page" do
  it "lists every text that waits, and opening it accepts nothing" do
    tpa_app do |c|
      c.app.to_accept_page_shown?.should be_false
      c.app.tpa_open!
      c.app.to_accept_page_shown?.should be_true
      c.app.tpa_rows.should eq(["Work | 2 lines · not signed", "Tidy | schedule · 3 lines · not signed"])
      c.app.accept_page_banner.should eq("burl does not know who wrote 2 of these 2 texts.")
      c.app.tpa_button.should eq("Accept these 2")
      c.accepts.should eq(0)
    end
  end

  it "accepts each text at the button, and says how many" do
    tpa_app do |c|
      c.app.tpa_open!
      c.app.tpa_press!(TpaTarget::Accept)
      c.guidance_accepted?(c.work).should be_true
      c.recipe_accepted?(c.tidy).should be_true
      c.app.tpa_said.should eq("2 accepted on this computer.")
      c.app.tpa_rows.should be_empty
      c.app.tpa_button.should be_nil
      c.app.to_accept_page_shown?.should be_true
    end
  end

  it "opens a row in place to its lines, and closes it again" do
    tpa_app do |c|
      c.app.tpa_open!
      c.app.tpa_press!(TpaTarget::Row, c.app.tpa_key(c.work, TPA_GUIDANCE))
      c.app.tpa_text.should eq(["Ask before you push.", "Then push."])
      c.app.tpa_note_id.should_not eq(c.work.id)
      c.app.tpa_press!(TpaTarget::Row, c.app.tpa_key(c.work, TPA_GUIDANCE))
      c.app.tpa_text.should be_empty
      c.accepts.should eq(0)
    end
  end

  it "leaves a text that changed while the list was open out of the button, until its row is opened" do
    tpa_app do |c|
      c.app.tpa_open!
      c.guidance.set(c.work.id, ["Push at once."])
      c.app.tpa_moved!
      c.app.tpa_rows.should eq(["Work | changed while this list was open. Open it to read it again.",
                                "Tidy | schedule · 3 lines · not signed"])
      c.app.tpa_button.should eq("Accept this text")
      c.app.accept_page_banner.should eq("burl does not know who wrote this text.")
      c.app.accept_page_left_titles.should eq(["Work"])
      c.app.tpa_press!(TpaTarget::Accept)
      c.recipe_accepted?(c.tidy).should be_true
      c.guidance_accepted?(c.work).should be_false
      c.app.tpa_said.should eq("1 accepted on this computer.")
      c.app.tpa_button.should be_nil
      c.app.tpa_press!(TpaTarget::Row, c.app.tpa_key(c.work, TPA_GUIDANCE))
      c.app.tpa_text.should eq(["Push at once."])
      c.app.tpa_rows.should eq(["Work | 1 line · not signed"])
      c.app.tpa_button.should eq("Accept this text")
      c.app.tpa_press!(TpaTarget::Accept)
      c.guidance_accepted?(c.work).should be_true
    end
  end

  it "does not accept a text that changed in the moment before the press, and says it still waits" do
    tpa_app do |c|
      c.app.tpa_open!
      c.guidance.set(c.work.id, ["Push at once."])
      c.app.tpa_button.should eq("Accept these 2")
      c.app.tpa_press!(TpaTarget::Accept)
      c.guidance_accepted?(c.work).should be_false
      c.recipe_accepted?(c.tidy).should be_true
      c.accepts.should eq(1)
      c.app.tpa_said.should eq("1 accepted on this computer. 1 changed and still waits.")
      c.app.tpa_rows.should eq(["Work | changed while this list was open. Open it to read it again."])
      c.app.tpa_button.should be_nil
    end
  end

  it "says nothing was accepted when the only text changed before the press" do
    tpa_app do |c|
      Burl::Recipe::Acceptance.new(c.db.db, c.notes).accept!(c.tidy.id).should be_true
      c.app.tpa_moved!
      c.app.tpa_open!
      c.app.tpa_button.should eq("Accept this text")
      c.guidance.set(c.work.id, ["Push at once."])
      c.app.tpa_press!(TpaTarget::Accept)
      c.guidance_accepted?(c.work).should be_false
      c.app.tpa_said.should eq("Nothing was accepted on this computer. 1 changed and still waits.")
    end
  end

  it "says the list could not be read when its first read fails, and reads it again by itself" do
    tpa_app do |c|
      Burl::UI::App.tpa_read_fails = true
      begin
        c.app.tpa_open!
        c.app.tpa_under.should eq(["burl could not read what waits for your accept. It is trying again."])
        c.app.tpa_rows.should be_empty
        c.app.tpa_button.should be_nil
        c.app.accept_page_looking?.should be_true
        c.app.tpa_retry_due!
        c.app.tpa_under.should eq(["burl could not read what waits for your accept. It is trying again."])
      ensure
        Burl::UI::App.tpa_read_fails = false
      end
      c.app.tpa_retry_due!
      c.app.tpa_rows.should eq(["Work | 2 lines · not signed", "Tidy | schedule · 3 lines · not signed"])
      c.app.tpa_button.should eq("Accept these 2")
      c.accepts.should eq(0)
    end
  end

  it "keeps the list it has when a later read fails, and reads it again by itself" do
    tpa_app do |c|
      c.app.tpa_open!
      Burl::UI::App.tpa_read_fails = true
      begin
        c.guidance.set(c.work.id, ["Push at once."])
        c.app.tpa_moved!
        c.app.tpa_rows.should eq(["Work | 2 lines · not signed", "Tidy | schedule · 3 lines · not signed"])
      ensure
        Burl::UI::App.tpa_read_fails = false
      end
      c.app.tpa_retry_due!
      c.app.tpa_rows.should eq(["Work | changed while this list was open. Open it to read it again.",
                                "Tidy | schedule · 3 lines · not signed"])
    end
  end

  it "says what the press wrote when the notebook cannot be read after it, and never that nothing was accepted" do
    tpa_app do |c|
      c.app.tpa_open!
      tpa_logged do
        Burl::UI::App.tpa_count_fails = true
        Burl::UI::App.tpa_read_fails = true
        begin
          c.app.tpa_press!(TpaTarget::Accept)
        ensure
          Burl::UI::App.tpa_count_fails = false
          Burl::UI::App.tpa_read_fails = false
        end
      end
      c.guidance_accepted?(c.work).should be_true
      c.recipe_accepted?(c.tidy).should be_true
      c.app.tpa_said.should eq("2 accepted on this computer. burl is reading the list again.")
      c.app.tpa_retry_due!
      c.app.tpa_said.should eq("2 accepted on this computer.")
      c.app.tpa_rows.should be_empty
      c.app.tpa_button.should be_nil
    end
  end

  it "adds the waiting texts at the first read that lands, when one before it could not be started" do
    tpa_app do |c|
      tpa_logged do
        Burl::UI::App.tpa_read_fails = true
        begin
          c.app.tpa_open!
        ensure
          Burl::UI::App.tpa_read_fails = false
        end
        c.app.tpa_settle_unstartable!(due: true)
        c.app.tpa_retry_due!
      end
      c.app.tpa_rows.should eq(["Work | 2 lines · not signed", "Tidy | schedule · 3 lines · not signed"])
      c.app.tpa_under.should_not eq([Burl::UI::ToAcceptFace::EMPTY])
      c.app.tpa_button.should eq("Accept these 2")
    end
  end

  it "waits its second after a read that could not be started, and says it once" do
    tpa_app do |c|
      c.app.tpa_open!
      c.guidance.set(c.work.id, ["Push at once."])
      c.app.tpa_moved_only!
      lines = tpa_logged do
        c.app.tpa_settle_unstartable!
        c.app.tpa_settle!
      end
      lines.size.should eq(1)
      c.app.tpa_rows.should eq(["Work | 2 lines · not signed", "Tidy | schedule · 3 lines · not signed"])
      c.app.accept_page_looking?.should be_true
      c.app.tpa_retry_due!
      c.app.tpa_rows.should eq(["Work | changed while this list was open. Open it to read it again.",
                                "Tidy | schedule · 3 lines · not signed"])
    end
  end

  it "says the list could not be read when its first read cannot be started, and reads it again by itself" do
    tpa_app do |c|
      c.app.tpa_moved_only!
      Burl::Database.tpa_no_id = true
      begin
        tpa_logged { c.app.tpa_open! }.size.should eq(1)
        c.app.tpa_under.should eq(["burl could not read what waits for your accept. It is trying again."])
      ensure
        Burl::Database.tpa_no_id = false
      end
      c.app.tpa_retry_due!
      c.app.tpa_rows.should eq(["Work | 2 lines · not signed", "Tidy | schedule · 3 lines · not signed"])
    end
  end

  it "does not add a text that starts to wait while the list is open" do
    tpa_app do |c|
      c.app.tpa_open!
      sweep = c.notes.create(nil, "Sweep", body: TPA_SCHEDULED, format: "recipe")
      c.app.tpa_moved!
      c.app.tpa_rows.size.should eq(2)
      c.app.tpa_button.should eq("Accept these 2")
      c.app.tpa_press!(TpaTarget::Accept)
      c.recipe_accepted?(sweep).should be_false
      c.app.tpa_said.should eq("2 accepted on this computer.")
    end
  end

  it "accepts nothing without this computer's key, keeps the list, and says why on the page" do
    tpa_app do |c|
      c.app.tpa_open!
      with_test_dir do |dir|
        blocker = File.join(dir, "blocker")
        File.write(blocker, "")
        tpa_keys(Burl::AcceptSignature::FileKeys.new(File.join(blocker, "serve_host_key_ed25519"))) do
          c.app.tpa_press!(TpaTarget::Accept)
        end
      end
      c.accepts.should eq(0)
      (c.app.tpa_said || "").should start_with("Not accepted: burl ")
      c.app.tpa_rows.size.should eq(2)
      c.app.tpa_button.should eq("Accept these 2")
    end
  end

  it "puts a row off with Not now, which accepts nothing, and Show brings it back" do
    tpa_app do |c|
      c.app.tpa_open!
      c.app.tpa_press!(TpaTarget::NotNow, c.app.tpa_key(c.work, TPA_GUIDANCE))
      c.app.tpa_rows.should eq(["Tidy | schedule · 3 lines · not signed"])
      c.app.accept_page_put_off.should eq({"1 put off with Not now is not in this list and is not accepted.", "Show it"})
      c.accepts.should eq(0)
      c.app.tpa_press!(TpaTarget::Show)
      c.app.tpa_rows.should eq(["Work | 2 lines · not signed", "Tidy | schedule · 3 lines · not signed"])
      c.app.accept_page_put_off.should be_nil
    end
  end

  it "brings the rows put off back at Show though an earlier read lands after the press" do
    tpa_app do |c|
      c.app.tpa_open!
      c.app.tpa_press!(TpaTarget::NotNow, c.app.tpa_key(c.work, TPA_GUIDANCE))
      c.app.tpa_rows.size.should eq(1)
      c.app.tpa_hold_read!
      c.app.press_accept_page_target!(TpaTarget::Show)
      c.app.tpa_release!
      c.app.tpa_rows.should eq(["Work | 2 lines · not signed", "Tidy | schedule · 3 lines · not signed"])
    end
  end

  it "closes when another notebook is opened" do
    tpa_app do |c|
      c.app.tpa_open!
      c.app.tpa_notebook_gone!
      c.app.to_accept_page_shown?.should be_false
      c.app.tpa_rows.should be_empty
    end
  end

  it "tells a recipe that starts on a change of its accept, so nothing starts for changes before the press" do
    tpa_app(TPA_TRIGGERED) do |c|
      c.app.tpa_open!
      c.app.tpa_rows.last.should eq("Tidy | trigger · 3 lines · not signed")
      c.app.tpa_seen?(c.tidy).should be_false
      c.app.tpa_press!(TpaTarget::Accept)
      c.recipe_accepted?(c.tidy).should be_true
      c.app.tpa_seen?(c.tidy).should be_true
    end
  end

  it "gives Enter, Delete and Tab nothing to do while it is shown, and has no action that presses the button" do
    tpa_app do |c|
      c.app.tree_plain_swallowed?("create-sibling", false).should be_false
      c.app.tpa_open!
      %w[create-sibling create-child delete indent outdent].each do |action|
        c.app.tree_plain_swallowed?(action, false).should be_true
      end
      c.app.tree_plain_swallowed?("rename", false).should be_false
      before = c.notes.all.size
      c.app.tpa_action_names.should eq(["open-to-accept"])
      c.notes.all.size.should eq(before)
      c.accepts.should eq(0)
    end
  end

  it "closes on Esc and when the selection moves, and accepts nothing by either" do
    tpa_app do |c|
      c.app.tpa_open!
      c.app.tpa_escape!
      c.app.to_accept_page_shown?.should be_false
      c.app.tpa_open!
      c.app.navigate_to!(c.work.id)
      c.app.to_accept_page_shown?.should be_false
      c.accepts.should eq(0)
    end
  end

  it "takes a press on its button when the note under the page is a recipe" do
    tpa_app do |c|
      c.app.navigate_to!(c.tidy.id)
      c.app.tpa_open!
      c.app.tpa_button_on_run_bar?.should be_true
      c.app.tpa_click_button!
      c.app.tpa_said.should eq("2 accepted on this computer.")
      c.guidance_accepted?(c.work).should be_true
      c.recipe_accepted?(c.tidy).should be_true
    end
  end

  it "scrolls no recipe panel left open under the page, and notes no end of it as seen" do
    # The panel lists the verb notes a recipe reaches, so a long verb note
    # makes it taller than its room.
    verb = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n" +
           (1..120).map { |n| "  # #{n}. A line of explanation.\n" }.join + "  Archive a\n  Archive b"
    tall = "Recipe: r\n  Trigger: the notes under [[Inbox]] change\n  Archive both [[X]] and [[Y]]"
    tpa_app(tall) do |c|
      c.notes.create(nil, "Archive both", verb, format: "recipe")
      c.notes.create(nil, "X")
      c.notes.create(nil, "Y")
      c.db.save
      c.app.navigate_to!(c.tidy.id)
      c.app.recipe_accept!
      c.recipe_accepted?(c.tidy).should be_false  # the fixture: the panel opened
      c.app.recipe_accept_window[3].should be > 0 # the fixture: its end is below
      c.app.tpa_open!
      c.app.recipe_accept_page!(1)
      c.app.recipe_accept_scroll!(1_000_000).should be_false
      c.app.recipe_accept_window[0].should eq(0)
      c.app.recipe_accept_end_seen?.should be_false
      c.app.close_to_accept_page!
      c.app.recipe_accept_confirm!
      c.recipe_accepted?(c.tidy).should be_false
      # With the page closed the panel scrolls as it did.
      c.app.recipe_accept_scroll!(1_000_000).should be_true
      c.app.recipe_accept_end_seen?.should be_true
    end
  end

  it "draws ? for a character the window cannot draw and marks the line, and leaves the others" do
    mark = Burl::ToAccept::PageRead::HIDDEN
    mark.should eq("(this line has characters burl cannot draw)")
    Burl::UI::ShownLine.of("Push \u{0434}\u{0430} now").should eq("Push ?? now   #{mark}")
    Burl::UI::ShownLine.of("Push \u{1F600}").should eq("Push ?   #{mark}")
    Burl::UI::ShownLine.of("Push\u{FE0F} now").should eq("Push? now   #{mark}")
    Burl::UI::ShownLine.of("a\u{200D}b").should eq("a?b   #{mark}")
    Burl::UI::ShownLine.of("Push \u{00E9}t\u{00E9}").should eq("Push \u{00E9}t\u{00E9}")
    Burl::UI::ShownLine.of("\tPush now").should eq(" Push now")
    Burl::UI::ShownLine.of("Push now?").should eq("Push now?")
  end

  it "marks such a line of guidance and of a recipe on the page" do
    tpa_app("Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]] \u{0434}\u{0430}") do |c|
      c.guidance.set(c.work.id, ["Ask before you push.", "\u{4F60}\u{597D}"])
      c.db.save
      c.app.tpa_moved!
      c.app.tpa_open!
      mark = Burl::ToAccept::PageRead::HIDDEN
      c.app.tpa_press!(TpaTarget::Row, c.app.tpa_key(c.work, TPA_GUIDANCE))
      c.app.tpa_text.should eq(["Ask before you push.", "??   #{mark}"])
      c.app.tpa_press!(TpaTarget::Row, c.app.tpa_key(c.tidy, TPA_RECIPE))
      c.app.tpa_text.last.should eq("  Archive [[Inbox]] ??   #{mark}")
    end
  end

  it "draws ? in a row's title for each character the window cannot draw" do
    tpa_app do |c|
      c.db.db.exec "UPDATE notes SET title = ? WHERE id = ?", "Tidy \u{0434}\u{0430}\u{202E}up", c.tidy.id
      c.db.save
      c.app.tpa_moved!
      c.app.tpa_open!
      c.app.tpa_rows.should eq(["Work | 2 lines · not signed", "Tidy ???up | schedule · 3 lines · not signed"])
    end
  end
end
