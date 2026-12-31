require "./spec_helper"
require "../src/burl/mcp"

# The table tools on a table directly under a line of text, whose header
# cmark reports on that line (upstream issue 400).

private UNDER_MCP_BODY = "Release tracker\n| Version | Status |\n| --- | --- |\n| v1 | open |"

private def with_under_tools(body : String = UNDER_MCP_BODY, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Releases", body: body)
    yield Burl::MCP::Tools.new(notes, db), notes, note.id
  end
end

private def under_call(tools : Burl::MCP::Tools, name : String, args : String) : JSON::Any
  JSON.parse(tools.call(name, JSON.parse(args)))
end

describe "the table tools on a table directly under text" do
  it "reads the header's columns, line and stable_id" do
    with_under_tools do |tools, notes, id|
      table = under_call(tools, "burl_table_read", %({"note_id":#{id}}))["tables"][0]
      table["line"].as_i.should eq 1
      table["columns"].as_a.map(&.as_s).should eq ["Version", "Status"]
      table["stable_id"].as_s.should eq notes.blocks.of(id)[1].stable_id
      table["rows"][0]["by_column"]["Status"].as_s.should eq "open"
    end
  end

  it "changes a cell by column name" do
    with_under_tools do |tools, notes, id|
      row = notes.blocks.of(id)[3].stable_id
      hash = under_call(tools, "burl_table_read", %({"note_id":#{id}}))["hash"].as_s
      under_call(tools, "burl_table_set_cell",
        %({"note_id":#{id},"row":"#{row}","column":"Status","text":"done","base":"#{hash}"}))
      notes.find(id).not_nil!.body.should eq UNDER_MCP_BODY.sub("open", "done")
    end
  end

  it "adds a row after the last one" do
    with_under_tools do |tools, notes, id|
      hash = under_call(tools, "burl_table_read", %({"note_id":#{id}}))["hash"].as_s
      under_call(tools, "burl_table_add_row",
        %({"note_id":#{id},"table":0,"cells":["v2","done"],"base":"#{hash}"}))
      notes.find(id).not_nil!.body.should eq "#{UNDER_MCP_BODY}\n| v2 | done |"
    end
  end
end
