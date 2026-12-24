require "./spec_helper"
require "../src/burl/phone_engine"

# Format v46: the rows that say what this computer accepted each gain a
# `signature`, NULL on every row that was there. The records of todo.txt
# lines stay rows of `recipe_acceptance`, as 1.85 wrote them.
# Outside every note object, so no hash moves. The step signs
# nothing. Helpers are prefixed `v46_`, since every backend spec shares one
# binary.

private def v46_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# The two tables as v45 declared them, written out here and not read from
# the build under test.
private V46_V45_GUIDANCE_ACCEPTANCE = <<-SQL
  CREATE TABLE guidance_acceptance (
      note_stable_id TEXT NOT NULL,
      device         TEXT NOT NULL,
      guidance_hash  BLOB NOT NULL,
      accepted_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
      at_counter     INTEGER,
      PRIMARY KEY (note_stable_id, device)
  ) STRICT
  SQL

private V46_V45_RECIPE_ACCEPTANCE = <<-SQL
  CREATE TABLE recipe_acceptance (
      note_stable_id TEXT NOT NULL,
      device         TEXT NOT NULL,
      recipe_hash    BLOB NOT NULL,
      accepted_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
      reach          TEXT,
      PRIMARY KEY (note_stable_id, device)
  ) STRICT
  SQL

private V46_HASH   = Bytes.new(32, 7_u8)
private V46_DIGEST = Bytes.new(32, 9_u8)
private V46_AT     = "2026-12-20T08:00:00.000Z"

# Puts a current file's acceptance tables back as v45 had them, stamped 45,
# and fills them as a 1.85 left them on the computer `device`: a guidance
# press, a recipe accept, the record of a line typed, of a line ticked,
# and the row that said the lines had been looked at. One more row of each
# table belongs to another computer.
private def v46_rewind(path : String, device : String) : Nil
  v46_raw(path) do |raw|
    raw.exec "DROP TABLE guidance_acceptance"
    raw.exec V46_V45_GUIDANCE_ACCEPTANCE
    raw.exec "DROP TABLE recipe_acceptance"
    raw.exec V46_V45_RECIPE_ACCEPTANCE
    {device, "another-computer"}.each do |who|
      raw.exec "INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash, accepted_at, at_counter) " \
               "VALUES ('note-g', ?, ?, ?, 3)", who, V46_HASH, V46_AT
      raw.exec "INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, accepted_at, reach) " \
               "VALUES ('note-r', ?, ?, ?, '{\"verb-1\":\"aa\"}')", who, V46_HASH, V46_AT
    end
    raw.exec "INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, accepted_at, reach) " \
             "VALUES ('line:line-typed', ?, ?, ?, '{\"made\":\"typed\"}')", device, V46_DIGEST, V46_AT
    raw.exec "INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, accepted_at, reach) " \
             "VALUES ('line:line-ticked', ?, ?, ?, '{\"made\":\"run\",\"used\":\"yes\"}')", device, V46_DIGEST, V46_AT
    raw.exec "INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, accepted_at, reach) " \
             "VALUES ('line:line-unread', ?, ?, ?, 'not json')", device, V46_DIGEST, V46_AT
    raw.exec "INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, accepted_at, reach) " \
             "VALUES ('todo-lines', ?, x'', ?, '{}')", device, V46_AT
    raw.exec "PRAGMA user_version = 45"
  end
end

private def v46_seed(path : String, device : String) : Nil
  db = Burl::Database.create(path)
  begin
    notes = Burl::Notes.new(db.db, writer: nil)
    notes.create(nil, "Guided", body: "a")
    notes.create(nil, "Tidy", body: "b")
    db.save
  ensure
    db.close
  end
  v46_rewind(path, device)
end

private def v46_normal(sql : String) : String
  sql.gsub(/--[^\n]*/, "").gsub(/\s+/, " ").strip
end

private def v46_sql(path : String, table : String) : String
  v46_raw(path) { |raw| raw.scalar("SELECT sql FROM sqlite_schema WHERE name = ?", table).as(String) }
end

private V46_TABLES = {"guidance_acceptance", "recipe_acceptance"}

private def v46_signed(path : String) : Int64
  v46_raw(path) do |raw|
    V46_TABLES.sum { |table| raw.scalar("SELECT count(*) FROM #{table} WHERE signature IS NOT NULL").as(Int64) }
  end
end

# A config folder of its own for the host key, holding a key or not.
private def v46_keys(make : Bool, &)
  with_scratch_path("") do |dir|
    Dir.mkdir_p(dir)
    saved = Burl::AcceptSignature.keys
    keys = Burl::AcceptSignature::FileKeys.new(File.join(dir, "serve_host_key_ed25519"))
    Burl::AcceptSignature.keys = keys
    keys.signing if make
    begin
      yield dir
    ensure
      Burl::AcceptSignature.keys = saved
    end
  end
end

