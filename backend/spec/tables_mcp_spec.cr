require "./spec_helper"
require "../src/burl/mcp"

# Plan 1009's TABLE-MCP: an agent reads a markdown table as rows keyed by
# column name, and changes one cell or adds a row, over burl-md's table
# grammar (TABLE-MODEL). The writes take `base` or `force` and merge as
# every line write does.

private TABLE_MD = <<-MD
  Release tracker

  | Version | Status | Owner |
  | :--- | --- | ---: |
  | v1.69.0 | open | burl-fb |
  | v1.68.1 | done | Paul |

  After the table.
  MD

private def with_table_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes
  end
end

private def call_json(tools : Burl::MCP::Tools, name : String, args : String) : JSON::Any
  JSON.parse(tools.call(name, JSON.parse(args)))
end

private def read_tables(tools : Burl::MCP::Tools, note_id : Int64) : JSON::Any
  call_json(tools, "burl_table_read", %({"note_id":#{note_id}}))
end

private def body_of(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

# A person's write landing between the read's snapshot of the note and
# anything read after it: a line inserted at the top of the note.
private class InsertsAfterSnapshot < Burl::Notes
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
private def tm_damage!(db : Burl::Database, note_id : Int64) : Nil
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

describe "burl_table_read" do
  it "reads the tables of a note whose stored object is damaged, from its intact rows" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Releases", body: TABLE_MD)
      tm_damage!(db, note.id)
      tools = Burl::MCP::Tools.new(notes, db)
      table = read_tables(tools, note.id)["tables"][0]
      table["rows"][0]["cells"].as_a.map(&.as_s).should eq(["v1.69.0", "open", "burl-fb"])
      table["rows"][0]["stable_id"].as_s.should eq(notes.blocks.of(note.id)[4].stable_id)
    end
  end

  it "pairs each row's cells with that row's own id when a person writes during the read" do
    # burl-support, 2026-10-31: the ids were read after the text, so a
    # line inserted between the two put each row's cells beside the
    # next line's id.
    with_test_db do |db|
      notes = InsertsAfterSnapshot.new(db.db)
      note = notes.create(nil, "Releases", body: TABLE_MD)
      tools = Burl::MCP::Tools.new(notes, db)
      notes.armed = true
      read = read_tables(tools, note.id)
      # The lines are the version the hash names, read before the insert.
      read["tables"][0]["line"].as_i.should eq(2)
      row = read["tables"][0]["rows"][0]
      notes.blocks.of(note.id).find! { |b| b.stable_id == row["stable_id"].as_s }.text
        .should eq("| v1.69.0 | open | burl-fb |")
      notes.armed.should be_false
    end
  end

  it "reads each table as a header and rows, each row with its line's stable_id and its cells by column name" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      read["count"].as_i.should eq(1)
      table = read["tables"][0]
      table["index"].as_i.should eq(0)
      table["line"].as_i.should eq(2)
      table["columns"].as_a.map(&.as_s).should eq(["Version", "Status", "Owner"])
      table["alignments"].as_a.map(&.as_s).should eq(["left", "none", "right"])
      rows = table["rows"].as_a
      rows.size.should eq(2)
      rows[0]["line"].as_i.should eq(4)
      rows[0]["cells"].as_a.map(&.as_s).should eq(["v1.69.0", "open", "burl-fb"])
      rows[1]["by_column"]["Owner"].as_s.should eq("Paul")
      ids = notes.blocks.of(note.id).map(&.stable_id)
      rows[0]["stable_id"].as_s.should eq(ids[4])
      table["stable_id"].as_s.should eq(ids[2])
    end
  end

  it "answers with the note's hash, so a write can pass it as base" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      read["hash"].as_s.should eq(call_json(tools, "burl_note_read", %({"id":#{note.id}}))["hash"].as_s)
    end
  end

  it "leaves a column two headers share out of by_column, and says which" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Dup", body: "| a | a | b |\n| - | - | - |\n| 1 | 2 | 3 |")
      table = read_tables(tools, note.id)["tables"][0]
      table["rows"][0]["by_column"].as_h.keys.should eq(["b"])
      table["ambiguous_columns"].as_a.map(&.as_s).should eq(["a"])
    end
  end

  it "reads no tables in a note that is not markdown" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Todo", body: "| a | b |\n| - | - |\n| 1 | 2 |", format: "todotxt")
      read_tables(tools, note.id)["count"].as_i.should eq(0)
    end
  end
end

describe "burl_table_set_cell" do
  it "changes one cell, by row stable_id and column name, and nothing else in the note" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      row = read["tables"][0]["rows"][1]["stable_id"].as_s
      call_json(tools, "burl_table_set_cell",
        %({"note_id":#{note.id},"row":"#{row}","column":"Owner","text":"lane-tbl","base":"#{read["hash"].as_s}"}))
      body_of(notes, note.id).should eq(TABLE_MD.sub("| v1.68.1 | done | Paul |", "| v1.68.1 | done | lane-tbl |"))
      notes.blocks.of(note.id)[5].stable_id.should eq(row)
    end
  end

  it "takes a column by its index" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      row = read["tables"][0]["rows"][0]["stable_id"].as_s
      call_json(tools, "burl_table_set_cell",
        %({"note_id":#{note.id},"row":"#{row}","column":1,"text":"blocked","base":"#{read["hash"].as_s}"}))
      read_tables(tools, note.id)["tables"][0]["rows"][0]["by_column"]["Status"].as_s.should eq("blocked")
    end
  end

  it "escapes a pipe so the cell stays one cell" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      row = read["tables"][0]["rows"][0]["stable_id"].as_s
      call_json(tools, "burl_table_set_cell",
        %({"note_id":#{note.id},"row":"#{row}","column":"Status","text":"a | b","base":"#{read["hash"].as_s}"}))
      cells = read_tables(tools, note.id)["tables"][0]["rows"][0]["cells"].as_a.map(&.as_s)
      cells.should eq(["v1.69.0", %q(a \| b), "burl-fb"])
    end
  end

  it "keeps a person's edit to another cell of the same row made since the read" do
    # The AC's "Paul sees exactly that cell change": the write merges
    # against the version the agent read.
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      row = read["tables"][0]["rows"][0]["stable_id"].as_s
      notes.blocks.set_text(row, "| v1.69.0 | shipped | burl-fb |")
      call_json(tools, "burl_table_set_cell",
        %({"note_id":#{note.id},"row":"#{row}","column":"Owner","text":"Paul","base":"#{read["hash"].as_s}"}))
      read_tables(tools, note.id)["tables"][0]["rows"][0]["cells"].as_a.map(&.as_s)
        .should eq(["v1.69.0", "shipped", "Paul"])
    end
  end

  it "refuses, writing nothing, when the row was deleted since the read" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      row = read["tables"][0]["rows"][0]["stable_id"].as_s
      notes.blocks.delete(row)
      before = body_of(notes, note.id)
      expect_raises(Burl::MCP::Tools::ToolFailure, /is not in this note now/) do
        tools.call("burl_table_set_cell", JSON.parse(
          %({"note_id":#{note.id},"row":"#{row}","column":"Owner","text":"x","base":"#{read["hash"].as_s}"})))
      end
      body_of(notes, note.id).should eq(before)
    end
  end

  it "refuses a row id that is not a row of a table in the note" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      prose = notes.blocks.of(note.id)[0].stable_id
      expect_raises(Burl::MCP::Tools::ToolFailure, /is not a row of a table/) do
        tools.call("burl_table_set_cell", JSON.parse(
          %({"note_id":#{note.id},"row":"#{prose}","column":"Owner","text":"x","base":"#{read["hash"].as_s}"})))
      end
    end
  end

  it "says what it takes for a number that does not fit, and writes nothing" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Tracker", body: TABLE_MD)
      row = read_tables(tools, note.id)["tables"][0]["rows"][0]["stable_id"].as_s
      expect_raises(Burl::MCP::Tools::ToolFailure, "column must be a header name or a 0-based index, not 9999999999.") do
        tools.call("burl_table_set_cell", JSON.parse(%({"note_id":#{note.id},"row":"#{row}","column":9999999999,"text":"x","force":true})))
      end
      expect_raises(Burl::MCP::Tools::ToolFailure, "limit must be between -2147483648 and 2147483647, not 9999999999.") do
        tools.call("burl_search", JSON.parse(%({"query":"open","limit":9999999999})))
      end
      body_of(notes, note.id).should eq(TABLE_MD)
    end
  end

  it "refuses a column the table does not have, naming the columns it does" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      row = read["tables"][0]["rows"][0]["stable_id"].as_s
      expect_raises(Burl::MCP::Tools::ToolFailure, /no column named "Due".*Version, Status, Owner/) do
        tools.call("burl_table_set_cell", JSON.parse(
          %({"note_id":#{note.id},"row":"#{row}","column":"Due","text":"x","base":"#{read["hash"].as_s}"})))
      end
    end
  end

  it "needs base or force, as every line write does" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      row = read_tables(tools, note.id)["tables"][0]["rows"][0]["stable_id"].as_s
      expect_raises(Burl::MCP::Tools::ToolFailure, /needs either base/) do
        tools.call("burl_table_set_cell", JSON.parse(
          %({"note_id":#{note.id},"row":"#{row}","column":"Owner","text":"x"})))
      end
    end
  end

  it "refuses a note that is not markdown" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Todo", body: "x", format: "todotxt")
      expect_raises(Burl::MCP::Tools::ToolFailure, /a table is markdown/) do
        tools.call("burl_table_set_cell", JSON.parse(
          %({"note_id":#{note.id},"row":"r","column":"a","text":"x","force":true})))
      end
    end
  end
end

describe "burl_table_add_row" do
  it "adds a row after the table's last row, one cell per column, the rest empty" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      call_json(tools, "burl_table_add_row",
        %({"note_id":#{note.id},"table":0,"cells":["v1.70.0","open"],"base":"#{read["hash"].as_s}"}))
      body_of(notes, note.id).should eq(TABLE_MD.sub("| v1.68.1 | done | Paul |", "| v1.68.1 | done | Paul |\n| v1.70.0 | open |  |"))
      read_tables(tools, note.id)["tables"][0]["rows"].as_a.size.should eq(3)
    end
  end

  it "keeps both rows when a person added one after the same last row since the read (today's order pinned)" do
    # burl-support, 2026-10-31: two insertions after one anchor, so their
    # order is the merge's tie order, not this tool's. Pinned as measured
    # so a change to the tie order shows up here.
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      last = notes.blocks.of(note.id)[5]
      notes.blocks.insert(note.id, "| person | added | it |", after: last.ordinal, before: notes.blocks.of(note.id)[6].ordinal)
      call_json(tools, "burl_table_add_row",
        %({"note_id":#{note.id},"table":0,"cells":["agent","added","it"],"base":"#{read["hash"].as_s}"}))
      firsts = read_tables(tools, note.id)["tables"][0]["rows"].as_a.map { |r| r["cells"][0].as_s }
      # Measured 2026-10-31: the agent's row first, then the person's.
      firsts.should eq(["v1.69.0", "v1.68.1", "agent", "person"])
    end
  end

  it "refuses, writing nothing, when the table's last row was deleted since the read" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      read = read_tables(tools, note.id)
      notes.blocks.delete(read["tables"][0]["rows"][1]["stable_id"].as_s)
      before = body_of(notes, note.id)
      expect_raises(Burl::MCP::Tools::ToolFailure, /is not in this note now/) do
        tools.call("burl_table_add_row", JSON.parse(
          %({"note_id":#{note.id},"table":0,"cells":["x"],"base":"#{read["hash"].as_s}"})))
      end
      body_of(notes, note.id).should eq(before)
    end
  end

  it "refuses a negative table index rather than counting from the end" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      expect_raises(Burl::MCP::Tools::ToolFailure, /so there is no table -1/) do
        tools.call("burl_table_add_row", JSON.parse(%({"note_id":#{note.id},"table":-1,"cells":["x"],"force":true})))
      end
    end
  end

  it "refuses a table index the note does not have" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      expect_raises(Burl::MCP::Tools::ToolFailure, /has 1 table, so there is no table 1/) do
        tools.call("burl_table_add_row", JSON.parse(%({"note_id":#{note.id},"table":1,"cells":["x"],"force":true})))
      end
    end
  end

  it "refuses more cells than the table has columns" do
    with_table_tools do |tools, notes|
      note = notes.create(nil, "Releases", body: TABLE_MD)
      expect_raises(Burl::MCP::Tools::ToolFailure, /4 cells for a table of 3 columns/) do
        tools.call("burl_table_add_row", JSON.parse(
          %({"note_id":#{note.id},"table":0,"cells":["a","b","c","d"],"force":true})))
      end
    end
  end
end

# Through the real server: JSON-RPC lines in, one compact line out per
# request, as a client sees the three tools.
private def rpc(protocol : Burl::MCP::Protocol, id : Int32, name : String, args : String) : JSON::Any
  line = protocol.handle_line(
    %({"jsonrpc":"2.0","id":#{id},"method":"tools/call","params":{"name":"#{name}","arguments":#{args}}})).not_nil!
  line.should_not contain('\n')
  JSON.parse(line)["result"]
end

describe "the table tools through the MCP server" do
  it "lists all three, reads a table, changes a cell, adds a row and refuses as a tool error" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Releases", body: TABLE_MD)
      protocol = Burl::MCP::Protocol.new(Burl::MCP::Tools.new(notes, db))

      listed = JSON.parse(protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/list"})).not_nil!)
      names = listed["result"]["tools"].as_a.map { |t| t["name"].as_s }
      names.should contain("burl_table_read")
      names.should contain("burl_table_set_cell")
      names.should contain("burl_table_add_row")

      read = JSON.parse(rpc(protocol, 2, "burl_table_read", %({"note_id":#{note.id}}))["content"][0]["text"].as_s)
      row = read["tables"][0]["rows"][0]["stable_id"].as_s
      hash = read["hash"].as_s

      set = rpc(protocol, 3, "burl_table_set_cell",
        %({"note_id":#{note.id},"row":"#{row}","column":"Owner","text":"Paul","base":"#{hash}"}))
      set["isError"].should be_false
      written = JSON.parse(set["content"][0]["text"].as_s)
      rpc(protocol, 4, "burl_table_add_row",
        %({"note_id":#{note.id},"table":0,"cells":["v1.70.0"],"base":"#{written["hash"].as_s}"}))["isError"].should be_false
      body_of(notes, note.id).should eq(TABLE_MD
        .sub("| v1.69.0 | open | burl-fb |", "| v1.69.0 | open | Paul |")
        .sub("| v1.68.1 | done | Paul |", "| v1.68.1 | done | Paul |\n| v1.70.0 |  |  |"))

      refused = rpc(protocol, 5, "burl_table_set_cell",
        %({"note_id":#{note.id},"row":"#{row}","column":"Due","text":"x","force":true}))
      refused["isError"].should be_true
      refused["content"][0]["text"].as_s.should contain(%(no column named "Due"))
    end
  end

  it "answers both writes on an archived note with a tool error through the server" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Releases", body: TABLE_MD)
      tools = Burl::MCP::Tools.new(notes, db)
      protocol = Burl::MCP::Protocol.new(tools)
      row = read_tables(tools, note.id)["tables"][0]["rows"][0]["stable_id"].as_s
      tools.call("burl_note_archive", JSON.parse(%({"id":#{note.id}})))
      [rpc(protocol, 1, "burl_table_set_cell", %({"note_id":#{note.id},"row":"#{row}","column":"Owner","text":"x","force":true})),
       rpc(protocol, 2, "burl_table_add_row", %({"note_id":#{note.id},"table":0,"cells":["x"],"force":true}))].each do |result|
        result["isError"].should be_true
        result["content"][0]["text"].as_s.should contain("archived")
      end
      body_of(notes, note.id).should eq(TABLE_MD)
    end
  end

  it "refuses both writes on an archived note, as every write tool does" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Releases", body: TABLE_MD)
      tools = Burl::MCP::Tools.new(notes, db)
      row = read_tables(tools, note.id)["tables"][0]["rows"][0]["stable_id"].as_s
      tools.call("burl_note_archive", JSON.parse(%({"id":#{note.id}})))
      expect_raises(Burl::MCP::Tools::ToolFailure, /archived/) do
        tools.call("burl_table_set_cell", JSON.parse(%({"note_id":#{note.id},"row":"#{row}","column":"Owner","text":"x","force":true})))
      end
      expect_raises(Burl::MCP::Tools::ToolFailure, /archived/) do
        tools.call("burl_table_add_row", JSON.parse(%({"note_id":#{note.id},"table":0,"cells":["x"],"force":true})))
      end
    end
  end
end
