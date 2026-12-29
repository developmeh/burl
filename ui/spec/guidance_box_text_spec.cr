require "./spec_helper"
require "../src/burl_ui/*"

# Plan 2542, GUIDEBOX (Paul, REVIEW 2656): "the box shows the text the
# press accepts". In reading mode the guidance box draws the note's
# stored text, which is what Accept guidance names and what an agent is
# given. The editor opens on the note's lines, and leaving it saves them
# whenever they are not the stored text.

class Burl::UI::App
  def gbx_frame! : Nil
    refresh_from_database!
  end

  def gbx_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def gbx_mode : Mode
    @mode
  end

  # The rows of guidance text, under the notice when there is one.
  def gbx_row_texts : Array(String)
    guidance_reading_rows.skip(guidance_notice_rows.size).map(&.spans.map(&.text).join)
  end

  # The notice as drawn: its wrapped rows, with the blank row under them.
  def gbx_notice_texts : Array(String)
    rows = guidance_reading_rows
    rows.first(guidance_notice_rows.size).map(&.spans.map(&.text).join)
  end

  # A 1280x800 window: with no window the pane has no height and the box
  # no cap.
  def gbx_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def gbx_disable! : Nil
    set_guidance_enabled!(false)
  end

  def gbx_editor_text : String
    @guidance_editor.text
  end
end

private GBX_STORED = ["Lanes never push.", "Ask first."]

# A notebook with "Guided", whose guidance is `GBX_STORED`, and "Plain",
# which has none. `accepted` presses Accept for Guided's text first. The
# block changes the file behind burl before the window opens on it.
private def with_gbx(change : Proc(Burl::Database, Burl::Note, Burl::Note, Nil), accepted : Bool = false, on : Symbol = :guided, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        guided = notes.create(nil, "Guided", "body", format: "markdown")
        plain = notes.create(nil, "Plain", "body", format: "markdown")
        guidance = Burl::Guidance.new(db.db)
        guidance.set(guided.id, GBX_STORED)
        guidance.accept!(guided.id) if accepted
        change.call(db, guided, plain)
        db.save
        app = Burl::UI::App.new(notes, db)
        chosen = on == :guided ? guided : plain
        app.gbx_select!(chosen.id)
        2.times { app.gbx_frame! }
        yield app, db, chosen
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private GBX_NOTHING = ->(_db : Burl::Database, _guided : Burl::Note, _plain : Burl::Note) { nil }

# Guided's first line rewritten with no rehash.
private GBX_REWRITE = ->(db : Burl::Database, guided : Burl::Note, _plain : Burl::Note) do
  db.db.exec(<<-SQL, guided.id, guided.id)
    UPDATE guidance_blocks SET text = 'Push freely.'
     WHERE note_id = ? AND ordinal = (SELECT MIN(ordinal) FROM guidance_blocks WHERE note_id = ?)
    SQL
  nil
end

# Guided's lines gone, its stored text still named.
private GBX_NO_LINES = ->(db : Burl::Database, guided : Burl::Note, _plain : Burl::Note) do
  db.db.exec("DELETE FROM guidance_blocks WHERE note_id = ?", guided.id)
  nil
end

# A line on Plain that no stored text names.
private GBX_LINE_ONLY = ->(db : Burl::Database, _guided : Burl::Note, plain : Burl::Note) do
  db.db.exec(<<-SQL, plain.id)
    INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id) VALUES (?, 'V', 'Push freely.', 'gbx-line-1')
    SQL
  nil
end

