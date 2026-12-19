require "./spec_helper"
require "./support/app_helpers"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 285's backlog, lane-busywrites (coordinator, 2026-10-07): every
# write a person makes from a frame refuses within the frame when another
# connection holds the write lock, and says so. Before this, each waited
# out `busy_timeout` (5 s) with the window frozen and then reached ui.cr's
# backstop, which said nothing but a "waiting" counter.
#
# The frame's scope is on `App#update` and `App#run_script`, so a
# scripted step here runs under it exactly as a key in a frame does. One
# example per family the audit named (note 404); the opted-out families,
# which must still WAIT, are at the bottom.
class Burl::UI::App
  def bw_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def bw_step(step : String) : Nil
    run_script(step)
  end

  def bw_status : String?
    link_status_text
  end

  def bw_mode : Mode
    @mode
  end

  def bw_tail_dirty? : Bool
    @tail_autosaver.dirty?
  end

  def bw_mark_tail! : Nil
    @tail_autosaver.edited
  end

  # What a frame does before any key reaches it: the file is stat'ed (so
  # Ctrl+S knows it is on disk) and the selected note's body is loaded.
  def bw_frame_setup! : Nil
    refresh_db_file_size
    sync_body_to_selection!
  end

  def bw_commit_view!(ref : VirtualNote::Reference) : Nil
    commit_view_query!(ref)
  end

  def bw_can_undo? : Bool
    @ctl.can_undo?
  end

  def bw_can_redo? : Bool
    @ctl.can_redo?
  end

  def bw_matrix_visible? : Bool
    matrix_view_visible?
  end

  def bw_say_status!(message : String) : Nil
    say_status!(message)
  end

  # The frames a status has been up, without drawing them.
  def bw_advance!(frames : Int32) : Nil
    @frame += frames
  end

  # A host bound to a free loopback port and never listening: the
  # footer's serving line reads only its address and its gate.
  def bw_serve! : Burl::Serve::Host
    host = Burl::Serve::Host.new(@db, log: nil)
    host.bind("127.0.0.1", 0)
    @serve_host = host
  end

  # The frame's autosave, with an announced save old enough to write now.
  def bw_autosave! : Nil
    @saving = true
    @save_announced_frame = @frame - SAVE_ANNOUNCE_FRAMES
    write_to_database!(0.016)
  end

  def bw_dictionary : Burl::Dictionary
    @dictionary
  end

  # The spell menu's "learn", on `word`, under the frame's zero-timeout
  # scope as a click in a frame is.
  def bw_learn!(word : String) : Nil
    @spell_target = SpellTarget.new(0, Spell::Word.new(0, word.size, word))
    Burl::WriteTransaction.with_busy_timeout(0) { learn_spell_word! }
  end

  # CONTEXT's remove on attachment `index`, under the frame's scope.
  def bw_remove_attachment!(index : Int32) : Nil
    refresh_attachments
    Burl::WriteTransaction.with_busy_timeout(0) { remove_attachment(index) }
  end
end

# "Refused at once", without a clock (plan 281 LOADBOUNDS): the frame's
# write began at busy_timeout 0, on WriteTransaction's own witness
# (`.last_scoped_begin`). It was `< 100` ms, which flaked under box load;
# a write that began at 0 cannot have waited, however loaded the machine.
private def began_at_zero(&) : Nil
  Burl::WriteTransaction.forget_last_scoped_begin!
  yield
  Burl::WriteTransaction.last_scoped_begin.should eq({Fiber.current, 0})
end

private def with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield db, Burl::Notes.new(db.db), dir
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def holding_lock(db : Burl::Database, &)
  other = Burl::Database.open(db.path)
  begin
    other.db.exec "BEGIN IMMEDIATE"
    yield
  ensure
    other.db.exec "ROLLBACK"
    other.close
  end
end

private def elapsed_ms(&) : Float64
  t = Time.instant
  yield
  (Time.instant - t).total_milliseconds
end

# The app over `notes`, with `selected` selected.
private def app_on(db : Burl::Database, notes : Burl::Notes, selected : Burl::Note) : Burl::UI::App
  db.save
  app = Burl::UI::App.new(notes, db).spec_without_queue!
  app.bw_select!(selected.id)
  app.bw_frame_setup!
  app
end