describe "Burl::Migrate to v46" do
  it "is the current version or older" do
    Burl::Migrate::CURRENT_VERSION.should be >= 46
  end

  it "keeps every row as it was, a line record too, with no signature, and moves no note's hash" do
    with_scratch_path do |path|
      v46_seed(path, Burl::DeviceId.current)
      guidance = v46_raw(path) { |raw| raw.query_all("SELECT note_stable_id, device, guidance_hash, accepted_at, at_counter FROM guidance_acceptance ORDER BY device", as: {String, String, Bytes, String, Int64?}) }
      recipes = v46_raw(path) { |raw| raw.query_all("SELECT note_stable_id, device, recipe_hash, accepted_at, reach FROM recipe_acceptance ORDER BY note_stable_id, device", as: {String, String, Bytes, String, String?}) }
      objects = v46_raw(path) { |raw| raw.scalar("SELECT count(*) FROM objects").as(Int64) }
      hashes = v46_raw(path) { |raw| raw.query_all("SELECT note_id, hash FROM note_hashes ORDER BY note_id", as: {Int64, Bytes}) }

      db = Burl::Database.open(path)
      begin
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        db.db.query_all("SELECT note_stable_id, device, guidance_hash, accepted_at, at_counter FROM guidance_acceptance ORDER BY device", as: {String, String, Bytes, String, Int64?}).should eq(guidance)
        db.db.query_all("SELECT note_stable_id, device, recipe_hash, accepted_at, reach FROM recipe_acceptance ORDER BY note_stable_id, device", as: {String, String, Bytes, String, String?}).should eq(recipes)
        db.db.query_all("SELECT note_id, hash FROM note_hashes ORDER BY note_id", as: {Int64, Bytes}).should eq(hashes)
        db.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(objects)
        db.merkle.consistent?.should be_true
      ensure
        db.close
      end
      v46_signed(path).should eq(0)
    end
  end

  it "leaves both tables as a fresh file declares them, and a second open changes nothing" do
    with_scratch_path do |fresh|
      Burl::Database.create(fresh).close
      with_scratch_path do |path|
        v46_seed(path, Burl::DeviceId.current)
        Burl::Database.open(path).close
        V46_TABLES.each { |table| v46_normal(v46_sql(path, table)).should eq(v46_normal(v46_sql(fresh, table))) }
        dump = -> { v46_raw(path) { |raw| V46_TABLES.map { |table| raw.query_all("SELECT quote(device) || count(*) FROM #{table} GROUP BY device ORDER BY device", as: String) } } }
        before = dump.call
        Burl::Database.open(path).close
        dump.call.should eq(before)
        v46_signed(path).should eq(0)
      end
    end
  end

  it "holds the check each table declares: a signature is 64 bytes or none" do
    with_test_db do |db|
      {"guidance_acceptance" => "guidance_hash", "recipe_acceptance" => "recipe_hash"}.each do |table, hash|
        head = "INSERT INTO #{table} (note_stable_id, device, #{hash}, signature) VALUES"
        expect_raises(SQLite3::Exception, /CHECK/) { db.db.exec "#{head} ('short', 'd', zeroblob(32), x'0102')" }
        expect_raises(SQLite3::Exception, /CHECK/) { db.db.exec "#{head} ('long', 'd', zeroblob(32), zeroblob(65))" }
        db.db.exec "#{head} ('none', 'd', zeroblob(32), NULL)"
        db.db.exec "#{head} ('whole', 'd', zeroblob(32), zeroblob(64))"
        db.db.scalar("SELECT count(*) FROM #{table}").as(Int64).should eq(2)
      end
    end
  end

  # Opening a file must never put this computer's name to rows that came
  # with it: whoever handed the file over wrote them.
  it "signs no row at the upgrade, with this computer's key there, in any way of opening" do
    v46_keys(make: true) do |_dir|
      device = Burl::DeviceId.current
      with_scratch_path do |path|
        v46_seed(path, device)
        Burl::Database.open(path).close
        v46_signed(path).should eq(0)
      end
      with_scratch_path do |path|
        v46_seed(path, device)
        previous_process = Burl::Attribution.process
        previous_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
        phone = Burl::PhoneEngine.open(path, "SM-S921U")
        begin
          v46_raw(path) { |raw| raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION) }
        ensure
          phone.close
          Burl::Attribution.process = previous_process
          previous_host ? (ENV[Burl::Attribution::HOST_ENV_VAR] = previous_host) : ENV.delete(Burl::Attribution::HOST_ENV_VAR)
        end
        v46_signed(path).should eq(0)
      end
      with_scratch_path do |path|
        v46_seed(path, device)
        Burl::Serve::Client.unaccept!(path, device)
        v46_signed(path).should eq(0)
      end
    end
  end

  it "makes no key file at the upgrade" do
    v46_keys(make: false) do |dir|
      with_scratch_path do |path|
        v46_seed(path, Burl::DeviceId.current)
        Burl::Database.open(path).close
        Dir.children(dir).should be_empty
      end
    end
  end

  it "removes this computer's rows, line records too, from a fetched file, and keeps the others'" do
    with_scratch_path do |path|
      device = Burl::DeviceId.current
      v46_seed(path, device)
      Burl::Serve::Client.unaccept!(path, device)
      v46_raw(path) do |raw|
        raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        raw.query_all("SELECT device FROM guidance_acceptance", as: String).should eq(["another-computer"])
        raw.query_all("SELECT device FROM recipe_acceptance", as: String).should eq(["another-computer"])
      end
    end
  end
end