describe "the guidance box draws the text the press accepts (plan 2542, REVIEW 2656)" do
  it "draws the lines, with nothing to say, when they are the stored text" do
    with_gbx(GBX_NOTHING) do |app|
      app.show_guidance_box!
      app.gbx_row_texts.should eq(GBX_STORED)
      app.guidance_standing.should eq(Burl::Guidance::Standing::Same)
      app.guidance_offer_visible?.should be_true
    end
  end

  it "draws the stored text when a line differs from it" do
    with_gbx(GBX_REWRITE) do |app, db, guided|
      # Setup control: the note's lines are not what is drawn.
      Burl::Guidance.new(db.db).of(guided.id).map(&.text).should eq(["Push freely.", "Ask first."])
      app.show_guidance_box!
      app.gbx_row_texts.should eq(GBX_STORED)
      app.guidance_standing.should eq(Burl::Guidance::Standing::LinesDiffer)
      app.guidance_offer_visible?.should be_true
    end
  end

  it "accepts the text it drew: what an agent is given after the press is what the box showed" do
    with_gbx(GBX_REWRITE) do |app, db, guided|
      app.show_guidance_box!
      shown = app.gbx_row_texts
      app.accept_guidance!
      2.times { app.gbx_frame! }
      cascade = Burl::Guidance.new(db.db).cascade(guided.id)
      cascade.complete?.should be_true
      cascade.text.should eq(shown.join("\n"))
      app.guidance_offer_visible?.should be_false
      # The lines still differ, and the box still draws the text in force.
      app.gbx_row_texts.should eq(GBX_STORED)
      app.guidance_standing.should eq(Burl::Guidance::Standing::LinesDiffer)
    end
  end

  it "draws a stored text that has no lines, and offers it for a press" do
    with_gbx(GBX_NO_LINES) do |app, db, guided|
      app.show_guidance_box!
      app.gbx_row_texts.should eq(GBX_STORED)
      app.guidance_standing.should eq(Burl::Guidance::Standing::LinesDiffer)
      app.guidance_offer_visible?.should be_true
      app.guidance_offer_buttons.map(&.label).should eq(["Accept guidance", "Not now"])
      app.accept_guidance!
      Burl::Guidance.new(db.db).cascade(guided.id).text.should eq(GBX_STORED.join("\n"))
    end
  end

  it "draws lines that no stored text names, and offers no press for them" do
    with_gbx(GBX_LINE_ONLY, on: :plain) do |app|
      app.show_guidance_box!
      app.gbx_row_texts.should eq(["Push freely."])
      app.guidance_standing.should eq(Burl::Guidance::Standing::NotInForce)
      app.guidance_offer_visible?.should be_false
    end
  end

  it "says none for a note with no guidance" do
    with_gbx(GBX_NOTHING, on: :plain) do |app|
      app.guidance_standing.should eq(Burl::Guidance::Standing::None)
      app.guidance_offer_visible?.should be_false
    end
  end
end

describe "leaving the guidance editor when the lines are not the stored text (plan 2542, REVIEW 2656)" do
  it "opens the editor on the lines" do
    with_gbx(GBX_REWRITE) do |app|
      app.show_guidance_box!
      app.enter_guidance_editor!
      app.gbx_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      app.gbx_editor_text.should eq("Push freely.\nAsk first.")
    end
  end

  it "saves the lines with nothing typed, so the box, the press and the agent's text are the lines" do
    with_gbx(GBX_REWRITE, accepted: true) do |app, db, guided|
      guidance = Burl::Guidance.new(db.db)
      # Setup control: the old text is in force by the press.
      guidance.cascade(guided.id).text.should eq(GBX_STORED.join("\n"))
      app.guidance_offer_visible?.should be_false

      app.show_guidance_box!
      app.enter_guidance_editor!
      app.leave_guidance_editor!
      2.times { app.gbx_frame! }

      app.gbx_mode.should eq(Burl::UI::App::Mode::Tree)
      guidance.stored_lines(guided.id).should eq(["Push freely.", "Ask first."])
      app.gbx_row_texts.should eq(["Push freely.", "Ask first."])
      app.guidance_standing.should eq(Burl::Guidance::Standing::Same)
      # A new text: nothing is in force until a press.
      guidance.cascade(guided.id).complete?.should be_false
      app.guidance_offer_visible?.should be_true
    end
  end

  it "opens the editor on the stored text when the note holds no lines for it" do
    with_gbx(GBX_NO_LINES) do |app|
      app.show_guidance_box!
      shown = app.gbx_row_texts
      app.enter_guidance_editor!
      app.gbx_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      app.gbx_editor_text.should eq(shown.join("\n"))
      app.gbx_editor_text.should eq(GBX_STORED.join("\n"))
    end
  end

  it "leaves that editor with nothing typed by saving the stored text as the note's lines: nothing is removed" do
    with_gbx(GBX_NO_LINES, accepted: true) do |app, db, guided|
      guidance = Burl::Guidance.new(db.db)
      app.show_guidance_box!
      app.enter_guidance_editor!
      app.leave_guidance_editor!
      2.times { app.gbx_frame! }

      app.gbx_mode.should eq(Burl::UI::App::Mode::Tree)
      guidance.of(guided.id).map(&.text).should eq(GBX_STORED)
      guidance.stored_lines(guided.id).should eq(GBX_STORED)
      app.gbx_row_texts.should eq(GBX_STORED)
      app.guidance_standing.should eq(Burl::Guidance::Standing::Same)
      # No removal waits: the note still holds its guidance.
      guidance.removed(guided.id).should be_nil
      # The same words in new lines are a new stored text (a line's id
      # is part of it), so the earlier press does not cover it and the
      # strip asks again.
      guidance.cascade(guided.id).complete?.should be_false
      app.guidance_offer_visible?.should be_true
      app.guidance_offer_buttons.map(&.label).should eq(["Accept guidance", "Not now"])
    end
  end

  it "saves lines that had no stored text, and then offers the press" do
    with_gbx(GBX_LINE_ONLY, on: :plain) do |app, db, plain|
      app.show_guidance_box!
      app.enter_guidance_editor!
      app.leave_guidance_editor!
      2.times { app.gbx_frame! }
      Burl::Guidance.new(db.db).stored_lines(plain.id).should eq(["Push freely."])
      app.guidance_standing.should eq(Burl::Guidance::Standing::Same)
      app.guidance_offer_visible?.should be_true
    end
  end

  it "writes nothing with nothing typed when the lines are the stored text, and the press stands" do
    with_gbx(GBX_NOTHING, accepted: true) do |app, db, guided|
      merkle = Burl::Merkle.new(db.db)
      before = merkle.hash_of(guided.id)
      app.show_guidance_box!
      app.enter_guidance_editor!
      app.leave_guidance_editor!
      2.times { app.gbx_frame! }
      merkle.hash_of(guided.id).should eq(before)
      Burl::Guidance.new(db.db).cascade(guided.id).complete?.should be_true
      app.guidance_offer_visible?.should be_false
    end
  end
