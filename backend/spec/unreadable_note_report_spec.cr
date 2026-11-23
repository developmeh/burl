require "./spec_helper"
require "../src/burl/cli"
require "../src/burl/mcp"

# Plan 280 (lane-unreadname). After burl-ui stopped crashing on a note
# whose live object, in this build's own tag, does not parse (frame A of
# REVIEW note 989), the other two readers still said nothing useful about
# it. Measured on master 893bea61 with an edge-less twin in each tag:
# `burl-backend stats` was an unhandled `Merkle::Error`, exit 1;
# `burl_note_read` answered as if nothing were wrong; and a base-relative
# write with that read's hash was refused as "not a note object", which it
# is. Each now names the note with the one sentence burl-ui's footer says
# (`Merkle.unreadable_note_sentence`), as burl-coordinator ruled.

# "Parent" (two lines, children "Child A" and "Child B") and "Other".
# Yields the db, Parent's id and the edge-less twin's hash once it is live.
private def ur_with_damaged(tag : String = Burl::Merkle::NOTE_TAG, guided : Bool = false, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    parent = notes.create(nil, "Parent", "line one\nline two")
    notes.create(parent.id, "Child A", "a")
    notes.create(parent.id, "Child B", "b")
    notes.create(nil, "Other", "o")
    Burl::Guidance.new(db.db).set(parent.id, ["be brief"]) if guided
    body = db.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                           "WHERE nh.note_id = ?", parent.id, as: String)
    twin = "#{tag.bytesize}:#{tag}," + body.byte_slice(body.index(',').not_nil! + 1)
    hash = Burl::Merkle.digest(Burl::Merkle.preimage(twin, [] of String))
    db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
      Burl::Merkle.bin(hash), twin.bytesize, twin
    db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(hash), parent.id
    # The fixture fired: the live object does not parse.
    db.merkle.unreadable_note_reason(hash).not_nil!.should contain("edge(s)")
    yield db, parent.id, hash
  end
end

