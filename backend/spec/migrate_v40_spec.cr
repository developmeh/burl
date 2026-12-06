require "./spec_helper"

# Notebook format v40 (plan 411, REVIEW 2187): `trust_records` and
# `guidance_writes`, new and empty, and `line_attributions` rebuilt with
# `arrival INTEGER PRIMARY KEY`, the durable arrival key. The author card
# names the writer whose row arrived last (`Attribution.line_author`), and
# that order was the table's rowid, which SQLite does not promise to keep
# through VACUUM for a table with no INTEGER PRIMARY KEY. Helpers are
# prefixed `v40_`, since every backend spec shares one binary.

private def v40_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

private def v40_sql(db : DB::Database, name : String) : String?
  db.query_one?("SELECT sql FROM sqlite_schema WHERE name = ?", name, as: String)
end

# `migrate_spec`'s `schema_of`, copied because it is private to that file.
private def v40_normalize_sql(sql : String?) : String?
  return nil unless sql
  sql.lines.map { |line| line.sub(/--.*$/, "") }.join(" ")
    .gsub(/\s+/, " ").gsub('"', "").gsub(/ ([,)])/, "\\1").strip
end

private def v40_schema_of(db : DB::Database) : Array({String, String, String?})
  rows = [] of {String, String, String?}
  db.query("SELECT type, name, sql FROM sqlite_schema ORDER BY type, name") do |rs|
    rs.each { rows << {rs.read(String), rs.read(String), v40_normalize_sql(rs.read(String?))} }
  end
  rows
end

private def v40_fresh_schema : Array({String, String, String?})
  with_scratch_path do |fresh_path|
    fresh = Burl::Database.create(fresh_path)
    begin
      v40_schema_of(fresh.db)
    ensure
      fresh.close
    end
  end
end

private def v40_hash(seed : Int32) : Bytes
  Bytes.new(32) { |i| ((seed * 31 + i) % 256).to_u8 }
end

# Each row as (arrival or rowid, line), in arrival order.
private def v40_arrivals(db : DB::Database, column : String = "arrival") : Array({Int64, String})
  db.query_all("SELECT #{column}, line_stable_id FROM line_attributions ORDER BY #{column}", as: {Int64, String})
end

# Turns `path`, a file this build made, into one v1.81.0 (format 39) would
# have left: `line_attributions` in the v39 spelling holding `rows` at the
# rowids given, no trust tables, stamped 39. The rowids leave gaps and their
# order disagrees with the key's, so a copy that went by the key, or that
# renumbered, would show.
private def v40_as_v39!(path : String, rows : Array({Int64, String})) : Nil
  v40_raw(path) do |raw|
    raw.exec "DROP TABLE line_attributions"
    raw.exec Burl::Migrate::LINE_ATTRIBUTIONS_V39
    rows.each_with_index do |(rowid, line), i|
      raw.exec "INSERT INTO line_attributions (rowid, line_stable_id, content_hash, seq, write_id) VALUES (?, ?, ?, 0, ?)",
        rowid, line, v40_hash(i), "write-#{line}"
    end
    raw.exec "DROP TABLE trust_records"
    raw.exec "DROP TABLE guidance_writes"
    raw.exec "PRAGMA user_version = 39"
  end
end

# Arrival order disagrees with key order: "zeta" sorts last and arrived
# first.
private V40_ROWS = [{5_i64, "zeta"}, {9_i64, "alpha"}, {12_i64, "mid"}]

