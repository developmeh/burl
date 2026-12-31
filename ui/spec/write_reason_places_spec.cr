require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/app_helpers"
require "./support/write_causes"

# Plan 3242 (REASONS): what each place that catches any database error says
# for a failed write, written on the code as it is BEFORE the reason for a
# failure is decided in one place, and unchanged by that work.
#
# Two real causes, because every chooser of words treats them as one or
# tells them apart: another connection holds the write lock, and another
# program added a table this build does not know.
#
# Not repeated here, because a spec already holds the words: the busy
# refusal of forget word, learn word and attachment removal
# (`busy_writes_spec.cr`), of a binding (`bind_busy_spec.cr`) and of a
# remark's removal (`remark_remove_spec.cr`); a remark added to a replaced
# or moved notebook (`keep_edits_spec.cr`).
class Burl::UI::App
  def wr_answer_question!(note_id : Int64, item : Int32) : Nil
    note = @notes.find(note_id).not_nil!
    @results_question = {note_id, BurlMd.questions(note.body).first}
    Burl::WriteTransaction.with_busy_timeout(0) { answer_results_question!(item) }
  end

  def wr_mark_read!(line : String) : Nil
    Burl::WriteTransaction.with_busy_timeout(0) { mark_remarks_read!([line]) }
  end

  def wr_load_note! : Nil
    refresh_db_file_size
    sync_body_to_selection!
  end

  def wr_unread_remarks : Int32
    remark_news.unread_ids.size
  end

  def wr_archive! : Nil
    Burl::WriteTransaction.with_busy_timeout(0) do
      archive_selected!
      archive_selected!
    end
  end

  def wr_remove_attachment!(index : Int32) : Nil
    refresh_attachments
    Burl::WriteTransaction.with_busy_timeout(0) { remove_attachment(index) }
  end

  def wr_learn!(word : String) : Nil
    @spell_target = SpellTarget.new(0, Spell::Word.new(0, word.size, word))
    Burl::WriteTransaction.with_busy_timeout(0) { learn_spell_word! }
  end

  def wr_dictionary : Burl::Dictionary
    @dictionary
  end

  def wr_open_bind!(region : String, selected : String) : Nil
    @mode = Mode::DecorateBind
    @decorate_picked = region
    @bind_rows = [nil.as(String?)] + ShaderInventory.inventory(@db).keys.sort!.map(&.as(String?))
    @bind_selected = @bind_rows.index(selected) || 0
  end

  def wr_open_remark!(row : Int32, text : String) : Nil
    begin_remark_at_row!(row)
    @remark_editor.insert_text(text)
  end
end

private UNKNOWN = "this file's schema includes 1 object this build does not recognize ("

private def with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Doc", "a line\nanother line", format: "markdown")
        Burl::Shaders.new(db.db).create("grain", "#version 330")
        Burl::Attachments.new(db.db).add(note.id, "a.txt", "hello".to_slice)
        db.save
        app = Burl::UI::App.new(notes, db).spec_without_queue!
        app.spec_select!(note.id)
        app.wr_load_note!
        yield app, db, notes, note
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# A remark by somebody else, so that a list has something to clear.
private def an_unread_remark(notes : Burl::Notes, note : Burl::Note) : Nil
  line = notes.blocks.of(note.id).first.stable_id
  notes.annotate(note.id, line, "unread", "someone else", "2026-08-23T14:31:00.000Z")
end

private def other_program(verb : String) : String
  "could not #{verb} - another program is writing"
end

