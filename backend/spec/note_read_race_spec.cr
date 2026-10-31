require "./spec_helper"
require "../src/burl/mcp"

# Plan 409's backlog (burl-support, 2026-10-31): burl_note_read took its
# text and line ids from one query and its `hash` from a later one, so a
# person's write landing between the two gave a read whose hash names a
# newer version than the text it answers with. These examples put a
# person's insertion in exactly that window, and measure what a write
# made from that read does.

# A person's line inserted at the top of the note just before the read
# takes the note's hash.
private class InsertsBeforeHash < Burl::Notes
  property armed = false

  def find_with_hash(id : Int64) : {Burl::Note, String?}?
    if armed
      self.armed = false
      blocks.insert(id, "the person's new line", before: blocks.of(id).first.ordinal)
    end
    super
  end
end

private BODY = "first\nsecond\nthird"

private def with_racing_notes(&)
  with_test_db do |db|
    notes = InsertsBeforeHash.new(db.db)
    note = notes.create(nil, "Note", body: BODY)
    yield Burl::MCP::Tools.new(notes, db), notes, note.id
  end
end

private def racy_read(tools : Burl::MCP::Tools, notes : InsertsBeforeHash, id : Int64) : JSON::Any
  notes.armed = true
  read = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{id}}))))
  notes.armed.should be_false # the fixture fired
  read
end

describe "burl_note_read during a person's write" do
  it "answers with the hash of the version its text and ids came from" do
    with_racing_notes do |tools, notes, id|
      read = racy_read(tools, notes, id)
      version = notes.blocks_at(id, read["hash"].as_s).not_nil!
      version.map(&.text).join('\n').should eq(read["body"].as_s)
      version.map(&.stable_id).should eq(read["blocks"].as_a.map(&.as_s))
    end
  end

  it "lets a line write with that hash change the line the agent meant (measured both before and after the fix)" do
    with_racing_notes do |tools, notes, id|
      read = racy_read(tools, notes, id)
      lines = read["body"].as_s.split('\n')
      sid = read["blocks"][lines.index!("second")].as_s
      tools.call("burl_note_set_line", JSON.parse(%({"id":#{id},"stable_id":"#{sid}","text":"SECOND","base":"#{read["hash"].as_s}"})))
      notes.find(id).not_nil!.body.should eq("the person's new line\nfirst\nSECOND\nthird")
    end
  end

  it "keeps the person's line when the agent rewrites the body it read, with that hash as base" do
    with_racing_notes do |tools, notes, id|
      read = racy_read(tools, notes, id)
      lines = read["body"].as_s.split('\n').zip(read["blocks"].as_a.map(&.as_s)).map do |(text, sid)|
        {stable_id: sid, text: text == "third" ? "THIRD" : text}
      end
      tools.call("burl_note_set_body", JSON.parse({"id" => id, "lines" => lines, "base" => read["hash"].as_s}.to_json))
      notes.find(id).not_nil!.body.should eq("the person's new line\nfirst\nsecond\nTHIRD")
    end
  end
end

# A note's live object swapped for its edge-less twin, which does not
# parse, as `unreadable_note_actions_spec.cr`'s `ua_damage!` does; the
# rows are untouched.
private def rr_damage!(db : Burl::Database, note_id : Int64) : Nil
  body = db.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                         "WHERE nh.note_id = ?", note_id, as: String)
  hash = Burl::Merkle.digest(Burl::Merkle.preimage(body, [] of String))
  db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
    Burl::Merkle.bin(hash), body.bytesize, body
  db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(hash), note_id
  db.merkle.update_root!
  db.merkle.unreadable_note_reason(hash).not_nil!.should contain("edge(s)")
end

describe "burl_note_read of one version" do
  it "reads a note whose stored object is damaged from its intact rows, and says it is unreadable" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Damaged", body: BODY)
      rr_damage!(db, note.id)
      read = JSON.parse(Burl::MCP::Tools.new(notes, db).call("burl_note_read", JSON.parse(%({"id":#{note.id}}))))
      read["body"].as_s.should eq(BODY)
      read["blocks"].as_a.map(&.as_s).should eq(notes.blocks.of(note.id).map(&.stable_id))
      read["unreadable"].as_s.should contain("cannot read")
    end
  end

  it "reads a section from the version its hash names when a person writes during the read" do
    with_test_db do |db|
      notes = InsertsBeforeHash.new(db.db)
      note = notes.create(nil, "Plan", body: "# A\none\n# B\ntwo")
      tools = Burl::MCP::Tools.new(notes, db)
      notes.armed = true
      read = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{note.id},"section":"B"}))))
      notes.armed.should be_false
      version = notes.blocks_at(note.id, read["hash"].as_s).not_nil!
      read["body"].as_s.should eq("# B\ntwo")
      read["from"].as_i.should eq(version.index! { |b| b.text == "# B" })
      read["blocks"].as_a.map(&.as_s).should eq(version[read["from"].as_i, 2].map(&.stable_id))
    end
  end
end

# The mirror window: a person's line inserted just after the read takes
# the note's hash, before it reads the lines.
private class InsertsAfterHash < Burl::Notes
  property armed = false

  def find_with_hash(id : Int64) : {Burl::Note, String?}?
    found = super
    if armed
      self.armed = false
      blocks.insert(id, "the person's new line", before: blocks.of(id).first.ordinal)
    end
    found
  end
end

describe "burl_note_read when a person writes just after it takes the hash" do
  it "answers with the text and ids of the version the hash names, not the newer lines" do
    with_test_db do |db|
      notes = InsertsAfterHash.new(db.db)
      note = notes.create(nil, "Note", body: BODY)
      tools = Burl::MCP::Tools.new(notes, db)
      notes.armed = true
      read = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{note.id}}))))
      notes.armed.should be_false
      read["body"].as_s.should eq(BODY)
      version = notes.blocks_at(note.id, read["hash"].as_s).not_nil!
      version.map(&.stable_id).should eq(read["blocks"].as_a.map(&.as_s))
      # And the person's line, written after the read, is in the note.
      notes.find(note.id).not_nil!.body.should start_with("the person's new line\n")
    end
  end
end

describe "burl_note_read of a section when a person writes just after it takes the hash" do
  it "finds the section in the version the hash names, so the page is that section's lines" do
    with_test_db do |db|
      notes = InsertsAfterHash.new(db.db)
      note = notes.create(nil, "Plan", body: "# A\none\n# B\ntwo")
      tools = Burl::MCP::Tools.new(notes, db)
      notes.armed = true
      read = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{note.id},"section":"B"}))))
      notes.armed.should be_false
      read["body"].as_s.should eq("# B\ntwo")
      read["from"].as_i.should eq(2)
    end
  end
end
