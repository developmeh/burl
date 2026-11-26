require "./spec_helper"

# Plan 1009's BOARD-GRAMMAR and BOARD-HEADINGS-DRAG (slices 15 and 16): a
# bare `{board}` is the headings form, whose columns are the sub-headings
# in its section marked `{swimlane}` (Paul, 2026-11-01, on 1009's
# Decisions), and whose every drop moves lines and rewrites none (REVIEW
# 1100 item 4). The grammar's four open points are REVIEW 1117's answers;
# where a dropped card goes under a prose heading is REVIEW 1119 item 1.

private def only_board(body : String) : BurlMd::Board
  boards = BurlMd.boards(body)
  boards.size.should eq 1
  boards.first
end

private def names(board : BurlMd::Board) : Array(String)
  board.columns.map(&.name)
end

private def texts(board : BurlMd::Board, column : String) : Array(String)
  board.columns.find { |c| c.name == column }.not_nil!.cards.map(&.text)
end

private def card(board : BurlMd::Board, text : String) : BurlMd::Card
  board.columns.flat_map(&.cards).find { |c| c.text == text }.not_nil!
end

private def lane(board : BurlMd::Board, name : String) : BurlMd::Column
  board.columns.find { |c| c.name == name }.not_nil!
end

# Lines numbered from 0, for reading a shift off a body.
private LANES = body(
  "## Release v1.69 {board}",         # 0
  "",                                 # 1
  "### Todo {swimlane}",              # 2
  "- [ ] cut the v1.69 notes",        # 3
  "- [ ] tables: burl-md reads rows", # 4
  "",                                 # 5
  "### Doing {swimlane}",             # 6
  "- [ ] boards: draw the lanes",     # 7
  "  - [x] column headers",           # 8
  "  - [ ] cards",                    # 9
  "- [ ] record the goldens",         # 10
  "",                                 # 11
  "### Done {swimlane}",              # 12
  "- [x] fork guidance read-only",    # 13
  "- [x] audit-drains",               # 14
  "",                                 # 15
  "## After the board",               # 16
  "",                                 # 17
  "- [ ] not a card")                 # 18

# 1119's frames: a prose heading inside the Doing lane, with a card under it.
private PROSE = body(
  "## Release {board}",             # 0
  "",                               # 1
  "### Todo {swimlane}",            # 2
  "",                               # 3
  "- [ ] cut the notes",            # 4
  "- [ ] record the goldens",       # 5
  "",                               # 6
  "### Doing {swimlane}",           # 7
  "",                               # 8
  "- [ ] draw the lanes",           # 9
  "",                               # 10
  "### Notes",                      # 11
  "",                               # 12
  "Ask Paul about the sync story.", # 13
  "",                               # 14
  "- [ ] measure the drain")        # 15