private def ur_sentence(id : Int64) : String
  %(note #{id} "Parent" is stored in a form this burl cannot read)
end

private def ur_args(json : String) : JSON::Any
  JSON.parse(json)
end

describe "the sentence for a note burl cannot read" do
  it "spells the title as inspect does" do
    Burl::Merkle.unreadable_note_sentence(4, %(say "hi"\nthen)).should eq(
      %(note 4 "say \\"hi\\"\\nthen" is stored in a form this burl cannot read))
  end
end

describe "burl-backend stats over a note burl cannot read" do
  Burl::Merkle.note_tags.each do |tag|
    it "reports it in #{tag} and names it, rather than raising" do
      ur_with_damaged(tag) do |db, parent_id, hash|
        stats = Burl::Stats.of(db)
        row = stats.body_mismatches.find { |r| r.note_id == parent_id }.not_nil!
        row.reason.should eq(Burl::Merkle::BodyMismatch::Reason::Unreadable)
        row.hash.should eq(hash)
        stats.unreadable_notes.size.should eq(1)
        found = stats.unreadable_notes.first
        found.note_id.should eq(parent_id)
        found.title.should eq("Parent")
        found.message.should eq(ur_sentence(parent_id))
        found.reason.should contain("edge(s)")
      end
    end
  end

  it "says it in the JSON, beside body_mismatches, and exits 0" do
    ur_with_damaged do |db, parent_id, _hash|
      buffer = IO::Memory.new
      Burl::CLI.render_stats(Burl::Stats.of(db), buffer).should eq(Burl::CLI::OK)
      json = JSON.parse(buffer.to_s)
      json["body_mismatches"]["notes"].as_a.map { |n| n["reason"].as_s }.should contain("unreadable")
      listed = json["unreadable_notes"].as_a
      listed.size.should eq(1)
      listed[0]["id"].as_i64.should eq(parent_id)
      listed[0]["title"].as_s.should eq("Parent")
      listed[0]["message"].as_s.should eq(ur_sentence(parent_id))
      listed[0]["reason"].as_s.should contain("edge(s)")
    end
  end

  it "lists none for a healthy notebook, and still says so" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Fine", "ok")
      buffer = IO::Memory.new
      Burl::CLI.render_stats(Burl::Stats.of(db), buffer).should eq(Burl::CLI::OK)
      JSON.parse(buffer.to_s)["unreadable_notes"].as_a.should be_empty
    end
  end
end

describe "burl-mcp over a note burl cannot read" do
  it "reads it, with its text and an unreadable field naming it" do
    ur_with_damaged do |db, parent_id, hash|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      read = JSON.parse(tools.call("burl_note_read", ur_args(%({"id":#{parent_id}}))))
      read["body"].as_s.should eq("line one\nline two")
      read["hash"].as_s.should eq(hash)
      read["unreadable"].as_s.should eq(ur_sentence(parent_id))
    end
  end

  it "has no unreadable field on a healthy note" do
    ur_with_damaged do |db, parent_id, _hash|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      other = Burl::Notes.new(db.db).all.find { |n| n.title == "Child A" }.not_nil!
      read = JSON.parse(tools.call("burl_note_read", ur_args(%({"id":#{other.id}}))))
      read.as_h.has_key?("unreadable").should be_false
      read["hash"].as_s.should_not be_empty
      parent_id.should_not eq(other.id)
    end
  end

  # The read's hash, sent back as a base: the same refusal as before, now
  # naming the note and the way out -- append first, and force with what
  # it costs (burl-coordinator's ruling).
  it "refuses a base-relative write against it, naming the note and the way out" do
    ur_with_damaged do |db, parent_id, hash|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      line_id = Burl::Notes.new(db.db).blocks.of(parent_id).first.stable_id
      error = expect_raises(Burl::MCP::Tools::ToolFailure) do
        tools.call("burl_note_set_line", ur_args(
          %({"id":#{parent_id},"stable_id":"#{line_id}","text":"line ONE","base":"#{hash}"})))
      end
      message = error.message.not_nil!
      message.should start_with("#{ur_sentence(parent_id)} (")
      message.should contain("edge(s)")
      message.should end_with("; burl_note_append, or a write with force: true (which keeps the text that is there and files yours as proposals), " \
                              "rewrites it from its rows")
      Burl::Notes.new(db.db).find(parent_id).not_nil!.body.should eq("line one\nline two")
      db.merkle.hash_of(parent_id).should eq(hash)
    end
  end

  # Both ways out the refusal names do what it says.
  it "is repaired by the append the refusal names" do
    ur_with_damaged do |db, parent_id, hash|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      tools.call("burl_note_append", ur_args(%({"id":#{parent_id},"text":"line three"})))
      repaired = db.merkle.hash_of(parent_id).not_nil!
      repaired.should_not eq(hash)
      db.merkle.unreadable_note_reason(repaired).should be_nil
    end
  end

  it "is repaired by a forced write" do
    ur_with_damaged do |db, parent_id, hash|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      tools.call("burl_note_set_body", ur_args(%({"id":#{parent_id},"body":"line one\\nline 2","force":true})))
      repaired = db.merkle.hash_of(parent_id).not_nil!
      repaired.should_not eq(hash)
      db.merkle.unreadable_note_reason(repaired).should be_nil
    end
  end

  # "not a note object" stays only where it is true: an object of another
  # kind in the base. And another note's damaged object is not named as
  # this note.
  it "keeps its other refusals accurate" do
    ur_with_damaged do |db, parent_id, hash|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      other = Burl::Notes.new(db.db).all.find { |n| n.title == "Other" }.not_nil!
      line_id = Burl::Notes.new(db.db).blocks.of(other.id).first.stable_id
      block_hash = db.db.query_one("SELECT lower(hex(hash)) FROM objects WHERE kind = 'block' LIMIT 1", as: String)
      error = expect_raises(Burl::MCP::Tools::ToolFailure) do
        tools.call("burl_note_set_line", ur_args(
          %({"id":#{other.id},"stable_id":"#{line_id}","text":"x","base":"#{block_hash}"})))
      end
      error.message.not_nil!.should contain("is in the object store but is not a note object")
      error = expect_raises(Burl::MCP::Tools::ToolFailure) do
        tools.call("burl_note_set_line", ur_args(
          %({"id":#{other.id},"stable_id":"#{line_id}","text":"x","base":"#{hash}"})))
      end
      error.message.not_nil!.should start_with("#{hash} is a note object this burl cannot read (")
      error.message.not_nil!.should_not contain(%("Parent"))
      parent_id.should_not eq(other.id)
    end
  end
end

# The three say one sentence: the CLI's JSON and the MCP read here, and
# burl-ui's footer in `ui/spec/unreadable_note_select_spec.cr`, each
# compared with `Merkle.unreadable_note_sentence`.
describe "one sentence across the CLI and the MCP" do
  it "is the same string in both" do
    ur_with_damaged do |db, parent_id, _hash|
      buffer = IO::Memory.new
      Burl::CLI.render_stats(Burl::Stats.of(db), buffer)
      cli = JSON.parse(buffer.to_s)["unreadable_notes"][0]["message"].as_s
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      mcp = JSON.parse(tools.call("burl_note_read", ur_args(%({"id":#{parent_id}}))))["unreadable"].as_s
      cli.should eq(mcp)
      cli.should eq(Burl::Merkle.unreadable_note_sentence(parent_id, "Parent"))
    end
  end
end

# burl-support's break pass on 09d6a88f: two more places a client meets
# the damaged object.
describe "burl-mcp's other answers about a note burl cannot read" do
  # A grep hands out the hash a write takes as its base, so it names the
  # damage as the read does.
  it "names it in a grep, and not on a healthy note" do
    ur_with_damaged do |db, parent_id, hash|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      grep = JSON.parse(tools.call("burl_note_grep", ur_args(%({"id":#{parent_id},"pattern":"line"}))))
      grep["hash"].as_s.should eq(hash)
      grep["unreadable"].as_s.should eq(ur_sentence(parent_id))
      other = Burl::Notes.new(db.db).all.find { |n| n.title == "Child A" }.not_nil!
      healthy = JSON.parse(tools.call("burl_note_grep", ur_args(%({"id":#{other.id},"pattern":"a"}))))
      healthy.as_h.has_key?("unreadable").should be_false
    end
  end

  # The note has its own guidance rows; its object, which would name the
  # guidance object, cannot be read. "own: false" would tell a model the
  # note sets no rules while the cascade is blocked on them.
  it "says the guidance is the note's own, and not accepted" do
    ur_with_damaged(guided: true) do |db, parent_id, _hash|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      read = JSON.parse(tools.call("burl_note_read", ur_args(%({"id":#{parent_id}}))))
      read["unreadable"].as_s.should eq(ur_sentence(parent_id))
      read["guidance"]["own"].as_bool.should be_true
      read["guidance"]["accepted"].as_bool.should be_false
    end
  end
end
