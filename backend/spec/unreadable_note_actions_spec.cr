require "./spec_helper"
require "../src/burl/cli"
require "../src/burl/mcp"
require "../src/burl/serve"

# Plan 280 (lane-unreadactions). A note can have a damaged stored object:
# its live object, in a note tag this build reads, does not parse.
# lane-openbad and lane-unreadname made burl-ui's footer, `stats` and the
# MCP read name such a note with `Merkle.unreadable_note_sentence`. The
# actions over it still did not. Measured on master eaf0d3c7: the
# conflict queue (`Conflicts.pending`, `#resolve!`, `burl_conflict_list`),
# every drain and `burl_merge_report` raised a bare `Merkle::Error` naming
# edge counts. A damaged note in home broke every drain, including drains
# that never touch it. `Guidance#accept!` returned nil, so the CLI said
# the note "carries no guidance", which is false.

# Swaps `note_id`'s live object for its edge-less twin, which names blocks
# and children it has no edges for, and republishes the live root so the
# tree a drain walks names it too. Returns the twin's hash.
private def ua_damage!(db : Burl::Database, note_id : Int64) : String
  body = db.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                         "WHERE nh.note_id = ?", note_id, as: String)
  hash = Burl::Merkle.digest(Burl::Merkle.preimage(body, [] of String))
  db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
    Burl::Merkle.bin(hash), body.bytesize, body
  db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(hash), note_id
  db.merkle.update_root!
  # The fixture fired: the note's live object does not parse, and the live
  # tree names it.
  db.merkle.unreadable_note_reason(hash).not_nil!.should contain("edge(s)")
  db.merkle.root_children(db.merkle.root_hash).should contain(hash)
  hash
end