end

# The sentence the box draws above the text, as its words: the rows it
# wrapped to, joined, less the blank row that parts it from the text.
private def gbx_notice_words(app : Burl::UI::App) : String
  rows = app.gbx_notice_texts
  rows.empty? ? "" : rows[0...-1].join(" ").split.join(" ")
end

private GBX_DIFFER       = "Agents get this text. The editor opens different lines."
private GBX_NOT_IN_FORCE = "This text is not in force. Save it again to accept it."

describe "the guidance box says when its lines are not the text in force (plan 2542, DESIGN 2658)" do
  it "says agents get this text, above it and parted from it by a blank row, when a line differs" do
    with_gbx(GBX_REWRITE) do |app|
      app.show_guidance_box!
      app.guidance_notice.should eq(GBX_DIFFER)
      gbx_notice_words(app).should eq(GBX_DIFFER)
      app.gbx_notice_texts.last.should eq("")
      app.gbx_row_texts.should eq(GBX_STORED)
    end
  end

  it "keeps saying it after the press, for as long as the lines differ" do
    with_gbx(GBX_REWRITE) do |app|
      app.show_guidance_box!
      app.accept_guidance!
      2.times { app.gbx_frame! }
      app.guidance_offer_visible?.should be_false
      gbx_notice_words(app).should eq(GBX_DIFFER)
    end
  end

  it "says the text is not in force for lines that no stored text names" do
    with_gbx(GBX_LINE_ONLY, on: :plain) do |app|
      app.show_guidance_box!
      app.guidance_notice.should eq(GBX_NOT_IN_FORCE)
      gbx_notice_words(app).should eq(GBX_NOT_IN_FORCE)
      app.gbx_notice_texts.last.should eq("")
      app.gbx_row_texts.should eq(["Push freely."])
    end
  end

  it "says nothing when the lines are the stored text, or when there is no guidance" do
    with_gbx(GBX_NOTHING) do |app|
      app.show_guidance_box!
      app.guidance_notice.should be_nil
      app.gbx_notice_texts.should be_empty
    end
    with_gbx(GBX_NOTHING, on: :plain) do |app|
      app.show_guidance_box!
      app.guidance_notice.should be_nil
      app.gbx_notice_texts.should be_empty
    end
  end

  it "says nothing for a stored text with no lines: the editor opens that text" do
    with_gbx(GBX_NO_LINES) do |app|
      app.show_guidance_box!
      app.guidance_standing.should eq(Burl::Guidance::Standing::LinesDiffer)
      app.guidance_notice.should be_nil
      app.gbx_notice_texts.should be_empty
      app.gbx_row_texts.should eq(GBX_STORED)
    end
  end

  it "says nothing once the editor is left and the lines are the stored text" do
    with_gbx(GBX_REWRITE) do |app|
      app.show_guidance_box!
      # Setup control: the sentence is up before the save.
      app.guidance_notice.should eq(GBX_DIFFER)
      app.enter_guidance_editor!
      app.leave_guidance_editor!
      2.times { app.gbx_frame! }
      app.guidance_notice.should be_nil
      app.gbx_notice_texts.should be_empty
      app.gbx_row_texts.should eq(["Push freely.", "Ask first."])
    end
  end

  it "says nothing while guidance is turned off for the file" do
    with_gbx(GBX_REWRITE) do |app|
      app.show_guidance_box!
      # Setup control: the sentence is up while guidance is on.
      app.guidance_notice.should eq(GBX_DIFFER)
      app.gbx_disable!
      2.times { app.gbx_frame! }
      app.guidance_notice.should be_nil
      app.gbx_notice_texts.should be_empty
    end
    with_gbx(GBX_LINE_ONLY, on: :plain) do |app|
      app.show_guidance_box!
      app.gbx_disable!
      2.times { app.gbx_frame! }
      app.guidance_notice.should be_nil
    end
  end
end

