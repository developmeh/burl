require "./spec_helper"
require "./support/app_helpers"

# E3 (note 3219): a wikilink of two words stays on one row, and an embed
# written by hand with bold or code in its label still draws as a card
# (rows of note 2441: "Wikilink wraps at its space", "Markup in an embed
# label").

class Burl::UI::App
  def rl_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  # The reading view's rows, each as the text drawn on it.
  def rl_rows : Array(String)
    (structured_body_lines || [] of StyledLine).map(&.spans.join(&.text))
  end
end

# A spec has no font, so every text measures 0 and nothing would ever wrap:
# ten pixels a character here.
private class TenPixelApp < Burl::UI::App
  private def measure_text(text : String, size : Int32,
                           face : Burl::UI::Fonts::Face = Burl::UI::Fonts::Face::Regular) : Int32
    text.size * 10
  end

  private def pen_advance(text : String, size : Int32,
                          face : Burl::UI::Fonts::Face = Burl::UI::Fonts::Face::Regular) : Float32
    text.size * 10.0_f32
  end
end

# A note whose body the block makes from the stable id of a target note's
# only line, opened in the reading view.
private def with_reading(body : String -> String, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    target = notes.create(nil, "Getting started", "the target line", format: "markdown")
    line_id = notes.blocks.of(target.id).first.stable_id
    note = notes.create(nil, "Reader", body.call(line_id), format: "markdown")
    db.save
    app = TenPixelApp.new(notes, db)
    app.rl_load!(note.id)
    yield app, line_id
  end
end

describe "a wikilink of two words in the reading view" do
  it "never splits across rows, wherever in the line it falls" do
    wrapped = false
    split = (20..90).select do |count|
      body = ->(_id : String) { "#{"ab " * count}[[Getting started]] end" }
      whole = false
      with_reading(body) do |app, _|
        rows = app.rl_rows
        wrapped = true if rows.count { |row| !row.empty? } > 1
        whole = rows.any?(&.includes?("[[Getting started]]"))
      end
      !whole
    end
    wrapped.should be_true
    split.should eq([] of Int32)
  end
end

describe "an embed written by hand with markup in its label" do
  {"code" => "a `b` c", "bold" => "a **b** c", "emphasis" => "a *b* c"}.each do |what, label|
    it "is a card with #{what} in the label" do
      body = ->(id : String) { "![[Getting started::#{id}|#{label}]]" }
      with_reading(body) do |app, line_id|
        app.card_embed_ids(body.call(line_id)).should eq(Set{line_id})
        app.rl_rows.any?(&.includes?("![[")).should be_false
        app.rl_rows.any?(&.includes?("the target line")).should be_true
      end
    end
  end

  it "draws the prose after it on its own row" do
    body = ->(id : String) { "![[Getting started::#{id}|a `b` c]]\nafter the card" }
    with_reading(body) do |app, _|
      app.rl_rows.should contain("after the card")
      app.rl_rows.join.should_not contain("]]")
    end
  end

  it "is not a card inside a sentence" do
    body = ->(id : String) { "see ![[Getting started::#{id}|a `b` c]] here" }
    with_reading(body) do |app, line_id|
      app.card_embed_ids(body.call(line_id)).should be_empty
    end
  end
end
