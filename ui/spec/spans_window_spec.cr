require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285's backlog (lane-busywrites' audit, rich spans; lane-busy2):
# a richtext body's text and its spans are written by one flush, and the
# file must never hold the one without the other. Spans are character
# offsets into the text, so new text under old spans is formatting over
# other words. Before lane-busy2 they were two write windows, and a
# refusal of the second (another program writing) left exactly that in
# the file until the next flush (probe P6, 2026-10-14: `XXBold words
# here.` with bold 0-4 where the buffer said 2-6).

# Refuses the next `count` spans writes with the error a held lock
# raises, `WriteRefused` over a real `SQLite3::Exception`. It is raised
# here rather than provoked with a second connection, because once the
# flush is one window it holds the lock from its first statement and no
# other connection can take it between the two writes. That is the
# point; the refusal stands in for any raise inside the window. Off (0)
# everywhere but here.
class Burl::Notes
  class_property sw_refuse_spans = 0
  class_property sw_refused = 0

  def set_rich_spans(id : Int64, json : String?) : Nil
    return previous_def unless Burl::Notes.sw_refuse_spans > 0
    Burl::Notes.sw_refuse_spans -= 1
    Burl::Notes.sw_refused += 1
    begin
      @db.exec "SELECT * FROM sw_no_such_table"
    rescue ex : SQLite3::Exception
      raise Burl::WriteRefused.new(ex)
    end
  end
end

class Burl::UI::App
  def sw_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def sw_step(step : String) : Nil
    run_script(step)
  end

  def sw_setup! : Nil
    refresh_db_file_size
    sync_body_to_selection!
  end

  # The flush the autosave makes, and what it raised, if anything.
  def sw_flush! : String?
    flush_body!
    nil
  rescue ex
    ex.class.name
  end

  # Typed after the last character, so "\n..." makes a new line, whose
  # block id the flush mints.
  def sw_type_at_end(text : String) : Nil
    last = @body_editor.line_count - 1
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(last, @body_editor.line(last).size))
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def sw_body_dirty? : Bool
    @body_autosaver.dirty?
  end
end

private def sw_app(&)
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

private def stored(db : Burl::Database, id : Int64) : {String, String?}
  body = Burl::Notes.new(db.db).find(id).not_nil!.body
  spans = db.db.query_one("SELECT rich_spans FROM notes WHERE id = ?", id, as: String?)
  {body, spans}
end

private BOLD   = %([{"from":0,"to":4,"bold":true}])
private SHIFT  = %([{"from":2,"to":6,"bold":true,"italic":false}])
private BEFORE = "Bold words here."
private AFTER  = "XXBold words here."

# A richtext note, bold over its first word, open in the body editor with
# "XX" typed at the start: the flush to come moves the bold to 2-6.
private def edited_richtext(db, notes, &)
  note = notes.create(nil, "Rich", BEFORE, format: "richtext")
  notes.set_rich_spans(note.id, BOLD)
  db.save
  app = Burl::UI::App.new(notes, db)
  app.sw_select!(note.id)
  app.sw_setup!
  app.sw_step("edit-body")
  app.sw_step("type:XX")
  yield app, note.id
end

describe "a richtext flush writes its text and spans together (plan 285, lane-busy2)" do
  it "leaves both as they were when the spans write is refused, then writes both" do
    sw_app do |db, notes|
      edited_richtext(db, notes) do |app, id|
        Burl::Notes.sw_refused = 0
        Burl::Notes.sw_refuse_spans = 1
        raised = app.sw_flush!
        Burl::Notes.sw_refuse_spans = 0
        # The fixture fired: the spans write was the one refused.
        Burl::Notes.sw_refused.should eq(1)
        raised.should_not be_nil

        stored(db, id).should eq({BEFORE, BOLD})
        app.sw_body_dirty?.should be_true

        app.sw_flush!.should be_nil
        stored(db, id).should eq({AFTER, SHIFT})
        db.db.query_one("SELECT count(*) FROM write_conflicts", as: Int64).should eq(0)
      end
    end
  end

  # The presence control: with nothing refused, one flush writes both.
  it "writes text and spans in one flush when nothing refuses" do
    sw_app do |db, notes|
      edited_richtext(db, notes) do |app, id|
        app.sw_flush!.should be_nil
        stored(db, id).should eq({AFTER, SHIFT})
      end
    end
  end
end

# A new line gets its block id from the flush. When the window rolls back
# that block does not exist, so the editor must lose the id again, or the
# next flush names a block the base has never seen.
describe "a refused richtext flush that added a line (plan 285, lane-busy2)" do
  it "writes the new line once, with no conflict, on the next flush" do
    sw_app do |db, notes|
      edited_richtext(db, notes) do |app, id|
        app.sw_type_at_end("\nA new line.")
        Burl::Notes.sw_refused = 0
        Burl::Notes.sw_refuse_spans = 1
        app.sw_flush!.should_not be_nil
        Burl::Notes.sw_refuse_spans = 0
        Burl::Notes.sw_refused.should eq(1)
        stored(db, id).should eq({BEFORE, BOLD})

        app.sw_flush!.should be_nil
        stored(db, id).should eq({AFTER + "\nA new line.", SHIFT})
        db.db.query_one("SELECT count(*) FROM write_conflicts", as: Int64).should eq(0)
        db.db.query_one("SELECT count(*) FROM blocks WHERE note_id = ?", id, as: Int64).should eq(2)
      end
    end
  end
