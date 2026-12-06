require "./spec_helper"
require "../src/burl/mcp"
require "../src/burl/force_align"

# Plan 2052, FORCEALIGN (Paul, 2026-12-05, answer A: "line it up by text;
# only lines that really differ are filed"). A forced whole body names no
# line ids. It used to pair sent line i with the note's line i, so one
# added line put every later line on its neighbor.

private def with_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes, db
  end
end

private def force_body(tools : Burl::MCP::Tools, note : Burl::Note, body : String) : JSON::Any
  line = %({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
         %("params":{"name":"burl_note_set_body","arguments":{"id":#{note.id},"body":#{body.to_json},"force":true}}})
  result = JSON.parse(Burl::MCP::Protocol.new(tools).handle_line(line).not_nil!)["result"]
  text = result["content"][0]["text"].as_s
  fail "burl_note_set_body refused: #{text}" if result["isError"]?.try(&.as_bool)
  JSON.parse(text)
end

# Each open conflict as {the line's text, the version sent}.
private def filed(db : Burl::Database, note : Burl::Note) : Array({String, String})
  Burl::WriteConflicts.pending_for_note(db, note.id).map { |row| {row.mine_text, row.theirs_text} }
end

# Note 1750 on 2026-11-24 before the forced write (the block objects its
# 14:19 write stored), and the body the forced write sent (rows 3-10's
# theirs_text, in order).
private module ForceAlign1750Fixture
  NOTE = [
    "worktree: ~/repos/burl-lane-affinemap",
    "(A) red first: show the 52 unjudged sites unnamed on master e8bbddd3 affine.sh",
    "(B) read the specs; write mutation/affine-map.tsv",
    "(C) affine.sh consults the map after basename and ancestor rules fail",
    "(D) selftest: mapped spec exists, mapped source exists, sites named",
    "(E) list the 6 non-compiling affine files with reasons, unmapped",
    "(F) box selftest, just lint, just shape, quote rcs",
    "(G) remove box ~/mut, handoff note",
  ]
  SENT = [
    "x 2026-11-24 red first: master e8bbddd3 names 6 of the 52, 46 none",
    "x 2026-11-24 specs read; mutation/affine-map.tsv written (16 entries)",
    "x 2026-11-24 affine.sh consults the map after basename and ancestor rules",
    "x 2026-11-24 selftest-affine.sh, wired into burl-mutation-selftest",
    "x 2026-11-24 6 non-compiling listed (IdentitySpecAgent in identity_spec.cr), unmapped",
    "x 2026-11-24 box selftest rc 0, just lint rc 0, just shape rc 0; commit 479f97c4",
    "x 2026-11-24 handoff 1755",
    "left undone: box ~/mut not found under nixbuilder, other login unknown (handoff 1755); " \
    "router_draw/pairs_draw/input, frame_shot have no spec to map",
  ]
end

describe "FORCEALIGN: a forced whole body is lined up by text" do
  it "one line added at the top files nothing" do
    with_tools do |tools, notes, db|
      note = notes.create(nil, "top", body: "alpha\nbeta\ngamma")
      reply = force_body(tools, note, "new\nalpha\nbeta\ngamma")

      filed(db, note).should be_empty
      reply["merge"]["conflicts"].as_i.should eq 0
      notes.find(note.id).not_nil!.body.should eq "new\nalpha\nbeta\ngamma"
    end
  end

  it "one line added in the middle files nothing" do
    with_tools do |tools, notes, db|
      note = notes.create(nil, "middle", body: "alpha\nbeta\ngamma")
      force_body(tools, note, "alpha\nnew\nbeta\ngamma")

      filed(db, note).should be_empty
      notes.find(note.id).not_nil!.body.should eq "alpha\nnew\nbeta\ngamma"
    end
  end

  it "one line changed files exactly that line" do
    with_tools do |tools, notes, db|
      note = notes.create(nil, "changed", body: "alpha\nbeta\ngamma")
      force_body(tools, note, "alpha\nsomething else entirely\ngamma")

      filed(db, note).should eq [{"beta", "something else entirely"}]
      notes.find(note.id).not_nil!.body.should eq "alpha\nbeta\ngamma"
    end
  end

  it "note 1750 replays as 7 conflicts, each on its own task, the worktree line kept and one line new" do
    with_tools do |tools, notes, db|
      note = notes.create(nil, "TODO reint affine-fallback", body: ForceAlign1750Fixture::NOTE.join("\n"), format: "todotxt")
      force_body(tools, note, ForceAlign1750Fixture::SENT.join("\n"))

      filed(db, note).should eq ForceAlign1750Fixture::NOTE[1..].zip(ForceAlign1750Fixture::SENT[0, 7])
      notes.find(note.id).not_nil!.body.should eq((ForceAlign1750Fixture::NOTE + [ForceAlign1750Fixture::SENT.last]).join("\n"))
    end
  end
end

describe Burl::ForceAlign do
  it "pairs a ticked task with the task it ticks" do
    Burl::ForceAlign.similarity("(B) read the specs", "x 2026-11-24 read the specs").should eq 1.0
  end

  it "finds nothing alike in lines with no word in common" do
    Burl::ForceAlign.similarity("worktree: ~/repos/burl-lane-affinemap", "x 2026-11-24 handoff 1755").should eq 0.0
  end

  it "keeps a common start and end in place" do
    Burl::ForceAlign.pair(%w[a b c d], %w[a x b c d]).should eq [0, nil, 1, 2, 3]
  end
end
