require "./spec_helper"

# A peer that has not updated pulls from a home that has (plan 2622's trace
# of a v1.83.0 peer against a v45 computer; Paul, 2026-12-21: "you can fix
# the sync problem"). v45 added `guidance_writes.counter`, and a 1.83
# peer's `Identity::Rows.union!` names every column a payload names, so a
# pull failed on "table guidance_writes has no column named counter".
#
# A peer says the notebook format it writes: a desk's tree pull in its body
# (`format`), a phone's sync in its query (`format=`). A request that says
# none is from a burl before 1.84, at format 43. For a peer below 45, the
# identity payloads leave `counter` out and carry only the counter-0 rows
# (security-coordinator): counter is in the primary key, a counted row is
# signed under a statement 1.83 cannot verify, and sent back up it would
# land at home as a counter-0 row with a v2 signature. The format decides
# the payload's columns and rows and nothing else.

private class VofKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root
  getter seed : Bytes

  def initialize(name : String)
    key = OpenSSL::PKey::Ed25519.generate
    @seed = key.raw_private_key
    public_key = key.raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  def fingerprint : String
    @root.fingerprint
  end

  def sign(statement : Bytes) : Bytes
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

private def vof_as(machine : VofKey, &)
  with_scratch_path("") do |dir|
    Dir.mkdir_p(dir)
    store = Burl::Identity::Store.new(dir)
    root = machine.root
    store.update! { |config| config.global = root }
    saved = Burl::Attribution.identity
    Burl::Attribution.identity = store
    begin
      yield
    ensure
      Burl::Attribution.identity = saved
    end
  end
end

