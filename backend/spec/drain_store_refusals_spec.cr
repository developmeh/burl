require "./spec_helper"
require "../src/burl/cli"
require "../src/burl/serve"

# REVIEW note 1024's smaller items (plan 280; lane-pullrescue). A drain
# over a home whose own store the comparison cannot read raises a
# `Merkle::Error`. `serve`'s POST /receive answered that 500, "the host
# could not answer that", and `burl-backend merge` printed a backtrace for
# `Merkle::Diff::NoProgress`. serve now refuses it at 409 with the
# engine's sentence (burl-coordinator, 2026-10-31), the arm a refused
# drain and a note burl cannot read already use; the CLI prints
# `NoProgress` as a one-line refusal.

# Home with "Alpha" and "Beta", published to a copy that then rewrites
# Alpha's first line. Yields before anything is drained.
private def dsr_pair(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    alpha = notes.create(nil, "Alpha", body: "one\ntwo")
    beta = notes.create(nil, "Beta", body: "b")
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        sid = Burl::Blocks.new(copy.db).of(alpha.id)[0].stable_id
        Burl::Blocks.new(copy.db).set_text(sid, "one, on the train")
      ensure
        copy.save
        copy.close
      end
      yield home, copy_path, alpha.id, beta.id
    end
  end
end

private def dsr_body(db : Burl::Database, hash : String) : String
  db.db.query_one("SELECT body FROM objects WHERE hash = ?", Burl::Merkle.bin(hash), as: String)
end

# Publishes as home's live root an object with this text and these edges,
# which is how a store comes to name what burl never writes.
private def dsr_live_root!(db : Burl::Database, text : String, edges : Array(String)) : String
  hash = dsr_root_object!(db, text, edges)
  db.db.exec "UPDATE merkle_roots SET hash = ? WHERE name = 'live'", Burl::Merkle.bin(hash)
  db.merkle.root_hash.should eq(hash)
  hash
end

# Stores a root object with this text and these edges, and returns its hash.
private def dsr_root_object!(db : Burl::Database, text : String, edges : Array(String)) : String
  hash = Burl::Merkle.digest(Burl::Merkle.preimage(text, edges))
  db.db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'root', ?, ?)",
    Burl::Merkle.bin(hash), text.bytesize, text
  edges.each_with_index do |child, seq|
    db.db.exec "INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)",
      Burl::Merkle.bin(hash), seq.to_i64, Burl::Merkle.bin(child)
  end
  hash
end

# A drain whose base and home's live tree each name Alpha twice: at the
# top, and under Beta, in different versions on the two sides. The
# comparison pairs Alpha at the top, then again under Beta, which is the
# pairing `Merkle::Diff.pair` refuses. burl never writes such a tree; the
# versions are minted by real edits (Alpha moved under Beta, edited, and
# moved back), and the two roots are then forged from them. The base is a
# checkpoint both files name, dated after every real one, so
# `discover_base` picks it for an unstamped snapshot. Yields home, the
# snapshot's path, and Alpha's stable id.
private def dsr_noprogress(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    blocks = Burl::Blocks.new(home.db)
    alpha = notes.create(nil, "Alpha", body: "a1")
    beta = notes.create(nil, "Beta", body: "b")
    key = notes.find(alpha.id).not_nil!.sort_key
    merkle = home.merkle
    root_v1 = merkle.root_hash
    beta_alone = merkle.hash_of(beta.id).not_nil!
    notes.move(alpha.id, beta.id, key)
    beta_with_v1 = merkle.hash_of(beta.id).not_nil!
    blocks.set_text(blocks.of(alpha.id)[0].stable_id, "a2")
    beta_with_v2 = merkle.hash_of(beta.id).not_nil!
    notes.move(alpha.id, nil, key)
    root_v2 = merkle.root_hash
    text = dsr_body(home, root_v2)
    swap = ->(root : String, beta_with : String) {
      merkle.edges_of(root).map { |h| h == beta_alone ? beta_with : h }
    }
    base = dsr_root_object!(home, text, swap.call(root_v1, beta_with_v1))
    live = dsr_root_object!(home, text, swap.call(root_v2, beta_with_v2))
    home.db.exec "INSERT INTO merkle_roots (name, hash, kind, created_at) " \
                 "VALUES ('checkpoint:forged', ?, 'checkpoint', '2099-01-01T00:00:00.000Z')", Burl::Merkle.bin(base)
    home.save
    with_scratch_path do |copy_path|
      home.publish_snapshot_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        # The fixture's premise: the copy names the forged base too.
        copy.db.scalar("SELECT COUNT(*) FROM merkle_roots WHERE hash = ?", Burl::Merkle.bin(base)).should eq(1)
      ensure
        copy.close
      end
      dsr_live_root!(home, text, merkle.edges_of(live))
      home.save
      yield home, copy_path, alpha.stable_id
    end
  end
end

# Home's live root names a block where a note belongs.
private def dsr_block_in_note_slot!(home : Burl::Database, beta_id : Int64) : String
  beta = home.merkle.hash_of(beta_id).not_nil!
  block = home.merkle.note_object(beta).blocks.first
  root = home.merkle.root_hash
  edges = home.merkle.edges_of(root).map { |h| h == beta ? block : h }
  dsr_live_root!(home, dsr_body(home, root), edges)
  home.save
  block
end

private def dsr_receive(home : Burl::Database, copy_path : String) : HTTP::Client::Response
  bytes = File.open(copy_path, "rb", &.gets_to_end).to_slice
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
      headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: bytes)
  ensure
    host.close
  end
