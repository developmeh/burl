require "./spec_helper"

# A line that holds more than ASCII is read through an array of its
# characters, so that a long one costs no more than its length. These
# pin the columns on such a line.
describe "columns on a line that holds more than ASCII" do
  it "hides and writes link ids" do
    id = "0191f3c4d5e647a8b9c0d1e2f3a4b5c6"
    BurlMd::WikiLinks.as_read("é [[a::#{id}]] b [[c::#{id}|d]] é").should eq("é [[a]] b [[c|d]] é")
    bound, at = BurlMd::WikiLinks.bind("é [[a]] b [[c|d]] é") { id }
    bound.should eq("é [[a::#{id}]] b [[c::#{id}|d]] é")
    at.should eq([{5, 34}, {13, 34}])
  end

  it "finds a row's cells, an escaped pipe inside one" do
    BurlMd::TableSource.cells("é | a\\|é | b").should eq([{0, 2}, {3, 9}, {10, 12}])
    BurlMd::TableSource.cells("| é\\\\| b |").should eq([{1, 5}, {6, 9}])
  end

  it "moves and removes a row's cells" do
    BurlMd::TableSource.layout("| é | b |", [1, 0] of Int32 | String).should eq("| b | é |")
    BurlMd::TableSource.remove_cell("| é | b |", 0).should eq("| b |")
  end

  it "escapes a pipe that has no backslash of its own" do
    BurlMd::TableSource.escape("é|\\|é\\\\|").should eq("é\\|\\|é\\\\\\|")
  end

  it "finds a card's column pair past a link that holds one" do
    card = BurlMd::Boards.read("# B {board: a, b}\n\n- [ ] é [[col:b]] *é* col:a é\n").first.columns.flat_map(&.cards).first
    {card.column, card.pair, card.text}.should eq({"a", {22, 27}, "é [[col:b]] *é* é"})
  end
end