end

# #276 (burl-ff, on master during lane-busy2's pass): a flush whose merge
# DIVERGES -- here another writer edited the note's second line while the
# first was being typed in -- skips the spans write (`#write_rich_spans!`'s
# #270 rule), and the buffer is rebuilt from the file. The question is
# what the file then holds: text that moved under spans that did not.
describe "a richtext flush whose merge diverged (#276)" do
  it "keeps the bold on the word it was on, once both edits are in" do
    sw_app do |db, notes|
      note = notes.create(nil, "Rich", "#{BEFORE}\nSecond line.", format: "richtext")
      notes.set_rich_spans(note.id, BOLD)
      db.save
      app = Burl::UI::App.new(notes, db)
      app.sw_select!(note.id)
      app.sw_setup!
      app.sw_step("edit-body")
      app.sw_step("type:XX") # line 1: "XXBold words here.", bold now 2-6 in the buffer

      # Another writer edits line 2 by its identity while that is unsaved.
      theirs = notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text == "Second line." ? "Second line, theirs." : b.text} }
      notes.set_body_lines(note.id, theirs)

      app.sw_flush!.should be_nil
      text, spans = stored(db, note.id)
      text.should eq("#{AFTER}\nSecond line, theirs.") # the premise: both edits are in
      bold = Array(JSON::Any).from_json(spans || "[]").select { |s| s["bold"]?.try(&.as_bool?) }
      bold.map { |s| text[s["from"].as_i...s["to"].as_i] }.should eq(["Bold"])
    end
  end
end

class Burl::UI::App
  # `word` on `row` selected and bolded with the toolbar's own press.
  def sw_bold!(row : Int32, from : Int32, to : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, from))
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, to), extending: true)
    rich_press_bold
  end
end

describe "a richtext flush whose merge diverged keeps styling added since the last save (#276)" do
  it "lands the new bold on its word when the other writer edited above and below it" do
    sw_app do |db, notes|
      note = notes.create(nil, "Rich", "Plain words here.\nSecond line.", format: "richtext")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.sw_select!(note.id)
      app.sw_setup!
      app.sw_step("edit-body")
      app.sw_bold!(0, 6, 11) # "words", unsaved

      # Another writer adds a line at the top and edits line 2.
      lines = notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text == "Second line." ? "Second line, theirs." : b.text} }
      notes.set_body_lines(note.id, [{nil.as(String?), "Their new top line."}] + lines)

      app.sw_flush!.should be_nil
      text, spans = stored(db, note.id)
      text.should eq("Their new top line.\nPlain words here.\nSecond line, theirs.") # the premise
      bold = Array(JSON::Any).from_json(spans || "[]").select { |s| s["bold"]?.try(&.as_bool?) }
      bold.map { |s| text[s["from"].as_i...s["to"].as_i] }.should eq(["words"])
    end
  end
end

# #276's follow-up (burl-ff's N1 on lane-spans276, ruled by burl-fb
# 2026-10-15; note 664): a line typed since the last save has no block id
# in the buffer, so a diverged merge's remap could not find the line the
# merge minted for it, and its styling was dropped. AC: "type a new line
# and bold a word on it while another writer edits the note; after the
# save that merges both, that word is bold."
describe "a richtext flush whose merge diverged keeps styling on a newly typed line (#276 follow-up)" do
  it "keeps the bold on a word of a line typed since the last save" do
    sw_app do |db, notes|
      note = notes.create(nil, "Rich", "First line.\nSecond line.", format: "richtext")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.sw_select!(note.id)
      app.sw_setup!
      app.sw_step("edit-body")
      app.sw_type_at_end("\nA brand new line.") # row 2, no block id yet
      app.sw_bold!(2, 2, 7)                     # "brand", unsaved

      # Another writer edits line 1 by its identity while that is unsaved.
      lines = notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text == "First line." ? "First line, theirs." : b.text} }
      notes.set_body_lines(note.id, lines)

      app.sw_flush!.should be_nil
      text, spans = stored(db, note.id)
      text.should eq("First line, theirs.\nSecond line.\nA brand new line.") # the premise: both edits are in
      bold = Array(JSON::Any).from_json(spans || "[]").select { |s| s["bold"]?.try(&.as_bool?) }
      bold.map { |s| text[s["from"].as_i...s["to"].as_i] }.should eq(["brand"])
    end
  end

  # Two new lines, so a fix that matched id-less lines by position alone
  # among the new ones, or the first new block for every id-less line,
  # would put the second line's bold on the first.
  it "keeps each new line's styling on its own line when two were typed" do
    sw_app do |db, notes|
      note = notes.create(nil, "Rich", "First line.\nSecond line.", format: "richtext")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.sw_select!(note.id)
      app.sw_setup!
      app.sw_step("edit-body")
      app.sw_type_at_end("\nAlpha one.\nBeta two.")
      app.sw_bold!(3, 0, 4) # "Beta" only

      lines = notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text == "Second line." ? "Second line, theirs." : b.text} }
      notes.set_body_lines(note.id, lines)

      app.sw_flush!.should be_nil
      text, spans = stored(db, note.id)
      text.should eq("First line.\nSecond line, theirs.\nAlpha one.\nBeta two.")
      bold = Array(JSON::Any).from_json(spans || "[]").select { |s| s["bold"]?.try(&.as_bool?) }
      bold.map { |s| text[s["from"].as_i...s["to"].as_i] }.should eq(["Beta"])
    end
  end
end
