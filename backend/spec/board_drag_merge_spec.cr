require "./spec_helper"

# Plan 1009's BOARD-VIEW drags, measured through two copies: a board's
# columns reordered (BD2) or a card reordered within its column (BD1) on
# one copy while the other copy edits the board, then the copy imported
# into home. The cases are review 1079's probe (BC1-BC4, CR1-CR2), which
# measured what each drag costs on an import before Paul approved them.
# Every edit is the one the drag writes: `BurlMd.order_columns` rewritten
# with `Blocks#set_text`, `BurlMd.reorder`'s shift applied with
# `Blocks#reorder`, and `BurlMd.move` for a card moved between columns,
# so each line keeps its identity. The copy writes under its own device.
#
# Each example's comment says what 1079 measured before it was written.

private BDM_BODY = <<-MD
  ## Release v1.69 {board: Todo, Doing, Done}

  - [ ] cut the v1.69 notes col:Todo
  - [ ] tables: burl-md reads rows col:Todo
  - [ ] boards: draw the lanes col:Doing
  - [ ] record the goldens col:Doing
  - [x] fork guidance read-only col:Done

  After the board.
  MD

private BDM_TITLE  = "Board"
private BDM_DEVICE = "laptop-copy"

private def bdm_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, BDM_TITLE, body: BDM_BODY)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def bdm_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Blocks.new(copy.db, device_id: BDM_DEVICE)
  ensure
    copy.save
    copy.close
  end
end

private def bdm_note(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == BDM_TITLE } || raise "no board note"
end

private def bdm_board(db : Burl::Database) : BurlMd::Board
  BurlMd.boards(bdm_note(db).body).first
end

private def bdm_card(board : BurlMd::Board, text : String) : BurlMd::Card
  board.columns.flat_map(&.cards).find { |c| c.text == text } || raise "no card #{text.inspect}"
end

# The board as "Column: card | card" lines, in drawn order.
private def bdm_columns(db : Burl::Database) : Array(String)
  bdm_board(db).columns.map { |c| "#{c.name}: #{c.cards.map(&.text).join(" | ")}" }
end

private def bdm_heading(db : Burl::Database) : String
  bdm_note(db).body.split('\n').first
end

# A column drag's write: the heading's list in *names* order.
private def bdm_order(db : Burl::Database, blocks : Burl::Blocks, names : Array(String))
  note = bdm_note(db)
  edits = BurlMd.order_columns(note.body, bdm_board(db), names)
  edits.size.should eq(1)
  edits.each { |e| blocks.set_text(blocks.of(note.id)[e.line].stable_id, e.after) }
end

# A card's reorder within its column: its lines moved as one block above
# *before* (nil: last in the column), each keeping its id.
private def bdm_reorder(db : Burl::Database, blocks : Burl::Blocks, text : String, before : String?)
  note = bdm_note(db)
  board = bdm_board(db)
  shift = BurlMd.reorder(note.body, board, bdm_card(board, text), before.try { |b| bdm_card(board, b) })
  shift = shift.not_nil!
  lines = blocks.of(note.id)
  moving = lines[shift.from, shift.count]
  rest = lines.reject { |b| moving.any? { |m| m.stable_id == b.stable_id } }
  after = shift.to > 0 ? rest[shift.to - 1].ordinal : nil
  stop = rest[shift.to]?.try(&.ordinal)
  moving.each do |block|
    blocks.reorder(block.stable_id, after: after, before: stop)
    after = blocks.of(note.id).find! { |b| b.stable_id == block.stable_id }.ordinal
  end
  BurlMd.shift(note.body, shift).should eq(bdm_note(db).body)
end

private def bdm_move(db : Burl::Database, blocks : Burl::Blocks, text : String, column : String)
  note = bdm_note(db)
  board = bdm_board(db)
  BurlMd.move(note.body, board, bdm_card(board, text), column).each do |e|
    blocks.set_text(blocks.of(note.id)[e.line].stable_id, e.after)
  end
end

