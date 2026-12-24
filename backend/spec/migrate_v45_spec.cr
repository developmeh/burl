require "./spec_helper"
require "../src/burl/phone_engine"

# Format v45 (plan 2542, REVIEW 2559 item 7 and REVIEW 2561):
# `guidance_writes.counter`, in the primary key, by rebuild, 0 on every
# existing row; and `guidance_acceptance.at_counter`, NULL on every
# existing row. Both outside every note object, so no hash moves. Helpers
# are prefixed `v45_`, since every backend spec shares one binary.

private class MigrateV45Key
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

private def v45_as(machine : MigrateV45Key, &)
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

private def v45_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# `guidance_writes` as v40 to v44 declared it, written out here and not
# read from the build under test.
private V45_V44_GUIDANCE_WRITES = <<-SQL
  CREATE TABLE guidance_writes (
      note_stable_id  TEXT NOT NULL,
      guidance_hash   BLOB NOT NULL CHECK (length(guidance_hash) = 32),
      author          TEXT NOT NULL,
      client          TEXT NOT NULL CHECK (client IN ('ui', 'cli', 'mcp', 'import')),
      host            TEXT NOT NULL CHECK (host <> ''),
      key_fingerprint TEXT NOT NULL DEFAULT '',
      signature       BLOB NOT NULL DEFAULT x'',
      at              TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
      PRIMARY KEY (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature),
      CHECK ((key_fingerprint = '') = (length(signature) = 0)),
      CHECK (key_fingerprint = '' OR length(signature) = 64)
  ) STRICT
  SQL

private V45_V44_GUIDANCE_ACCEPTANCE = <<-SQL
  CREATE TABLE guidance_acceptance (
      note_stable_id TEXT NOT NULL,
      device         TEXT NOT NULL,
      guidance_hash  BLOB NOT NULL,
      accepted_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
      PRIMARY KEY (note_stable_id, device)
  ) STRICT
  SQL

# Puts a current file's two guidance tables back as v44 had them, with the
# same rows in the same order, stamped 44. Every row must be one a v44
# build could have written: counter 0.
private def v45_rewind(path : String) : Nil
  v45_raw(path) do |raw|
    raw.scalar("SELECT count(*) FROM guidance_writes WHERE counter <> 0").as(Int64).should eq(0)
    raw.exec "ALTER TABLE guidance_writes RENAME TO guidance_writes_v45"
    raw.exec V45_V44_GUIDANCE_WRITES
    raw.exec "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature, at) " \
             "SELECT note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature, at " \
             "FROM guidance_writes_v45 ORDER BY rowid"
    raw.exec "DROP TABLE guidance_writes_v45"
    raw.exec "ALTER TABLE guidance_acceptance RENAME TO guidance_acceptance_v45"
    raw.exec V45_V44_GUIDANCE_ACCEPTANCE
    raw.exec "INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash, accepted_at) " \
             "SELECT note_stable_id, device, guidance_hash, accepted_at FROM guidance_acceptance_v45"
    raw.exec "DROP TABLE guidance_acceptance_v45"
    raw.exec "PRAGMA user_version = 44"
    raw.query_all("SELECT name FROM pragma_table_info('guidance_writes')", as: String).should_not contain("counter")
    raw.query_all("SELECT name FROM pragma_table_info('guidance_acceptance')", as: String).should_not contain("at_counter")
  end
end

private def v45_normal(sql : String) : String
  sql.gsub(/\s+/, " ").strip
end

private def v45_sql(path : String, table : String) : String
  v45_raw(path) { |raw| raw.scalar("SELECT sql FROM sqlite_schema WHERE name = ?", table).as(String) }
end

private def v45_rows(db : DB::Database)
  db.query_all("SELECT note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature, at " \
               "FROM guidance_writes ORDER BY rowid", as: {String, Bytes, String, String, String, String, Bytes, String})
end

# A row signed as a build before v45 signed it: no counter, no notebook.
private def v45_signed_row(db : Burl::Database, machine : MigrateV45Key, note : Burl::Note, hash : String) : Nil
  name = machine.root.name
  statement = Burl::GuidanceWrites.statement(note.stable_id, Burl::Merkle.bin(hash), name, "ui", name, machine.fingerprint)
  db.db.exec "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature) " \
             "VALUES (?, ?, ?, 'ui', ?, ?, ?)", note.stable_id, Burl::Merkle.bin(hash), name, name,
    machine.fingerprint, machine.sign(statement)
end

