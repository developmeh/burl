require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/app_helpers"

# Plan 185, removing a remark (ADR-0052's amendment), on a real `App`
# with no window, driven by the script steps a scenario uses. The pixels
# are the render scenarios'; this holds the behaviour behind them,
# including the two frames the harness cannot reach: R7's refusal (a held
# file opens read-only, so no card can be open to refuse in) and the
# session's undo bookkeeping across a closed card.
class Burl::UI::App
  def spec_remark_count(line_id : String) : Int32
    @body_remarks[line_id]? || 0
  end

  def spec_undo_showing : Array(String)
    @remark_undo.keys.sort
  end

  def spec_undo_label(remark_id : String) : String
    remark_undo_label(remark_id)
  end

  def spec_status : String?
    link_status_text
  end

  def spec_say_status!(text : String) : Nil
    say_status!(text)
  end

  # The hover text a drawn frame leaves while the pointer is on a
  # control: a windowless app draws nothing, so the spec sets it.
  def spec_hover!(text : String) : Nil
    @remark_act_hover = text
  end

  def spec_refused_write!(ex : Exception) : Bool
    remark_write("removed") { raise ex }
  end

  def spec_annotation_rows : Array(AnnotationRow)
    @annotation_rows
  end
end

private AUTHOR = "remark-remove-spec"