# A home whose note "Work" has an unsigned write of its guidance (counter
# 0) and then a signed one (counter 1), in force. Yields the home, the
# note and the signing machine.
private def vof_home(&)
  lenovo = VofKey.new("lenovo")
  with_test_db do |db|
    Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, lenovo.root) }
    vof_as(lenovo) do
      note = Burl::Notes.new(db.db, writer: nil).create(nil, "Work", body: "")
      Burl::Guidance.new(db.db, writer: Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")).set(note.id, ["Lanes never push."])
      saved = Burl::Attribution.device_signer
      Burl::Attribution.device_signer = lenovo
      begin
        writer = Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")
        Burl::Guidance.new(db.db, writer: writer).set(note.id, ["Lanes never push.", "Lanes never merge."])
      ensure
        Burl::Attribution.device_signer = saved
      end
      yield db, note, lenovo
    end
  end
end

private def vof_guidance(identity : Array(Burl::SyncExchange::IdentityTable)) : Burl::SyncExchange::IdentityTable
  identity.find! { |table| table.table == "guidance_writes" }
end

# Each row's counter, or nil when the payload names no `counter` column.
private def vof_counters(table : Burl::SyncExchange::IdentityTable) : Array(Int64)?
  at = table.columns.index("counter") || return nil
  table.rows.map { |row| row[at].as_i64 }
end

private def vof_home_counters(db : Burl::Database, note : Burl::Note) : Array(Int64)
  db.db.query_all("SELECT counter FROM guidance_writes WHERE note_stable_id = ? ORDER BY counter", note.stable_id, as: Int64)
end

private def vof_in_force(db : Burl::Database, note : Burl::Note) : String?
  hash = Burl::Guidance.new(db.db, writer: nil).object_for(note.id).not_nil!.hash
  Burl::GuidanceWrites.in_force(db.db, note.stable_id, hash).try(&.name)
end

private def vof_with_host(db : Burl::Database, &)
  gate = Burl::Serve::Gate.new
  spool = File.join(Dir.tempdir, "vof-spool-#{Random::Secure.hex(4)}")
  Dir.mkdir(spool)
  host = Burl::Serve::Host.new(db, gate, spool, log: nil, forks_enabled: true)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    yield host, gate
  ensure
    host.close
    FileUtils.rm_rf(spool)
  end
end

describe "a pull by a peer that has not updated (v43, plan 2622's trace)" do
  it "leaves guidance_writes' counter out of a tree pull that names no format, and sends only counter-0 rows" do
    vof_home do |db, note, _lenovo|
      vof_home_counters(db, note).should eq([0_i64, 1_i64])
      table = vof_guidance(Burl::SyncExchange.tree_down(db, [] of String, [] of String, peer_format: Burl::Migrate.peer_format(nil)).identity)
      table.columns.should_not contain("counter")
      table.rows.size.should eq(1)
    end
  end

  it "sends the counter and every row to a peer at format 45" do
    vof_home do |db, _note, _lenovo|
      table = vof_guidance(Burl::SyncExchange.tree_down(db, [] of String, [] of String, peer_format: 45).identity)
      vof_counters(table).not_nil!.sort.should eq([0_i64, 1_i64])
    end
  end

  it "reads a format above this build's as this build's, and grants it nothing more" do
    vof_home do |db, _note, _lenovo|
      at_45 = vof_guidance(Burl::SyncExchange.tree_down(db, [] of String, [] of String, peer_format: 45).identity)
      at_99 = vof_guidance(Burl::SyncExchange.tree_down(db, [] of String, [] of String, peer_format: Burl::Migrate.peer_format(99)).identity)
      at_99.should eq(at_45)
    end
  end

  it "lands an old peer's guidance_writes in a table shaped as a v43 file's, and sends nothing back that changes home" do
    vof_home do |db, note, _lenovo|
      before = vof_in_force(db, note)
      before.should_not be_nil
      table = vof_guidance(Burl::SyncExchange.tree_down(db, [] of String, [] of String, peer_format: Burl::Migrate.peer_format(nil)).identity)
      rows = table.rows.map { |row| row.map { |cell| Burl::SyncExchange.cell(cell).as(DB::Any) } }
      DB.open("sqlite3::memory:") do |old|
        old.using_connection do |conn|
          conn.exec Burl::Migrate::GUIDANCE_WRITES_V44
          tables = Burl::Identity::Rows::Tables{"guidance_writes" => {table.columns, rows}}
          Burl::Identity::Rows.union!(conn, tables).should eq(1)
          # What that peer's /sync/up sends home: its rows, without counter.
          conn.scalar("SELECT count(*) FROM guidance_writes").as(Int64).should eq(1)
        end
      end
      # Home takes it as the up-import does (`Identity::Rows.union!`): the
      # row is the counter-0 one home has, so nothing lands.
      Burl::WriteTransaction.open(db.db) do |conn|
        Burl::Identity::Rows.union!(conn.as(DB::Connection), Burl::Identity::Rows::Tables{"guidance_writes" => {table.columns, rows}})
      end
      vof_home_counters(db, note).should eq([0_i64, 1_i64])
      vof_in_force(db, note).should eq(before)
    end
  end

  it "answers a desk that has not updated: a /sync/tree body of want and held alone gets no counter" do
    vof_home do |db, _note, _lenovo|
      vof_with_host(db) do |host, gate|
        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::SYNC_TREE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code},
          body: %({"want": [], "held": []}))
        response.status_code.should eq(200)
        tree = Burl::SyncExchange::Tree.from_json(response.body)
        vof_counters(vof_guidance(tree.identity)).should be_nil
      end
    end
  end

  it "answers a phone that has not updated: a /sync with no format= gets no counter" do
    vof_home do |db, note, _lenovo|
      vof_with_host(db) do |host, gate|
        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::SYNC_ROUTE}?note=#{note.stable_id}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        response.status_code.should eq(200)
        payload = Burl::SyncExchange::Payload.from_json(response.body)
        vof_counters(vof_guidance(payload.live.not_nil!.identity)).should be_nil
      end
    end
  end

  it "says its format as an updated desk and phone, and gets the counter" do
    vof_home do |db, note, _lenovo|
      vof_with_host(db) do |host, gate|
        tree = Burl::Serve::Client.sync_tree(host.base_url, gate.code, [] of String, [] of String).not_nil!.tree
        vof_counters(vof_guidance(tree.identity)).not_nil!.sort.should eq([0_i64, 1_i64])
        with_scratch_path(".json") do |dest|
          Burl::Serve::Client.fork(host.base_url, gate.code, note.stable_id, dest, route: Burl::Serve::Host::SYNC_ROUTE)
          payload = Burl::SyncExchange::Payload.from_json(File.read(dest))
          vof_counters(vof_guidance(payload.live.not_nil!.identity)).not_nil!.sort.should eq([0_i64, 1_i64])
        end
      end
    end
  end
end