# A file as a v44 build left it: "Signed" holds guidance lenovo signed,
# "Pressed" guidance this machine pressed Accept on, "Open" guidance nobody
# accepted, with an unsigned row. Returns the three notes' ids.
private def v45_seed(path : String, lenovo : MigrateV45Key) : {Int64, Int64, Int64}
  db = Burl::Database.create(path)
  begin
    Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, lenovo.root) }
    notes = Burl::Notes.new(db.db, writer: nil)
    guidance = Burl::Guidance.new(db.db, writer: nil)
    signed, pressed, open = notes.create(nil, "Signed", body: "a"), notes.create(nil, "Pressed", body: "b"), notes.create(nil, "Open", body: "c")
    guidance.set(signed.id, ["Lanes never push."])
    v45_signed_row(db, lenovo, signed, guidance.object_for(signed.id).not_nil!.hash)
    guidance.set(pressed.id, ["Lanes never merge."])
    guidance.accept!(pressed.id)
    guidance.set(open.id, ["Lanes may push."])
    db.db.exec "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host) VALUES (?, ?, 'burl-mcp on lenovo', 'mcp', 'lenovo')",
      open.stable_id, Burl::Merkle.bin(guidance.object_for(open.id).not_nil!.hash)
    db.save
    {signed.id, pressed.id, open.id}
  ensure
    db.close
  end
end

private def v45_complete(db : Burl::Database, ids : {Int64, Int64, Int64}) : Array(Bool)
  ids.to_a.map { |id| Burl::Guidance.new(db.db, writer: nil).cascade(id).complete? }
end

