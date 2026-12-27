require "./spec_helper"

# A box is ticked when the box on its own line says so, whatever its words
# or a later line hold.

private def ticks(*lines : String) : Array(Bool)
  only_question(body(*lines)).items.map(&.checked?)
end

describe "what is ticked" do
  {"single", "multi"}.each do |kind|
    it "leaves a {#{kind}} option open with [x] in its words" do
      q = only_question(body("## Ship it? {#{kind}}", "", "- [ ] keep the [x] mark", "- [ ] [X] here"))
      q.items.map(&.checked?).should eq([false, false])
      q.state.should eq(BurlMd::State::Unanswered)
    end

    it "leaves a {#{kind}} option open with a ticked box on a line under it" do
      ticks("## Ship it? {#{kind}}", "", "- [ ] yes", "      - [x] under", "- [ ] no").should eq([false, false])
    end

    it "leaves an Other field open with [x] typed into it" do
      q = only_question(body("## Ship it? {#{kind}}", "", "- [ ] yes", "- [ ] Other: the [x] one"))
      q.items.map(&.checked?).should eq([false, false])
      q.state.should eq(BurlMd::State::Unanswered)
    end

    it "reads a ticked {#{kind}} box" do
      ticks("## Ship it? {#{kind}}", "", "- [x] yes [ ]", "- [ ] no").should eq([true, false])
    end
  end

  it "leaves a card and its subtasks open with [x] in their words" do
    board = BurlMd.boards(body("## B {board: A}", "- [ ] mark it [x] col:A", "  - [ ] also [x]", "  - [x] done")).first
    card = board.columns.first.cards.first
    {card.checked?, card.subtasks, card.subtasks_done}.should eq({false, 2, 1})
  end
end