end

private def dsr_cli(argv : Array(String)) : {Int32, String, String}
  stdout = IO::Memory.new
  stderr = IO::Memory.new
  code = Burl::CLI.run(argv, stdout, stderr)
  {code, stdout.to_s, stderr.to_s}
end

describe "a drain whose base and home each name one note twice" do
  it "stops the comparison with NoProgress (the fixture fired)" do
    dsr_noprogress do |home, copy_path, _sid|
      expect_raises(Burl::Merkle::Diff::NoProgress) { home.import_from!(copy_path) }
    end
  end

  it "is a one-line refusal from `merge` and `report`, exit 1" do
    dsr_noprogress do |home, copy_path, sid|
      {"merge", "report"}.each do |verb|
        code, stdout, stderr = dsr_cli([verb, home.path, copy_path])
        code.should eq(Burl::CLI::REFUSED)
        stdout.should be_empty
        stderr.should eq("burl-backend: note #{sid} was offered for pairing twice; " \
                         "the tree comparison stopped rather than loop\n")
      end
    end
  end

  it "is refused by POST /receive at 409 with that sentence, and writes nothing" do
    dsr_noprogress do |home, copy_path, _sid|
      root_before = home.merkle.root_hash
      response = dsr_receive(home, copy_path)
      response.status_code.should eq(409)
      response.body.should contain("the drain was refused: note ")
      response.body.should contain("was offered for pairing twice")
      home.merkle.root_hash.should eq(root_before)
      home.db.scalar("SELECT COUNT(*) FROM merge_conflicts").should eq(0)
    end
  end
end

describe "POST /receive over a home whose live tree names a block where a note belongs" do
  it "refuses at 409 with the engine's sentence, and writes nothing" do
    dsr_pair do |home, copy_path, _alpha_id, beta_id|
      block = dsr_block_in_note_slot!(home, beta_id)
      # The fixture fired: a plain Merkle::Error, not a note burl cannot read.
      error = expect_raises(Burl::Merkle::Error) { home.merkle.note_object(block) }
      error.should_not be_a(Burl::Merkle::UnreadableNote)
      root_before = home.merkle.root_hash
      response = dsr_receive(home, copy_path)
      response.status_code.should eq(409)
      response.body.should contain("the drain was refused: #{block} is not a burl-note-v7 object")
      home.merkle.root_hash.should eq(root_before)
    end
  end

  it "still drains a copy into a healthy home (the absence control)" do
    dsr_pair do |home, copy_path, _alpha_id, _beta_id|
      dsr_receive(home, copy_path).status_code.should eq(200)
    end
  end
end
