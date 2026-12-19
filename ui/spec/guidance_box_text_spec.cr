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

  def gbx_row_texts : Array(String)
    guidance_reading_rows.map(&.spans.map(&.text).join)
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
      guidance.accepted_lines(guided.id).should eq(["Push freely.", "Ask first."])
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
      guidance.accepted_lines(guided.id).should eq(GBX_STORED)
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
      Burl::Guidance.new(db.db).accepted_lines(plain.id).should eq(["Push freely."])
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
