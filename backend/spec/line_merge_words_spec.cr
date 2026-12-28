require "./spec_helper"
require "../src/burl/mcp"

# Two writers who change one word of a note get a conflict, at both places
# burl joins two edits of a line: a save beside another writer, and a merge
# of two copies (Paul, 2026-12-28). Every `lmw_` helper is this file's own.
private LMW_BASE = "milk\n2 eggs\nbread"

private def lmw_with_note(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    id = notes.create(nil, "List", body: LMW_BASE).id
    yield Burl::MCP::Tools.new(notes, db), notes, db, id
  end
end

private def lmw_read(tools : Burl::MCP::Tools, id : Int64) : JSON::Any
  JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{id}}))))
end

# A base-relative whole write through burl-mcp that changes the middle line.
private def lmw_write(tools : Burl::MCP::Tools, id : Int64, read : JSON::Any, line : String) : JSON::Any
  texts = ["milk", line, "bread"]
  lines = read["blocks"].as_a.map_with_index do |block, i|
    %({"stable_id":#{(block.as_s? || block["stable_id"].as_s).to_json},"text":#{texts[i].to_json}})
  end
  JSON.parse(tools.call("burl_note_set_body",
    JSON.parse(%({"id":#{id},"lines":[#{lines.join(',')}],"base":#{read["hash"].as_s.to_json}}))))
end

# The window's save of the middle line, from the lines it loaded.
private def lmw_save(notes : Burl::Notes, id : Int64, base : Array(Burl::Blocks::Block), line : String) : Nil
  buffer = base.map_with_index { |block, i| {block.stable_id.as(String?), i == 1 ? line : block.text} }
  notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
end

# Home changes the middle line to `here` and a copy to `there`; the copy is
# then merged into home. What home reads, and how many conflicts wait.
private def lmw_merge(here : String, there : String) : {String, Int32}
  got = {"", 0}
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    id = notes.create(nil, "List", body: LMW_BASE).id
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        blocks = Burl::Blocks.new(copy.db)
        blocks.set_text(blocks.of(id)[1].stable_id, there)
        copy.save
      ensure
        copy.close
      end
      blocks = Burl::Blocks.new(home.db)
      blocks.set_text(blocks.of(id)[1].stable_id, here)
      home.save
      result = home.import_from!(copy_path)
      got = {notes.find(id).not_nil!.body, result.conflict_count.to_i}
    end
  end
  got
end

describe "two writers who change one word of a note" do
  it "queues the second of two burl-mcp writes made from one read" do
    lmw_with_note do |tools, notes, db, id|
      read = lmw_read(tools, id)
      lmw_write(tools, id, read, "12 eggs")
      result = lmw_write(tools, id, read, "6 eggs")
      result["merge"]["conflicts"].should eq(1)
      notes.find(id).not_nil!.body.should eq("milk\n12 eggs\nbread")
      queued = Burl::WriteConflicts.pending(db)
      queued.map { |row| {row.base_text, row.mine_text, row.theirs_text} }
        .should eq([{"2 eggs", "12 eggs", "6 eggs"}])
    end
  end

  it "queues a burl-mcp write that follows the window's save" do
    lmw_with_note do |tools, notes, db, id|
      read = lmw_read(tools, id)
      lmw_save(notes, id, notes.blocks.of(id), "12 eggs")
      lmw_write(tools, id, read, "6 eggs")["merge"]["conflicts"].should eq(1)
      notes.find(id).not_nil!.body.should eq("milk\n12 eggs\nbread")
      Burl::WriteConflicts.pending_count(db).should eq(1)
    end
  end

  it "queues a window's save that follows a burl-mcp write" do
    lmw_with_note do |tools, notes, db, id|
      read = lmw_read(tools, id)
      loaded = notes.blocks.of(id)
      lmw_write(tools, id, read, "6 eggs")
      lmw_save(notes, id, loaded, "12 eggs")
      notes.find(id).not_nil!.body.should eq("milk\n12 eggs\nbread")
      Burl::WriteConflicts.pending_count(db).should eq(1)
    end
  end

  it "queues a merge of two copies, whichever copy holds which change" do
    lmw_merge("12 eggs", "6 eggs").should eq({"milk\n12 eggs\nbread", 1})
    lmw_merge("6 eggs", "12 eggs").should eq({"milk\n6 eggs\nbread", 1})
  end

  it "still combines a merge of changes to different words" do
    lmw_merge("2 big eggs", "2 eggs please").should eq({"milk\n2 big eggs please\nbread", 0})
    lmw_merge("2 eggs please", "2 big eggs").should eq({"milk\n2 big eggs please\nbread", 0})
  end
end
