require "./spec_helper"

# Plan 411, SLICE ID1-SCHEMA (note 1103): notebook format v32, the six
# tables the first identity build writes into. Nothing writes them yet,
# so every row here is planted by SQL, the way a later slice's writer
# will spell it. What is under test is the format: the migration, the
# constraints, that nothing is hashed, and that a copy, a fork and a
# drain carry the rows by union.

private IDENTITY_TABLES = %w[attribution_writes line_attributions identity_keys
  alias_certificates cross_signatures root_signatures]

private def with_raw(path : String, &)
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

private def count(db : DB::Database, table : String) : Int64
  db.scalar("SELECT COUNT(*) FROM #{table}").as(Int64)
end

private def tables_present(db : DB::Database) : Array(String)
  IDENTITY_TABLES.select do |name|
    db.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE type = 'table' AND name = ?", name).as(Int64) > 0
  end
end

# Every row of every table outside v32's, each cell `quote()`d so a BLOB
# compares by its bytes. The comparison the AC asks for: no existing row
# changed.
private def every_row(db : DB::Database) : Hash(String, Array(String))
  names = db.query_all("SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' " \
                       "ORDER BY name", as: String) - IDENTITY_TABLES
  names.to_h do |table|
    columns = db.query_all("SELECT name FROM pragma_table_info(?)", table, as: String)
    cells = columns.map { |c| "quote(\"#{c}\")" }.join(" || ',' || ")
    {table, db.query_all("SELECT #{cells} FROM \"#{table}\" ORDER BY 1", as: String)}
  end
end

private def bytes(seed : Int32, size : Int32 = 32) : Bytes
  Bytes.new(size) { |i| ((seed * 31 + i) % 256).to_u8 }
end

# One row in each of the six tables, distinct per `tag`. `line` names the
# line the attribution is about.
private def plant(db : DB::Database, tag : String, seed : Int32, line : String = "line-#{tag}") : Nil
  db.exec "INSERT INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature, at) " \
          "VALUES (?, ?, 'ui', 'lenovo', ?, ?, '2026-11-01T00:00:00.000Z')", "write-#{tag}", "author #{tag}", "SHA256:#{tag}", bytes(seed, 64)
  db.exec "INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES (?, ?, 0, ?)",
    line, bytes(seed), "write-#{tag}"
  db.exec "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'root')",
    "SHA256:#{tag}", bytes(seed), "machine #{tag}"
  db.exec "INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature) " \
          "VALUES (?, ?, ?, ?)", "SHA256:alias-#{tag}", "SHA256:#{tag}", "agent #{tag}", bytes(seed + 1, 64)
  db.exec "INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
    "SHA256:#{tag}", "SHA256:other-#{tag}", bytes(seed + 2, 64)
  db.exec "INSERT INTO root_signatures (root_hash, key_fingerprint, signature) VALUES (?, ?, ?)",
    bytes(seed + 3), "SHA256:#{tag}", bytes(seed + 4, 64)
end

# The six tables' rows as text, for comparing two files. By the columns that
# travel (`Migrate.carried_columns`): `line_attributions.arrival` (v40) is
# each file's own numbering, so one row has a different arrival in each.
private def identity_rows(db : DB::Database) : Array(String)
  IDENTITY_TABLES.flat_map do |table|
    columns = Burl::Migrate.carried_columns(db, table)
    cells = columns.map { |c| "quote(\"#{c}\")" }.join(" || ',' || ")
    db.query_all("SELECT '#{table}:' || #{cells} FROM #{table} ORDER BY 1", as: String)
  end
end

# A file at v31: v32's tables dropped and 31 stamped over a file this
# build made, holding a note, so every other table is exactly what the
# current migration produces.
private def with_v31_file(version : Int32 = 31, drop : Array(String) = IDENTITY_TABLES, &)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::Notes.new(db.db).create(nil, "Alpha", body: "one\ntwo")
      db.save
    ensure
      db.close
    end
    with_raw(path) do |raw|
      drop.each { |table| raw.exec "DROP TABLE #{table}" }
      raw.exec "PRAGMA user_version = #{version}"
    end
    yield path
  end