describe "a failed write's words, place by place (plan 3242)" do
  describe "the places that answer through refuse_write!" do
    it "archive, under a held lock" do
      with_app do |app, db, notes, note|
        wc_holding_lock(db) { app.wr_archive! }
        app.spec_status.should eq(other_program("archive"))
        notes.find(note.id).not_nil!.archived?.should be_false
      end
    end

    it "archive, after a table from outside" do
      with_app do |app, db, notes, note|
        wc_add_unknown_table(db)
        app.wr_archive!
        app.spec_status.should eq(other_program("archive"))
        notes.find(note.id).not_nil!.archived?.should be_false
      end
    end

    it "remove attachment, after a table from outside" do
      with_app do |app, db, _, note|
        wc_add_unknown_table(db)
        app.wr_remove_attachment!(0)
        app.spec_status.should eq(other_program("remove attachment"))
        Burl::Attachments.new(db.db).list(note.id).size.should eq(1)
      end
    end

    it "forget word, after a table from outside" do
      with_app do |app, db|
        app.wr_dictionary.learn("zorkle")
        app.spec_step("dictionary")
        app.spec_step("dictionary-forget")
        wc_add_unknown_table(db)
        app.spec_step("dictionary-forget")
        app.spec_status.should eq(other_program("forget word"))
      end
    end

    it "learn word, after a table from outside" do
      with_app do |app, db|
        wc_add_unknown_table(db)
        app.wr_learn!("zorkle")
        app.spec_status.should eq(other_program("learn word"))
      end
    end
  end

  describe "clear all and its undo" do
    it "says the refusal's own message for a clear" do
      with_app do |app, db, notes, note|
        an_unread_remark(notes, note)
        wc_add_unknown_table(db)
        app.clear_all!(:updates, 1)
        app.spec_status.not_nil!.should start_with("could not clear: #{UNKNOWN}")
      end
    end

    it "says SQLite's message for a clear under a held lock" do
      with_app do |app, db, notes, note|
        an_unread_remark(notes, note)
        wc_holding_lock(db) { Burl::WriteTransaction.with_busy_timeout(0) { app.clear_all!(:updates, 1) } }
        app.spec_status.should eq("could not clear: database is locked")
      end
    end

    it "says the same two for the undo" do
      with_app do |app, db, notes, note|
        an_unread_remark(notes, note)
        app.clear_all!(:updates, 1)
        wc_holding_lock(db) { Burl::WriteTransaction.with_busy_timeout(0) { app.undo_clear_all! } }
        app.spec_status.should eq("could not undo the clear: database is locked")
      end
    end
  end

  describe "a shader saved in burl" do
    it "calls a held lock a busy file" do
      with_app do |app, db|
        wc_holding_lock(db) { app.commit_authored_shader!("grain", "#version 330\n// new").should be_false }
        app.spec_status.should eq("shader not saved: the file is busy")
      end
    end

    it "says the refusal after a table from outside" do
      with_app do |app, db|
        wc_add_unknown_table(db)
        app.commit_authored_shader!("grain", "#version 330\n// new").should be_false
        app.spec_status.not_nil!.should start_with("shader not saved: #{UNKNOWN}")
      end
    end
  end

  describe "a binding" do
    it "says the refusal after a table from outside" do
      with_app do |app, db|
        app.wr_open_bind!("divider", "grain")
        wc_add_unknown_table(db)
        app.spec_step("bind-commit")
        app.spec_status.not_nil!.should start_with("binding not saved: #{UNKNOWN}")
      end
    end
  end

  describe "a remark added" do
    it "calls a held lock a busy file, in the footer" do
      with_app do |app, db|
        app.spec_step("edit-body")
        app.wr_open_remark!(0, "held")
        wc_holding_lock(db) { Burl::WriteTransaction.with_busy_timeout(0) { app.commit_remark!.should be_false } }
        app.spec_status.should eq("remark not added: the file is busy - your text is kept")
      end
    end

    it "says the refusal in the remark box after a table from outside" do
      with_app do |app, db|
        app.spec_step("edit-body")
        app.wr_open_remark!(0, "refused")
        wc_add_unknown_table(db)
        app.commit_remark!.should be_false
        notice = app.remark_notice.not_nil!
        notice.should start_with("remark not added: #{UNKNOWN}")
        notice.should end_with(" - your text is kept")
      end
    end
  end

  describe "a remark removed" do
    it "says the refusal after a table from outside" do
      with_app do |app, db, notes, note|
        line = notes.blocks.of(note.id).first.stable_id
        notes.annotate(note.id, line, "a remark", "spec", "2026-08-23T14:31:00.000Z")
        app.spec_step("edit-body")
        app.spec_step("remark-toggle:0")
        wc_add_unknown_table(db)
        app.spec_step("remark-remove:0:0")
        app.spec_status.not_nil!.should start_with("remark not removed: #{UNKNOWN}")
      end
    end
  end

  describe "a question answered from the results" do
    it "says another program is writing, under a held lock" do
      with_app do |app, db, notes, _|
        asked = notes.create(nil, "Asked", "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No", format: "markdown")
        wc_holding_lock(db) { app.wr_answer_question!(asked.id, 0) }
        app.spec_status.should eq(other_program("answer"))
        notes.find(asked.id).not_nil!.body.should contain("- [ ] Yes")
      end
    end

    it "says the same after a table from outside" do
      with_app do |app, db, notes, _|
        asked = notes.create(nil, "Asked", "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No", format: "markdown")
        wc_add_unknown_table(db)
        app.wr_answer_question!(asked.id, 0)
        app.spec_status.should eq(other_program("answer"))
      end
    end

    # QUEUED-SAYS-FAILED? (plan 3239): the window that has its queue, as a
    # person's does. This holds what burl says TODAY, right or wrong.
    it "says it could not answer although the answer is queued" do
      with_app do |_, db, notes, _|
        asked = notes.create(nil, "Asked", "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        wc_holding_lock(db) { app.wr_answer_question!(asked.id, 0) }
        app.spec_status.should eq(other_program("answer"))
        Burl::WriteQueue.for(db.db).not_nil!.waiting?.should be_true
      end
    end
  end

  describe "remarks marked read" do
    it "says nothing under a held lock, and they stay unread" do
      with_app do |app, db, notes, note|
        an_unread_remark(notes, note)
        line = notes.blocks.of(note.id).first.stable_id
        app.wr_unread_remarks.should eq(1)
        wc_holding_lock(db) { app.wr_mark_read!(line) }
        app.spec_status.should be_nil
        app.wr_unread_remarks.should eq(1)
        # The control: with the lock free the same call marks them.
        app.wr_mark_read!(line)
        app.wr_unread_remarks.should eq(0)
      end
    end
  end
end