private def with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield db, Burl::Notes.new(db.db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# A markdown note, three remarks on its first line and one on its third,
# the app built over it with the note selected and its editor open.
private def with_remarked_note(&)
  with_app do |db, notes|
    note = notes.create(nil, "Remarked", "mine at the desk\na plain line\nthird line", format: "markdown")
    lines = notes.blocks.of(note.id).map(&.stable_id)
    first = [1, 2, 3].map { |k| notes.annotate(note.id, lines[0], "remark #{k}", AUTHOR, "2026-08-23T14:3#{k}:00.000Z") }
    third = notes.annotate(note.id, lines[2], "only one", AUTHOR, "2026-08-23T14:40:00.000Z")
    db.save
    app = Burl::UI::App.new(notes, db)
    app.spec_select!(note.id)
    app.spec_step("edit-body")
    yield app, db, notes, note, lines, first, third
  end
end

private def removed?(notes : Burl::Notes, note_id : Int64, stable_id : String) : Bool
  notes.annotations(note_id, include_removed: true).find! { |a| a.stable_id == stable_id }.removed?
end

describe "removing a remark (plan 185; frames R1-R9, O1)" do
  it "removes one press, counts drop, and the undo row shows until the card closes (R4)" do
    with_remarked_note do |app, _, notes, note, lines, first, _|
      app.spec_step("remark-toggle:0")
      app.spec_step("remark-remove:0:1")

      removed?(notes, note.id, first[1].stable_id).should be_true
      app.spec_remark_count(lines[0]).should eq(2)
      app.spec_undo_showing.should eq([first[1].stable_id])

      app.spec_step("remark-toggle:0") # the card closes: the undo goes, the removal stands
      app.spec_undo_showing.should be_empty
      removed?(notes, note.id, first[1].stable_id).should be_true
    end
  end

  it "undoes in place, restoring the remark and its count (R6)" do
    with_remarked_note do |app, _, notes, note, lines, first, _|
      app.spec_step("remark-toggle:0")
      app.spec_step("remark-remove:0:1")
      app.spec_step("remark-undo:0:0")

      removed?(notes, note.id, first[1].stable_id).should be_false
      app.spec_remark_count(lines[0]).should eq(3)
      app.spec_undo_showing.should be_empty
    end
  end

  it "keeps a line's card open when its last remark is removed (R5)" do
    with_remarked_note do |app, _, _, _, lines, _, third|
      app.spec_step("remark-toggle:2")
      app.spec_step("remark-remove:2:0")

      app.remark_card_open?(lines[2]).should be_true
      app.spec_remark_count(lines[2]).should eq(0)
      app.spec_undo_showing.should eq([third.stable_id])
    end
  end

  # R9, with its control: this session's own removal says nothing.
  it "names a removal another copy made, and not its own (R9)" do
    with_remarked_note do |app, _, _, _, _, _, _|
      app.spec_step("remark-toggle:0")
      app.spec_step("remark-remove:0:0")
      app.spec_status.should be_nil

      app.spec_step("remote-remark-remove:0:0")
      app.spec_detect_external_change!

      app.spec_status.should eq("1 remark removed elsewhere")
    end
  end

  # X1 (Paul, 2026-11-16, REVIEW 1328 item 3): a removal made elsewhere
  # while its card is open keeps R4's undo row, worded "removed
  # elsewhere", until the card closes.
  it "keeps an undo row in place for a removal made elsewhere while its card is open (X1)" do
    with_remarked_note do |app, _, notes, note, lines, first, _|
      app.spec_step("remark-toggle:0")
      app.spec_step("remote-remark-remove:0:1")
      app.spec_detect_external_change!

      removed?(notes, note.id, first[1].stable_id).should be_true
      app.spec_status.should eq("1 remark removed elsewhere")
      app.spec_remark_count(lines[0]).should eq(2)
      app.spec_undo_showing.should eq([first[1].stable_id])
      app.spec_undo_label(first[1].stable_id).should eq("removed elsewhere - ")

      # Undo restores it on every copy, as the session's own undo does.
      app.spec_step("remark-undo:0:0")
      removed?(notes, note.id, first[1].stable_id).should be_false
      app.spec_remark_count(lines[0]).should eq(3)
      app.spec_undo_showing.should be_empty
    end
  end

  it "gives the session's own removal R4's wording, not X1's" do
    with_remarked_note do |app, _, _, _, _, first, _|
      app.spec_step("remark-toggle:0")
      app.spec_step("remark-remove:0:1")
      app.spec_undo_label(first[1].stable_id).should eq("remark removed - ")
    end
  end

  it "drops X1's undo row when the card closes; the removal stands" do
    with_remarked_note do |app, _, notes, note, _, first, _|
      app.spec_step("remark-toggle:0")
      app.spec_step("remote-remark-remove:0:1")
      app.spec_detect_external_change!
      app.spec_undo_showing.should eq([first[1].stable_id])

      app.spec_step("remark-toggle:0")
      app.spec_undo_showing.should be_empty
      app.spec_undo_label(first[1].stable_id).should eq("remark removed - ")
      removed?(notes, note.id, first[1].stable_id).should be_true
    end
  end

  # X1's stated limit: with the card closed, the footer is all there is.
  it "gives a removal made elsewhere with its card closed the footer only" do
    with_remarked_note do |app, _, _, _, _, _, _|
      app.spec_step("remote-remark-remove:0:1")
      app.spec_detect_external_change!
      app.spec_status.should eq("1 remark removed elsewhere")
      app.spec_undo_showing.should be_empty
    end
  end

  it "drops the undo row when another writer restores the remark, and counts a second removal" do
    with_remarked_note do |app, db, _, _, lines, first, _|
      app.spec_step("remark-toggle:0")
      app.spec_step("remote-remark-remove:0:1")
      app.spec_detect_external_change!

      other = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(other.db).restore_annotation(first[1].stable_id)
      ensure
        other.close
      end
      app.spec_detect_external_change!
      app.spec_undo_showing.should be_empty
      app.spec_remark_count(lines[0]).should eq(3)

      app.spec_say_status!("")
      app.spec_step("remote-remark-remove:0:1")
      app.spec_detect_external_change!
      app.spec_status.should eq("1 remark removed elsewhere")
      app.spec_undo_showing.should eq([first[1].stable_id])
    end
  end

  # R7. Another connection holds the write lock: the removal waits out
  # the busy timeout (the add's measured F4 wait) and refuses, nothing
  # changes, and the footer shows it in the error ink -- which an
  # ordinary status that follows does not inherit.
  it "refuses on a held file in the error ink, and a later status is not red (R7)" do
    with_remarked_note do |app, db, notes, note, _, first, _|
      app.spec_step("remark-toggle:0")
      other = Burl::Database.open(db.path)
      begin
        other.db.exec "BEGIN IMMEDIATE"
        app.spec_step("remark-remove:0:0")
        other.db.exec "ROLLBACK"
      ensure
        other.close
      end

      removed?(notes, note.id, first[0].stable_id).should be_false
      app.spec_status.should eq("remark not removed: the file is busy - nothing changed")
      app.footer_file_error?.should be_true

      app.spec_say_status!("something else")
      app.footer_file_error?.should be_false
    end
  end

  # O1: an orphan's travelling remove, its undo in the row's place.
  it "removes an orphan from CONTEXT, with its undo in the row's place (O1)" do
    with_remarked_note do |app, _, notes, note, _, _, third|
      app.spec_step("remote-delete:2") # a second connection, as another copy
      app.spec_detect_external_change!
      app.spec_annotation_rows.map(&.remark_id).should contain(third.stable_id)

      app.spec_step("orphan-remove:0")

      removed?(notes, note.id, third.stable_id).should be_true
      row = app.spec_annotation_rows.find! { |r| r.remark_id == third.stable_id }
      row.undo.should be_true

      app.spec_step("orphan-undo:0")

      removed?(notes, note.id, third.stable_id).should be_false
      app.spec_annotation_rows.find! { |r| r.remark_id == third.stable_id }.undo.should be_false
    end
  end
end

# burl-ff's A1 (note 391): after a press the pointer is still on the
# control, so the control's hover hint was outranking the refusal for its
# whole status lifetime; and the held refusal said "nothing changed" twice.
describe "a refused removal under a pointer still on its control (A1)" do
  it "shows the refusal, in the error ink, over the hover hint" do
    with_remarked_note do |app, db, notes, note, _, _, third|
      app.spec_step("remote-delete:2")
      app.spec_detect_external_change!
      app.spec_hover!(Burl::UI::App::ORPHAN_REMOVE_HOVER)
      other = Burl::Database.open(db.path)
      begin
        other.db.exec "BEGIN IMMEDIATE"
        app.spec_step("orphan-remove:0")
        other.db.exec "ROLLBACK"
      ensure
        other.close
      end

      removed?(notes, note.id, third.stable_id).should be_false
      app.footer_file_details.should eq("remark not removed: the file is busy - nothing changed")
      app.footer_file_error?.should be_true
    end
  end

  it "says nothing-changed once on a held file" do
    with_remarked_note do |app, _, _, _, _, _, _|
      app.spec_refused_write!(Burl::HeldElsewhereRefused.new).should be_false
      status = app.spec_status.not_nil!
      status.should start_with("remark not removed: another process is writing this file")
      status.scan(/nothing (was )?changed/i).size.should eq(1)
    end
  end
end