describe "Burl::Migrate v40 (plan 411, REVIEW 2187)" do
  # The real case: a file v1.81.0 wrote. After one open its schema is a
  # fresh file's, which `SchemaKnowledge` needs to take a write and a drain
  # needs to compare, and each row's arrival is the rowid it had.
  it "gives each v39 row its rowid as its arrival, and leaves a fresh file's schema" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      v40_as_v39!(path, V40_ROWS)
      # The fixture fired: the v39 shape at 39, its order disagreeing with
      # the key's, and a schema a fresh open would not leave.
      v40_raw(path) do |raw|
        raw.scalar("PRAGMA user_version").as(Int64).should eq(39)
        v40_arrivals(raw, "rowid").should eq(V40_ROWS)
        raw.query_all("SELECT line_stable_id FROM line_attributions ORDER BY line_stable_id, content_hash, seq, write_id",
          as: String).should_not eq(V40_ROWS.map(&.[1]))
        v40_schema_of(raw).should_not eq(v40_fresh_schema)
      end
      db = Burl::Database.open(path)
      begin
        Burl::Notes.new(db.db).create(nil, "Written after", body: "x")
        db.save
      ensure
        db.close
      end
      v40_raw(path) do |raw|
        v40_arrivals(raw).should eq(V40_ROWS)
        v40_schema_of(raw).should eq(v40_fresh_schema)
        v40_sql(raw, "line_attributions").should eq(Burl::Migrate::IDENTITY_DDL["line_attributions"])
        v40_sql(raw, "trust_records").should eq(Burl::Migrate::IDENTITY_DDL["trust_records"])
        v40_sql(raw, "guidance_writes").should eq(Burl::Migrate::IDENTITY_DDL["guidance_writes"])
        v40_sql(raw, "line_attributions_v39").should be_nil
        raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
      end
    end
  end

  it "changes nothing on a second open" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      v40_as_v39!(path, V40_ROWS)
      Burl::Database.open(path).close
      before = v40_raw(path) { |raw| {v40_schema_of(raw), v40_arrivals(raw)} }
      Burl::Database.open(path).close
      v40_raw(path) { |raw| {v40_schema_of(raw), v40_arrivals(raw)}.should eq(before) }
    end
  end

  # `LINE_ATTRIBUTIONS_V39` is what a drain accepts from a source not yet
  # migrated, so it has to be the text released files hold, not this
  # build's idea of it. A file made from the frozen v36 schema stores it.
  it "spells the v39 table as a released file stores it" do
    with_scratch_path do |path|
      replay_sql_script(File.read(File.join(__DIR__, "fixtures", "schema_v36.sql")), into: path)
      v40_raw(path) { |raw| v40_sql(raw, "line_attributions").should eq(Burl::Migrate::LINE_ATTRIBUTIONS_V39) }
    end
  end

  # Why the column exists: SQLite keeps an INTEGER PRIMARY KEY through
  # VACUUM, gaps included. A gap is where a renumbering would show.
  it "keeps every arrival, gaps included, through VACUUM and VACUUM INTO" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      v40_as_v39!(path, V40_ROWS)
      Burl::Database.open(path).close
      v40_raw(path) do |raw|
        raw.exec "VACUUM"
        v40_arrivals(raw).should eq(V40_ROWS)
      end
      with_scratch_path do |into|
        v40_raw(path) { |raw| raw.exec "VACUUM INTO ?", into }
        v40_raw(into) { |raw| v40_arrivals(raw).should eq(V40_ROWS) }
      end
    end
  end

  # A copy made by v1.81.0 drains into a v40 home. The drain checks the
  # source's identity DDL before opening it, so the v39 spelling has to be
  # accepted (`Import.earlier_identity_ddl?`); refused, every phone and
  # fork on the last release could not come home.
  it "drains a copy whose line_attributions is still the v39 table" do
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(home_path)
        begin
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
          home.save
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          Burl::Notes.new(copy.db).create(nil, "From the v39 copy")
          copy.save
          copy.close
          v40_as_v39!(copy_path, [{7_i64, "from-copy"}])
          v40_raw(copy_path) { |raw| v40_sql(raw, "line_attributions").should eq(Burl::Migrate::LINE_ATTRIBUTIONS_V39) }

          home.import_from!(copy_path).nothing_to_do.should be_false
          Burl::Notes.new(home.db).all.map(&.title).should contain("From the v39 copy")
          home.db.query_all("SELECT line_stable_id FROM line_attributions", as: String).should contain("from-copy")
        ensure
          home.close
        end
      end
    end
  end

  # `arrival` never travels (`Migrate::LOCAL_COLUMNS`). A row given with
  # another file's arrival lands under this file's next number. Carried, it
  # would collide with the row here that already holds that number, and
  # `INSERT OR IGNORE` would drop it without a word.
  it "numbers carried rows here, and never drops one whose arrival collides" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        db.db.exec "INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES ('here', ?, 0, 'w-here')",
          v40_hash(1)
        here = db.db.scalar("SELECT arrival FROM line_attributions WHERE line_stable_id = 'here'").as(Int64)
        rows = Burl::Import::IdentityRows.new
        carried = [here, "there", v40_hash(2), 0_i64, "w-there"] of DB::Any
        columns = %w[arrival line_stable_id content_hash seq write_id]
        rows["line_attributions"] = {columns, [carried]}
        Burl::WriteTransaction.open(db.db) { |conn| Burl::Import.union_identity!(conn, rows) }
        v40_arrivals(db.db).map(&.[1]).should eq(%w[here there])
        db.db.scalar("SELECT arrival FROM line_attributions WHERE line_stable_id = 'there'").as(Int64).should be > here
      ensure
        db.close
      end
    end
  end

  it "leaves arrival out of what a copy carries" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Migrate.carried_columns(db.db, "line_attributions").should eq(%w[line_stable_id content_hash seq write_id])
        Burl::Migrate.carried_columns(db.db, "cross_signatures").should contain("signature")
      ensure
        db.close
      end
    end
  end

  # `guidance_writes` names an unsigned writer as well as a signed one, so
  # the accept bar can say "burl-mcp on lenovo changed ..." (REVIEW 2187,
  # frame guidance-g2-bar-names-writer). Unsigned is the columns' defaults,
  # `''` and `x''`, never half of a signature, and the primary key alone
  # refuses a repeat. An unsigned writer leaves both columns out: an empty
  # `Bytes` binds as NULL, which the table refuses.
  #
  # Each refused insert runs on its own connection, because a statement
  # that failed raises again when its pool is closed, which would be after
  # `expect_raises` had returned.
  it "keeps an unsigned guidance writer, and refuses half a signature" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      head = "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host"
      values = "VALUES ('n1', ?, 'burl-mcp on lenovo', 'mcp', 'lenovo'"
      unsigned = "#{head}) #{values})"
      fingerprint_only = "#{head}, key_fingerprint) #{values}, 'SHA256:abc')"
      signature_only = "#{head}, signature) #{values}, ?)"
      signed = "#{head}, key_fingerprint, signature) #{values}, 'SHA256:abc', ?)"
      refused = ->(sql : String, args : Array(DB::Any)) {
        expect_raises(SQLite3::Exception, /CHECK/) { v40_raw(path) { |own| own.exec sql, args: args } }
      }
      refused.call(fingerprint_only, [v40_hash(2)] of DB::Any)
      refused.call(signature_only, [v40_hash(2), Bytes.new(64, 1_u8)] of DB::Any)
      refused.call(signed, [v40_hash(2), Bytes.new(63, 1_u8)] of DB::Any)
      v40_raw(path) do |raw|
        raw.exec unsigned, v40_hash(1)
        raw.exec(unsigned.sub("INSERT", "INSERT OR IGNORE"), v40_hash(1)).rows_affected.should eq(0)
        raw.exec signed, v40_hash(2), Bytes.new(64, 1_u8)
        raw.scalar("SELECT count(*) FROM guidance_writes").as(Int64).should eq(2)
      end
    end
  end
end
