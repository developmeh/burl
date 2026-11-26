require "./spec_helper"

# Plan 1009's BOARD-MODEL: a kanban board in a note's text, read as
# columns of cards, and the edit that moving a card makes. Paul ruled
# both halves of the grammar on 2026-10-31 (review 1010): a `{board}`
# suffix on a heading makes the section under it a board (item 2), and a
# card carries its column as a `col:` pair on its own line (item 1).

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

private RELEASE = body(
  "Prose first.",
  "",
  "## Release v1.69 {board: Todo, Doing, Done}",
  "",
  "- [ ] cut the v1.69 notes col:Todo",
  "- [ ] tables: burl-md reads rows col:Todo",
  "- [ ] boards: draw the lanes col:Doing",
  "  - [x] column headers",
  "  - [ ] cards",
  "- [ ] record the goldens col:Doing",
  "- [x] fork guidance read-only col:Done",
  "",
  "## After the board",
  "",
  "- [ ] not a card col:Todo")

describe "BurlMd.boards" do
  it "reads a heading marked {board: ...} as a board with those columns, in order" do
    board = only_board(RELEASE)
    board.line.should eq 2
    board.title.should eq "Release v1.69"
    names(board).should eq ["Todo", "Doing", "Done"]
  end

  it "puts each card in the column its col: pair names, in line order" do
    board = only_board(RELEASE)
    texts(board, "Todo").should eq ["cut the v1.69 notes", "tables: burl-md reads rows"]
    texts(board, "Doing").should eq ["boards: draw the lanes", "record the goldens"]
    texts(board, "Done").should eq ["fork guidance read-only"]
  end

  it "keeps each card's line, its line as written, and whether it is ticked" do
    card = only_board(RELEASE).columns[2].cards.first
    card.line.should eq 10
    card.raw.should eq "- [x] fork guidance read-only col:Done"
    card.checked?.should be_true
  end

  it "counts subtasks at every depth under a card" do
    board = only_board(body("## B {board: A}", "- [ ] card col:A", "  - [ ] one", "    - [x] deeper", "  - [x] two"))
    card = board.columns.first.cards.first
    card.subtasks.should eq 3
    card.subtasks_done.should eq 2
  end

  it "counts a card's nested checkboxes as its subtasks, not as cards" do
    card = only_board(RELEASE).columns[1].cards.first
    card.subtasks.should eq 2
    card.subtasks_done.should eq 1
    only_board(RELEASE).columns.sum(&.cards.size).should eq 5
  end

  it "ends the board at the next heading of the same or a higher level" do
    texts(only_board(RELEASE), "Todo").should_not contain "not a card"
  end

  it "takes a lower-level heading's cards into the board" do
    board = only_board(body("## B {board: A}", "", "### Part", "", "- [ ] one col:A"))
    texts(board, "A").should eq ["one"]
  end

  it "ends the board at another board heading, whatever its level" do
    boards = BurlMd.boards(body("## One {board: A}", "- [ ] x col:A", "### Two {board: A}", "- [ ] y col:A"))
    boards.map { |b| texts(b, "A") }.should eq [["x"], ["y"]]
  end

  it "passes over plain bullets and prose in the section" do
    board = only_board(body("## B {board: A}", "", "Some words.", "", "- a bullet", "- [ ] card col:A"))
    texts(board, "A").should eq ["card"]
  end

  it "matches a col: pair to its column whatever its case, and a space in a name as a hyphen" do
    board = only_board(body("## B {board: To do, In review}", "- [ ] one col:to-do", "- [ ] two col:In-Review"))
    texts(board, "To do").should eq ["one"]
    texts(board, "In review").should eq ["two"]
  end

  it "adds a column for a col: value the marker does not name, after the named ones" do
    board = only_board(body("## B {board: Todo}", "- [ ] one col:Blocked", "- [ ] two col:Todo"))
    names(board).should eq ["Todo", "Blocked"]
    texts(board, "Blocked").should eq ["one"]
  end

  it "reads an empty list, {board:}, as columns in the order cards first name them" do
    # A bare {board} is the headings form (boards_headings_spec.cr); an
    # empty list is still the col: form.
    board = only_board(body("## B {board:}", "- [ ] one col:Doing", "- [ ] two col:Todo", "- [ ] three col:Doing"))
    names(board).should eq ["Doing", "Todo"]
  end

  it "puts a card with no col: pair in the first column" do
    board = only_board(body("## B {board: Todo, Done}", "- [ ] loose"))
    texts(board, "Todo").should eq ["loose"]
    board.columns.first.cards.first.placed?.should be_false
  end

  it "has no columns and no cards for {board:} whose cards name none" do
    # Their checkboxes are a checklist, as on a headings board with no
    # lane (Paul, REVIEW 1117 item 1); there is no unplaced card.
    board = only_board(body("## B {board:}", "- [ ] loose"))
    board.columns.should be_empty
  end

  it "reads the first col: pair when a card has two, and keeps the second in its text" do
    # Only the pair that places the card is cut; a second one is the
    # card's own words as far as the board can tell.
    texts(only_board(body("## B {board: A, B}", "- [ ] x col:B col:A")), "B").should eq ["x col:A"]
  end

  it "cuts burl's todo.txt stamp and the col: pair from a card's text" do
    board = only_board(body("## B {board: Done}", "- [x] 2026-10-31 2026-10-30 shipped it col:Done"))
    texts(board, "Done").should eq ["shipped it"]
  end

  it "does not read a heading whose marker is escaped, in code, or not at the end" do
    BurlMd.boards(body(%q(## B \{board\}), "- [ ] x")).should be_empty
    BurlMd.boards(body("## B `{board}`", "- [ ] x")).should be_empty
    BurlMd.boards(body("## {board} B", "- [ ] x")).should be_empty
    BurlMd.boards(body("## B {Board}", "- [ ] x")).should be_empty
  end

  it "does not read a heading whose marker has only its opening brace escaped" do
    # cmark reads `\{board}` as the text `{board}`; the raw line is what
    # says the person escaped it.
    BurlMd.boards(body(%q(## B \{board}), "- [ ] x")).should be_empty
  end

  it "does not read a board heading inside a block quote or a list item" do
    BurlMd.boards(body("> ## B {board: A}", "> - [ ] x col:A")).should be_empty
    BurlMd.boards(body("- ## B {board: A}")).should be_empty
  end

  it "finds the right lines under a lone carriage return above the board" do
    board = only_board(body("old\rmac", "## B {board: A}", "- [ ] x col:A"))
    board.line.should eq 1
    board.columns.first.cards.first.raw.should eq "- [ ] x col:A"
  end

  it "leaves out a card that shares its line with another through a lone carriage return" do
    board = only_board(body("## B {board: A}", "- [ ] x col:A\r- [ ] y col:A", "- [ ] z col:A"))
    texts(board, "A").should eq ["z"]
  end

  it "does not read col: inside a code span, a link or a wiki link as the card's column" do
    # burl-support's B2 (2026-10-31): only plain text places a card.
    board = only_board(body("## B {board: A, B}",
      "- [ ] see `the col:x flag`", "- [ ] [go col:B](https://example.com)", "- [ ] about [[Note col:B]]",
      "- [ ] see `the col:x flag` col:B"))
    texts(board, "A").should eq ["see `the col:x flag`", "[go col:B](https://example.com)", "about [[Note col:B]]"]
    texts(board, "B").should eq ["see `the col:x flag`"]
  end

  it "reads a col: pair in emphasis as plain text" do
    texts(only_board(body("## B {board: A, B}", "- [ ] x *col:B*")), "B").size.should eq 1
  end

  it "reads the pair on a card's first line only" do
    # burl-support's L3: a pair on a continuation line is the card's
    # words, not its column; a move adds one to the first line.
    board = only_board(body("## B {board: A, B}", "- [ ] text", "  col:B"))
    texts(board, "A").should eq ["text"]
  end

  it "does not take a pair from the card's next line, even where its columns land on the first line's text" do
    # cmark places a paragraph's continuation text at the paragraph's
    # own start column (7 here), whatever its indent: measured
    # 2026-10-31 with 2, 3 and 10 spaces. Read against the first line,
    # the next line's 16 characters cover the code span's ` col:B`, so
    # only the first-line test keeps that from placing the card.
    board = only_board(body("## B {board: A, B}", "- [ ] y `a col:B`", "  zzzzzzzzzz col:C"))
    texts(board, "A").should eq ["y `a col:B`"]
  end

  it "keeps one column for declared names that match as one" do
    # burl-support's L2: `Re-test` and `Re test` are one key, so a second
    # column could never hold a card.
    names(only_board(body("## B {board: Re-test, Re test, Done}", "- [ ] x col:re-test"))).should eq ["Re-test", "Done"]
  end

  it "reads every board in the body, in order" do
    BurlMd.boards(body("# One {board: A}", "- [ ] x col:A", "# Two {board: B}", "- [ ] y col:B")).map(&.title)
      .should eq ["One", "Two"]
  end
end

describe "BurlMd.move" do
  it "rewrites the card's col: pair and nothing else on its line" do
    board = only_board(RELEASE)
    card = board.columns[1].cards[1]
    BurlMd.move(RELEASE, board, card, "Done").should eq [
      BurlMd::Edit.new(9, "- [ ] record the goldens col:Doing", "- [ ] record the goldens col:Done"),
    ]
  end

  it "writes the column's name with its spaces as hyphens" do
    text = body("## B {board: To do, In review}", "- [ ] one col:to-do")
    board = only_board(text)
    BurlMd.move(text, board, board.columns[0].cards[0], "In review").first.after.should eq "- [ ] one col:In-review"
  end

  it "takes the column by name whatever its case" do
    board = only_board(RELEASE)
    BurlMd.move(RELEASE, board, board.columns[0].cards[0], "doing").first.after.should eq "- [ ] cut the v1.69 notes col:Doing"
  end

  it "adds a col: pair to a card that has none" do
    text = body("## B {board: Todo, Done}", "- [ ] loose")
    board = only_board(text)
    BurlMd.move(text, board, board.columns[0].cards[0], "Done").first.after.should eq "- [ ] loose col:Done"
  end

  it "keeps a carriage return at the end of the line" do
    text = "## B {board: A, B}\r\n- [ ] x col:A\r\n- [ ] y\r\n"
    board = only_board(text)
    BurlMd.move(text, board, board.columns[0].cards[0], "B").first.after.should eq "- [ ] x col:B\r"
    BurlMd.move(text, board, board.columns[0].cards[1], "B").first.after.should eq "- [ ] y col:B\r"
  end

  it "rewrites only the first col: pair of a card that has two" do
    text = body("## B {board: A, B, C}", "- [ ] x col:B col:A")
    board = only_board(text)
    BurlMd.move(text, board, board.columns[1].cards[0], "C").first.after.should eq "- [ ] x col:C col:A"
  end

  it "makes no edit when the card is already in that column" do
    board = only_board(RELEASE)
    BurlMd.move(RELEASE, board, board.columns[0].cards[0], "Todo").should be_empty
  end

  it "makes a column by moving a card to a name the board does not have yet" do
    # burl-support's B1 (2026-10-31): a column exists because a card
    # names it, so moving a card there is how a person makes one.
    board = only_board(RELEASE)
    edit = BurlMd.move(RELEASE, board, board.columns[0].cards[0], "On hold")
    edit.first.after.should eq "- [ ] cut the v1.69 notes col:On-hold"
    names(only_board(BurlMd.apply(RELEASE, edit))).should eq ["Todo", "Doing", "Done", "On-hold"]
  end

  it "writes a pair when a card with none is moved to the first column it already sits in" do
    # It sat there by default; the move says so on the line.
    text = body("## B {board: Todo, Done}", "- [ ] loose")
    board = only_board(text)
    edit = BurlMd.move(text, board, board.columns[0].cards[0], "Todo")
    edit.first.after.should eq "- [ ] loose col:Todo"
    only_board(BurlMd.apply(text, edit)).columns[0].cards[0].placed?.should be_true
  end

  it "does not read a col: pair in a nested card as its parent's" do
    board = only_board(body("## B {board: A, B}", "- [ ] parent", "  - [ ] child col:B"))
    texts(board, "A").should eq ["parent"]
  end

  it "rewrites the right range when a tab sits before the checkbox or before the pair" do
    # burl-support's question (2026-10-31): cmark expands tabs to column
    # stops for block structure, so a source position counted visually
    # would shift a move's range. Measured here, on the first line.
    text = body("## B {board: A, B}", "-\t[ ] x col:A", "- [ ] y\tcol:A")
    board = only_board(text)
    texts(board, "A").should eq ["x", "y"]
    BurlMd.move(text, board, board.columns[0].cards[0], "B").first.after.should eq "-\t[ ] x col:B"
    BurlMd.move(text, board, board.columns[0].cards[1], "B").first.after.should eq "- [ ] y\tcol:B"
  end

  it "rewrites the right range on a line with characters wider than a byte" do
    text = body("## B {board: A, B}", "- [ ] café über col:A")
    board = only_board(text)
    texts(board, "A").should eq ["café über"]
    BurlMd.move(text, board, board.columns[0].cards[0], "B").first.after.should eq "- [ ] café über col:B"
  end

  it "refuses an empty column name" do
    board = only_board(RELEASE)
    expect_raises(BurlMd::Error, /a column needs a name/) do
      BurlMd.move(RELEASE, board, board.columns[0].cards[0], "  ")
    end
  end

  it "moves a card whose code span holds col:, adding a pair and leaving the code alone" do
    text = body("## B {board: A, B}", "- [ ] see `the col:x flag`")
    board = only_board(text)
    BurlMd.move(text, board, board.columns[0].cards[0], "B").first.after.should eq "- [ ] see `the col:x flag` col:B"
  end

  # burl-support's M1 (2026-10-31): a pair is plain text, so a name that
  # markdown reads as markup, or a URL that GFM turns into a link, was
  # written but did not read back as a pair. The card was left unplaced,
  # or in another column, with the name in its text.
  it "refuses a column name that would not read back as a col: pair" do
    board = only_board(RELEASE)
    card = board.columns[0].cards[0]
    ["[[Inbox]]", "`code`", "*urgent*", "<b>", "http://x.y"].each do |name|
      expect_raises(BurlMd::Error, /cannot be written as a col: pair/) do
        BurlMd.move(RELEASE, board, card, name)
      end
    end
  end

  # burl-support's M2 (2026-10-31): a pair added at the end of a first
  # line that opens a code span closed on the next line landed inside
  # the code, where it is not a pair.
  it "refuses to add a pair inside a code span the card's next line closes" do
    text = body("## B {board: Todo, Doing}", "- [ ] task `open", "  code` more")
    board = only_board(text)
    expect_raises(BurlMd::Error, /its first line opens a code span/) do
      BurlMd.move(text, board, board.columns[0].cards[0], "Doing")
    end
  end

  it "refuses that pair even into the first column, where the card already sits unplaced" do
    # Read back, the card is in Todo either way; only its being placed
    # tells the pair from the default.
    text = body("## B {board: Todo, Doing}", "- [ ] task `open", "  code` more")
    board = only_board(text)
    expect_raises(BurlMd::Error, /its first line opens a code span/) do
      BurlMd.move(text, board, board.columns[0].cards[0], "Todo")
    end
  end

  it "moves a card on the second board of a note" do
    text = body("## One {board: A, B}", "- [ ] first col:A", "## Two {board: A, B}", "- [ ] second col:A")
    second = BurlMd.boards(text)[1]
    edit = BurlMd.move(text, second, second.columns[0].cards[0], "B")
    edit.first.after.should eq "- [ ] second col:B"
  end

  it "refuses a body that has changed under the card" do
    board = only_board(RELEASE)
    changed = RELEASE.sub("record the goldens", "record all the goldens")
    expect_raises(BurlMd::Stale) { BurlMd.move(changed, board, board.columns[1].cards[1], "Done") }
  end

  it "leaves the card's text, tick and subtasks where they were" do
    board = only_board(RELEASE)
    after = BurlMd.apply(RELEASE, BurlMd.move(RELEASE, board, board.columns[1].cards[0], "Done"))
    moved = only_board(after).columns[2].cards.find { |c| c.text == "boards: draw the lanes" }.not_nil!
    moved.subtasks.should eq 2
    moved.line.should eq 6
  end
end

# Frame BD1 (Paul, 2026-11-01, review 1079 item 4): "As drawn: the card
# and its subtasks move, its col: pair untouched".
describe "BurlMd.reorder" do
  it "moves a card above another in its column, with its subtasks, rewriting no line" do
    board = only_board(RELEASE)
    doing = board.columns[1]
    shift = BurlMd.reorder(RELEASE, board, doing.cards[1], doing.cards[0]).not_nil!
    shift.should eq BurlMd::Shift.new(9, 1, 6)
    after = BurlMd.shift(RELEASE, shift)
    texts(only_board(after), "Doing").should eq ["record the goldens", "boards: draw the lanes"]
    after.split('\n').sort.should eq RELEASE.split('\n').sort
  end

  it "moves a card's subtask lines with it" do
    board = only_board(RELEASE)
    doing = board.columns[1]
    doing.cards[0].last.should eq 8
    after = BurlMd.shift(RELEASE, BurlMd.reorder(RELEASE, board, doing.cards[0], nil).not_nil!)
    after.split('\n')[6..9].should eq [
      "- [ ] record the goldens col:Doing",
      "- [ ] boards: draw the lanes col:Doing",
      "  - [x] column headers",
      "  - [ ] cards",
    ]
    only_board(after).columns[1].cards[1].subtasks.should eq 2
  end

  it "puts a card last in its column when dropped below the last card" do
    board = only_board(RELEASE)
    todo = board.columns[0]
    after = BurlMd.shift(RELEASE, BurlMd.reorder(RELEASE, board, todo.cards[0], nil).not_nil!)
    texts(only_board(after), "Todo").should eq ["tables: burl-md reads rows", "cut the v1.69 notes"]
    texts(only_board(after), "Doing").should eq texts(board, "Doing")
  end

  it "makes no move when the column already has that order" do
    board = only_board(RELEASE)
    todo = board.columns[0]
    BurlMd.reorder(RELEASE, board, todo.cards[0], todo.cards[1]).should be_nil
    BurlMd.reorder(RELEASE, board, todo.cards[1], nil).should be_nil
    BurlMd.reorder(RELEASE, board, todo.cards[0], todo.cards[0]).should be_nil
  end

  it "orders by the column, where another column's cards sit between in the text" do
    text = body("## B {board: A, B}", "- [ ] one col:A", "- [ ] other col:B", "- [ ] two col:A")
    board = only_board(text)
    a = board.columns[0]
    after = BurlMd.shift(text, BurlMd.reorder(text, board, a.cards[1], a.cards[0]).not_nil!)
    after.should eq body("## B {board: A, B}", "- [ ] two col:A", "- [ ] one col:A", "- [ ] other col:B")
    BurlMd.reorder(text, board, a.cards[0], nil).should eq BurlMd::Shift.new(1, 1, 3)
  end

  it "reorders a card with no col: pair in the first column and leaves it without one" do
    text = body("## B {board: A}", "- [ ] one col:A", "- [ ] loose")
    board = only_board(text)
    after = BurlMd.shift(text, BurlMd.reorder(text, board, board.columns[0].cards[1], board.columns[0].cards[0]).not_nil!)
    after.should eq body("## B {board: A}", "- [ ] loose", "- [ ] one col:A")
  end

  it "keeps a blank line after a card's subtasks where it was" do
    text = body("## B {board: A}", "", "- [ ] one col:A", "  - [ ] sub", "", "- [ ] two col:A", "")
    board = only_board(text)
    board.columns[0].cards[0].last.should eq 3
    after = BurlMd.shift(text, BurlMd.reorder(text, board, board.columns[0].cards[1], board.columns[0].cards[0]).not_nil!)
    after.should eq body("## B {board: A}", "", "- [ ] two col:A", "- [ ] one col:A", "  - [ ] sub", "", "")
  end

  it "refuses a card from another column as the one to drop above" do
    board = only_board(RELEASE)
    expect_raises(BurlMd::Error, /own column/) do
      BurlMd.reorder(RELEASE, board, board.columns[0].cards[0], board.columns[1].cards[0])
    end
  end

  it "refuses a card that sits in no column of this board" do
    text = body("## A {board: X}", "- [ ] one", "## B {board: Y}", "- [ ] two")
    a, b = BurlMd.boards(text)
    expect_raises(BurlMd::Error, /no column/) { BurlMd.reorder(text, a, b.columns[0].cards[0], nil) }
  end

  it "refuses a body that has changed under the card or the one it goes above" do
    board = only_board(RELEASE)
    doing = board.columns[1]
    expect_raises(BurlMd::Stale) do
      BurlMd.reorder(RELEASE.sub("record the goldens", "record all"), board, doing.cards[1], doing.cards[0])
    end
    expect_raises(BurlMd::Stale) do
      BurlMd.reorder(RELEASE.sub("boards: draw", "boards: drew"), board, doing.cards[1], doing.cards[0])
    end
  end

  it "refuses an order that would not read back, writing nothing" do
    # A bullet list may interrupt a paragraph, and an ordered list that
    # does not start at 1 may not: moved to just under the prose, the
    # "2." card is the prose's lazy continuation, not a card.
    text = body("## B {board: A}", "", "para", "- [ ] two col:A", "", "2. [ ] one col:A")
    board = only_board(text)
    a = board.columns[0]
    a.cards.map(&.text).should eq ["two", "one"]
    expect_raises(BurlMd::Error, /read back/) { BurlMd.reorder(text, board, a.cards[1], a.cards[0]) }
  end
end

# *body* with *placement* applied: its pair's edit, then its block move.
private def placed(body : String, placement : BurlMd::Placement) : String
  lines = body.split('\n')
  placement.edits.each { |e| lines[e.line] = e.after }
  after = lines.join('\n')
  placement.shift.try { |s| after = BurlMd.shift(after, s) }
  after
end

# Paul, review 1098 item 1: a card dropped in another column lands
# "under the pointer; the pair is written and the card's lines move
# there".
describe "BurlMd.place" do
  it "puts a card above another in the column it goes to: its pair rewritten, its line moved" do
    board = only_board(RELEASE)
    record = board.columns[1].cards[1]
    placement = BurlMd.place(RELEASE, board, record, "Todo", board.columns[0].cards[0])
    placement.edits.should eq [BurlMd::Edit.new(9, "- [ ] record the goldens col:Doing", "- [ ] record the goldens col:Todo")]
    placement.shift.should eq BurlMd::Shift.new(9, 1, 4)
    after = placed(RELEASE, placement)
    texts(only_board(after), "Todo").should eq ["record the goldens", "cut the v1.69 notes", "tables: burl-md reads rows"]
    texts(only_board(after), "Doing").should eq ["boards: draw the lanes"]
  end

  it "moves a card with its subtasks to the end of another column" do
    board = only_board(RELEASE)
    boards = board.columns[1].cards[0]
    after = placed(RELEASE, BurlMd.place(RELEASE, board, boards, "Done", nil))
    texts(only_board(after), "Done").should eq ["fork guidance read-only", "boards: draw the lanes"]
    only_board(after).columns[2].cards[1].subtasks.should eq 2
    after.split('\n')[8..10].should eq ["- [ ] boards: draw the lanes col:Done", "  - [x] column headers", "  - [ ] cards"]
  end

  it "writes only the pair when the card's line already sits there" do
    board = only_board(RELEASE)
    cut = board.columns[0].cards[0]
    placement = BurlMd.place(RELEASE, board, cut, "Doing", board.columns[1].cards[0])
    placement.shift.should be_nil
    texts(only_board(placed(RELEASE, placement)), "Doing").should eq ["cut the v1.69 notes", "boards: draw the lanes", "record the goldens"]
  end

  it "makes a new column with the card in it, writing only the pair" do
    board = only_board(RELEASE)
    placement = BurlMd.place(RELEASE, board, board.columns[1].cards[1], "Blocked", nil)
    placement.shift.should be_nil
    texts(only_board(placed(RELEASE, placement)), "Blocked").should eq ["record the goldens"]
  end

  it "refuses a card to go above from any other column" do
    board = only_board(RELEASE)
    expect_raises(BurlMd::Error, /column it goes to/) do
      BurlMd.place(RELEASE, board, board.columns[1].cards[1], "Todo", board.columns[2].cards[0])
    end
  end
end

# Frame BD2 (Paul, 2026-11-01, review 1079 item 5): "As drawn: a drop
# rewrites only the heading's list of columns".
describe "BurlMd.order_columns" do
  it "rewrites only the heading's list of columns" do
    board = only_board(RELEASE)
    BurlMd.order_columns(RELEASE, board, ["Doing", "Todo", "Done"]).should eq [
      BurlMd::Edit.new(2, "## Release v1.69 {board: Todo, Doing, Done}", "## Release v1.69 {board: Doing, Todo, Done}"),
    ]
  end

  it "writes a column only cards name into the list, so the order sticks" do
    text = body("## B {board: Todo, Doing}", "- [ ] x col:Blocked", "- [ ] y col:Todo")
    board = only_board(text)
    names(board).should eq ["Todo", "Doing", "Blocked"]
    edit = BurlMd.order_columns(text, board, ["Blocked", "Todo", "Doing"])
    edit.first.after.should eq "## B {board: Blocked, Todo, Doing}"
    names(only_board(BurlMd.apply(text, edit))).should eq ["Blocked", "Todo", "Doing"]
  end

  it "fills in an empty list" do
    text = body("## B {board:}", "- [ ] x col:A", "- [ ] y col:B")
    board = only_board(text)
    BurlMd.order_columns(text, board, ["B", "A"]).first.after.should eq "## B {board: B, A}"
  end

  it "writes each column in its own spelling, whatever case or hyphen names it" do
    text = body("## B {board: To do, In review}", "- [ ] x col:in-review")
    board = only_board(text)
    BurlMd.order_columns(text, board, ["in-review", "TO DO"]).first.after.should eq "## B {board: In review, To do}"
  end

  it "writes a card-only hyphenated column as its cards spell it" do
    text = body("## B {board: Todo}", "- [ ] x col:In-review")
    board = only_board(text)
    BurlMd.order_columns(text, board, ["In-review", "Todo"]).first.after.should eq "## B {board: In-review, Todo}"
  end

  it "keeps a closing # sequence and a carriage return" do
    text = "## B {board: A, B} ##\r\n- [ ] x col:A\r\n"
    board = only_board(text)
    BurlMd.order_columns(text, board, ["B", "A"]).first.after.should eq "## B {board: B, A} ##\r"
  end

  it "makes no edit when the heading already lists that order" do
    board = only_board(RELEASE)
    BurlMd.order_columns(RELEASE, board, ["Todo", "Doing", "Done"]).should be_empty
  end

  it "writes the list when the order is the same but a column is only on cards" do
    text = body("## B {board: A}", "- [ ] x col:B")
    board = only_board(text)
    BurlMd.order_columns(text, board, ["A", "B"]).first.after.should eq "## B {board: A, B}"
  end

  it "refuses an order that leaves out a column, repeats one, or names one the board lacks" do
    board = only_board(RELEASE)
    expect_raises(BurlMd::Error, /once/) { BurlMd.order_columns(RELEASE, board, ["Doing", "Todo"]) }
    expect_raises(BurlMd::Error, /once/) { BurlMd.order_columns(RELEASE, board, ["Doing", "Doing", "Done"]) }
    expect_raises(BurlMd::Error, /once/) { BurlMd.order_columns(RELEASE, board, ["Doing", "Todo", "Blocked"]) }
  end

  it "refuses a card-only column whose name the heading's list cannot hold" do
    text = body("## B {board: A}", "- [ ] x col:b,c")
    board = only_board(text)
    expect_raises(BurlMd::Error, /read back/) { BurlMd.order_columns(text, board, ["b,c", "A"]) }
  end

  it "refuses a heading that has changed since the board was read" do
    board = only_board(RELEASE)
    expect_raises(BurlMd::Stale) do
      BurlMd.order_columns(RELEASE.sub("v1.69", "v1.70"), board, ["Doing", "Todo", "Done"])
    end
  end
end

# Plan 1009 BOARDTEXT item 2 (burl-support, 2026-10-31): when the card's own
# line is why a pair cannot be written, the sentence says so and names the
# construct, and does not blame the column; a bad name still names the column.
describe "BurlMd.move's sentence when the card's line leaves a pair unread" do
  it "names an open code span, and not the column" do
    text = body("## B {board: Todo, Doing}", "- [ ] task `open", "  code` more")
    board = only_board(text)
    error = expect_raises(BurlMd::Error) { BurlMd.move(text, board, board.columns[0].cards[0], "Doing") }
    error.message.should eq "this card cannot be moved: its first line opens a code span that its next line closes, " \
                            "so a col: pair added to it would not be read. Edit the card's line, then move it."
  end

  it "names an open link" do
    text = body("## B {board: Todo, Doing}", "- [ ] see [the", "  docs](http://x.y) now")
    board = only_board(text)
    error = expect_raises(BurlMd::Error) { BurlMd.move(text, board, board.columns[0].cards[0], "Doing") }
    error.message.to_s.should contain "its first line opens a link"
    error.message.to_s.should_not contain "column named"
  end

  it "names an open HTML comment" do
    text = body("## B {board: Todo, Doing}", "- [ ] note <!-- why", "  --> more")
    board = only_board(text)
    error = expect_raises(BurlMd::Error) { BurlMd.move(text, board, board.columns[0].cards[0], "Doing") }
    error.message.to_s.should contain "its first line opens an HTML comment"
  end

  it "never says the move was refused (Paul's rule: not allowed, never refused)" do
    text = body("## B {board: Todo, Doing}", "- [ ] task `open", "  code` more")
    board = only_board(text)
    error = expect_raises(BurlMd::Error) { BurlMd.move(text, board, board.columns[0].cards[0], "Doing") }
    error.message.to_s.downcase.should_not contain "refus"
  end

  it "still names the column when the name is the problem and the card is fine (the control)" do
    board = only_board(RELEASE)
    error = expect_raises(BurlMd::Error) { BurlMd.move(RELEASE, board, board.columns[0].cards[0], "[[Inbox]]") }
    error.message.to_s.should contain "a column named \"[[Inbox]]\" cannot be written as a col: pair"
  end
end
