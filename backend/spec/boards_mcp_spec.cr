require "./spec_helper"
require "../src/burl/mcp"

# Plan 1009's BOARD-MCP: an agent reads a note's kanban boards as columns
# of cards, and moves one card to another column, over burl-md's board
# grammar (BOARD-MODEL). The move takes `base` or `force` and merges as
# every line write does.

private BOARD_MD = <<-MD
  Prose first.

  ## Release v1.69 {board: Todo, Doing, Done}

  - [ ] cut the v1.69 notes col:Todo
  - [ ] boards: draw the lanes col:Doing
    - [x] column headers
    - [ ] cards
  - [x] fork guidance read-only col:Done
  - [ ] triage the inbox

  After the board.
  MD

# The headings form (plan 1009 slices 15, 16): a bare {board} whose
# columns are its {swimlane} sub-headings. Lines numbered from 0.
private HEADINGS_MD = <<-MD
  Prose first.

  ## Release v1.69 {board}

  ### Todo {swimlane}
  - [ ] cut the v1.69 notes
  - [ ] triage the inbox col:Done

  ### Doing {swimlane}
  - [ ] boards: draw the lanes
    - [x] column headers
    - [ ] cards

  ### Done {swimlane}
  MD

private def with_board_tools(body : String = BOARD_MD, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Release", body: body)
    yield Burl::MCP::Tools.new(notes, db), notes, note.id, db
  end
end

private def bm_call(tools : Burl::MCP::Tools, name : String, args) : JSON::Any
  JSON.parse(tools.call(name, JSON.parse(args.to_json)))
end

private def bm_read(tools : Burl::MCP::Tools, note_id : Int64) : JSON::Any
  bm_call(tools, "burl_board_read", {"note_id" => note_id})
end

# The card whose text is *text*, from a read, in whichever column holds it.
private def bm_card(read : JSON::Any, text : String) : JSON::Any
  board = read["boards"][0]
  cards = board["columns"].as_a.flat_map(&.["cards"].as_a)
  cards.find { |c| c["text"].as_s == text } || raise "no card #{text.inspect}"
end

private def bm_column(read : JSON::Any, name : String) : Array(String)
  read["boards"][0]["columns"].as_a.find { |c| c["name"].as_s == name }.not_nil!["cards"].as_a.map(&.["text"].as_s)
end

private def bm_move(tools : Burl::MCP::Tools, note_id : Int64, card : String, column : String, base : String) : JSON::Any
  bm_call(tools, "burl_board_move", {"note_id" => note_id, "card" => card, "column" => column, "base" => base})
end

private def bm_body(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

# A person's write landing just after the read takes the note's hash: a
# line inserted at the top of the note.
private class BmInsertsAfterSnapshot < Burl::Notes
  property armed = false

  def find_with_hash(id : Int64) : {Burl::Note, String?}?
    found = super
    if armed
      self.armed = false
      blocks.insert(id, "inserted above", before: blocks.of(id).first.ordinal)
    end
    found
  end
end

# Swaps a note's live object for its edge-less twin, which does not
# parse, as `unreadable_note_actions_spec.cr`'s `ua_damage!` does; the
# note's rows are untouched.
private def bm_damage!(db : Burl::Database, note_id : Int64) : Nil
  body = db.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                         "WHERE nh.note_id = ?", note_id, as: String)
  hash = Burl::Merkle.digest(Burl::Merkle.preimage(body, [] of String))
  db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
    Burl::Merkle.bin(hash), body.bytesize, body
  db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(hash), note_id
  db.merkle.update_root!
  # The fixture fired: the note's live object does not parse.
  db.merkle.unreadable_note_reason(hash).not_nil!.should contain("edge(s)")
end

describe "burl_board_read" do
  it "reads a board's columns, in order, with each card's id, text, state and subtasks" do
    with_board_tools do |tools, notes, id|
      read = bm_read(tools, id)
      read["count"].as_i.should eq(1)
      board = read["boards"][0]
      board["index"].as_i.should eq(0)
      board["title"].as_s.should eq("Release v1.69")
      board["level"].as_i.should eq(2)
      ids = notes.blocks.of(id).map(&.stable_id)
      board["stable_id"].as_s.should eq(ids[2])
      board["columns"].as_a.map(&.["name"].as_s).should eq(["Todo", "Doing", "Done"])
      bm_column(read, "Todo").should eq(["cut the v1.69 notes", "triage the inbox"])
      bm_column(read, "Doing").should eq(["boards: draw the lanes"])
      bm_column(read, "Done").should eq(["fork guidance read-only"])

      lanes = bm_card(read, "boards: draw the lanes")
      lanes["stable_id"].as_s.should eq(ids[5])
      lanes["line"].as_i.should eq(5)
      lanes["done"].as_bool.should be_false
      lanes["column"].as_s.should eq("Doing")
      lanes["placed"].as_bool.should be_true
      lanes["subtasks"].as_i.should eq(2)
      lanes["subtasks_done"].as_i.should eq(1)
      bm_card(read, "fork guidance read-only")["done"].as_bool.should be_true
      # No pair: in the first column, and said to be there without one.
      bm_card(read, "triage the inbox")["placed"].as_bool.should be_false
      read["hash"].as_s.should eq(notes.find_with_hash(id).not_nil![1])
    end
  end

  it "says a list board's form, and has no unplaced field" do
    with_board_tools do |tools, _notes, id|
      board = bm_read(tools, id)["boards"][0]
      board["form"].as_s.should eq("list")
      board.as_h.has_key?("unplaced").should be_false
    end
  end

  it "reads a bare {board} as the headings form, its {swimlane} sub-headings as columns" do
    with_board_tools(HEADINGS_MD) do |tools, notes, id|
      read = bm_read(tools, id)
      board = read["boards"][0]
      board["form"].as_s.should eq("headings")
      board.as_h.has_key?("unplaced").should be_false
      board["columns"].as_a.map(&.["name"].as_s).should eq(["Todo", "Doing", "Done"])
      ids = notes.blocks.of(id).map(&.stable_id)
      board["columns"].as_a.map(&.["stable_id"].as_s).should eq([ids[4], ids[8], ids[13]])
      bm_column(read, "Todo").should eq(["cut the v1.69 notes", "triage the inbox col:Done"])
      bm_column(read, "Done").should be_empty
      # A col: pair in a lane is the card's words; every card is placed.
      bm_card(read, "triage the inbox col:Done")["column"].as_s.should eq("Todo")
      bm_card(read, "triage the inbox col:Done")["placed"].as_bool.should be_true
    end
  end

  it "reads a bare {board} with no {swimlane} heading as no columns, its checkboxes no cards" do
    with_board_tools("## Inbox {board}\n\n- [ ] one col:Doing\n- [ ] two") do |tools, _notes, id|
      board = bm_read(tools, id)["boards"][0]
      board["columns"].as_a.should be_empty
      board.as_h.has_key?("unplaced").should be_false
    end
  end

  it "reads no boards in a note that is not markdown" do
    with_board_tools do |tools, notes, id|
      notes.set_format(id, "plain")
      read = bm_read(tools, id)
      read["count"].as_i.should eq(0)
      read["boards"].as_a.should be_empty
    end
  end

  it "pairs each card with its own id when a person writes during the read" do
    with_test_db do |db|
      notes = BmInsertsAfterSnapshot.new(db.db)
      note = notes.create(nil, "Release", body: BOARD_MD)
      tools = Burl::MCP::Tools.new(notes, db)
      notes.armed = true
      read = bm_read(tools, note.id)
      notes.armed.should be_false # the fixture fired
      version = notes.blocks_at(note.id, read["hash"].as_s).not_nil!
      card = bm_card(read, "boards: draw the lanes")
      version[card["line"].as_i].stable_id.should eq(card["stable_id"].as_s)
      version[card["line"].as_i].text.should start_with("- [ ] boards: draw the lanes")
    end
  end

  it "reads the boards of a note whose stored object is damaged, from its intact rows" do
    with_board_tools do |tools, notes, id, db|
      bm_damage!(db, id)
      card = bm_card(bm_read(tools, id), "cut the v1.69 notes")
      card["stable_id"].as_s.should eq(notes.blocks.of(id)[4].stable_id)
    end
  end
end

describe "burl_board_move" do
  it "moves a card to another column with one call, rewriting only its col: pair" do
    with_board_tools do |tools, notes, id|
      read = bm_read(tools, id)
      card = bm_card(read, "cut the v1.69 notes")["stable_id"].as_s
      bm_move(tools, id, card, "Done", read["hash"].as_s)

      bm_body(notes, id).should eq(BOARD_MD.sub("cut the v1.69 notes col:Todo", "cut the v1.69 notes col:Done"))
      after = bm_read(tools, id)
      bm_column(after, "Done").should eq(["cut the v1.69 notes", "fork guidance read-only"])
      bm_card(after, "cut the v1.69 notes")["stable_id"].as_s.should eq(card)
    end
  end

  it "keeps a remark on the card it was written on" do
    with_board_tools do |tools, notes, id, db|
      read = bm_read(tools, id)
      card = bm_card(read, "boards: draw the lanes")["stable_id"].as_s
      remarks = Burl::Annotations.new(db.db)
      remark = remarks.annotate(id, card, "is the drag in this one?")
      # The remark changed the note's hash; the move is made from a read
      # that has it, as an agent's would be.
      bm_move(tools, id, card, "Done", bm_read(tools, id)["hash"].as_s)

      bm_column(bm_read(tools, id), "Done").first.should eq("boards: draw the lanes")
      kept = remarks.of(id).find { |a| a.stable_id == remark.stable_id }.not_nil!
      kept.line_stable_id.should eq(card)
      kept.retired?.should be_false
    end
  end

  it "adds a pair to a card that had none, at the end of its line" do
    with_board_tools do |tools, notes, id|
      read = bm_read(tools, id)
      card = bm_card(read, "triage the inbox")["stable_id"].as_s
      bm_move(tools, id, card, "Doing", read["hash"].as_s)
      bm_body(notes, id).should contain("- [ ] triage the inbox col:Doing\n")
      bm_column(bm_read(tools, id), "Doing").should eq(["boards: draw the lanes", "triage the inbox"])
    end
  end

  it "makes a column the board does not have yet" do
    with_board_tools do |tools, notes, id|
      read = bm_read(tools, id)
      card = bm_card(read, "cut the v1.69 notes")["stable_id"].as_s
      bm_move(tools, id, card, "Blocked", read["hash"].as_s)
      after = bm_read(tools, id)
      after["boards"][0]["columns"].as_a.map(&.["name"].as_s).should eq(["Todo", "Doing", "Done", "Blocked"])
      bm_column(after, "Blocked").should eq(["cut the v1.69 notes"])
    end
  end

  it "moves a card on a headings board by moving its lines to the end of the lane, rewriting none" do
    with_board_tools(HEADINGS_MD) do |tools, notes, id|
      before = notes.blocks.of(id).map { |b| {b.stable_id, b.text} }
      read = bm_read(tools, id)
      card = bm_card(read, "boards: draw the lanes")["stable_id"].as_s
      bm_move(tools, id, card, "done", read["hash"].as_s)

      after = notes.blocks.of(id).map { |b| {b.stable_id, b.text} }
      # The same lines, each with its own id, only reordered: the card
      # and its two subtasks now follow ### Done.
      after.sort.should eq(before.sort)
      after.map(&.[1])[8..13].should eq(["### Doing {swimlane}", "", "### Done {swimlane}",
                                         "- [ ] boards: draw the lanes", "  - [x] column headers", "  - [ ] cards"])
      bm_column(bm_read(tools, id), "Done").should eq(["boards: draw the lanes"])
    end
  end

  it "keeps a remark on a headings board's card it moves" do
    with_board_tools(HEADINGS_MD) do |tools, _notes, id, db|
      card = bm_card(bm_read(tools, id), "cut the v1.69 notes")["stable_id"].as_s
      remarks = Burl::Annotations.new(db.db)
      remark = remarks.annotate(id, card, "which notes?")
      bm_move(tools, id, card, "Doing", bm_read(tools, id)["hash"].as_s)
      bm_column(bm_read(tools, id), "Doing").last.should eq("cut the v1.69 notes")
      kept = remarks.of(id).find { |a| a.stable_id == remark.stable_id }.not_nil!
      kept.line_stable_id.should eq(card)
      kept.retired?.should be_false
    end
  end

  it "refuses a lane a headings board does not have, writing nothing" do
    with_board_tools(HEADINGS_MD) do |tools, notes, id|
      read = bm_read(tools, id)
      card = bm_card(read, "cut the v1.69 notes")["stable_id"].as_s
      expect_raises(Burl::MCP::Tools::ToolFailure, /no lane named "Blocked"/) do
        bm_move(tools, id, card, "Blocked", read["hash"].as_s)
      end
      bm_body(notes, id).should eq(HEADINGS_MD)
    end
  end

  it "takes a lane's stable_id, and refuses a name two lanes share, writing nothing (burl-support's H1)" do
    body = "# B {board}\n## Todo {swimlane}\n- [ ] t1\n## Doing {swimlane}\n- [ ] d1\n## Todo {swimlane}\n- [ ] t2"
    with_board_tools(body) do |tools, notes, id|
      read = bm_read(tools, id)
      card = bm_card(read, "d1")["stable_id"].as_s
      expect_raises(Burl::MCP::Tools::ToolFailure, /2 lanes on this board are named "Todo": pass that lane's stable_id/) do
        bm_move(tools, id, card, "todo", read["hash"].as_s)
      end
      bm_body(notes, id).should eq(body)
      second = read["boards"][0]["columns"][2]["stable_id"].as_s
      bm_move(tools, id, card, second, read["hash"].as_s)
      bm_body(notes, id).should eq("# B {board}\n## Todo {swimlane}\n- [ ] t1\n## Doing {swimlane}\n## Todo {swimlane}\n- [ ] t2\n- [ ] d1")
    end
  end

  it "writes nothing when a headings board's card is already last in that lane" do
    with_board_tools(HEADINGS_MD) do |tools, notes, id|
      read = bm_read(tools, id)
      card = bm_card(read, "triage the inbox col:Done")["stable_id"].as_s
      bm_move(tools, id, card, "Todo", read["hash"].as_s)
      bm_body(notes, id).should eq(HEADINGS_MD)
    end
  end

  it "writes nothing when the card is already in that column" do
    with_board_tools do |tools, notes, id|
      read = bm_read(tools, id)
      card = bm_card(read, "boards: draw the lanes")["stable_id"].as_s
      answer = bm_move(tools, id, card, "doing", read["hash"].as_s)
      answer["hash"].as_s.should eq(read["hash"].as_s)
      bm_body(notes, id).should eq(BOARD_MD)
    end
  end

  it "keeps a person's edit to the card's words made since the read" do
    with_board_tools do |tools, notes, id|
      read = bm_read(tools, id)
      card = bm_card(read, "cut the v1.69 notes")["stable_id"].as_s
      notes.blocks.set_text(card, "- [ ] cut the v1.69 release notes col:Todo")
      bm_move(tools, id, card, "Doing", read["hash"].as_s)
      bm_body(notes, id).should contain("- [ ] cut the v1.69 release notes col:Doing\n")
    end
  end

  it "refuses, writing nothing, when the card was deleted since the read" do
    with_board_tools do |tools, notes, id|
      read = bm_read(tools, id)
      card = bm_card(read, "cut the v1.69 notes")["stable_id"].as_s
      notes.blocks.delete(card)
      before = bm_body(notes, id)
      expect_raises(Burl::MCP::Tools::ToolFailure, /not in this note now/) do
        bm_move(tools, id, card, "Done", read["hash"].as_s)
      end
      bm_body(notes, id).should eq(before)
    end
  end

  it "refuses a line that is not a card on a board, writing nothing" do
    with_board_tools do |tools, notes, id|
      read = bm_read(tools, id)
      heading = read["boards"][0]["stable_id"].as_s
      expect_raises(Burl::MCP::Tools::ToolFailure, /is not a card on a board in this note as you read it/) do
        bm_move(tools, id, heading, "Done", read["hash"].as_s)
      end
      bm_body(notes, id).should eq(BOARD_MD)
    end
  end

  it "says the line is not a card in the note as it is now when the write is forced" do
    # burl-support (2026-10-31): under force the lines searched are the
    # live note's, not the agent's read, so "as you read it" is untrue.
    with_board_tools do |tools, notes, id|
      heading = notes.blocks.of(id)[2].stable_id
      message = expect_raises(Burl::MCP::Tools::ToolFailure, /is not a card on a board in this note\. /) do
        bm_call(tools, "burl_board_move", {"note_id" => id, "card" => heading, "column" => "Done", "force" => true})
      end.message.not_nil!
      message.should_not contain("as you read it")
    end
  end

  it "refuses a column name the card's col: pair could not carry, writing nothing" do
    # burl-support's M1 (2026-10-31): written, `col:[[Inbox]]` reads as
    # the card's words, so the card was left unplaced while the tool
    # answered with a hash as if it had moved.
    with_board_tools do |tools, notes, id|
      read = bm_read(tools, id)
      card = bm_card(read, "cut the v1.69 notes")["stable_id"].as_s
      expect_raises(Burl::MCP::Tools::ToolFailure, /cannot be written as a col: pair/) do
        bm_move(tools, id, card, "[[Inbox]]", read["hash"].as_s)
      end
      bm_body(notes, id).should eq(BOARD_MD)
    end
  end

  it "refuses a column with no name" do
    with_board_tools do |tools, notes, id|
      read = bm_read(tools, id)
      card = bm_card(read, "cut the v1.69 notes")["stable_id"].as_s
      expect_raises(Burl::MCP::Tools::ToolFailure, /a column needs a name/) do
        bm_move(tools, id, card, "  ", read["hash"].as_s)
      end
      bm_body(notes, id).should eq(BOARD_MD)
    end
  end

  it "refuses a note that is not markdown" do
    with_board_tools do |tools, notes, id|
      card = notes.blocks.of(id)[4].stable_id
      notes.set_format(id, "plain")
      expect_raises(Burl::MCP::Tools::ToolFailure, /a board is markdown/) do
        bm_call(tools, "burl_board_move", {"note_id" => id, "card" => card, "column" => "Done", "force" => true})
      end
    end
  end

  # In `MUTATING` for the reason every body write is: the served
  # database is saved after it. `archive_mcp_spec.cr` also fails if the
  # move leaves `MUTATING`, by meeting it as a read tool it has no arm
  # for; this says why, beside the tool.
  it "is a mutating tool, and the read is not" do
    Burl::MCP::Tools::MUTATING.includes?("burl_board_move").should be_true
    Burl::MCP::Tools::MUTATING.includes?("burl_board_read").should be_false
  end

  it "refuses an archived note, writing nothing" do
    with_board_tools do |tools, notes, id|
      card = notes.blocks.of(id)[4].stable_id
      Burl::Archive.archive!(notes, id)
      expect_raises(Burl::MCP::Tools::ToolFailure, /is archived/) do
        bm_call(tools, "burl_board_move", {"note_id" => id, "card" => card, "column" => "Done", "force" => true})
      end
      bm_body(notes, id).should eq(BOARD_MD)
    end
  end

  it "needs exactly one of base or force" do
    with_board_tools do |tools, notes, id|
      card = notes.blocks.of(id)[4].stable_id
      expect_raises(Burl::MCP::Tools::ToolFailure, /needs either base/) do
        bm_call(tools, "burl_board_move", {"note_id" => id, "card" => card, "column" => "Done"})
      end
    end
  end
end