describe "a person's write under a held lock (plan 285, lane-busywrites)" do
  it "refuses an F2 rename at once, keeps the field open, and Enter retries" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Old", "body")
      app = app_on(db, notes, note)
      app.bw_step("rename")
      app.bw_step("select-all")
      app.bw_step("type:New")
      holding_lock(db) { began_at_zero { app.bw_step("rename-commit") } }
      app.bw_mode.should eq(Burl::UI::App::Mode::Rename)
      app.bw_status.to_s.should contain("could not rename")
      # Paul, 2026-10-14 (plan 285's question, (a)): the field stays open
      # and the footer says how to try again; nothing retries by itself.
      app.bw_status.to_s.should contain("press Enter to try again")
      notes.find(note.id).not_nil!.title.should eq("Old")
      app.bw_step("rename-commit")
      notes.find(note.id).not_nil!.title.should eq("New")
      # The retry landed, so the refusal is no longer true and must not
      # stay up, in the error ink, for its 150 frames (burl-ff F2).
      app.bw_status.to_s.should_not contain("could not rename")
      app.footer_file_error?.should be_false
    end
  end

  # A retry that lands takes back only its own refusal. A message said
  # since is not the refusal, and stays (burl-ff F2).
  it "a rename that lands leaves a message said after its refusal alone" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Old", "body")
      app = app_on(db, notes, note)
      app.bw_step("rename")
      app.bw_step("select-all")
      app.bw_step("type:New")
      holding_lock(db) { app.bw_step("rename-commit") }
      app.bw_status.to_s.should contain("could not rename")
      app.bw_say_status!("something else")
      app.bw_step("rename-commit")

      notes.find(note.id).not_nil!.title.should eq("New")
      app.bw_status.should eq("something else")
    end
  end

  # A live refusal ranks ahead of the serving line. It shows in the error
  # ink for its 150 frames, and then the serving line is back (burl-ff F1,
  # accepted by the coordinator 2026-10-16).
  it "a refusal while serving shows over the serving line, which returns after it" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Doc", "body")
      app = app_on(db, notes, note)
      host = app.bw_serve!
      begin
        app.footer_file_details.should start_with("serving 127.0.0.1:")
        notes.set_body(note.id, "edited")
        app.bw_mark_tail!
        holding_lock(db) { app.bw_step("save") }

        app.footer_file_details.should eq("could not save - another program is writing")
        app.footer_file_error?.should be_true

        app.bw_advance!(Burl::UI::App::LINK_STATUS_FRAMES)
        app.footer_file_details.should start_with("serving 127.0.0.1:")
        app.footer_file_error?.should be_false
      ensure
        host.close
      end
    end
  end

  # lane-busy2 (probe P1, master 74ae9602): the icon was refused at once
  # but said nothing. The no-hold control is the last line: the same
  # steps do set an icon.
  it "refuses an icon at once, says so, and leaves the icon as it was" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Only", "body")
      app = app_on(db, notes, note)
      app.bw_step("icon")
      app.bw_step("icon-picker-down")
      holding_lock(db) { began_at_zero { app.bw_step("icon-picker-accept") } }
      app.bw_status.to_s.should contain("could not change the icon")
      notes.find(note.id).not_nil!.icon.should be_nil
      app.bw_step("icon")
      app.bw_step("icon-picker-down")
      app.bw_step("icon-picker-accept")
      notes.find(note.id).not_nil!.icon.should_not be_nil
      # The retry landed, so the refusal no longer holds (lane-roretract).
      app.bw_status.to_s.should_not contain("could not change the icon")
    end
  end

  # lane-busy2 (probe P2): the extension was refused at once through the
  # frame's backstop, which says only "could not make that change".
  it "refuses an extension at once and names it" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Code", "puts 1", format: "code")
      app = app_on(db, notes, note)
      holding_lock(db) { began_at_zero { app.bw_step("set-extension-cr") } }
      app.bw_status.to_s.should contain("could not change the extension")
      notes.find(note.id).not_nil!.extension.should be_nil
      app.bw_step("set-extension-cr")
      notes.find(note.id).not_nil!.extension.should eq(".cr")
    end
  end

  it "refuses a format change at once and says so" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Doc", "body", format: "markdown")
      app = app_on(db, notes, note)
      holding_lock(db) { began_at_zero { app.bw_step("set-format-plain") } }
      app.bw_status.to_s.should contain("could not change the format")
      notes.find(note.id).not_nil!.format.should eq("markdown")
    end
  end

  it "refuses creating a note at once and says so" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Only", "body")
      app = app_on(db, notes, note)
      holding_lock(db) { began_at_zero { app.bw_step("create-sibling") } }
      app.bw_status.to_s.should contain("could not create a note")
      notes.all.size.should eq(1)
    end
  end

  it "refuses a delete at once and says so" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Doomed", "body")
      app = app_on(db, notes, note)
      holding_lock(db) { began_at_zero { app.bw_step("delete") } }
      app.bw_status.to_s.should contain("could not delete")
      notes.find(note.id).should_not be_nil
    end
  end

  it "refuses a move (indent) at once and says so" do
    with_app do |db, notes, _|
      notes.create(nil, "First", "body")
      second = notes.create(nil, "Second", "body")
      app = app_on(db, notes, second)
      holding_lock(db) { began_at_zero { app.bw_step("indent") } }
      app.bw_status.to_s.should contain("could not move")
      notes.find(second.id).not_nil!.parent_id.should be_nil
    end
  end

  it "refuses Ctrl+S at once, says so, and keeps the save owed" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Doc", "body")
      app = app_on(db, notes, note)
      # A real write the save still owes: WAL frames for the checkpoint to
      # drain. A tail marked dirty over an empty WAL saves fine under a
      # held lock (nothing to checkpoint), which is not this case.
      notes.set_body(note.id, "edited")
      app.bw_mark_tail!
      holding_lock(db) { began_at_zero { app.bw_step("save") } }
      app.bw_status.to_s.should contain("could not save")
      app.footer_file_error?.should be_true
      app.bw_tail_dirty?.should be_true
      app.bw_step("save")
      app.bw_tail_dirty?.should be_false
      # The second press saved, so "could not save" no longer holds and
      # must not stay beside the save zone's "saved" (lane-roretract).
      app.bw_status.to_s.should_not contain("could not save")
      app.footer_file_error?.should be_false
    end
  end

  # A refused Ctrl+S, then the frame's own autosave writing the file: the
  # save happened, so "could not save" no longer holds (lane-roretract).
  it "a refused Ctrl+S is taken back when the autosave then saves" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Doc", "body")
      app = app_on(db, notes, note)
      notes.set_body(note.id, "edited")
      app.bw_mark_tail!
      holding_lock(db) { app.bw_step("save") }
      app.bw_status.to_s.should contain("could not save")

      app.bw_autosave!
      app.bw_tail_dirty?.should be_false
      app.bw_status.to_s.should_not contain("could not save")
    end
  end

  # Each direct `refuse_write!` site: refused under a held lock, then the
  # same verb lands and its refusal is gone (lane-roretract).
  it "a refused forget word is taken back when the forget lands" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Doc", "body")
      app = app_on(db, notes, note)
      app.bw_dictionary.learn("zorkle")
      app.bw_step("dictionary")
      app.bw_step("dictionary-forget")
      holding_lock(db) { app.bw_step("dictionary-forget") }
      app.bw_status.to_s.should contain("could not forget word")

      app.bw_step("dictionary-forget")
      app.bw_step("dictionary-forget")
      app.bw_dictionary.words.should_not contain("zorkle")
      app.bw_status.to_s.should_not contain("could not forget word")
    end
  end

  it "a refused learn word is taken back when the learn lands" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Doc", "body")
      app = app_on(db, notes, note)
      holding_lock(db) { app.bw_learn!("zorkle") }
      app.bw_status.to_s.should contain("could not learn word")
      app.bw_dictionary.words.should_not contain("zorkle")

      app.bw_learn!("zorkle")
      app.bw_dictionary.words.should contain("zorkle")
      app.bw_status.to_s.should_not contain("could not learn word")
    end
  end

  it "a refused attachment removal is taken back when the removal lands" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Doc", "body")
      store = Burl::Attachments.new(db.db)
      store.add(note.id, "a.txt", "hello".to_slice)
      app = app_on(db, notes, note)
      holding_lock(db) { app.bw_remove_attachment!(0) }
      app.bw_status.to_s.should contain("could not remove attachment")
      store.list(note.id).size.should eq(1)

      app.bw_remove_attachment!(0)
      store.list(note.id).should be_empty
      app.bw_status.to_s.should_not contain("could not remove attachment")
    end
  end

  it "refuses a view change (the matrix toggle) at once and says so" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Tasks", "(A) a task", format: "todotxt")
      app = app_on(db, notes, note)
      app.bw_matrix_visible?.should be_true # the toggle can fire here
      holding_lock(db) { began_at_zero { app.bw_step("toggle-matrix-view") } }
      app.bw_status.to_s.should contain("could not change the view")
      notes.find(note.id).not_nil!.view.should be_nil
    end
  end
