require "./spec_helper"

# Plan 1009's BOARD-MODEL, measured through two copies: a board edited
# on each copy of a notebook, then one copy imported into the other.
# Paul chose `col:` pairs over headings (review 1010, item 1) so that
# moves on two copies both survive an import: a move rewrites the pair on
# the card's own line, and the import merges a line by character ranges
# (`Diff3`), where moving cards by their position would have been one
# note-wide order the import keeps or sets aside whole. Every move here
# is computed by `BurlMd.move` and written with `Blocks#set_text`, which
# keeps a line's identity; the copy writes under its own device id.
#
# Each example's comment says what was predicted before it first ran.

private BOARD_BODY = <<-MD
  ## Release v1.69 {board: Todo, Doing, Done}

  - [ ] cut the v1.69 notes col:Todo
  - [ ] tables: burl-md reads rows col:Todo
  - [ ] record the goldens col:Doing
  - [x] fork guidance read-only col:Done

  After the board.
  MD

private TITLE       = "Board"
private COPY_DEVICE = "laptop-copy"

private def with_board_fork(body : String = BOARD_BODY, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, TITLE, body: body)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Blocks.new(copy.db, device_id: COPY_DEVICE)
  ensure
    copy.save
    copy.close
  end
end

private def note_of(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == TITLE } || raise "no board note"
end

private def board_of(db : Burl::Database) : BurlMd::Board
  boards = BurlMd.boards(note_of(db).body)
  boards.size.should eq(1)
  boards.first
end

private def card_of(board : BurlMd::Board, text : String) : BurlMd::Card
  board.columns.flat_map(&.cards).find { |c| c.text == text } || raise "no card #{text.inspect}"
end

private def column_of(db : Burl::Database, text : String) : String?
  card_of(board_of(db), text).column
end

# Moves a card through `BurlMd.move` and `Blocks#set_text` on its block.
private def move(db : Burl::Database, blocks : Burl::Blocks, text : String, column : String)
  note = note_of(db)
  board = board_of(db)
  edits = BurlMd.move(note.body, board, card_of(board, text), column)
  edits.size.should eq(1)
  block = blocks.of(note.id)[edits.first.line]
  block.text.should eq(edits.first.before)
  blocks.set_text(block.stable_id, edits.first.after)
  column_of(db, text).should eq(column)
end

# Rewrites a card's line by hand, as an editor would.
private def rewrite(db : Burl::Database, blocks : Burl::Blocks, from : String, to : String)
  note = note_of(db)
  block = blocks.of(note.id).find { |b| b.text == from } || raise "no line #{from.inspect}"
  blocks.set_text(block.stable_id, to)
end

private def expect_coherent(db : Burl::Database)
  db.merkle.consistent?.should be_true
  Burl::Blocks.new(db.db).consistent?.should be_true
  dangling_object_refs(db).should be_empty
end