describe "BurlMd.boards, the headings form" do
  it "reads a bare {board}'s {swimlane} sub-headings as its columns, in order, named without the marker" do
    board = only_board(LANES)
    board.headings?.should be_true
    names(board).should eq ["Todo", "Doing", "Done"]
    texts(board, "Todo").should eq ["cut the v1.69 notes", "tables: burl-md reads rows"]
    texts(board, "Doing").should eq ["boards: draw the lanes", "record the goldens"]
    texts(board, "Done").should eq ["fork guidance read-only", "audit-drains"]
  end

  it "reads a list board as the col: form" do
    only_board(body("## B {board: A}", "- [ ] x col:A")).headings?.should be_false
  end

  it "reads a lane with nothing under it as an empty column" do
    board = only_board(body("## R {board}", "### Todo {swimlane}", "- [ ] x", "### Done {swimlane}"))
    names(board).should eq ["Todo", "Done"]
    texts(board, "Done").should be_empty
  end

  it "places every card by its lane and counts its subtasks" do
    board = only_board(LANES)
    drawn = card(board, "boards: draw the lanes")
    drawn.column.should eq "Doing"
    drawn.placed?.should be_true
    drawn.pair.should be_nil
    {drawn.subtasks, drawn.subtasks_done, drawn.last}.should eq({2, 1, 9})
  end

  it "ends the board's section where the col: form's ends" do
    board = only_board(LANES)
    board.columns.flat_map(&.cards).map(&.text).should_not contain "not a card"
  end

  it "keeps a col: pair in a lane's card as its words (1100 items 1 and 2)" do
    board = only_board(body("## R {board}", "### Todo {swimlane}", "- [ ] x col:Done"))
    names(board).should eq ["Todo"]
    texts(board, "Todo").should eq ["x col:Done"]
  end

  it "runs a lane on past a sub-heading without {swimlane} (1117 item 4, B)" do
    board = only_board(PROSE)
    names(board).should eq ["Todo", "Doing"]
    texts(board, "Doing").should eq ["draw the lanes", "measure the drain"]
  end

  it "reads a checkbox above the first lane as no card (1100 item 3, B)" do
    board = only_board(body("## R {board}", "- [ ] early", "### Todo {swimlane}", "- [ ] x"))
    board.columns.flat_map(&.cards).map(&.text).should eq ["x"]
  end

  it "has no columns and no cards when a bare {board} has no lane, whatever its pairs say (1117 item 1, A)" do
    board = only_board(body("## R {board}", "- [ ] x col:Todo", "- [ ] y col:Doing"))
    board.headings?.should be_true
    board.columns.should be_empty
  end

  it "makes no column of a {swimlane} under a list board (1117 item 3)" do
    board = only_board(body("## R {board: Todo, Done}", "### Doing {swimlane}", "- [ ] x col:Done", "- [ ] y"))
    names(board).should eq ["Todo", "Done"]
    texts(board, "Done").should eq ["x"]
    texts(board, "Todo").should eq ["y"]
  end

  it "reads no lane from a marker that is escaped, in code, capitalised or not at the end" do
    [%q(### A \{swimlane}), "### A `{swimlane}`", "### {swimlane} A", "### A {Swimlane}"].each do |heading|
      only_board(body("## R {board}", heading, "- [ ] x")).columns.should be_empty
    end
  end

  it "takes no lane from a {swimlane} at the board's own level, which ends its section" do
    boards = BurlMd.boards(body("## R {board}", "### Todo {swimlane}", "- [ ] x", "## Later {swimlane}", "- [ ] y"))
    boards.size.should eq 1
    names(boards.first).should eq ["Todo"]
  end

  it "reads a list board with an empty list and no pairs as no columns and no cards" do
    board = only_board(body("## R {board:}", "- [ ] x"))
    board.headings?.should be_false
    board.columns.should be_empty
  end

  it "says where each lane's heading is and where its lines end" do
    board = only_board(LANES)
    board.columns.map { |c| {c.line, c.last} }.should eq [{2, 5}, {6, 11}, {12, 14}]
  end
end

describe "BurlMd.move_to_lane" do
  it "moves a card's lines into another lane, just above the card it was dropped over" do
    board = only_board(LANES)
    shift = BurlMd.move_to_lane(LANES, board, card(board, "record the goldens"), lane(board, "Done"),
      card(board, "fork guidance read-only")).not_nil!
    after = BurlMd.shift(LANES, shift)
    texts(only_board(after), "Done").should eq ["record the goldens", "fork guidance read-only", "audit-drains"]
    after.split('\n')[10..12].should eq ["", "### Done {swimlane}", "- [ ] record the goldens"]
  end

  it "moves a card and its subtasks to the end of another lane, after its last card" do
    board = only_board(LANES)
    shift = BurlMd.move_to_lane(LANES, board, card(board, "boards: draw the lanes"), lane(board, "Todo"), nil).not_nil!
    shift.should eq BurlMd::Shift.new(7, 3, 5)
    after = BurlMd.shift(LANES, shift)
    after.split('\n')[2..7].should eq ["### Todo {swimlane}", "- [ ] cut the v1.69 notes",
                                       "- [ ] tables: burl-md reads rows", "- [ ] boards: draw the lanes",
                                       "  - [x] column headers", "  - [ ] cards"]
    card(only_board(after), "boards: draw the lanes").subtasks.should eq 2
  end

  it "moves a card into an empty lane, after the lane's heading" do
    text = body("## R {board}", "### Todo {swimlane}", "- [ ] x", "- [ ] y", "", "### Done {swimlane}", "", "## Next")
    board = only_board(text)
    after = BurlMd.shift(text, BurlMd.move_to_lane(text, board, card(board, "x"), lane(board, "Done"), nil).not_nil!)
    after.should eq body("## R {board}", "### Todo {swimlane}", "- [ ] y", "", "### Done {swimlane}", "- [ ] x", "",
      "## Next")
  end

  it "reorders a card within its lane" do
    board = only_board(LANES)
    shift = BurlMd.move_to_lane(LANES, board, card(board, "record the goldens"), lane(board, "Doing"),
      card(board, "boards: draw the lanes")).not_nil!
    texts(only_board(BurlMd.shift(LANES, shift)), "Doing").should eq ["record the goldens", "boards: draw the lanes"]
  end

  it "puts a card dropped above a card under a prose heading just above that card (1119 item 1, A)" do
    board = only_board(PROSE)
    shift = BurlMd.move_to_lane(PROSE, board, card(board, "record the goldens"), lane(board, "Doing"),
      card(board, "measure the drain")).not_nil!
    BurlMd.shift(PROSE, shift).split('\n')[9..14].should eq ["", "### Notes", "", "Ask Paul about the sync story.", "",
                                                             "- [ ] record the goldens"]
  end

  it "puts a card dropped at a lane's end after its last card, under a prose heading" do
    board = only_board(PROSE)
    shift = BurlMd.move_to_lane(PROSE, board, card(board, "cut the notes"), lane(board, "Doing"), nil).not_nil!
    after = BurlMd.shift(PROSE, shift)
    after.split('\n').last.should eq "- [ ] cut the notes"
    texts(only_board(after), "Doing").should eq ["draw the lanes", "measure the drain", "cut the notes"]
  end

  it "puts a card dropped at a lane's end after its last card, above the lane's prose" do
    text = body("## R {board}", "### A {swimlane}", "- [ ] a", "", "Some prose.", "", "### B {swimlane}", "- [ ] b")
    board = only_board(text)
    after = BurlMd.shift(text, BurlMd.move_to_lane(text, board, card(board, "b"), lane(board, "A"), nil).not_nil!)
    after.should eq body("## R {board}", "### A {swimlane}", "- [ ] a", "- [ ] b", "", "Some prose.", "", "### B {swimlane}")
  end

  it "is nil when the card is already there" do
    board = only_board(LANES)
    BurlMd.move_to_lane(LANES, board, card(board, "record the goldens"), lane(board, "Doing"), nil).should be_nil
    BurlMd.move_to_lane(LANES, board, card(board, "cut the v1.69 notes"), lane(board, "Todo"),
      card(board, "tables: burl-md reads rows")).should be_nil
  end

  it "finds a lane by name as a column name is matched, and refuses a name two lanes share" do
    board = only_board(LANES)
    BurlMd.lane_named(board, "done").line.should eq 12
    expect_raises(BurlMd::Error, /no lane named "Blocked"/) { BurlMd.lane_named(board, "Blocked") }
    twice = only_board(body("# B {board}", "## To do {swimlane}", "- [ ] t1", "## Doing {swimlane}", "## to-do {swimlane}"))
    expect_raises(BurlMd::Error, /2 lanes on this board are named "To do"/) { BurlMd.lane_named(twice, "TO DO") }
  end

  it "refuses a lane the board does not have, a card above from another lane, and a changed line" do
    board = only_board(LANES)
    elsewhere = BurlMd::Column.new("Blocked", [] of BurlMd::Card, 40, "### Blocked {swimlane}", 3, 40)
    expect_raises(BurlMd::Error, /not on this board/) do
      BurlMd.move_to_lane(LANES, board, card(board, "cut the v1.69 notes"), elsewhere, nil)
    end
    expect_raises(BurlMd::Error, /lane it goes to/) do
      BurlMd.move_to_lane(LANES, board, card(board, "cut the v1.69 notes"), lane(board, "Done"), card(board, "record the goldens"))
    end
    expect_raises(BurlMd::Stale) do
      BurlMd.move_to_lane(LANES.sub("cut the v1.69", "cut the v1.70"), board, card(board, "cut the v1.69 notes"),
        lane(board, "Done"), nil)
    end
  end

  it "drops into the lane it was given when two lanes share a name (burl-support's H1)" do
    text = body("# B {board}", "## Todo {swimlane}", "- [ ] t1", "## Doing {swimlane}", "- [ ] d1", "## Todo {swimlane}", "- [ ] t2")
    board = only_board(text)
    second = board.columns[2]
    after = only_board(BurlMd.shift(text, BurlMd.move_to_lane(text, board, card(board, "d1"), second, nil).not_nil!))
    after.columns.map(&.cards.map(&.text)).should eq [["t1"], [] of String, ["t2", "d1"]]
    above = BurlMd.move_to_lane(text, board, card(board, "d1"), second, card(board, "t2")).not_nil!
    only_board(BurlMd.shift(text, above)).columns[2].cards.map(&.text).should eq ["d1", "t2"]
  end

  it "refuses a move that would turn prose left behind into a heading (burl-support's H2)" do
    # A paragraph, the card, then a rule: with the card gone, the rule
    # would underline the paragraph as a heading.
    text = body("# B {board}", "## A {swimlane}", "Some prose", "- [ ] card", "---", "more", "## C {swimlane}", "- [ ] c")
    board = only_board(text)
    expect_raises(BurlMd::Error, /moving it would change how the text around it reads, so nothing was moved/) do
      BurlMd.move_to_lane(text, board, card(board, "card"), lane(board, "C"), nil)
    end
    text = body("# B {board}", "## A {swimlane}", "- [ ] a", "## C {swimlane}", "Intro", "- [ ] c", "---")
    board = only_board(text)
    expect_raises(BurlMd::Error, /moving it would change how the text around it reads, so nothing was moved/) do
      BurlMd.move_to_lane(text, board, card(board, "c"), lane(board, "A"), nil)
    end
  end

  it "refuses a move that would join two blocks into one, or split one (burl-support's LB1)" do
    text = body("# B {board}", "## A {swimlane}", "> quote one", "- [ ] c", "> quote two", "## C {swimlane}", "- [ ] d")
    board = only_board(text)
    expect_raises(BurlMd::Error, /change how the text around it reads/) do
      BurlMd.move_to_lane(text, board, card(board, "c"), lane(board, "C"), nil)
    end
    text = body("# B {board}", "## A {swimlane}", "1. one", "- [ ] c", "2. two", "## C {swimlane}", "- [ ] d")
    board = only_board(text)
    expect_raises(BurlMd::Error, /change how the text around it reads/) do
      BurlMd.move_to_lane(text, board, card(board, "c"), lane(board, "C"), nil)
    end
  end

  it "lets a card written with another list marker split the list it is dropped into (burl-support's LB3)" do
    # burl-coordinator, 2026-11-01: a split is allowed when the moved
    # card's own lines are all that come between the two lines it splits;
    # a join is still refused.
    [{"- [ ] a", "- [ ] b", "* [ ] x"}, {"1. [ ] a", "2. [ ] b", "- [ ] x"}].each do |(a, b, x)|
      text = body("# B {board}", "## A {swimlane}", a, b, "## C {swimlane}", x)
      board = only_board(text)
      shift = BurlMd.move_to_lane(text, board, card(board, "x"), lane(board, "A"), card(board, "b")).not_nil!
      after = BurlMd.shift(text, shift)
      after.should eq body("# B {board}", "## A {swimlane}", a, x, b, "## C {swimlane}")
      only_board(after).columns[0].cards.map(&.text).should eq ["a", "x", "b"]
    end
  end

  it "refuses a card from another board" do
    text = body("## A {board}", "### X {swimlane}", "- [ ] a", "## B {board}", "### Y {swimlane}", "- [ ] b")
    a, b = BurlMd.boards(text)
    expect_raises(BurlMd::Error, /no lane of this board/) do
      BurlMd.move_to_lane(text, a, b.columns[0].cards[0], a.columns[0], nil)
    end
  end

  it "refuses a list board, whose cards move by their col: pair" do
    text = body("## B {board: A, B}", "- [ ] x col:A")
    board = only_board(text)
    expect_raises(BurlMd::Error, /col: pair/) { BurlMd.move_to_lane(text, board, board.columns[0].cards[0], lane(board, "B"), nil) }
  end

  it "refuses a move whose lines would not read back where they were put" do
    # Lane B ends in a fence nothing closes, so a card put after it is
    # code, not a card.
    text = body("## R {board}", "### A {swimlane}", "- [ ] x", "### B {swimlane}", "```", "code")
    board = only_board(text)
    expect_raises(BurlMd::Error, /read back/) { BurlMd.move_to_lane(text, board, card(board, "x"), lane(board, "B"), nil) }
  end
end

describe "BurlMd.move_lane" do
  it "moves a lane's heading and every line up to the next lane as one block (frame headings-column-drag)" do
    board = only_board(LANES)
    shift = BurlMd.move_lane(LANES, board, lane(board, "Doing"), lane(board, "Todo")).not_nil!
    shift.should eq BurlMd::Shift.new(6, 6, 2)
    after = BurlMd.shift(LANES, shift)
    names(only_board(after)).should eq ["Doing", "Todo", "Done"]
    after.split('\n')[2..8].should eq ["### Doing {swimlane}", "- [ ] boards: draw the lanes", "  - [x] column headers",
                                       "  - [ ] cards", "- [ ] record the goldens", "", "### Todo {swimlane}"]
  end

  it "moves the last lane, without the section's trailing blank lines, before the first" do
    board = only_board(LANES)
    after = BurlMd.shift(LANES, BurlMd.move_lane(LANES, board, lane(board, "Done"), lane(board, "Todo")).not_nil!)
    names(only_board(after)).should eq ["Done", "Todo", "Doing"]
    after.split('\n')[15..].should eq ["", "## After the board", "", "- [ ] not a card"]
  end

  it "moves a lane to the end, and takes its prose sub-headings with it" do
    board = only_board(PROSE)
    after = BurlMd.shift(PROSE, BurlMd.move_lane(PROSE, board, lane(board, "Doing"), lane(board, "Todo")).not_nil!)
    names(only_board(after)).should eq ["Doing", "Todo"]
    texts(only_board(after), "Doing").should eq ["draw the lanes", "measure the drain"]
    board = only_board(LANES)
    after = BurlMd.shift(LANES, BurlMd.move_lane(LANES, board, lane(board, "Todo"), nil).not_nil!)
    names(only_board(after)).should eq ["Doing", "Done", "Todo"]
  end

  it "is nil when the lanes are already in that order" do
    board = only_board(LANES)
    BurlMd.move_lane(LANES, board, lane(board, "Doing"), lane(board, "Done")).should be_nil
    BurlMd.move_lane(LANES, board, lane(board, "Done"), nil).should be_nil
    BurlMd.move_lane(LANES, board, lane(board, "Doing"), lane(board, "Doing")).should be_nil
  end

  it "says why an underlined lane cannot have a lane put right above it (burl-support's L1)" do
    text = body("Todo {swimlane}", "---", "- [ ] t", "", "Done {swimlane}", "---", "- [ ] d").sub("Todo", "# B {board}\n\nTodo")
    board = only_board(text)
    expect_raises(BurlMd::Error, /"Todo \{swimlane\}" is a heading underlined with --- or ===/) do
      BurlMd.move_lane(text, board, lane(board, "Done"), lane(board, "Todo"))
    end
  end

  it "refuses a lane move that would not read back" do
    # Lane B ends in a fence nothing closes: moved above A, it would take
    # A into its code.
    text = body("## R {board}", "### A {swimlane}", "- [ ] a", "### B {swimlane}", "```", "code")
    board = only_board(text)
    expect_raises(BurlMd::Error, /change how the text around it reads/) { BurlMd.move_lane(text, board, lane(board, "B"), lane(board, "A")) }
  end

  it "refuses a list board and a changed heading" do
    text = body("## B {board: A, B}", "- [ ] x col:A")
    board = only_board(text)
    expect_raises(BurlMd::Error, /heading's list/) { BurlMd.move_lane(text, board, board.columns[1], board.columns[0]) }
    board = only_board(LANES)
    expect_raises(BurlMd::Stale) do
      BurlMd.move_lane(LANES.sub("### Doing {swimlane}", "### Doing! {swimlane}"), board, lane(board, "Doing"), nil)
    end
  end
end

describe "BurlMd.new_lane" do
  it "writes a {swimlane} heading after the last lane and moves the card under it (frame headings-new-column)" do
    board = only_board(LANES)
    made = BurlMd.new_lane(LANES, board, card(board, "record the goldens"), "Blocked")
    made.heading.should eq "### Blocked {swimlane}"
    after = BurlMd.apply(LANES, made)
    after.split('\n')[10..14].should eq ["", "### Done {swimlane}", "- [x] fork guidance read-only", "- [x] audit-drains",
                                         "### Blocked {swimlane}"]
    names(only_board(after)).should eq ["Todo", "Doing", "Done", "Blocked"]
    texts(only_board(after), "Blocked").should eq ["record the goldens"]
  end

  it "gives the heading the last lane's level" do
    # The lanes sit two levels under the board, so the board's level
    # plus one would be wrong.
    text = body("# R {board}", "### Todo {swimlane}", "- [ ] x")
    board = only_board(text)
    BurlMd.new_lane(text, board, card(board, "x"), "Later").heading.should eq "### Later {swimlane}"
  end

  it "refuses an empty name, a name a lane already has, and a list board" do
    board = only_board(LANES)
    expect_raises(BurlMd::Error, /needs a name/) { BurlMd.new_lane(LANES, board, card(board, "audit-drains"), "  ") }
    expect_raises(BurlMd::Error, /already a lane named "Doing"/) do
      BurlMd.new_lane(LANES, board, card(board, "audit-drains"), "doing")
    end
    text = body("## B {board: A}", "- [ ] x col:A")
    list = only_board(text)
    expect_raises(BurlMd::Error, /col: pair/) { BurlMd.new_lane(text, list, list.columns[0].cards[0], "B") }
  end

  it "ends the heading as the last lane's heading ends, CRLF and all" do
    text = "## R {board}\r\n### Todo {swimlane}\r\n- [ ] x\r\n- [ ] y\r\n"
    board = only_board(text)
    made = BurlMd.new_lane(text, board, card(board, "x"), "Later")
    made.heading.should eq "### Later {swimlane}\r"
    names(only_board(BurlMd.apply(text, made))).should eq ["Todo", "Later"]
  end

  it "refuses a name that would not read back as that lane" do
    # Emphasis is markup: the heading would read as the lane "Later".
    board = only_board(LANES)
    expect_raises(BurlMd::Error, /would not read back/) do
      BurlMd.new_lane(LANES, board, card(board, "audit-drains"), "*Later*")
    end
  end
end

describe "the col: form's moves on a headings board" do
  it "refuses each, writing no col: pair (the forms do not mix)" do
    board = only_board(LANES)
    one = card(board, "cut the v1.69 notes")
    other = card(board, "tables: burl-md reads rows")
    expect_raises(BurlMd::Error, /swimlane/) { BurlMd.move(LANES, board, one, "Done") }
    expect_raises(BurlMd::Error, /swimlane/) { BurlMd.place(LANES, board, one, "Done", nil) }
    expect_raises(BurlMd::Error, /swimlane/) { BurlMd.reorder(LANES, board, other, one) }
    expect_raises(BurlMd::Error, /swimlane/) { BurlMd.order_columns(LANES, board, ["Done", "Todo", "Doing"]) }
  end
end

# Plan 1009 BOARDTEXT item 4 (burl-support, 2026-11-01): a card that spaced a
# loose list takes one of its blank lines with it, so the cards left behind
# are one blank apart and not two.
describe "BurlMd.move_to_lane on a loose list" do
  loose = body(
    "## R {board}",        # 0
    "",                    # 1
    "### Todo {swimlane}", # 2
    "- [ ] a",             # 3
    "",                    # 4
    "- [ ] c",             # 5
    "",                    # 6
    "- [ ] d",             # 7
    "",                    # 8
    "### Done {swimlane}", # 9
    "- [ ] z",             # 10
    "",                    # 11
    "## After"  )          # 12

  it "leaves one blank line between the cards left behind, and the card above one it is dropped over" do
    board = only_board(loose)
    shift = BurlMd.move_to_lane(loose, board, card(board, "c"), lane(board, "Done"), card(board, "z")).not_nil!
    after = BurlMd.shift(loose, shift)
    after.split('\n')[2..9].should eq ["### Todo {swimlane}", "- [ ] a", "", "- [ ] d", "", "### Done {swimlane}",
                                       "- [ ] c", ""]
    after.should_not contain("\n\n\n")
    after.split('\n').each_cons(2) { |two| (two[0].empty? && two[1].empty?).should be_false }
    texts(only_board(after), "Todo").should eq ["a", "d"]
    texts(only_board(after), "Done").should eq ["c", "z"]
  end

  it "leaves one blank line behind when the card is dropped last in a lane" do
    board = only_board(loose)
    shift = BurlMd.move_to_lane(loose, board, card(board, "c"), lane(board, "Done"), nil).not_nil!
    after = BurlMd.shift(loose, shift)
    after.split('\n').each_cons(2) { |two| (two[0].empty? && two[1].empty?).should be_false }
    texts(only_board(after), "Todo").should eq ["a", "d"]
    texts(only_board(after), "Done").should eq ["z", "c"]
  end

  it "leaves one blank line when the last card of a loose list is taken out" do
    board = only_board(loose)
    shift = BurlMd.move_to_lane(loose, board, card(board, "d"), lane(board, "Done"), nil).not_nil!
    after = BurlMd.shift(loose, shift)
    after.split('\n').each_cons(2) { |two| (two[0].empty? && two[1].empty?).should be_false }
    texts(only_board(after), "Todo").should eq ["a", "c"]
  end

  it "moves a card with no blank on one side alone, as it always did (the control)" do
    tight = body("## R {board}", "### Todo {swimlane}", "- [ ] a", "- [ ] c", "", "- [ ] d", "", "### Done {swimlane}",
      "- [ ] z")
    board = only_board(tight)
    shift = BurlMd.move_to_lane(tight, board, card(board, "c"), lane(board, "Done"), nil).not_nil!
    shift.count.should eq 1
  end
end
