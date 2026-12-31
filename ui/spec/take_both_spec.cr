require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"
require "./support/write_causes"

# TAKEBOTH (plan 2052, REVIEW 2242): "Take both" opens the line with mine
# and every version sent, one per line; moving the caret out of them keeps
# the merge and answers the conflict `edited`; Esc puts the line back and
# leaves the conflict open. Helpers prefixed `tkb_`: every ui spec shares
# one binary.
class Burl::UI::App
  def tkb_step(step : String) : Nil
    run_script(step)
  end

  def tkb_lines : Array(String)
    body_text.split('\n')
  end

  def tkb_caret : {Int32, Int32}
    {@body_editor.cursor.row, @body_editor.cursor.col}
  end

  def tkb_line_id(row : Int32) : String?
    @body_editor.line_id(row)
  end

  # The caret moved, as a key or a click moves it, and the frame's tick.
  def tkb_caret_to(row : Int32, col : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, col))
    tick_line_merge!
  end

  # Mine and the first version sent joined by hand, as Delete at the end
  # of mine and a typed space do.
  def tkb_join_first_two : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, @body_editor.line(0).size))
    @body_editor.delete_forward
    @body_editor.insert_text(" ")
    @body_autosaver.edited
    tick_line_merge!
  end

  def tkb_mode : Mode
    @mode
  end
end

# A note whose first line collided: "mine at the desk" in the editor,
# each of `sent` from a second writer, and a line after it. The editor
# is open with the card unfolded unless `reading`.
private def with_tkb_app(sent : Array(String), reading : Bool = false, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "book.burl"))
    begin
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Only", "")
      db.save
      app = Burl::UI::App.new(notes, db)
      steps = ["edit-body", "select-all", "clipboard:base line\\nafter", "paste", "escape",
               "edit-body", "select-all", "clipboard:mine at the desk\\nafter", "paste"]
      sent.each_with_index do |text, i|
        # Mine moves again before each later version, as
        # write-conflict-two-versions does, so each one collides.
        steps.concat(["select-all", "clipboard:mine again\\nafter", "paste"]) if i > 0
        steps << "remote-write:0:#{text}"
      end
      steps << "escape" if reading
      steps << "body-conflict:0"
      steps.each { |s| app.tkb_step(s) }
      yield app, db, note
    ensure
      db.close
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def tkb_resolutions(db : Burl::Database) : Array(String?)
  db.db.query_all("SELECT resolution FROM write_conflicts ORDER BY id", as: String?)
end

describe "Take both (TAKEBOTH)" do
  it "opens mine and the version sent, one per line, caret at the end of mine" do
    with_tkb_app(["theirs on the train"]) do |app, db, _|
      block = app.tkb_line_id(0)
      app.tkb_step("line-conflict-take-both")
      app.tkb_lines.should eq(["mine at the desk", "theirs on the train", "after"])
      app.tkb_caret.should eq({0, "mine at the desk".size})
      app.tkb_line_id(0).should eq(block)
      app.line_merge_rows.should eq(0...2)
      app.tkb_mode.should eq(Burl::UI::App::Mode::EditBody)
      db.write_conflict_count.should eq(1)
    end
  end

  it "keeps the merge when the caret leaves it, answering the conflict edited" do
    with_tkb_app(["theirs on the train"]) do |app, db, note|
      app.tkb_step("line-conflict-take-both")
      app.tkb_caret_to(1, 3)
      app.line_merge.should_not be_nil
      app.tkb_caret_to(2, 0)
      app.line_merge.should be_nil
      db.write_conflict_count.should eq(0)
      tkb_resolutions(db).should eq(["edited"])
      Burl::Notes.new(db.db).find(note.id).not_nil!.body.should eq("mine at the desk\ntheirs on the train\nafter")
    end
  end

  it "keeps what was typed in the band" do
    with_tkb_app(["theirs on the train"]) do |app, db, note|
      app.tkb_step("line-conflict-take-both")
      app.tkb_join_first_two
      app.line_merge_rows.should eq(0...1)
      app.tkb_caret_to(1, 0)
      app.line_merge.should be_nil
      tkb_resolutions(db).should eq(["edited"])
      Burl::Notes.new(db.db).find(note.id).not_nil!.body.should eq("mine at the desk theirs on the train\nafter")
    end
  end

  it "puts the line back on Esc, the conflict still open and the editor still open" do
    with_tkb_app(["theirs on the train"]) do |app, db, _|
      block = app.tkb_line_id(0)
      app.tkb_step("line-conflict-take-both")
      app.tkb_step("editor-escape")
      app.line_merge.should be_nil
      app.tkb_lines.should eq(["mine at the desk", "after"])
      app.tkb_line_id(0).should eq(block)
      app.tkb_mode.should eq(Burl::UI::App::Mode::EditBody)
      db.write_conflict_count.should eq(1)
      app.body_conflict_marks.should eq(1)
    end
  end

  it "puts the line back on the escape action too, which leaves nothing" do
    with_tkb_app(["theirs on the train"]) do |app, db, _|
      app.tkb_step("line-conflict-take-both")
      app.tkb_step("escape")
      app.tkb_lines.should eq(["mine at the desk", "after"])
      app.tkb_mode.should eq(Burl::UI::App::Mode::EditBody)
      db.write_conflict_count.should eq(1)
    end
  end

  it "takes all: mine, then every version in the order they came" do
    with_tkb_app(["theirs on the train", "theirs on the bus"]) do |app, db, _|
      app.tkb_step("line-conflict-take-both")
      app.tkb_lines.should eq(["mine again", "theirs on the train", "theirs on the bus", "after"])
      app.tkb_caret_to(3, 0)
      tkb_resolutions(db).should eq(["edited", "edited"])
    end
  end

  it "starts the merge in the editor from the reading view's card" do
    with_tkb_app(["theirs on the train"], reading: true) do |app, _, _|
      app.conflict_card_reading?.should be_true
      app.tkb_step("line-conflict-take-both")
      app.tkb_mode.should eq(Burl::UI::App::Mode::EditBody)
      app.tkb_lines.should eq(["mine at the desk", "theirs on the train", "after"])
      app.line_merge.should_not be_nil
    end
  end

  it "hides the line's mark while its merge is open" do
    with_tkb_app(["theirs on the train"]) do |app, _, _|
      block = app.tkb_line_id(0).not_nil!
      app.merging_block?(block).should be_false
      app.tkb_step("line-conflict-take-both")
      app.merging_block?(block).should be_true
    end
  end

  it "fires Take both for the card's first-row choice" do
    Burl::UI::App.conflict_choice_action(Burl::UI::App::TAKE_BOTH_VERSION).should eq("line-conflict-take-both")
    Burl::UI::App.conflict_choice_action(2).should eq("line-conflict-take:2")
  end
