require "./spec_helper"
require "../src/burl/mcp"

# Open 351, plan note 253's S-struct: one `burl.notes.<verb>` span per
# structural change, naming the note and its parents by stable id
# (ADR-0044 §3 as amended 2026-09-26), and none for a body edit.

private def collecting(&) : Array(Burl::OTel::Span)
  collected = [] of Burl::OTel::Span
  sink = ->(span : Burl::OTel::Span) { collected << span; nil }
  Burl::Trace.with_tracer(Burl::OTel::Tracer.new(sink)) do
    yield
  end
  collected
end

private def structural(spans : Array(Burl::OTel::Span)) : Array(Burl::OTel::Span)
  spans.select(&.name.starts_with?("burl.notes."))
end

private def only(spans : Array(Burl::OTel::Span), name : String) : Burl::OTel::Span
  found = structural(spans)
  found.map(&.name).should eq [name]
  found.first
end

describe "structural note spans (Open 351)" do
  it "names a moved note and both of its parents" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from = notes.create(nil, "From")
      to = notes.create(nil, "To")
      moved = notes.create(from.id, "Moved")

      span = only(collecting { notes.move(moved.id, to.id, "m") }, "burl.notes.move")
      span.attributes["burl.note.stable_id"].should eq moved.stable_id
      span.attributes["burl.note.old_parent_stable_id"].should eq from.stable_id
      span.attributes["burl.note.new_parent_stable_id"].should eq to.stable_id

      # To the top level, where parent_id is NULL.
      span = only(collecting { notes.move(moved.id, nil, "n") }, "burl.notes.move")
      span.attributes["burl.note.old_parent_stable_id"].should eq to.stable_id
      span.attributes["burl.note.new_parent_stable_id"].should eq Burl::Notes::TRACE_ROOT
    end
  end

  it "names a created note and its parent" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      parent = notes.create(nil, "Parent")
      created = nil
      span = only(collecting { created = notes.create(parent.id, "Child") }, "burl.notes.create")
      span.attributes["burl.note.stable_id"].should eq created.not_nil!.stable_id
      span.attributes["burl.note.new_parent_stable_id"].should eq parent.stable_id
    end
  end

  it "names a deleted note and the parent it was under, read before the row goes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      parent = notes.create(nil, "Parent")
      doomed = notes.create(parent.id, "Doomed")
      span = only(collecting { notes.delete(doomed.id) }, "burl.notes.delete")
      span.attributes["burl.note.stable_id"].should eq doomed.stable_id
      span.attributes["burl.note.old_parent_stable_id"].should eq parent.stable_id
    end
  end

  it "names a restored note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Back")
      notes.delete(note.id)
      span = only(collecting { notes.restore(note) }, "burl.notes.restore")
      span.attributes["burl.note.stable_id"].should eq note.stable_id
      span.attributes["burl.note.new_parent_stable_id"].should eq Burl::Notes::TRACE_ROOT
    end
  end

  it "names an archived note with the direction as a boolean" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Old")
      span = only(collecting { notes.set_archived(note.id, true) }, "burl.notes.set_archived")
      span.attributes["burl.note.stable_id"].should eq note.stable_id
      span.attributes["burl.note.archived"].should eq true
    end
  end

  # ADR-0044 §3 still refuses titles: the amendment admits stable ids
  # and nothing else.
  it "names a renamed note and neither of its titles" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "qzx-old-title-7f3a")
      span = only(collecting { notes.rename(note.id, "qzx-new-title-9c1e") }, "burl.notes.rename")
      span.attributes["burl.note.stable_id"].should eq note.stable_id
      span.attributes.each do |key, value|
        key.should_not contain("title")
        value.to_s.should_not contain("qzx-")
      end
    end
  end

  # Paul's "just structure": the absence control for every example
  # above, on the same notes and the same collecting tracer.
  it "emits no structural span for a body edit" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Body")
      spans = collecting { notes.set_body(note.id, "new text") }
      structural(spans).should be_empty
    end
  end

  it "nests an MCP move under the burl.mcp.tool span that caused it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from = notes.create(nil, "From")
      to = notes.create(nil, "To")
      moved = notes.create(from.id, "Moved")
      protocol = Burl::MCP::Protocol.new(Burl::MCP::Tools.new(notes, db))

      spans = collecting do
        protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
                             %("params":{"name":"burl_note_move","arguments":) +
                             %({"id":#{moved.id},"parent_id":#{to.id}}}}))
      end

      move = only(spans, "burl.notes.move")
      move.attributes["burl.note.stable_id"].should eq moved.stable_id
      move.attributes["burl.note.new_parent_stable_id"].should eq to.stable_id
      tool = spans.find(&.name.==("burl.mcp.tool")).not_nil!
      move.parent_span_id.should eq tool.span_id
      move.trace_id.should eq tool.trace_id

      # And the parent is scoped to the call: a Notes call after it is a
      # root again.
      after = only(collecting { notes.move(moved.id, from.id, "z") }, "burl.notes.move")
      after.parent_span_id.should be_nil
    end
  end
end