end

private def user_version(path : String) : Int64
  with_raw(path) { |raw| return raw.scalar("PRAGMA user_version").as(Int64) }
  raise "unreachable"
end

describe "Burl::Migrate, identity tables (v32, plan 411 ID1-SCHEMA)" do
  it "creates a fresh file at v32 holding the six tables, empty" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        tables_present(db.db).should eq(IDENTITY_TABLES)
        IDENTITY_TABLES.each { |table| count(db.db, table).should eq(0) }
      ensure
        db.close
      end
      user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
    end
  end

  it "sets up the v31 fixture without the six tables" do
    with_v31_file do |path|
      with_raw(path) { |raw| tables_present(raw).should be_empty }
      user_version(path).should eq(31)
    end
  end

  [31, Burl::Migrate::CURRENT_VERSION + 1].each do |version|
    it "migrates a file stamped #{version} without changing any existing row or the merkle root" do
      with_v31_file(version) do |path|
        before = {} of String => Array(String)
        root = ""
        with_raw(path) do |raw|
          before = every_row(raw)
          root = raw.query_one("SELECT hex(hash) FROM merkle_roots WHERE name = 'live'", as: String)
        end
        before["notes"].size.should eq(1)

        db = Burl::Database.open(path)
        begin
          tables_present(db.db).should eq(IDENTITY_TABLES)
          IDENTITY_TABLES.each { |table| count(db.db, table).should eq(0) }
          Burl::SchemaKnowledge.unknown_objects_for(db.db).should be_empty
          Burl::Migrate.run(db.db).should be_false
        ensure
          db.close
        end
        with_raw(path) do |raw|
          every_row(raw).should eq(before)
          raw.query_one("SELECT hex(hash) FROM merkle_roots WHERE name = 'live'", as: String).should eq(root)
        end
        user_version(path).should eq(version == 31 ? Burl::Migrate::CURRENT_VERSION : version)
      end
    end
  end

  it "matches a fresh file's schema after migrating" do
    with_v31_file do |path|
      db = Burl::Database.open(path)
      begin
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            schema = "SELECT type, name, sql FROM sqlite_schema WHERE name IN (#{IDENTITY_TABLES.map { |t| "'#{t}'" }.join(", ")}) " \
                     "OR tbl_name IN (#{IDENTITY_TABLES.map { |t| "'#{t}'" }.join(", ")}) ORDER BY type, name"
            db.db.query_all(schema, as: {String, String, String?})
              .should eq(fresh.db.query_all(schema, as: {String, String, String?}))
          ensure
            fresh.close
          end
        end
      ensure
        db.close
      end
    end
  end

  it "adds only the tables a file is missing, and keeps rows in the ones it has" do
    with_v31_file(drop: %w[cross_signatures root_signatures]) do |path|
      with_raw(path) do |raw|
        raw.exec "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:kept', ?, 'kept', 'root')",
          bytes(7)
      end
      db = Burl::Database.open(path)
      begin
        tables_present(db.db).should eq(IDENTITY_TABLES)
        db.db.query_all("SELECT name FROM identity_keys", as: String).should eq(["kept"])
      ensure
        db.close
      end
    end
  end

  # One transaction: a failure in the last table's statement leaves the
  # file exactly as it was, the first five tables included.
  it "rolls back every table when one cannot be created" do
    with_v31_file do |path|
      with_raw(path) { |raw| raw.exec "CREATE VIEW root_signatures AS SELECT 1 AS x" }
      expect_raises(Exception, /root_signatures/) { Burl::Database.open(path) }
      with_raw(path) do |raw|
        tables_present(raw).should be_empty
        raw.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE type = 'view' AND name = 'root_signatures'")
          .as(Int64).should eq(1)
      end
      user_version(path).should eq(31)
    end
  end

  it "keeps a line that goes A to B to A under two authors as three rows, and refuses a repeat" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        a, b = bytes(1), bytes(2)
        db.db.exec "INSERT INTO attribution_writes (write_id, author, client, host, at) VALUES ('w1', 'paul', 'ui', 'lenovo', 't'), ('w2', 'agent', 'ui', 'lenovo', 't')"
        {% for row in [{"a", 0, "w1"}, {"b", 0, "w2"}, {"a", 1, "w2"}] %}
          db.db.exec "INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES ('L', ?, ?, ?)",
            {{row[0].id}}, {{row[1]}}, {{row[2]}}
        {% end %}
        count(db.db, "line_attributions").should eq(3)
        expect_raises(SQLite3::Exception, /UNIQUE constraint failed/) do
          db.db.exec "INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES ('L', ?, 1, 'w2')", a
        end
      ensure
        db.close
      end
    end
  end

  # The key is the whole statement, so a write that names a different
  # author, or the same one signed, is a second row; the same unsigned
  # write arriving twice is one, though two of its columns are NULL.
  it "keeps one row for a repeated unsigned write, and a second for any other column" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        insert = "INSERT OR IGNORE INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature) VALUES (?, ?, 'ui', 'lenovo', ?, ?)"
        db.db.exec insert, "w", "paul", nil, nil
        db.db.exec insert, "w", "paul", nil, nil
        count(db.db, "attribution_writes").should eq(1)
        db.db.exec insert, "w", "someone else", nil, nil
        db.db.exec insert, "w", "paul", "SHA256:paul", bytes(1, 64)
        count(db.db, "attribution_writes").should eq(3)
      ensure
        db.close
      end
    end
  end

  # The key's stand-ins for NULL are '' and x'', so neither may be
  # stored: a planted ('', x'') write would take an honest unsigned
  # write's key and keep it out (burl-support's re-pass, Z1). A plain
  # INSERT is refused; the drain's INSERT OR IGNORE skips the row, since
  # IGNORE applies to a CHECK too, and the honest write then lands.
  it "refuses an empty fingerprint or signature, so nothing can take an unsigned write's key" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        insert = "INSERT INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature) VALUES (?, ?, 'ui', 'lenovo', ?, ?)"
        expect_raises(SQLite3::Exception, /CHECK constraint failed/) { db.db.exec "INSERT INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature) VALUES ('w1', 'paul', 'ui', 'lenovo', '', x'')" }
        expect_raises(SQLite3::Exception, /CHECK constraint failed/) { db.db.exec insert, "w1", "paul", "", bytes(1, 64) }
        expect_raises(SQLite3::Exception, /CHECK constraint failed/) { db.db.exec insert, "w1", "paul", "SHA256:paul", Bytes.new(0) }

        union = "INSERT OR IGNORE INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature) VALUES (?, ?, 'ui', 'lenovo', ?, ?)"
        db.db.exec("INSERT OR IGNORE INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature) " \
                   "VALUES ('w1', 'paul', 'ui', 'lenovo', '', x'')").rows_affected.should eq(0)
        db.db.exec(union, "w1", "paul", nil, nil).rows_affected.should eq(1)
        db.db.query_all("SELECT IFNULL(key_fingerprint, 'NULL') FROM attribution_writes WHERE write_id = 'w1'", as: String)
          .should eq(["NULL"])
      ensure
        db.close
      end
    end
  end

  # ID1-NAMES draws a person's write ("you . lenovo") apart from an
  # agent's ("burl-44 ?"), so every write says which client made it and
  # on which host. A plain INSERT, because OR IGNORE would skip the
  # refusals silently.
  it "keeps a write from each client, and refuses an unknown client or an empty host" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        insert = "INSERT INTO attribution_writes (write_id, author, client, host) VALUES (?, 'paul', ?, ?)"
        %w[ui cli mcp import].each { |client| db.db.exec insert, "w-#{client}", client, "lenovo" }
        db.db.query_all("SELECT client FROM attribution_writes ORDER BY client", as: String)
          .should eq(%w[cli import mcp ui])
        expect_raises(SQLite3::Exception, /CHECK constraint failed/) { db.db.exec insert, "w-x", "web", "lenovo" }
        expect_raises(SQLite3::Exception, /CHECK constraint failed/) { db.db.exec insert, "w-y", "ui", "" }
        # The same write from another client, or on another host, is another statement.
        db.db.exec insert, "w-ui", "ui", "pauls-mbp"
        db.db.exec insert, "w-ui", "mcp", "lenovo"
        db.db.scalar("SELECT COUNT(*) FROM attribution_writes WHERE write_id = 'w-ui'").as(Int64).should eq(3)
      ensure
        db.close
      end
    end
  end

  it "refuses a half-signed write, a key that is not 32 bytes, an unknown kind, a negative seq and a self cross-signature" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        refusals = {
          "INSERT INTO attribution_writes (write_id, author, client, host, key_fingerprint, at) VALUES ('w', 'a', 'ui', 'lenovo', 'SHA256:x', 't')" => [] of DB::Any,
          "INSERT INTO attribution_writes (write_id, author, client, host, signature, at) VALUES ('w', 'a', 'ui', 'lenovo', x'00', 't')"            => [] of DB::Any,
          "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('f', ?, 'n', 'root')"                                            => [bytes(1, 31).as(DB::Any)],
          "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('f', ?, 'n', 'person')"                                          => [bytes(1).as(DB::Any)],
          "INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES ('L', ?, -1, 'w')"                                    => [bytes(1).as(DB::Any)],
          "INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES ('L', ?, 0, 'w')"                                     => [bytes(1, 31).as(DB::Any)],
          "INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('f', 'f', x'00')"                               => [] of DB::Any,
        }
        refusals.each do |sql, args|
          expect_raises(SQLite3::Exception, /CHECK constraint failed/) { db.db.exec sql, args: args }
        end
        db.db.exec "INSERT INTO attribution_writes (write_id, author, client, host, at) VALUES ('unsigned', 'burl-mcp on lenovo', 'ui', 'lenovo', 't')"
        db.db.exec "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('f', ?, 'n', 'alias')", bytes(1)
        IDENTITY_TABLES.sum { |table| count(db.db, table) }.should eq(2)
      ensure
        db.close
      end
    end
  end

  it "keeps every row out of the merkle hash" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        root = db.merkle.root_hash
        plant(db.db, "x", 1)
        db.merkle.rebuild!.should eq(root)
        db.merkle.root_hash.should eq(root)
      ensure
        db.close
      end
    end
  end