end

# The opted-out paths (the audit, note 404, as ruled): several windows
# that must not be cut off part way, so each still WAITS the ordinary
# busy_timeout inside the frame's scope rather than refusing at once.
# Measured as the time taken before whatever it then raises.
private def waited_ms(db : Burl::Database, &) : Float64
  holding_lock(db) do
    elapsed_ms do
      Burl::WriteTransaction.with_busy_timeout(0) { yield }
    rescue SQLite3::Exception
    end
  end
end

private WAITED = Burl::Database::BUSY_TIMEOUT_MS - 200

describe "an opted-out path under a held lock still waits (plan 285, lane-busywrites)" do
  it "undo waits (its replay can be several windows), then names itself and keeps the edit" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Only", "body")
      app = app_on(db, notes, note)
      app.bw_step("create-sibling")
      app.bw_step("escape")
      waited_ms(db) { app.bw_step("undo") }.should be >= WAITED
      app.bw_status.to_s.should contain("could not undo")
      app.bw_can_undo?.should be_true
    end
  end

  it "redo waits, then names itself and keeps the edit" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Only", "body")
      app = app_on(db, notes, note)
      app.bw_step("create-sibling")
      app.bw_step("escape")
      app.bw_step("undo")
      waited_ms(db) { app.bw_step("redo") }.should be >= WAITED
      app.bw_status.to_s.should contain("could not redo")
      app.bw_can_redo?.should be_true
    end
  end

  it "opening another file waits (the outgoing save follows the open)" do
    with_app do |db, notes, dir|
      note = notes.create(nil, "Doc", "body")
      app = app_on(db, notes, note)
      notes.set_body(note.id, "edited")
      app.bw_mark_tail!
      other = File.join(dir, "other.burl")
      Burl::Database.create(other).close
      waited_ms(db) { app.open_database!(other) }.should be >= WAITED
    end
  end

  it "a new file waits" do
    with_app do |db, notes, dir|
      note = notes.create(nil, "Doc", "body")
      app = app_on(db, notes, note)
      notes.set_body(note.id, "edited")
      app.bw_mark_tail!
      waited_ms(db) { app.new_database!(File.join(dir, "new.burl")) }.should be >= WAITED
    end
  end

  it "Save As waits" do
    with_app do |db, notes, dir|
      note = notes.create(nil, "Doc", "body")
      app = app_on(db, notes, note)
      notes.set_body(note.id, "edited")
      app.bw_mark_tail!
      waited_ms(db) { app.save_as!(File.join(dir, "copy.burl")) }.should be >= WAITED
    end
  end

  it "a new empty notebook waits" do
    with_app do |db, notes, _|
      note = notes.create(nil, "Doc", "body")
      app = app_on(db, notes, note)
      notes.set_body(note.id, "edited")
      app.bw_mark_tail!
      waited_ms(db) { app.bw_step("new-empty-database") }.should be >= WAITED
    end
  end

  # A kept search whose query was edited: the rewrite, then the rename
  # to the new automatic title.
  it "committing a kept search's query waits (rewrite, then rename)" do
    with_app do |db, notes, _|
      old_query = Burl::Search::Query.new(text: "invoice")
      new_query = Burl::Search::Query.new(text: "receipt")
      view = notes.create(nil, Burl::UI::VirtualNote::SearchSource.new(old_query).label,
        Burl::SmartView.body(old_query), format: Burl::Note::VIEW_FORMAT)
      app = app_on(db, notes, view)
      ref = Burl::UI::VirtualNote::Reference.open(
        Burl::UI::VirtualNote::SearchSource.new(new_query), db.db)
      ref.view_id = view.id
      waited_ms(db) { app.bw_commit_view!(ref) }.should be >= WAITED

      # The fixture fired: unlocked, the same commit retitles the view.
      app.bw_commit_view!(ref)
      notes.find(view.id).not_nil!.title.should eq(
        Burl::UI::VirtualNote::SearchSource.new(new_query).label)
    end
  end
end

# lane-busy2 (probe P5, plan 285 backlog, cosmetic): a move verb that
# moves nothing -- indent with no sibling above, outdent at the top level,
# reorder past the end -- left the footer saying "unsaved". The control:
# a move that does move still arms it.
describe "a move that moves nothing (plan 285, lane-busy2)" do
  {"indent", "outdent", "reorder-up", "reorder-down"}.each do |verb|
    it "#{verb} with nowhere to go leaves the file saved" do
      with_app do |db, notes, _|
        note = notes.create(nil, "Only", "body")
        app = app_on(db, notes, note)
        app.bw_tail_dirty?.should be_false
        app.bw_step(verb)
        app.bw_tail_dirty?.should be_false
      end
    end
  end

  it "an indent that moves still arms the save" do
    with_app do |db, notes, _|
      notes.create(nil, "First", "body")
      second = notes.create(nil, "Second", "body")
      app = app_on(db, notes, second)
      app.bw_step("indent")
      app.bw_tail_dirty?.should be_true
    end
  end
end
