require "./spec_helper"
require "../src/burl/mcp"

# Plan 280 BODYIDSHIFT (ruled by burl-coordinator, 2026-11-19): a
# whole-body write that adds or removes a line used to hand every later
# line its neighbour's stable id, because `Notes#merge_body` pairs ids by
# index (ADR-0016 part 3, kept). Callers that change the line count now
# pass ids through `Notes#merge_body_lines`, and `merge_body` refuses a
# body of another length.

private def bis_lines(notes : Burl::Notes, id : Int64) : Array({String, String})
  notes.blocks.of(id).map { |b| {b.text, b.stable_id} }
end

private def bis_todo(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    n = notes.create(nil, "T", format: "todotxt", body: "one\ntwo\nthree")
    ids = notes.blocks.of(n.id).map(&.stable_id)
    notes.annotate(n.id, ids[1], "on two", "spec")
    yield Burl::MCP::Tools.new(notes, db), notes, n.id, ids
  end
end

private def bis_remark_line(notes : Burl::Notes, id : Int64) : String?
  anchor = notes.annotations(id).first.line_stable_id
  notes.blocks.of(id).find { |b| b.stable_id == anchor }.try(&.text)
end

describe "a task created mid-list keeps every other line's identity (BODYIDSHIFT)" do
  it "keeps the ids and the remark when a task is created before line 0" do
    # Predicted: one, two, three keep their ids; the new line has a fresh
    # one; the remark "on two" stays on "two". Before the fix it moved to
    # "one" (measured on the shipped burl_task_create).
    bis_todo do |tools, notes, id, ids|
      tools.call("burl_task_create", JSON.parse(%({"note_id":#{id},"text":"zero","before_line":0})))
      after = bis_lines(notes, id)
      after.map(&.[0]).should eq(["#{Burl::TaskDates.today} zero", "one", "two", "three"])
      after[1..].map(&.[1]).should eq(ids)
      ids.includes?(after[0][1]).should be_false
      bis_remark_line(notes, id).should eq("two")
    end
  end

  it "keeps them for a task appended at the end, and for one created under a parent" do
    bis_todo do |tools, notes, id, ids|
      tools.call("burl_task_create", JSON.parse(%({"note_id":#{id},"text":"four"})))
      bis_lines(notes, id)[0, 3].map(&.[1]).should eq(ids)
      tools.call("burl_task_create", JSON.parse(%({"note_id":#{id},"text":"child","parent_line":0})))
      after = bis_lines(notes, id)
      after.select { |(t, _)| {"one", "two", "three"}.includes?(t) }.map(&.[1]).should eq(ids)
      bis_remark_line(notes, id).should eq("two")
    end
  end
end

describe "Notes#merge_body refuses a body that changes the line count (BODYIDSHIFT)" do
  it "raises LineCountChanged for a delete and for an insert, and writes nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      n = notes.create(nil, "N", body: "L1\nL2\nL3")
      before = bis_lines(notes, n.id)
      base = notes.blocks.of(n.id)
      expect_raises(Burl::Notes::LineCountChanged, /from 3 to 2 lines/) { notes.merge_body(n.id, "L1\nL3", base) }
      expect_raises(Burl::Notes::LineCountChanged, /from 3 to 4 lines/) { notes.merge_body(n.id, "L1\nNEW\nL2\nL3", base) }
      bis_lines(notes, n.id).should eq(before)
    end
  end

  it "still merges a body that rewrites lines in place, keeping every id" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      n = notes.create(nil, "N", body: "L1\nL2\nL3")
      ids = notes.blocks.of(n.id).map(&.stable_id)
      notes.merge_body(n.id, "L1\nL2 edited\nL3", notes.blocks.of(n.id))
      bis_lines(notes, n.id).should eq([{"L1", ids[0]}, {"L2 edited", ids[1]}, {"L3", ids[2]}])
    end
  end
end
