require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"
require "../src/burl/phone_engine"
require "digest/sha256"

# A received object in a tag from the future (plan 285 DELETEGUARD F1, the
# coordinator's (a)). Measured on 1.80.2 against a v39 home: `pull` crashed
# with a backtrace and the phone answered "which is not a note tag", both of
# which read as damage. Now `Merkle#ingest!` raises `FromTheFuture`, `pull`
# refuses in one line, and the phone's sync says the same. Helpers are
# prefixed `iff_`, since every backend spec shares one binary.

private FUTURE_NOTE_TAG = "burl-note-v99"

# `note_id`'s live object rewritten into `FUTURE_NOTE_TAG`, as a newer
# build's rehash leaves it, then the path above it rehashed so the live
# tree names it. Its parent is rehashed rather than the note itself, which
# would write it back in this build's tag. Returns the planted hash.
private def iff_plant!(db : Burl::Database, note_id : Int64, parent_id : Int64) : String
  body = db.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                         "WHERE nh.note_id = ?", note_id, as: String)
  ahead = "#{FUTURE_NOTE_TAG.bytesize}:#{FUTURE_NOTE_TAG}," + body.byte_slice(body.index(',').not_nil! + 1)
  edges = db.merkle.edges_of(db.merkle.hash_of(note_id).not_nil!)
  hash = Burl::Merkle.digest(Burl::Merkle.preimage(ahead, edges))
  db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
    Burl::Merkle.bin(hash), ahead.bytesize, ahead
  edges.each_with_index do |child, i|
    db.db.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)",
      Burl::Merkle.bin(hash), i, Burl::Merkle.bin(child)
  end
  db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(hash), note_id
  # Home stands in for the newer build that wrote the object, so its
  # per-write recheck is told the row is its own, as its own COMMIT would.
  db.db.using_connection do |conn|
    Burl::SchemaKnowledge.mark_written!(db.db, Burl::SchemaKnowledge.objects_high_water(conn))
  end
  db.merkle.touch!(parent_id)
  # The fixture fired: the live tree reaches an object in a tag this build
  # calls from the future.
  db.merkle.object_tag(hash).should eq(FUTURE_NOTE_TAG)
  Burl::Merkle.tag_from_the_future?(FUTURE_NOTE_TAG).should be_true
  db.merkle.edges_of(db.merkle.hash_of(parent_id).not_nil!).should contain(hash)
  hash
end

private def iff_sha(path : String) : String
  Digest::SHA256.hexdigest(File.read(path))
end

private def iff_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
  previous_process = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      Burl::Attribution.process = previous_process
    end
  end
end

# A home with "Active" over "Child", and a host in front of it.
private def iff_home(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "one")
    child = notes.create(active.id, "Child", body: "two")
    home.save
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, host_key: Burl::Serve::HostKey.generate,
        receive_enabled: true, forks_enabled: true)
      host.sync_enabled = true
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield home, host, gate, active, child
      ensure
        host.close
      end
    end
  end
end

describe "a received object in a tag from the future (plan 285 DELETEGUARD F1)" do
  it "makes Merkle#ingest! raise FromTheFuture, store nothing, and leaves other bad tags plain errors" do
    with_test_db do |db|
      merkle = db.merkle
      before = db.db.scalar("SELECT count(*) FROM objects").as(Int64)
      ahead = "#{FUTURE_NOTE_TAG.bytesize}:#{FUTURE_NOTE_TAG},32:#{"0" * 32},"
      ex = expect_raises(Burl::Merkle::FromTheFuture, /written by a NEWER burl/) do
        merkle.ingest!("ab" * 32, "note", ahead, [] of String)
      end
      ex.message.to_s.should contain(FUTURE_NOTE_TAG)
      db.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(before)

      # An older note tag, and a newer tag of another kind, are not a newer
      # burl's note: both stay the plain Error.
      {"burl-note-v1", "burl-block-v99"}.each do |tag|
        other = "#{tag.bytesize}:#{tag},32:#{"0" * 32},"
        raised = expect_raises(Burl::Merkle::Error) { merkle.ingest!("ab" * 32, "note", other, [] of String) }
        raised.should_not be_a(Burl::Merkle::FromTheFuture)
      end
    end
  end

  it "makes pull refuse in one line that names a NEWER burl, keeping nothing and changing nothing" do
    config = File.tempname("burl-spec-config")
    Dir.mkdir_p(config)
    saved = ENV["XDG_CONFIG_HOME"]?
    ENV["XDG_CONFIG_HOME"] = config
    begin
      iff_home do |home, host, gate, active, child|
        with_scratch_path do |desk_path|
          home.publish_snapshot_to(desk_path)
          iff_plant!(home, child.id, active.id)
          before = iff_sha(desk_path)
          with_scratch_path do |dest|
            stdout, stderr = IO::Memory.new, IO::Memory.new
            status = Burl::CLI.run(["pull", desk_path, host.base_url, dest, "--code=#{gate.code}"], stdout, stderr)
            status.should eq(Burl::CLI::REFUSED)
            stderr.to_s.lines.size.should eq(1)
            stderr.to_s.should contain("written by a NEWER burl")
            stderr.to_s.should contain(FUTURE_NOTE_TAG)
            File.exists?(dest).should be_false
            File.exists?("#{dest}-wal").should be_false
          end
          iff_sha(desk_path).should eq(before)
        end
      end
    ensure
      saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
      FileUtils.rm_rf(config)
    end
  end

  it "makes the phone's sync raise FromTheFuture naming a NEWER burl, and changes nothing on the phone" do
    iff_env do |app|
      iff_home do |home, host, gate, active, child|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          held = -> { engine.db.db.query_all("SELECT hex(hash) FROM objects ORDER BY 1", as: String) }
          objects = held.call
          live = engine.db.merkle.root_hash
          planted = iff_plant!(home, child.id, active.id)
          expect_raises(Burl::Merkle::FromTheFuture, /written by a NEWER burl/) do
            engine.sync(host.base_url, gate.code, active.stable_id)
          end
          held.call.should eq(objects)
          held.call.should_not contain(planted.upcase)
          engine.db.merkle.root_hash.should eq(live)
        ensure
          engine.close
        end
      end
    end
  end
end