end

class Burl::UI::App
  def tkb_answer!(version : Int32) : Nil
    resolve_line_conflict!(version)
  end

  def tkb_footer : String?
    link_status_text
  end
end

describe "a line conflict answered after another program added a table" do
  {"Keep mine" => 0, "take theirs" => 1}.each do |name, version|
    it "#{name} says it could not resolve, as Take both does" do
      with_tkb_app(["theirs on the train"]) do |app, db, _|
        other = Burl::Database.open(db.path)
        other.db.exec "CREATE TABLE intruder (x)"
        other.close
        app.tkb_answer!(version)
        app.tkb_footer.should eq("could not resolve - another program is writing")
        app.tkb_lines.first.should eq("mine at the desk")
        db.write_conflict_count.should eq(1)
      end
    end
  end
end

# Plan 3242: what answering a line conflict says when it is not saved.
class Burl::UI::App
  def tkb_resolve!(version : Int32) : Nil
    Burl::WriteTransaction.with_busy_timeout(0) { resolve_line_conflict!(version) }
  end

  def tkb_resolve_from_results!(block : String) : Nil
    @results_card_block = block
    Burl::WriteTransaction.with_busy_timeout(0) { answer_results_conflict!(0) }
  end

  def tkb_status : String?
    link_status_text
  end
end

private TKB_REFUSED = "could not resolve - another program is writing"

describe "a line conflict's answer that cannot be written" do
  {"a held lock", "a table from outside"}.each do |cause|
    it "Keep mine says so, after #{cause}" do
      with_tkb_app(["theirs on the train"]) do |app, db, _|
        if cause == "a held lock"
          wc_holding_lock(db) { app.tkb_resolve!(0) }
        else
          wc_add_unknown_table(db)
          app.tkb_resolve!(0)
        end
        app.tkb_status.should eq(TKB_REFUSED)
        db.write_conflict_count.should eq(1)
      end
    end

    it "Take both, kept by leaving it, says so, after #{cause}" do
      with_tkb_app(["theirs on the train"]) do |app, db, _|
        app.tkb_step("line-conflict-take-both")
        app.spec_without_queue!
        if cause == "a held lock"
          wc_holding_lock(db) { Burl::WriteTransaction.with_busy_timeout(0) { app.tkb_caret_to(2, 0) } }
        else
          wc_add_unknown_table(db)
          app.tkb_caret_to(2, 0)
        end
        app.tkb_status.should eq(TKB_REFUSED)
        db.write_conflict_count.should eq(1)
      end
    end

    it "the card over search results says so, after #{cause}" do
      with_tkb_app(["theirs on the train"], reading: true) do |app, db, _|
        block = Burl::Notes.new(db.db).blocks.of(1_i64).first.stable_id
        if cause == "a held lock"
          wc_holding_lock(db) { app.tkb_resolve_from_results!(block) }
        else
          wc_add_unknown_table(db)
          app.tkb_resolve_from_results!(block)
        end
        app.tkb_status.should eq(TKB_REFUSED)
        db.write_conflict_count.should eq(1)
      end
    end
  end
end