describe "a board edited on two copies (plan 1009, BOARD-MODEL)" do
  it "keeps both moves, and asks nothing, when the copies moved different cards" do
    # Predicted: no conflict, both cards in their new columns.
    with_board_fork do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| move(copy, blocks, "cut the v1.69 notes", "Doing") }
      move(home, Burl::Blocks.new(home.db), "record the goldens", "Done")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      column_of(home, "cut the v1.69 notes").should eq("Doing")
      column_of(home, "record the goldens").should eq("Done")
      expect_coherent(home)
    end
  end

  it "queues one conflict, with home's column kept, when both copies moved the same card to different columns" do
    # Predicted: one conflict on the card's line; home's move stays live.
    with_board_fork do |home, copy_path|
      card_sid = Burl::Blocks.new(home.db).of(note_of(home).id)[4].stable_id
      with_copy(copy_path) { |copy, blocks| move(copy, blocks, "record the goldens", "Todo") }
      move(home, Burl::Blocks.new(home.db), "record the goldens", "Done")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(1)
      pending = Burl::Conflicts.pending(home)
      pending.map(&.block_stable_id).should eq([card_sid])
      column_of(home, "record the goldens").should eq("Done")

      Burl::Conflicts.resolve!(home, pending.first.id, Burl::Conflicts::Resolution::Theirs)
      column_of(home, "record the goldens").should eq("Todo")
      expect_coherent(home)
    end
  end

  it "asks nothing when both copies moved the same card to the same column" do
    # Predicted: identical edits merge to one.
    with_board_fork do |home, copy_path|
      with_copy(copy_path) { |copy, blocks| move(copy, blocks, "record the goldens", "Done") }
      move(home, Burl::Blocks.new(home.db), "record the goldens", "Done")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      column_of(home, "record the goldens").should eq("Done")
      expect_coherent(home)
    end
  end

  it "keeps a move on one copy and a text edit to the same card on the other" do
    # Predicted: the edits touch different characters of the line, so
    # they compose with no question.
    with_board_fork do |home, copy_path|
      with_copy(copy_path) do |copy, blocks|
        rewrite(copy, blocks, "- [ ] record the goldens col:Doing", "- [ ] record all the goldens col:Doing")
      end
      move(home, Burl::Blocks.new(home.db), "record the goldens", "Done")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      column_of(home, "record all the goldens").should eq("Done")
      expect_coherent(home)
    end
  end

  it "keeps a move on one copy and a tick, stamped as burl stamps it, on the other" do
    # Predicted: the tick and its dates sit at the front of the line and
    # the pair at the end, so they compose.
    with_board_fork do |home, copy_path|
      with_copy(copy_path) do |copy, blocks|
        rewrite(copy, blocks, "- [ ] record the goldens col:Doing",
          "- [x] 2026-10-31 2026-10-31 record the goldens col:Doing")
      end
      move(home, Burl::Blocks.new(home.db), "record the goldens", "Done")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      card = card_of(board_of(home), "record the goldens")
      card.column.should eq("Done")
      card.checked?.should be_true
      expect_coherent(home)
    end
  end

  it "keeps a move on one copy and an edit inside the card's code span on the other" do
    # burl-support's suggestion after B2 (2026-10-31). Predicted: the
    # code span is never read as the pair, the move rewrites only the
    # real pair at the end, and the two edits compose.
    # The code span is in the body before the copy is published, so the
    # base holds it (burl-support: no republish over the same path).
    with_board_fork(BOARD_BODY.sub("record the goldens", "record the `col:x` goldens")) do |home, copy_path|
      home_blocks = Burl::Blocks.new(home.db)
      with_copy(copy_path) do |copy, blocks|
        rewrite(copy, blocks, "- [ ] record the `col:x` goldens col:Doing", "- [ ] record the `col:y` goldens col:Doing")
      end
      move(home, home_blocks, "record the `col:x` goldens", "Done")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      card = card_of(board_of(home), "record the `col:y` goldens")
      card.column.should eq("Done")
      card.raw.should eq("- [ ] record the `col:y` goldens col:Done")
      expect_coherent(home)
    end
  end

  it "keeps a card added on one copy and a move on the other" do
    # Predicted: a new line and an edit to another line never collide.
    with_board_fork do |home, copy_path|
      with_copy(copy_path) do |copy, blocks|
        lines = blocks.of(note_of(copy).id)
        blocks.insert(note_of(copy).id, "- [ ] boards: draw the lanes col:Todo",
          after: lines[5].ordinal, before: lines[6].ordinal)
        card_of(board_of(copy), "boards: draw the lanes").column.should eq("Todo")
      end
      move(home, Burl::Blocks.new(home.db), "cut the v1.69 notes", "Done")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      column_of(home, "boards: draw the lanes").should eq("Todo")
      column_of(home, "cut the v1.69 notes").should eq("Done")
      expect_coherent(home)
    end
  end
end
