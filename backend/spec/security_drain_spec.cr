require "./spec_helper"
require "../src/burl/phone_engine"
require "../src/burl/serve"

# Plan 1967, security fix batch 2b, REVIEW 1990 (import and drain): D4 (a
# copy's note sort keys are judged as its line ordinals are), D6 (the
# spool, the scratch and the preview's mirror are private to the user
# running burl) and N2 (a SQLite failure inside a file drain is a refused
# drain, not a 500). Helpers are prefixed `sdr_`, since every backend spec
# shares one binary.

# A one-folder home with two notes under it, published as a copy and
# edited on a plain SQLite connection, the way another program would.
private def sdr_pair(raw_sql : String? = nil, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    folder = notes.create(nil, "Folder", body: "f")
    notes.create(folder.id, "One", body: "one")
    notes.create(folder.id, "Two", body: "two")
    home.save
    copy_path = File.join(File.dirname(home.path), "sdr-copy-#{Random::Secure.hex(4)}.burl")
    begin
      home.publish_copy_to(copy_path)
      sdr_raw(copy_path, raw_sql) if raw_sql
      yield home, copy_path
    ensure
      {copy_path, "#{copy_path}-wal", "#{copy_path}-shm"}.each { |path| File.delete(path) if File.exists?(path) }
    end
  end
end

private def sdr_raw(path : String, sql : String) : Nil
  DB.open("sqlite3://#{URI.encode_path(path)}?initial_pool_size=1&max_pool_size=1") do |raw|
    raw.using_connection do |conn|
      handle = conn.as(SQLite3::Connection).to_unsafe
      code = LibSQLite3.exec(handle, sql, nil, nil, nil)
      raise SQLite3::Exception.new(handle) unless code.zero?
    end
  end
end

private def sdr_imports(home : Burl::Database) : Int64
  home.db.scalar("SELECT COUNT(*) FROM imports").as(Int64)
end

describe "the drain, judged harder (plan 1967, fix batch 2b)" do
  describe "1990 D4: a copy's note sort keys" do
    it "refuses a copy whose note key SortKey never writes (ends in 0), nothing written" do
      sdr_pair("UPDATE notes SET sort_key = sort_key || '0' WHERE title = 'One'") do |home, copy|
        before = sdr_imports(home)
        expect_raises(Burl::Import::Refused, /sort key|SortKey/i) { Burl::Import.apply!(home, copy, origin: "sender") }
        sdr_imports(home).should eq(before)
      end
    end

    # 1990 asked to refuse twins too. Honest notebooks hold them (two
    # copies of one device each write the first key; the playground
    # scenarios do), so a copy whose siblings share a key still drains.
    it "still drains a copy whose two siblings share a key, which SortKey does write" do
      sdr_pair("UPDATE notes SET sort_key = (SELECT sort_key FROM notes WHERE title = 'One') WHERE title = 'Two'") do |home, copy|
        # The copy as a burl that wrote those keys would leave it: its
        # tree hashed from its rows, so the import reads it.
        twins = Burl::Database.open(copy)
        begin
          twins.merkle.rebuild!
        ensure
          twins.save
          twins.close
        end
        Burl::Import.apply!(home, copy, origin: "sender")
      end
    end

    it "refuses a copy whose note key is not text" do
      sdr_pair do |home, copy|
        raw = DB.open("sqlite3://#{URI.encode_path(copy)}")
        begin
          raw.exec "PRAGMA writable_schema = ON"
          raw.exec "UPDATE sqlite_schema SET sql = replace(sql, ') STRICT', ')') WHERE name = 'notes'"
        ensure
          raw.close
        end
        sdr_raw(copy, "UPDATE notes SET sort_key = X'41' WHERE title = 'One'")
        expect_raises(Burl::Import::Refused, /sort key|SortKey/i) { Burl::Import.apply!(home, copy, origin: "sender") }
      end
    end

    it "still drains an honest copy" do
      sdr_pair do |home, copy|
        Burl::Import.apply!(home, copy, origin: "sender")
      end
    end
  end
end

# The phone shape of sync_up_spec's `su_phone`: a home with a note and a
# phone that is a fork of it.
private def sdr_phone(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    folder = notes.create(nil, "Folder", body: "f1")
    review = notes.create(folder.id, "Review", body: "r1")
    notes.create(nil, "Elsewhere", body: "untouched")
    home.save
    with_scratch_path do |path|
      Burl::Fork.write!(home, review.id, path)
      with_scratch_path(".pages") do |pages|
        previous_process = Burl::Attribution.process
        previous_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
        engine = Burl::PhoneEngine.open(path, "SM-S921U")
        begin
          engine.publish(pages)
          yield home, engine, review.stable_id
        ensure
          engine.close unless engine.closed?
          Burl::Attribution.process = previous_process
          if previous_host
            ENV[Burl::Attribution::HOST_ENV_VAR] = previous_host
          else
            ENV.delete(Burl::Attribution::HOST_ENV_VAR)
          end
        end
      end
    end
  end
end

describe "the drain from objects, note keys (1990 D4)" do
  it "refuses an upload whose note key SortKey never writes, nothing written" do
    sdr_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      engine.db.db.exec("UPDATE notes SET sort_key = sort_key || '0' WHERE stable_id = ?", stable_id)
      engine.db.merkle.touch!(id)
      engine.db.merkle.update_root!
      engine.db.save
      held = [Burl::Merkle.hex(engine.db.db.query_one("SELECT fork_root FROM published_copies WHERE is_copy = 1", as: Bytes))]
      up = Burl::SyncExchange.up(engine.db, held, true)
      before = sdr_imports(home)
      pin = Burl::SyncExchange.ingest_up!(home, up)
      begin
        expect_raises(Burl::Import::Refused, /sort key|SortKey/i) { Burl::Import.apply_objects!(home, up, "sender") }
      ensure
        Burl::SyncExchange.release_up!(home, pin)
      end
      sdr_imports(home).should eq(before)
    end
  end
end

private def sdr_receive(home : Burl::Database, copy_path : String) : HTTP::Client::Response
  bytes = File.open(copy_path, "rb", &.gets_to_end).to_slice
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    OnChannel.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
      headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: bytes)
  ensure
    host.close
  end
end

describe "1990 N2: a SQLite failure inside a file drain" do
  it "answers a refused drain, not a 500, when a copy's table has the wrong shape" do
    sdr_pair("ALTER TABLE blocks DROP COLUMN rich_spans") do |home, copy|
      before = sdr_imports(home)
      response = sdr_receive(home, copy)
      response.status_code.should eq(409)
      response.body.should contain("the drain was refused")
      sdr_imports(home).should eq(before)
    end
  end
end

# 1990 D6. The modes the drain's temporary files had at the moment it
# worked on them, recorded by wrapping the code that makes them
# (`previous_def`), under the widest umask, so a mode of 0600 can only
# be the code's own.
SDR_MODES = {} of String => Int32

module Burl::Import
  private def self.copy_source(source_path : String, scratch : String) : Nil
    previous_def
    SDR_MODES["scratch"] = File.info(scratch).permissions.value & 0o777
  end

  private def self.report_on(mirror : Burl::Database, source_path : String, device : String,
                             rebuild_record : Bool = false,
                             home_file : String? = nil) : {Report, Bool}
    SDR_MODES["mirror"] = File.info(mirror.path).permissions.value & 0o777
    previous_def
  end
end

class Burl::Serve::Host
  private def spool_upload(source : IO, path : String, digest : OpenSSL::Digest? = nil) : Bool
    result = previous_def
    SDR_MODES["receive spool"] = File.info(path).permissions.value & 0o777
    result
  end

  private def up_spool(source : IO?, file : File, digest : OpenSSL::Digest, cap : Int64) : Int64?
    result = previous_def
    SDR_MODES["up spool"] = File.info(file.path).permissions.value & 0o777
    result
  end
end

private def sdr_wide_umask(&)
  old = LibC.umask(0)
  begin
    yield
  ensure
    LibC.umask(old)
  end
end

describe "1990 D6: the drain's temporary files are the user's alone" do
  it "makes the scratch copy 0600 under a wide umask" do
    sdr_pair do |home, copy|
      SDR_MODES.clear
      sdr_wide_umask { Burl::Import.apply!(home, copy, origin: "sender") }
      SDR_MODES["scratch"]?.should eq(0o600)
    end
  end

  it "makes the preview's mirror of home 0600 under a wide umask, and its scratch too" do
    sdr_pair do |home, copy|
      SDR_MODES.clear
      sdr_wide_umask { Burl::Import.report(home, copy) }
      SDR_MODES["mirror"]?.should eq(0o600)
      SDR_MODES["scratch"]?.should eq(0o600)
    end
  end

  it "makes /receive's spool 0600 under a wide umask" do
    sdr_pair do |home, copy|
      SDR_MODES.clear
      sdr_wide_umask { sdr_receive(home, copy) }
      SDR_MODES["receive spool"]?.should eq(0o600)
    end
  end

  it "makes /sync/up's spool 0600 under a wide umask" do
    with_test_db do |home|
      SDR_MODES.clear
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        sdr_wide_umask do
          OnChannel.post("#{host.base_url}#{Burl::Serve::Host::SYNC_UP_ROUTE}",
            headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: "{}")
        end
      ensure
        host.close
      end
      SDR_MODES["up spool"]?.should eq(0o600)
    end
  end
end

# D6, widened (burl-coordinator, 2026-12-01): the same defect on the other
# spools. `spooled` is where a fork's or a tree's file is read and
# unlinked, so the mode of the directory it sits in is read just before.
SDR_DIRS = [] of Int32

class Burl::Serve::Host
  private def spooled(path : String) : {File, Digest::SHA256}
    SDR_DIRS << (File.info(File.dirname(path)).permissions.value & 0o777)
    previous_def
  end
end

private def sdr_with_host(forks : Bool = false, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    note = notes.create(nil, "Trip", body: "one")
    home.save
    gate = Burl::Serve::Gate.new
    spool = File.join(Dir.tempdir, "sdr-spool-#{Random::Secure.hex(4)}")
    Dir.mkdir(spool)
    host = Burl::Serve::Host.new(home, gate, spool, log: nil, receive_enabled: true, forks_enabled: forks)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate, note, spool
    ensure
      host.close
      FileUtils.rm_rf(spool) unless spool.empty?
    end
  end
end

describe "1990 D6, widened: the other spools" do
  it "builds /sync/tree's file in a directory only the user can enter" do
    sdr_with_host do |host, gate, _note, _spool|
      SDR_DIRS.clear
      sdr_wide_umask do
        OnChannel.post("#{host.base_url}#{Burl::Serve::Host::SYNC_TREE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code},
          body: %({"want": [], "held": []}))
      end
      SDR_DIRS.should eq([0o700])
    end
  end

  it "builds /sync's fork in a directory only the user can enter" do
    sdr_with_host(forks: true) do |host, gate, note, _spool|
      SDR_DIRS.clear
      response = sdr_wide_umask do
        OnChannel.post("#{host.base_url}#{Burl::Serve::Host::SYNC_ROUTE}?note=#{note.stable_id}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
      end
      response.status_code.should eq(200)
      SDR_DIRS.should eq([0o700])
    end
  end

  it "builds /fork's file in a directory only the user can enter" do
    sdr_with_host(forks: true) do |host, gate, note, _spool|
      SDR_DIRS.clear
      response = sdr_wide_umask do
        OnChannel.post("#{host.base_url}#{Burl::Serve::Host::FORK_ROUTE}?note=#{note.stable_id}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
      end
      response.status_code.should eq(200)
      SDR_DIRS.should eq([0o700])
    end
  end

  it "keeps /sync/up/file's waiting bytes in directories only the user can enter" do
    sdr_with_host do |host, gate, _note, spool|
      body = "bytes sent ahead"
      digest = Digest::SHA256.hexdigest(body)
      response = sdr_wide_umask do
        OnChannel.post("#{host.base_url}#{Burl::Serve::Host::SYNC_UP_FILE_ROUTE}?digest=#{digest}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: body)
      end
      response.status_code.should eq(204)
      root = host.@up_bytes_root.not_nil!
      File.dirname(root).should eq(spool)
      dirs = [root] + Dir.children(root).map { |child| File.join(root, child) }
      dirs.size.should eq(2)
      dirs.each { |dir| (File.info(dir).permissions.value & 0o777).should eq(0o700) }
    end
  end
end

describe "1990 D6, widened: a sync-up-bytes directory that already exists" do
  it "is left as it was when bytes arrive: not made 0700, read or swept" do
    sdr_with_host do |host, gate, _note, spool|
      root = File.join(spool, "sync-up-bytes")
      mine = File.join(root, Digest::SHA256.hexdigest(Burl::Fork::CODE_HOLDER)[0, 16])
      Dir.mkdir_p(mine)
      File.write(File.join(mine, "a" * 64), "waiting") # a non-empty directory survives the sweep
      File.chmod(root, 0o755)
      File.chmod(mine, 0o755)
      body = "bytes sent ahead"
      response = sdr_wide_umask do
        OnChannel.post("#{host.base_url}#{Burl::Serve::Host::SYNC_UP_FILE_ROUTE}?digest=#{Digest::SHA256.hexdigest(body)}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: body)
      end
      response.status_code.should eq(204)
      {root, mine}.each { |dir| (File.info(dir).permissions.value & 0o777).should eq(0o755) }
      Dir.children(mine).should eq(["a" * 64])
    end
  end
end
