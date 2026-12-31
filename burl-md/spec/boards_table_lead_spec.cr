require "./spec_helper"

# TABLE-POSITIONS: a card with a table directly under its first line is in
# the column its col: pair names, and can be moved.

private TL_BOARD = body(
  "## Beds {board: Todo, Doing}",
  "",
  "- [ ] water col:Doing",
  "  | Bed |",
  "  | --- |",
  "  | north |")

describe "a board card with a table directly under its first line" do
  it "is in the column its pair names" do
    board = BurlMd.boards(TL_BOARD).first
    board.columns.map(&.cards.size).should eq [0, 1]
    card = board.columns[1].cards.first
    card.placed?.should be_true
    card.text.should eq "water"
  end

  it "moves to another column" do
    board = BurlMd.boards(TL_BOARD).first
    card = board.columns.flat_map(&.cards).first
    BurlMd.move(TL_BOARD, board, card, "Todo").map(&.after).should eq ["- [ ] water col:Todo"]
  end
end