private def ua_sentence(id : Int64, title : String) : String
  %(note #{id} #{title.inspect} is stored in a form this burl cannot read)
end

# Home with "Alpha" (three lines) and "Other", published to a copy. Both
# sides rename Alpha and rewrite its first line, so a drain queues one
# note-scalar row and one block row. Yields before the drain.
private def ua_diverged(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      other = notes.create(nil, "Other", body: "o")
      home.save
      home.publish_copy_to(copy_path)
      sid = Burl::Blocks.new(home.db).of(alpha.id)[0].stable_id
      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_notes.rename(copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!.id, "Alpha theirs")
        Burl::Blocks.new(copy.db).set_text(sid, "THEIRS on the train")
      ensure
        copy.save
        copy.close
      end
      notes.rename(alpha.id, "Alpha mine")
      Burl::Blocks.new(home.db).set_text(sid, "MINE at the desk")
      home.save
      yield home, copy_path, alpha.id, other.id
    end
  end
end

# `ua_diverged`, drained, with Alpha then damaged: the queue's two rows
# are about a note whose live object does not parse.
private def ua_queued_then_damaged(&)
  ua_diverged do |home, copy_path, alpha_id, _other_id|
    home.import_from!(copy_path).conflict_count.should eq(2)
    ua_damage!(home, alpha_id)
    home.save
    yield home, alpha_id
  end
end

private def ua_tools(db : Burl::Database) : Burl::MCP::Tools
  Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
end

private def ua_cli(argv : Array(String)) : {Int32, String, String}
  stdout = IO::Memory.new
  stderr = IO::Memory.new
  code = Burl::CLI.run(argv, stdout, stderr)
  {code, stdout.to_s, stderr.to_s}
end

describe "the conflict queue over a note burl cannot read" do
  it "names the note when the queue is read" do
    ua_queued_then_damaged do |home, alpha_id|
      error = expect_raises(Burl::Merkle::UnreadableNote) { Burl::Conflicts.pending(home) }
      error.note_id.should eq(alpha_id)
      error.sentence.should eq(ua_sentence(alpha_id, "Alpha mine"))
      error.message.not_nil!.should start_with(ua_sentence(alpha_id, "Alpha mine"))
      error.message.not_nil!.should contain("edge(s)")
    end
  end

  it "names the note when a row is resolved, scalar or block, and writes nothing" do
    ua_queued_then_damaged do |home, alpha_id|
      rows = home.db.query_all("SELECT id FROM merge_conflicts ORDER BY id", as: Int64)
      rows.size.should eq(2)
      rows.each do |id|
        error = expect_raises(Burl::Merkle::UnreadableNote) do
          Burl::Conflicts.resolve!(home, id, Burl::Conflicts::Resolution::Theirs)
        end
        error.sentence.should eq(ua_sentence(alpha_id, "Alpha mine"))
      end
      home.db.scalar("SELECT COUNT(*) FROM merge_conflicts WHERE resolution IS NULL").should eq(2)
    end
  end

  it "says the sentence through burl_conflict_list" do
    ua_queued_then_damaged do |home, alpha_id|
      error = expect_raises(Burl::Merkle::Error) { ua_tools(home).call("burl_conflict_list", JSON.parse("{}")) }
      error.message.not_nil!.should contain(ua_sentence(alpha_id, "Alpha mine"))
    end
  end

  it "says the sentence on one line from `conflicts` and `resolve`, exit 1" do
    ua_queued_then_damaged do |home, alpha_id|
      path = home.path
      id = home.db.query_one("SELECT id FROM merge_conflicts ORDER BY id LIMIT 1", as: Int64)
      [["conflicts", path], ["resolve", path, id.to_s, "theirs"]].each do |argv|
        code, _stdout, stderr = ua_cli(argv)
        code.should eq(Burl::CLI::REFUSED)
        stderr.should start_with("burl-backend: #{ua_sentence(alpha_id, "Alpha mine")}")
        stderr.lines.size.should eq(1)
      end
    end
  end
end

describe "a drain over a home holding a note burl cannot read" do
  it "is refused naming the note, though the drain never touches it, and writes nothing" do
    ua_diverged do |home, copy_path, alpha_id, other_id|
      ua_damage!(home, other_id)
      home.save
      error = expect_raises(Burl::Merkle::UnreadableNote) { home.import_from!(copy_path) }
      error.sentence.should eq(ua_sentence(other_id, "Other"))
      home.db.scalar("SELECT COUNT(*) FROM merge_conflicts").should eq(0)
      Burl::Notes.new(home.db).find(alpha_id).not_nil!.title.should eq("Alpha mine")
    end
  end

  it "names the note through burl_merge_report and the CLI's report and merge" do
    ua_diverged do |home, copy_path, _alpha_id, other_id|
      ua_damage!(home, other_id)
      home.save
      error = expect_raises(Burl::Merkle::Error) do
        ua_tools(home).call("burl_merge_report", JSON.parse(%({"path":#{copy_path.to_json}})))
      end
      error.message.not_nil!.should contain(ua_sentence(other_id, "Other"))
      {"report", "merge"}.each do |verb|
        code, _stdout, stderr = ua_cli([verb, home.path, copy_path])
        code.should eq(Burl::CLI::REFUSED)
        stderr.should start_with("burl-backend: #{ua_sentence(other_id, "Other")}")
      end
    end
  end

  it "is still refused by the source's validation when the damaged object is theirs" do
    ua_diverged do |home, copy_path, _alpha_id, _other_id|
      copy = Burl::Database.open(copy_path)
      begin
        ua_damage!(copy, Burl::Notes.new(copy.db).all.find { |n| n.title == "Other" }.not_nil!.id)
      ensure
        copy.save
        copy.close
      end
      error = expect_raises(Burl::Import::Refused) { home.import_from!(copy_path) }
      error.message.not_nil!.should contain("the source's object store is damaged")
    end
  end
end

describe "accepting the guidance of a note burl cannot read" do
  it "names the note instead of saying it carries no guidance" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      parent = notes.create(nil, "Parent", "line one")
      Burl::Guidance.new(db.db).set(parent.id, ["be brief"])
      ua_damage!(db, parent.id)
      error = expect_raises(Burl::Merkle::UnreadableNote) { Burl::Guidance.new(db.db).accept!(parent.id) }
      error.sentence.should eq(ua_sentence(parent.id, "Parent"))
      db.db.scalar("SELECT COUNT(*) FROM guidance_acceptance").should eq(0)
      db.save
      code, stdout, stderr = ua_cli(["guidance", db.path, parent.id.to_s, "accept"])
      code.should eq(Burl::CLI::REFUSED)
      stdout.should be_empty
      stderr.should start_with("burl-backend: #{ua_sentence(parent.id, "Parent")}")
    end
  end

  it "still says a readable note without guidance carries none" do
    with_test_db do |db|
      parent = Burl::Notes.new(db.db).create(nil, "Parent", "line one")
      Burl::Guidance.new(db.db).accept!(parent.id).should be_nil
    end
  end
end

describe "a note object that does not parse and is no note's live object" do
  it "keeps the plain error, since it cannot say whose version it was" do
    with_test_db do |db|
      parent = Burl::Notes.new(db.db).create(nil, "Parent", "line one")
      live = db.merkle.hash_of(parent.id).not_nil!
      hash = ua_damage!(db, parent.id)
      db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(live), parent.id
      error = expect_raises(Burl::Merkle::Error) { db.merkle.note_object(hash) }
      error.should_not be_a(Burl::Merkle::UnreadableNote)
      db.merkle.note_object(live).title.should eq("Parent")
    end
  end

  it "keeps the plain error for an object of another kind in a note's slot" do
    with_test_db do |db|
      parent = Burl::Notes.new(db.db).create(nil, "Parent", "line one")
      block = db.merkle.note_object(db.merkle.hash_of(parent.id).not_nil!).blocks.first
      db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(block), parent.id
      error = expect_raises(Burl::Merkle::Error) { db.merkle.note_object(block) }
      error.should_not be_a(Burl::Merkle::UnreadableNote)
    end
  end
end

# `note_id`'s live object rewritten into note tag `tag`, which this build
# does not read, and republished as the live root.
private def ua_retag!(db : Burl::Database, note_id : Int64, tag : String) : String
  body = db.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                         "WHERE nh.note_id = ?", note_id, as: String)
  twin = "#{tag.bytesize}:#{tag}," + body.byte_slice(body.index(',').not_nil! + 1)
  hash = Burl::Merkle.digest(Burl::Merkle.preimage(twin, [] of String))
  db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
    Burl::Merkle.bin(hash), twin.bytesize, twin
  db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(hash), note_id
  # The fixture fired: the object is in that tag, which no parse reads.
  db.merkle.object_tag(hash).should eq(tag)
  expect_raises(Burl::Merkle::Error) { db.merkle.note_object(hash) }
  hash
end

describe "burl-backend stats over a note in a note tag this build does not read" do
  {"burl-note-v6" => {"older", "an older form"}, "burl-note-v99" => {"newer", "a newer form"}}.each do |tag, (form, phrase)|
    it "reports #{tag} as stored in #{phrase}, and exits 0" do
      with_test_db do |db|
        parent = Burl::Notes.new(db.db).create(nil, "Parent", "line one")
        ua_retag!(db, parent.id, tag)
        stats = Burl::Stats.of(db)
        stats.unreadable_notes.size.should eq(1)
        found = stats.unreadable_notes.first
        found.note_id.should eq(parent.id)
        found.form.to_json_value.should eq(form)
        found.message.should eq(%(note #{parent.id} "Parent" is stored in #{phrase} this burl cannot read))
        found.reason.should contain(%(tag "#{tag}"))
        buffer = IO::Memory.new
        Burl::CLI.render_stats(stats, buffer).should eq(Burl::CLI::OK)
        listed = JSON.parse(buffer.to_s)["unreadable_notes"].as_a
        listed.size.should eq(1)
        listed[0]["form"].as_s.should eq(form)
        listed[0]["message"].as_s.should eq(found.message)
      end
    end
  end

  it "says damaged, in the sentence it always had, for a note that does not parse in its own tag" do
    with_test_db do |db|
      parent = Burl::Notes.new(db.db).create(nil, "Parent", "line one")
      ua_damage!(db, parent.id)
      found = Burl::Stats.of(db).unreadable_notes.first
      found.form.to_json_value.should eq("damaged")
      found.message.should eq(ua_sentence(parent.id, "Parent"))
    end
  end

  it "still raises for an object of another kind in a note's slot" do
    with_test_db do |db|
      parent = Burl::Notes.new(db.db).create(nil, "Parent", "line one")
      block = db.merkle.note_object(db.merkle.hash_of(parent.id).not_nil!).blocks.first
      db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(block), parent.id
      expect_raises(Burl::Merkle::Error) { Burl::Stats.of(db) }
    end
  end
end

describe "serve's POST /receive over a home holding a note burl cannot read" do
  it "refuses the drain at 409, naming the note in one line, and writes nothing" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Home note", "before anything arrives")
      other = notes.create(nil, "Other", "o")
      home.save
      bytes = with_scratch_path do |theirs_path|
        # Sent before the damage, so theirs holds Other's healthy object
        # and the refusal is home's, not the source's validation.
        home.publish_snapshot_to(theirs_path)
        theirs = Burl::Database.open(theirs_path)
        begin
          Burl::Notes.new(theirs.db).create(nil, "Sent back", "from the other device")
          theirs.save
        ensure
          theirs.close
        end
        File.open(theirs_path, "rb", &.gets_to_end).to_slice
      end
      ua_damage!(home, other.id)
      home.save
      root_before = home.merkle.root_hash
      notes_before = home.db.scalar("SELECT COUNT(*) FROM notes")

      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: bytes)
        response.status_code.should eq(409)
        response.body.should contain("the drain was refused: #{ua_sentence(other.id, "Other")} (")
        response.body.should contain("edge(s)")
      ensure
        host.close
      end
      home.merkle.root_hash.should eq(root_before)
      home.db.scalar("SELECT COUNT(*) FROM notes").should eq(notes_before)
      home.db.scalar("SELECT COUNT(*) FROM merge_conflicts").should eq(0)
    end
  end
end