end

describe "v32's tables travel by union (plan 411 ID1-SCHEMA)" do
  it "carries every row in a published copy" do
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(home_path)
        begin
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
          plant(home.db, "home", 1)
          home.save
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            identity_rows(copy.db).should eq(identity_rows(home.db))
            identity_rows(copy.db).size.should eq(6)
          ensure
            copy.close
          end
        ensure
          home.close
        end
      end
    end
  end

  # Rows from both sides survive, a row both hold is one row, and a
  # cross-signature that arrives changes nothing about who is trusted:
  # linked trust needs home's own half (coordinator, 2026-11-01; Paul,
  # REVIEW 1102 question 1: "Just the link").
  it "drains the copy's rows into home by union, and records only the copy itself as a sender, untrusted" do
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(home_path)
        begin
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
          plant(home.db, "both", 1)
          home.save
          home.publish_copy_to(copy_path)
          plant(home.db, "home", 2)
          home.save
          copy = Burl::Database.open(copy_path)
          plant(copy.db, "copy", 3)
          copy.db.exec "INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) " \
                       "VALUES ('SHA256:copy', 'SHA256:home', x'01')"
          Burl::Notes.new(copy.db).create(nil, "Only on the copy")
          copy.save
          copy_rows = identity_rows(copy.db)
          copy.close
          home_rows = identity_rows(home.db)
          senders = home.db.query_all("SELECT token || ',' || trusted || ',' || policy FROM senders ORDER BY 1", as: String)
          token = home.db.query_one("SELECT copy_id FROM published_copies", as: String)

          home.import_from!(copy_path)
          identity_rows(home.db).should eq((home_rows + copy_rows).uniq.sort_by { |r| {IDENTITY_TABLES.index(r.split(':').first).not_nil!, r} })
          IDENTITY_TABLES.each { |table| count(home.db, table).should eq(3 + (table == "cross_signatures" ? 1 : 0)) }
          home.db.query_all("SELECT token || ',' || trusted || ',' || policy FROM senders ORDER BY 1", as: String)
            .should eq((senders + ["#{token},0,guarded"]).sort)
          home.db.scalar("SELECT COUNT(*) FROM senders WHERE trusted = 1").as(Int64).should eq(0)

          # The same rows arriving again are the same rows.
          home.import_from!(copy_path)
          IDENTITY_TABLES.each { |table| count(home.db, table).should eq(3 + (table == "cross_signatures" ? 1 : 0)) }
        ensure
          home.close
        end
      end
    end
  end

  # A cross-signature changes no note, so the copy's tree is where home
  # last drained it and the drain has nothing to do -- except land it.
  it "lands identity rows from a copy whose tree has not moved" do
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(home_path)
        begin
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
          home.save
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          Burl::Notes.new(copy.db).create(nil, "Beta")
          copy.save
          copy.close
          home.import_from!(copy_path).nothing_to_do.should be_false
          home.import_from!(copy_path).nothing_to_do.should be_true

          copy = Burl::Database.open(copy_path)
          copy.db.exec "INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) " \
                       "VALUES ('SHA256:mac', 'SHA256:lenovo', x'01')"
          copy.save
          copy.close
          home.import_from!(copy_path).nothing_to_do.should be_true
          home.db.query_all("SELECT signer_fingerprint FROM cross_signatures", as: String).should eq(["SHA256:mac"])
          home.db.scalar("SELECT COUNT(*) FROM senders WHERE trusted = 1").as(Int64).should eq(0)
        ensure
          home.close
        end
      end
    end
  end

  # burl-support's break pass (Y1): a junk row planted under a name must
  # not keep the true row with that name out. Both stay, and a reader
  # keeps the one that verifies.
  it "lands a true key and cross-signature beside junk rows home already holds under the same names" do
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(home_path)
        begin
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
          home.save
          home.publish_copy_to(copy_path)
          home.db.exec "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:paul', ?, 'attacker', 'root')",
            Bytes.new(32)
          home.db.exec "INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) " \
                       "VALUES ('SHA256:paul', 'SHA256:laptop', x'00')"
          home.db.exec "INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature) " \
                       "VALUES ('SHA256:agent', 'SHA256:paul', 'agent', x'00')"
          home.db.exec "INSERT INTO root_signatures (root_hash, key_fingerprint, signature) VALUES (?, 'SHA256:paul', x'00')", bytes(9)
          home.save

          copy = Burl::Database.open(copy_path)
          copy.db.exec "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:paul', ?, 'paul', 'root')",
            bytes(1)
          copy.db.exec "INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) " \
                       "VALUES ('SHA256:paul', 'SHA256:laptop', ?)", bytes(2, 64)
          copy.db.exec "INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature) " \
                       "VALUES ('SHA256:agent', 'SHA256:paul', 'agent', ?)", bytes(3, 64)
          copy.db.exec "INSERT INTO root_signatures (root_hash, key_fingerprint, signature) VALUES (?, 'SHA256:paul', ?)",
            bytes(9), bytes(4, 64)
          Burl::Notes.new(copy.db).create(nil, "Only on the copy")
          copy.save
          copy.close

          home.import_from!(copy_path)
          home.db.query_all("SELECT hex(public_key) FROM identity_keys WHERE fingerprint = 'SHA256:paul' ORDER BY 1", as: String)
            .should eq([bytes(1).hexstring.upcase, Bytes.new(32).hexstring.upcase].sort)
          %w[cross_signatures alias_certificates root_signatures].each { |table| count(home.db, table).should eq(2) }
        ensure
          home.close
        end
      end
    end
  end

  # `seq` counts on one machine. Two machines that give one line the same
  # text both write seq 0, and both authors survive the drain.
  it "keeps both authors when two machines give one line the same text" do
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(home_path)
        begin
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
          home.save
          home.publish_copy_to(copy_path)
          attribute = ->(db : DB::Database, write : String, author : String) do
            db.exec "INSERT INTO attribution_writes (write_id, author, client, host) VALUES (?, ?, 'ui', 'lenovo')", write, author
            db.exec "INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES ('L', ?, 0, ?)",
              bytes(7), write
          end
          attribute.call(home.db, "on-lenovo", "paul")
          home.save
          copy = Burl::Database.open(copy_path)
          attribute.call(copy.db, "on-mac", "an agent")
          Burl::Notes.new(copy.db).create(nil, "Only on the copy")
          copy.save
          copy.close

          home.import_from!(copy_path)
          home.db.query_all("SELECT w.author FROM line_attributions a JOIN attribution_writes w ON w.write_id = a.write_id " \
                            "WHERE a.line_stable_id = 'L' AND a.seq = 0 ORDER BY 1", as: String)
            .should eq(["an agent", "paul"])
        ensure
          home.close
        end
      end
    end
  end

  # A home this build may not write refuses the drain before the
  # unmoved-tree path is reached, so rows it lacks are refused aloud
  # rather than dropped (burl-support Y4).
  it "refuses a copy whose tree has not moved, carrying rows home lacks, on a home it cannot write" do
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(home_path)
        Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
        home.save
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        Burl::Notes.new(copy.db).create(nil, "Beta")
        copy.save
        copy.close
        home.import_from!(copy_path).nothing_to_do.should be_false
        home.close

        copy = Burl::Database.open(copy_path)
        plant(copy.db, "copy", 3)
        copy.save
        copy.close
        with_raw(home_path) { |raw| raw.exec "CREATE TABLE mystery_table (x INTEGER) STRICT" }

        home = Burl::Database.open(home_path)
        begin
          expect_raises(Exception, /mystery_table/) { home.import_from!(copy_path) }
          identity_rows(home.db).should be_empty
        ensure
          home.close
        end
      end
    end
  end

  # ID1-SCHEMA-GUARD (burl-support's Z2 and L1). `#to_v32` keeps a
  # table that already exists, so a source whose identity tables were
  # made under other DDL keeps it: a weaker one holds rows home refuses,
  # which the union skips and every later drain counts as missing, and an
  # older one lacks columns home reads. Either is refused before anything
  # is opened or written, naming the table (Paul, question prompt:
  # "Shorter, no blame").
  {
    "a weaker CHECK, holding a row home refuses" => [
      "DROP INDEX attribution_writes_one_statement",
      "DROP TABLE attribution_writes",
      "CREATE TABLE attribution_writes (write_id TEXT NOT NULL, author TEXT NOT NULL, " \
      "client TEXT NOT NULL CHECK (client IN ('ui', 'cli', 'mcp', 'import')), host TEXT NOT NULL CHECK (host <> ''), " \
      "key_fingerprint TEXT, signature BLOB, at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')), " \
      "CHECK ((key_fingerprint IS NULL) = (signature IS NULL))) STRICT",
      "CREATE UNIQUE INDEX attribution_writes_one_statement ON attribution_writes " \
      "(write_id, author, client, host, IFNULL(key_fingerprint, ''), IFNULL(signature, x''))",
      "INSERT INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature) " \
      "VALUES ('w3', 'paul', 'ui', 'lenovo', '', x'')",
    ],
    "no client or host, as an earlier lane build made it" => [
      "DROP INDEX attribution_writes_one_statement",
      "DROP TABLE attribution_writes",
      "CREATE TABLE attribution_writes (write_id TEXT NOT NULL, author TEXT NOT NULL, key_fingerprint TEXT, " \
      "signature BLOB, at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')), " \
      "CHECK ((key_fingerprint IS NULL) = (signature IS NULL))) STRICT",
      "CREATE UNIQUE INDEX attribution_writes_one_statement ON attribution_writes " \
      "(write_id, author, IFNULL(key_fingerprint, ''), IFNULL(signature, x''))",
    ],
    "a key on the name alone and no index, as the first lane build made it" => [
      "DROP INDEX attribution_writes_one_statement",
      "DROP TABLE attribution_writes",
      "CREATE TABLE attribution_writes (write_id TEXT PRIMARY KEY, author TEXT NOT NULL, key_fingerprint TEXT, " \
      "signature BLOB, at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')), " \
      "CHECK ((key_fingerprint IS NULL) = (signature IS NULL))) STRICT",
    ],
    # burl-support's pass on the guard: G1, G2 and G3.
    "this build's DDL, but rows its CHECKs refuse, written with the CHECKs switched off" => [
      "PRAGMA ignore_check_constraints = 1",
      "INSERT INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature) " \
      "VALUES ('w1', 'paul', 'ui', 'lenovo', '', x''), ('w2', 'paul', 'web', 'lenovo', NULL, NULL)",
    ],
    "its name in another case, under a weaker CHECK" => [
      "DROP INDEX attribution_writes_one_statement",
      "DROP TABLE attribution_writes",
      "CREATE TABLE Attribution_Writes (write_id TEXT NOT NULL, author TEXT NOT NULL, " \
      "client TEXT NOT NULL, host TEXT NOT NULL, key_fingerprint TEXT, signature BLOB, " \
      "at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))) STRICT",
    ],
    "this build's DDL but no index, holding the same unsigned write twice" => [
      "DROP INDEX attribution_writes_one_statement",
      "INSERT INTO attribution_writes (write_id, author, client, host) " \
      "VALUES ('w1', 'paul', 'ui', 'lenovo'), ('w1', 'paul', 'ui', 'lenovo')",
    ],
  }.each do |shape, wound|
    it "refuses a source whose attribution_writes has #{shape}, naming the table" do
      with_scratch_path do |home_path|
        with_scratch_path do |copy_path|
          with_scratch_path do |control_path|
            home = Burl::Database.create(home_path)
            begin
              Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
              home.save
              home.publish_copy_to(copy_path)
              home.publish_copy_to(control_path)
              {copy_path, control_path}.each do |path|
                copy = Burl::Database.open(path)
                Burl::Notes.new(copy.db).create(nil, "From #{File.basename(path)}")
                copy.save
                copy.close
              end
              with_raw(copy_path) { |raw| wound.each { |sql| raw.exec sql } }

              expect_raises(Burl::Import::Refused,
                "the source's identity table attribution_writes is not the one notebook format " \
                "#{Burl::Migrate::CURRENT_VERSION} defines (the source is format #{Burl::Migrate::CURRENT_VERSION}), " \
                "so nothing was drained") do
                home.import_from!(copy_path)
              end
              identity_rows(home.db).should be_empty
              Burl::Notes.new(home.db).all.map(&.title).should_not contain("From #{File.basename(copy_path)}")

              # The control: a copy whose tables are this build's drains.
              home.import_from!(control_path).nothing_to_do.should be_false
              Burl::Notes.new(home.db).all.map(&.title).should contain("From #{File.basename(control_path)}")
            ensure
              home.close
            end
          end
        end
      end
    end
  end

  # Plan 282, DEVVERSION: the refusal names both formats. It said "notebook
  # format 32" whatever either side was; here the source claims format 7.
  it "names this build's format and the source's when it refuses an identity table" do
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(home_path)
        begin
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
          home.save
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          Burl::Notes.new(copy.db).create(nil, "From the copy")
          copy.save
          copy.close
          with_raw(copy_path) do |raw|
            raw.exec "DROP INDEX attribution_writes_one_statement"
            raw.exec "PRAGMA user_version = 7"
          end
          expect_raises(Burl::Import::Refused,
            "the source's identity table attribution_writes is not the one notebook format " \
            "#{Burl::Migrate::CURRENT_VERSION} defines (the source is format 7), so nothing was drained") do
            home.import_from!(copy_path)
          end
        ensure
          home.close
        end
      end
    end
  end

  # The guard's other side: tables `#to_v32` made, spelled as
  # `Migrate::IDENTITY_DDL` spells them rather than as schema.sql does,
  # are this build's, and the copy drains.
  it "drains a copy whose identity tables were made by migrating it from v31" do
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(home_path)
        begin
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
          home.save
          home.publish_copy_to(copy_path)
          with_raw(copy_path) do |raw|
            raw.exec "DROP INDEX attribution_writes_one_statement"
            IDENTITY_TABLES.each { |table| raw.exec "DROP TABLE #{table}" }
            raw.exec "PRAGMA user_version = 31"
          end
          copy = Burl::Database.open(copy_path)
          tables_present(copy.db).should eq(IDENTITY_TABLES)
          plant(copy.db, "copy", 3)
          Burl::Notes.new(copy.db).create(nil, "From the migrated copy")
          copy.save
          copy.close

          home.import_from!(copy_path).nothing_to_do.should be_false
          count(home.db, "attribution_writes").should eq(1)
          Burl::Notes.new(home.db).all.map(&.title).should contain("From the migrated copy")
        ensure
          home.close
        end
      end
    end
  end

  it "adopts no row from a drain it refuses" do
    with_scratch_path do |home_path|
      with_scratch_path do |stranger_path|
        stranger = Burl::Database.create(stranger_path)
        Burl::Notes.new(stranger.db).create(nil, "Not yours", body: "x")
        plant(stranger.db, "stranger", 5)
        stranger.save
        stranger.close
        home = Burl::Database.create(home_path)
        begin
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
          home.save
          expect_raises(Exception) { home.import_from!(stranger_path) }
          identity_rows(home.db).should be_empty
        ensure
          home.close
        end
      end
    end
  end

  # Reverting a drain undoes its tree, not its statements: the identity
  # rows it unioned stay, and nothing records which drain brought them
  # (burl-coordinator, 2026-11-01).
  it "keeps a reverted drain's identity rows" do
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(home_path)
        begin
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
          home.save
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          plant(copy.db, "copy", 3)
          Burl::Notes.new(copy.db).create(nil, "Only on the copy")
          copy.save
          copy_rows = identity_rows(copy.db)
          copy.close

          import_id = home.import_from!(copy_path).import_id.not_nil!
          identity_rows(home.db).should eq(copy_rows)
          snapshot = home.merkle.roots("history").find { |r| r.reason == "import #{import_id}" }.not_nil!
          home.revert_to!(snapshot.name)
          # The revert ran: the note the drain brought is gone.
          Burl::Notes.new(home.db).all.map(&.title).should_not contain("Only on the copy")
          identity_rows(home.db).should eq(copy_rows)
        ensure
          home.close
        end
      end
    end
  end

  # Keys, certificates and cross-signatures go whole: a reader of the fork
  # verifies without home. Attributions go only for the lines the fork
  # carries, with their writes, and no root signature goes: home's roots
  # are not the fork's tree.
  it "forks every key, certificate and cross-signature, the carried lines' attributions, and no root signature" do
    with_scratch_path do |home_path|
      with_scratch_path do |fork_path|
        home = Burl::Database.create(home_path)
        begin
          notes = Burl::Notes.new(home.db)
          kept = notes.create(nil, "Kept", body: "kept line")
          notes.create(nil, "Left out", body: "left line")
          home.save
          kept_line = Burl::Blocks.new(home.db).of(kept.id)[0].stable_id
          left_line = Burl::Blocks.new(home.db).of(notes.all.find(&.title.==("Left out")).not_nil!.id)[0].stable_id
          plant(home.db, "kept", 1, line: kept_line)
          plant(home.db, "left", 2, line: left_line)
          home.save

          Burl::Fork.write!(home, kept.id, fork_path)
          fork = Burl::Database.open(fork_path)
          begin
            %w[identity_keys alias_certificates cross_signatures].each { |table| count(fork.db, table).should eq(2) }
            fork.db.query_all("SELECT line_stable_id FROM line_attributions", as: String).should eq([kept_line])
            fork.db.query_all("SELECT write_id FROM attribution_writes", as: String).should eq(["write-kept"])
            count(fork.db, "root_signatures").should eq(0)
          ensure
            fork.close
          end
        ensure
          home.close
        end
      end
    end
  end
end
