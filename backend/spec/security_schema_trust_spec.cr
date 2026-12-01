require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/mcp"

# Plan 1967, security fix batch 2: how burl opens a `.burl` it did not
# write. REVIEW 1994 F2 (the file's own schema may call `regexp` and any
# built-in), REVIEW 1994 L1 (no integrity check on a file from
# elsewhere), REVIEW 1990 D3 (a copy is migrated before its schema is
# judged) and REVIEW 1996 L1 (`burl_merge_report` reaches the same open
# with a file the model picked). `security_defensive_open_spec.cr` holds
# the DEFENSIVE half of F2.

# A copy of a one-note home, at rest, then edited by `raw_sql` on a plain
# SQLite connection, the way another program would edit it.
private def sst_pair(raw_sql : String? = nil, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    trip = notes.create(nil, "Trip", body: "one")
    home.save
    copy_path = File.join(File.dirname(home.path), "sst-copy-#{Random::Secure.hex(4)}.burl")
    begin
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        Burl::Notes.new(copy.db).create(nil, "Written on the road", body: "new over there")
      ensure
        copy.save
        copy.close
      end
      sst_raw(copy_path, raw_sql) if raw_sql
      yield home, copy_path, trip.id
    ensure
      {copy_path, "#{copy_path}-wal", "#{copy_path}-shm"}.each { |path| File.delete(path) if File.exists?(path) }
    end
  end
end

private def sst_raw(path : String, sql : String) : Nil
  DB.open("sqlite3://#{URI.encode_path(path)}?initial_pool_size=1&max_pool_size=1") do |raw|
    raw.using_connection do |conn|
      handle = conn.as(SQLite3::Connection).to_unsafe
      code = LibSQLite3.exec(handle, sql, nil, nil, nil)
      raise SQLite3::Exception.new(handle) unless code.zero?
    end
  end
end

# Home as a drain could change it.
private def sst_state(home : Burl::Database) : {String, Int64}
  {home.merkle.root_hash, home.db.scalar("SELECT COUNT(*) FROM imports").as(Int64)}
end

private def sst_receive(home : Burl::Database, copy_path : String) : HTTP::Client::Response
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

STRAY_SCHEMA = <<-SQL
  CREATE VIEW elsewhere AS SELECT ('a' REGEXP 'a') AS r;
  CREATE TRIGGER elsewhere_ai AFTER INSERT ON notes BEGIN SELECT 1; END;
  SQL

describe "a notebook's own schema, trusted less (plan 1967, fix batch 2)" do
  describe "1994 F2: trusted_schema and regexp" do
    it "opens every connection with trusted_schema off, burl's own and the shard's" do
      with_test_db do |db|
        db.db.scalar("PRAGMA trusted_schema").should eq(0)
        DB.open("sqlite3://#{URI.encode_path(db.path)}") do |raw|
          raw.scalar("PRAGMA trusted_schema").should eq(0)
        end
      end
    end

    it "refuses regexp inside a view even on a connection with trusted_schema on" do
      with_scratch_path do |path|
        Burl::Database.create(path).close
        replay_sql_script("CREATE VIEW elsewhere_view AS SELECT ('a' REGEXP 'a') AS r;", into: path)
        db = Burl::Database.open(path)
        begin
          db.db.using_connection do |conn|
            conn.exec "PRAGMA trusted_schema = 1"
            expect_raises(SQLite3::Exception, /unsafe use of regexp/i) do
              conn.scalar("SELECT r FROM elsewhere_view")
            end
          end
        ensure
          db.close
        end
      end
    end

    it "still answers REGEXP at the top level" do
      with_test_db do |db|
        db.db.scalar("SELECT 'notebook' REGEXP 'note+'").should eq(1)
        db.db.scalar("SELECT 'notebook' REGEXP '^z'").should eq(0)
      end
    end

    it "keeps fts5 working through burl's own triggers, on a fresh file and a reopened one" do
      with_scratch_path do |path|
        found = ->(db : Burl::Database, word : String) do
          db.db.query_all("SELECT rowid FROM notes_fts WHERE notes_fts MATCH ?", word, as: Int64)
        end
        db = Burl::Database.create(path)
        id = begin
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Birds", body: "pelican")
          found.call(db, "pelican").should eq([note.id])
          db.save
          note.id
        ensure
          db.close
        end
        db = Burl::Database.open(path)
        begin
          db.db.scalar("PRAGMA trusted_schema").should eq(0)
          notes = Burl::Notes.new(db.db)
          notes.set_body(id, "heron")
          found.call(db, "heron").should eq([id])
          found.call(db, "pelican").should be_empty
          notes.search_totals("heron").live.should eq(1)
          notes.search_regexp_totals("^her.n$").live.should eq(1)
          notes.delete(id)
          found.call(db, "heron").should be_empty
        ensure
          db.close
        end
      end
    end
  end

  describe "1990 D3 and 1994 L1: the copy is judged before it is opened" do
    it "refuses a copy holding a view or trigger this build does not declare, writing nothing" do
      sst_pair(STRAY_SCHEMA) do |home, copy_path|
        before = sst_state(home)
        expect_raises(Burl::Import::Refused,
          /2 views or triggers this build does not declare \(view elsewhere, trigger elsewhere_ai\)/) do
          home.import_from!(copy_path)
        end
        expect_raises(Burl::Import::Refused, /does not declare/) { Burl::Import.report(home, copy_path) }
        sst_state(home).should eq(before)
      end
    end

    it "refuses a copy that fails SQLite's integrity check, writing nothing" do
      sst_pair("PRAGMA ignore_check_constraints = 1; UPDATE notes SET archived = 2 WHERE title = 'Trip';") do |home, copy_path|
        before = sst_state(home)
        expect_raises(Burl::Import::Refused, /failed SQLite's integrity check \(CHECK constraint failed in notes/) do
          home.import_from!(copy_path)
        end
        sst_state(home).should eq(before)
      end
    end

    it "drains an honest copy as before (the absence control)" do
      sst_pair do |home, copy_path|
        home.import_from!(copy_path)
        Burl::Notes.new(home.db).all.map(&.title).should contain("Written on the road")
      end
    end
  end

  describe "1990 D3: a copy sent over the network is not migrated on the sender's word" do
    older = Burl::Migrate::CURRENT_VERSION - 1

    it "refuses an older-format copy at POST /receive, writing nothing" do
      sst_pair("PRAGMA user_version = #{older};") do |home, copy_path|
        before = sst_state(home)
        response = sst_receive(home, copy_path)
        response.status_code.should eq(409)
        response.body.should contain("notebook format #{older} and this burl is at #{Burl::Migrate::CURRENT_VERSION}")
        sst_state(home).should eq(before)
      end
    end

    it "drains a copy at this format at POST /receive (the absence control)" do
      sst_pair do |home, copy_path|
        sst_receive(home, copy_path).status_code.should eq(200)
        Burl::Notes.new(home.db).all.map(&.title).should contain("Written on the road")
      end
    end

    it "still migrates and drains an older-format copy a person imports from a file" do
      sst_pair("PRAGMA user_version = #{older};") do |home, copy_path|
        home.import_from!(copy_path)
        Burl::Notes.new(home.db).all.map(&.title).should contain("Written on the road")
      end
    end
  end

  describe "1996 L1: burl_merge_report on a file the model picked" do
    it "refuses a copy whose schema calls regexp, before the copy is opened" do
      sst_pair(STRAY_SCHEMA) do |home, copy_path|
        tools = Burl::MCP::Tools.new(Burl::Notes.new(home.db), home)
        before = sst_state(home)
        expect_raises(Burl::MCP::Tools::ToolFailure, /does not declare \(view elsewhere, trigger elsewhere_ai\)/) do
          tools.call("burl_merge_report", JSON.parse(%({"path":#{copy_path.to_json}})))
        end
        sst_state(home).should eq(before)
      end
    end
  end
end
