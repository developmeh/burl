require "./spec_helper"
require "../src/burl_ui/to_accept_face"

# The bell's To accept tab in words and rows (REVIEW 3022, frame ta-01).
private alias TaFace = Burl::UI::ToAcceptFace
private alias TaRow = Burl::ToAccept::Row

private def taf_rows(prefix : String, count : Int32, word : String = "") : Array(TaRow)
  (1..count).map { |i| TaRow.new(i.to_i64, "sid#{i}", "#{prefix} #{i}", word, i.to_i64 + 100) }
end

private def taf_list(guidance = 0, recipes = 0, lines = 0) : Burl::ToAccept::List
  Burl::ToAccept::List.new(taf_rows("Guide", guidance), taf_rows("Recipe", recipes, "schedule"),
    taf_rows("Dated", lines, "2 lines wait"))
end

private def taf_shape(items : Array(TaFace::Item)) : Array(String)
  items.map { |item| item.kind.row? ? "#{item.text}|#{item.word}" : item.text }
end

describe Burl::UI::ToAcceptFace do
  it "labels the tab with its number, and with none at zero" do
    TaFace.label(0).should eq("To accept")
    TaFace.label(1).should eq("To accept 1")
    TaFace.label(7).should eq("To accept 7")
  end

  it "counts in the line under the tabs" do
    TaFace.line(1).should eq("1 waits for your accept on this computer")
    TaFace.line(7).should eq("7 wait for your accept on this computer")
  end

  it "puts a heading over each kind that has rows, guidance first, then recipes, then dated lines" do
    taf_shape(TaFace.items(taf_list(guidance: 2, recipes: 1, lines: 1))).should eq([
      "GUIDANCE", "Guide 1|", "Guide 2|",
      "RECIPES THAT START BY THEMSELVES", "Recipe 1|schedule",
      "DATED TODO LINES", "Dated 1|2 lines wait",
    ])
  end

  it "draws no heading for a kind with no rows, and nothing at all for an empty list" do
    taf_shape(TaFace.items(taf_list(recipes: 1))).should eq(["RECIPES THAT START BY THEMSELVES", "Recipe 1|schedule"])
    TaFace.items(taf_list).should be_empty
  end

  it "gives a row the note a press opens, and a heading none" do
    items = TaFace.items(taf_list(guidance: 1))
    items.map(&.open).should eq([nil, 101_i64])
  end

  it "draws twelve rows at most and counts the rest in burl's words" do
    items = TaFace.items(taf_list(guidance: 10, recipes: 5, lines: 3))
    items.count(&.kind.row?).should eq(12)
    taf_shape(items).last(4).should eq(["RECIPES THAT START BY THEMSELVES", "Recipe 1|schedule", "Recipe 2|schedule", "and 6 more"])
    items.any? { |item| item.text == "DATED TODO LINES" }.should be_false
    TaFace.items(taf_list(guidance: 12)).last.text.should eq("Guide 12")
    TaFace.items(taf_list(guidance: 13)).last.text.should eq("and 1 more")
  end

  it "holds no more than the cap's rows however long the list" do
    items = TaFace.items(taf_list(guidance: 5000, recipes: 5000))
    items.size.should eq(14)
    items.last.text.should eq("and 9988 more")
    TaFace.height(items).should eq(TaFace::HEADING_H + 12 * TaFace::ROW_H + TaFace::MORE_H)
  end
end

describe "Burl::UI::ToAcceptFace, rows put off" do
  it "says in the foot when a row put off comes back" do
    TaFace.put_off(1).should eq("1 put off until its text changes.")
    TaFace.put_off(3).should eq("3 put off until their text changes.")
  end

  it "says nothing waits when the count is zero" do
    TaFace.line(0).should eq("Nothing waits for your accept on this computer.")
  end

  it "numbers the rows as the tab draws them, the cap's worth" do
    list = taf_list(guidance: 2, recipes: 11, lines: 4)
    TaFace.rows(list).map(&.title).should eq(TaFace.items(list).select(&.kind.row?).map(&.text))
    TaFace.rows(list).size.should eq(12)
  end
end