private GBX_LONG = (1..40).map { |i| "rule #{i}" }

# Guided holds forty lines, more than the box shows.
private GBX_LONG_SAME = ->(db : Burl::Database, guided : Burl::Note, _plain : Burl::Note) do
  Burl::Guidance.new(db.db).set(guided.id, GBX_LONG)
  nil
end

# The same forty, and then the first line rewritten with no rehash.
private GBX_LONG_REWRITE = ->(db : Burl::Database, guided : Burl::Note, plain : Burl::Note) do
  GBX_LONG_SAME.call(db, guided, plain)
  GBX_REWRITE.call(db, guided, plain)
  nil
end

describe "the guidance box's height while it draws its sentence (plan 2542, DESIGN 2658)" do
  it "shows as many rows of the text with the sentence above it as without" do
    without = 0
    with_gbx(GBX_LONG_SAME) do |app|
      app.show_guidance_box!
      app.gbx_window!
      app.gbx_notice_texts.should be_empty
      without = app.guidance_visible_rows
    end
    # Setup control: the box is capped, and at more than one row.
    without.should be > 1
    without.should be < GBX_LONG.size
    with_gbx(GBX_LONG_REWRITE) do |app|
      app.show_guidance_box!
      app.gbx_window!
      notice = app.gbx_notice_texts.size
      notice.should be >= 2
      (app.guidance_visible_rows - notice).should eq(without)
    end
  end

  it "is no taller for the sentence while the box is the editor" do
    reading = 0
    with_gbx(GBX_LONG_SAME) do |app|
      app.show_guidance_box!
      app.gbx_window!
      app.enter_guidance_editor!
      reading = app.guidance_visible_rows
    end
    with_gbx(GBX_LONG_REWRITE) do |app|
      app.show_guidance_box!
      app.gbx_window!
      app.enter_guidance_editor!
      app.guidance_visible_rows.should eq(reading)
    end
  end
end

# Guided's stored text still held, one of its line objects gone.
private GBX_LINE_GONE = ->(db : Burl::Database, guided : Burl::Note, _plain : Burl::Note) do
  line = Burl::Guidance.new(db.db).object_for(guided.id).not_nil!.blocks.first
  db.db.exec("DELETE FROM objects WHERE hash = ?", Burl::Merkle.bin(line))
  nil
end

# Guided's stored text still held, one of its line objects gone, and the
# note's own lines gone too.
private GBX_LINE_GONE_NO_LINES = ->(db : Burl::Database, guided : Burl::Note, plain : Burl::Note) do
  GBX_LINE_GONE.call(db, guided, plain)
  GBX_NO_LINES.call(db, guided, plain)
end

describe "the guidance box for a stored text it cannot read (plan 2542, GUIDEONE)" do
  it "draws the note's lines as not in force and offers no Accept, so no press is recorded" do
    with_gbx(GBX_LINE_GONE) do |app, db, guided|
      guidance = Burl::Guidance.new(db.db)
      # Setup control: the stored text is held, and its lines cannot be read.
      guidance.object_for(guided.id).should_not be_nil
      guidance.stored_lines(guided.id).should be_nil
      app.show_guidance_box!
      2.times { app.gbx_frame! }
      app.gbx_row_texts.should eq(GBX_STORED)
      app.guidance_standing.should eq(Burl::Guidance::Standing::NotInForce)
      # The strip is the Accept action's only surface.
      app.guidance_offer_visible?.should be_false
      db.db.scalar("SELECT count(*) FROM guidance_acceptance").should eq(0)
    end
  end

  it "accepts nothing when the Accept action runs all the same, since the box draws lines the stored text does not name" do
    with_gbx(GBX_LINE_GONE) do |app, db, _guided|
      app.show_guidance_box!
      2.times { app.gbx_frame! }
      app.guidance_standing.should eq(Burl::Guidance::Standing::NotInForce)
      app.accept_guidance!
      db.db.scalar("SELECT count(*) FROM guidance_acceptance").should eq(0)
    end
  end

  it "accepts nothing when the Accept action runs for a stored text the box has no line to draw for" do
    with_gbx(GBX_LINE_GONE_NO_LINES) do |app, db, guided|
      guidance = Burl::Guidance.new(db.db)
      # Setup control: a stored text is held, and neither it nor the note gives a line.
      guidance.object_for(guided.id).should_not be_nil
      guidance.stored_lines(guided.id).should be_nil
      guidance.of(guided.id).should be_empty
      app.show_guidance_box!
      2.times { app.gbx_frame! }
      app.gbx_row_texts.should eq(["(none of its own)"])
      app.guidance_standing.should eq(Burl::Guidance::Standing::None)
      app.guidance_offer_visible?.should be_false
      app.accept_guidance!
      db.db.scalar("SELECT count(*) FROM guidance_acceptance").should eq(0)
    end
  end
end