describe "board drags across two copies (plan 1009, BOARD-VIEW; review 1079's probe)" do
  it "BC1: keeps a column drag on the copy and a card moved at home, asking nothing" do
    # 1079: 0 conflicts, heading Doing, Todo, Done, and the card in Done.
    bdm_fork do |home, cp|
      bdm_copy(cp) { |c, b| bdm_order(c, b, ["Doing", "Todo", "Done"]) }
      bdm_move(home, Burl::Blocks.new(home.db), "cut the v1.69 notes", "Done")
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      bdm_heading(home).should eq("## Release v1.69 {board: Doing, Todo, Done}")
      bdm_columns(home).should eq([
        "Doing: boards: draw the lanes | record the goldens",
        "Todo: tables: burl-md reads rows",
        "Done: cut the v1.69 notes | fork guidance read-only",
      ])
    end
  end

  it "BC2: merges a column drag on the copy with a column added to the heading at home into one list" do
    # 1079: 0 conflicts, heading Doing, Todo, Done, Blocked.
    bdm_fork do |home, cp|
      bdm_copy(cp) { |c, b| bdm_order(c, b, ["Doing", "Todo", "Done"]) }
      home_blocks = Burl::Blocks.new(home.db)
      heading = home_blocks.of(bdm_note(home).id).first
      home_blocks.set_text(heading.stable_id, "## Release v1.69 {board: Todo, Doing, Done, Blocked}")
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      bdm_heading(home).should eq("## Release v1.69 {board: Doing, Todo, Done, Blocked}")
    end
  end

  it "BC3: queues one conflict, on the heading, when both copies dragged columns differently" do
    # 1079: 1 conflict; home's order stands until it is answered.
    bdm_fork do |home, cp|
      bdm_copy(cp) { |c, b| bdm_order(c, b, ["Doing", "Todo", "Done"]) }
      bdm_order(home, Burl::Blocks.new(home.db), ["Done", "Doing", "Todo"])
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(1)
      bdm_heading(home).should eq("## Release v1.69 {board: Done, Doing, Todo}")
      bdm_note(home).body.split('\n')[1..].should eq(BDM_BODY.split('\n')[1..])
    end
  end

  it "BC4: keeps a column drag on the copy and a card moved at home to a column the heading does not list" do
    # 1079: 0 conflicts; the unlisted column drawn last.
    bdm_fork do |home, cp|
      bdm_copy(cp) { |c, b| bdm_order(c, b, ["Doing", "Todo", "Done"]) }
      bdm_move(home, Burl::Blocks.new(home.db), "cut the v1.69 notes", "Blocked")
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      bdm_columns(home).should eq([
        "Doing: boards: draw the lanes | record the goldens",
        "Todo: tables: burl-md reads rows",
        "Done: fork guidance read-only",
        "Blocked: cut the v1.69 notes",
      ])
    end
  end

  it "CR1: keeps a card reordered on the copy and a card moved at home, asking nothing" do
    # 1079: 0 conflicts, 0 reorders declined.
    bdm_fork do |home, cp|
      bdm_copy(cp) { |c, b| bdm_reorder(c, b, "tables: burl-md reads rows", "cut the v1.69 notes") }
      bdm_move(home, Burl::Blocks.new(home.db), "record the goldens", "Done")
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      result.reorders_declined.should eq(0)
      bdm_columns(home).should eq([
        "Todo: tables: burl-md reads rows | cut the v1.69 notes",
        "Doing: boards: draw the lanes",
        "Done: record the goldens | fork guidance read-only",
      ])
    end
  end

  it "CR2: keeps home's order and sets the copy's aside when both copies reordered cards" do
    # 1079: 0 conflicts, 1 reorder declined; home's order stands.
    bdm_fork do |home, cp|
      bdm_copy(cp) { |c, b| bdm_reorder(c, b, "tables: burl-md reads rows", "cut the v1.69 notes") }
      bdm_reorder(home, Burl::Blocks.new(home.db), "record the goldens", "boards: draw the lanes")
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      result.reorders_declined.should eq(1)
      bdm_columns(home).should eq([
        "Todo: cut the v1.69 notes | tables: burl-md reads rows",
        "Doing: record the goldens | boards: draw the lanes",
        "Done: fork guidance read-only",
      ])
    end
  end

  it "keeps a reordered card's subtasks with it across an import" do
    # Not in 1079's probe: BD1 moves a card's subtasks with it, and a
    # copy that ticked one of them meanwhile must not lose the tick.
    body = BDM_BODY.sub("- [ ] boards: draw the lanes col:Doing", "- [ ] boards: draw the lanes col:Doing\n  - [ ] column headers")
    with_test_db do |home|
      with_scratch_path do |cp|
        Burl::Notes.new(home.db).create(nil, BDM_TITLE, body: body)
        home.save
        home.publish_copy_to(cp)
        bdm_copy(cp) do |c, b|
          sub = b.of(bdm_note(c).id).find! { |x| x.text == "  - [ ] column headers" }
          b.set_text(sub.stable_id, "  - [x] column headers")
        end
        bdm_reorder(home, Burl::Blocks.new(home.db), "boards: draw the lanes", nil)
        home.save
        result = home.import_from!(cp)
        result.conflict_count.should eq(0)
        lines = bdm_note(home).body.split('\n')
        at = lines.index("- [ ] boards: draw the lanes col:Doing").not_nil!
        lines[at - 1].should eq("- [ ] record the goldens col:Doing")
        lines[at + 1].should eq("  - [x] column headers")
      end
    end
  end
end