describe "Burl::Migrate to v45 (plan 2542)" do
  it "is the current version or older" do
    Burl::Migrate::CURRENT_VERSION.should be >= 45
  end

  it "carries every guidance_writes row with counter 0, in order, and moves no note's hash" do
    lenovo = MigrateV45Key.new("lenovo")
    with_scratch_path do |path|
      v45_seed(path, lenovo)
      before = Burl::Database.open(path)
      root, hashes, objects = begin
        {before.merkle.root_hash,
         before.db.query_all("SELECT note_id, hash FROM note_hashes ORDER BY note_id", as: {Int64, Bytes}),
         before.db.scalar("SELECT count(*) FROM objects").as(Int64)}
      ensure
        before.close
      end
      v45_rewind(path)
      rows = v45_raw(path) { |raw| v45_rows(raw) }
      rows.size.should eq(2)

      db = Burl::Database.open(path)
      begin
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        v45_rows(db.db).should eq(rows)
        db.db.query_all("SELECT counter FROM guidance_writes", as: Int64).should eq([0_i64, 0_i64])
        # The proof that nothing rehashes: the stored tree is the one
        # before, no object was added, and it still describes the rows.
        db.merkle.root_hash.should eq(root)
        db.db.query_all("SELECT note_id, hash FROM note_hashes ORDER BY note_id", as: {Int64, Bytes}).should eq(hashes)
        db.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(objects)
        db.merkle.consistent?.should be_true
      ensure
        db.close
      end
    end
  end

  # Since format 46 a press from before it counts for nothing (it carries no
  # signature of this computer's key), so the pressed text waits again.
  it "keeps in force what a signature held in force, and nothing else" do
    lenovo = MigrateV45Key.new("lenovo")
    with_scratch_path do |path|
      ids = v45_seed(path, lenovo)
      v45_as(lenovo) do
        before = Burl::Database.open(path)
        begin
          v45_complete(before, ids).should eq([true, true, false])
        ensure
          before.close
        end
        v45_rewind(path)
        db = Burl::Database.open(path)
        begin
          v45_complete(db, ids).should eq([true, false, false])
          db.db.query_all("SELECT at_counter FROM guidance_acceptance", as: Int64?).should eq([nil])
        ensure
          db.close
        end
      end
    end
  end

  it "leaves both tables as a fresh file declares them, and a second open changes nothing" do
    lenovo = MigrateV45Key.new("lenovo")
    with_scratch_path do |fresh|
      Burl::Database.create(fresh).close
      with_scratch_path do |path|
        v45_seed(path, lenovo)
        v45_rewind(path)
        v45_sql(path, "guidance_writes").should eq(Burl::Migrate::GUIDANCE_WRITES_V44)
        Burl::Database.open(path).close
        {"guidance_writes", "guidance_acceptance"}.each do |table|
          v45_normal(v45_sql(path, table)).should eq(v45_normal(v45_sql(fresh, table)))
        end
        v45_sql(path, "guidance_writes").should eq(Burl::Migrate::IDENTITY_DDL["guidance_writes"])
        v45_raw(path) { |raw| raw.scalar("SELECT count(*) FROM sqlite_schema WHERE name LIKE '%_v44' OR name LIKE '%_v45'").as(Int64).should eq(0) }
        rows = v45_raw(path) { |raw| v45_rows(raw) }
        Burl::Database.open(path).close
        v45_raw(path) { |raw| v45_rows(raw).should eq(rows) }
      end
    end
  end

  it "holds the checks the table declares: an unsigned row has no counter, and no counter is negative" do
    with_test_db do |db|
      head = "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host"
      expect_raises(SQLite3::Exception, /CHECK/) do
        db.db.exec "#{head}, counter) VALUES ('n', zeroblob(32), 'a', 'mcp', 'h', 1)"
      end
      expect_raises(SQLite3::Exception, /CHECK/) do
        db.db.exec "#{head}, key_fingerprint, signature, counter) VALUES ('n', zeroblob(32), 'a', 'mcp', 'h', 'SHA256:x', zeroblob(64), -1)"
      end
      # The same key over the same text at two counters is two rows.
      2.times do |i|
        db.db.exec "#{head}, key_fingerprint, signature, counter) VALUES ('n', zeroblob(32), 'a', 'mcp', 'h', 'SHA256:x', zeroblob(64), ?)", i + 1
      end
      db.db.scalar("SELECT count(*) FROM guidance_writes").as(Int64).should eq(2)
    end
  end

  # A copy made by v1.83.0 or earlier drains into a v45 home. The drain
  # checks the source's identity DDL before opening it, so the v44
  # spelling has to be accepted (`Import.earlier_identity_ddl?`).
  it "drains a copy whose guidance_writes is still the v44 table, and its rows arrive with counter 0" do
    lenovo = MigrateV45Key.new("lenovo")
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(home_path)
        begin
          note = Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
          home.save
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            Burl::WriteTransaction.open(copy.db) { |conn| Burl::Identity.record_root!(conn, lenovo.root) }
            Burl::Guidance.new(copy.db, writer: nil).set(note.id, ["From the v44 copy."])
            v45_signed_row(copy, lenovo, note, Burl::Guidance.new(copy.db, writer: nil).object_for(note.id).not_nil!.hash)
            copy.save
          ensure
            copy.close
          end
          v45_rewind(copy_path)
          v45_sql(copy_path, "guidance_writes").should eq(Burl::Migrate::GUIDANCE_WRITES_V44)

          home.import_from!(copy_path).nothing_to_do.should be_false
          Burl::Guidance.new(home.db).of(note.id).map(&.text).should eq(["From the v44 copy."])
          home.db.query_all("SELECT key_fingerprint, counter FROM guidance_writes", as: {String, Int64})
            .should eq([{lenovo.fingerprint, 0_i64}])
          v45_as(lenovo) { Burl::Guidance.new(home.db, writer: nil).cascade(note.id).complete?.should be_true }
        ensure
          home.close
        end
      end
    end
  end

  # A build before v45 reads a signed row under the one statement it
  # knows. A counted row does not verify under it, so such a build counts
  # it for nothing; it cannot write the file at all (`NewerFileRefused`).
  it "signs a counted row so that the statement of a build before v45 does not verify it" do
    lenovo = MigrateV45Key.new("lenovo")
    with_test_db do |db|
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, lenovo.root) }
      note = Burl::Notes.new(db.db, writer: nil).create(nil, "Work", body: "")
      v45_as(lenovo) do
        saved = Burl::Attribution.device_signer
        Burl::Attribution.device_signer = lenovo
        begin
          Burl::Guidance.new(db.db, writer: Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")).set(note.id, ["Lanes never push."])
        ensure
          Burl::Attribution.device_signer = saved
        end
        Burl::Guidance.new(db.db, writer: nil).cascade(note.id).complete?.should be_true
      end
      hash, author, client, host, fingerprint, signature, counter = db.db.query_one(
        "SELECT guidance_hash, author, client, host, key_fingerprint, signature, counter FROM guidance_writes",
        as: {Bytes, String, String, String, String, Bytes, Int64})
      counter.should eq(1)
      earlier = Burl::GuidanceWrites.statement(note.stable_id, hash, author, client, host, fingerprint)
      Burl::Identity.verify?(lenovo.root.public_key, earlier, signature).should be_false
      counted = Burl::GuidanceWrites.statement(Burl::Identity::Link.notebook_of(db.db).not_nil!, note.stable_id, hash,
        counter, author, client, host, fingerprint)
      Burl::Identity.verify?(lenovo.root.public_key, counted, signature).should be_true
    end
  end

  # A copy still at v44 sends its rows up, or home's rows reach it, column
  # by column (`Identity::Rows`). Rows that name no counter land with 0.
  it "takes rows that name no counter, as a v44 copy sends them, with counter 0" do
    with_test_db do |db|
      columns = %w[note_stable_id guidance_hash author client host key_fingerprint signature at]
      row = ["n".as(DB::Any), Bytes.new(32).as(DB::Any), "a".as(DB::Any), "mcp".as(DB::Any), "h".as(DB::Any),
             "".as(DB::Any), Bytes.new(0).as(DB::Any), "2026-12-01T00:00:00.000Z".as(DB::Any)]
      Burl::WriteTransaction.open(db.db) do |conn|
        Burl::Identity::Rows.union!(conn, {"guidance_writes" => {columns, [row]}}).should eq(1)
      end
      db.db.query_all("SELECT counter FROM guidance_writes", as: Int64).should eq([0_i64])
      Burl::Migrate.carried_columns(db.db, "guidance_writes").should contain("counter")
      Burl::Identity::Rows::CARRIED.should_not contain("guidance_acceptance")
      Burl::Migrate::IDENTITY_DDL.has_key?("guidance_acceptance").should be_false
    end
  end

  # The phone's engine opens its copy through the same migration.
  it "opens a v44 copy through the phone's engine, at v45" do
    lenovo = MigrateV45Key.new("lenovo")
    with_scratch_path do |path|
      v45_seed(path, lenovo)
      v45_rewind(path)
      previous_process = Burl::Attribution.process
      previous_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
      phone = Burl::PhoneEngine.open(path, "SM-S921U")
      begin
        v45_raw(path) do |raw|
          raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
          raw.query_all("SELECT counter FROM guidance_writes", as: Int64).should eq([0_i64, 0_i64])
        end
      ensure
        phone.close
        Burl::Attribution.process = previous_process
        previous_host ? (ENV[Burl::Attribution::HOST_ENV_VAR] = previous_host) : ENV.delete(Burl::Attribution::HOST_ENV_VAR)
      end
    end
  end

  # Paul, REVIEW 2592 item 1: "The update settles them: nothing waits on the
  # day, and only removals made after the update wait for a press".
  it "writes a press for each removal made before v45, which counts until format 46" do
    lenovo = MigrateV45Key.new("lenovo")
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      pressed_id, signed_id, kept_id = begin
        Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, lenovo.root) }
        notes = Burl::Notes.new(db.db, writer: nil)
        guidance = Burl::Guidance.new(db.db, writer: nil)
        # Guidance this machine pressed Accept on, cleared since.
        pressed = notes.create(nil, "Pressed", body: "a")
        guidance.set(pressed.id, ["Lanes never merge."])
        guidance.accept!(pressed.id)
        guidance.set(pressed.id, [] of String)
        # Guidance lenovo signed, cleared since.
        signed = notes.create(nil, "Signed", body: "b")
        guidance.set(signed.id, ["Lanes never push."])
        v45_signed_row(db, lenovo, signed, guidance.object_for(signed.id).not_nil!.hash)
        guidance.set(signed.id, [] of String)
        # Guidance lenovo signed that the note still holds.
        kept = notes.create(nil, "Kept", body: "c")
        guidance.set(kept.id, ["Lanes ask first."])
        v45_signed_row(db, lenovo, kept, guidance.object_for(kept.id).not_nil!.hash)
        db.save
        {pressed.id, signed.id, kept.id}
      ensure
        db.close
      end
      v45_as(lenovo) do
        v45_rewind(path)
        db = Burl::Database.open(path)
        begin
          guidance = Burl::Guidance.new(db.db, writer: nil)
          # The step writes this computer's press for each removal. Since format
          # 46 a press without this computer's signature counts for nothing, so
          # the removal a signature held in force waits again, and the note
          # whose text only an old press held reads as one never in force.
          guidance.removals_waiting.should eq([signed_id])
          [pressed_id, signed_id, kept_id].map { |id| guidance.cascade(id).complete? }.should eq([true, false, true])
          # The note that still holds its text is not touched: one press row
          # for each cleared note, none for it.
          db.db.query_all("SELECT n.title, a.at_counter FROM guidance_acceptance a JOIN notes n ON n.stable_id = a.note_stable_id " \
                          "ORDER BY n.title", as: {String, Int64?}).should eq([{"Pressed", 0_i64}, {"Signed", 0_i64}])
          db.db.query_all("SELECT DISTINCT lower(hex(guidance_hash)) FROM guidance_acceptance", as: String)
            .should eq([Burl::GuidanceWrites::REMOVED])
          # A removal made after the update waits.
          guidance.set(pressed_id, ["Lanes never merge."])
          guidance.accept!(pressed_id)
          guidance.set(pressed_id, [] of String)
          guidance.removals_waiting.should eq([pressed_id, signed_id])
        ensure
          db.close
        end
        # A second open settles nothing again: the later removal still waits.
        again = Burl::Database.open(path)
        begin
          Burl::Guidance.new(again.db, writer: nil).removals_waiting.should eq([pressed_id, signed_id])
        ensure
          again.close
        end
      end
    end
  end
end
