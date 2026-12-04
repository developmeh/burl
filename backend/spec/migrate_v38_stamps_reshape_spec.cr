require "./spec_helper"

# v38's `stamps` table changed shape after master builds had stamped files
# 38 (plan 1857 STAMPS, 5abe533c5): a stamp was a line and an offset
# (`block_stable_id`, `dx_cells`, `dy_rows`, indexed by `stamps_block_idx`)
# and is now a spot on the page (`x`, `y`). A file written in between holds
# the old shape at 38, and with it every write was refused as unknown
# structure. Helpers are prefixed `v38r_`, since every backend spec shares
# one binary.

private V38R_OLD_STAMPS = <<-SQL
  CREATE TABLE stamps (
      stable_id       TEXT NOT NULL,
      lineage         TEXT NOT NULL,
      note_stable_id  TEXT NOT NULL,
      block_stable_id TEXT NOT NULL,
      shader          TEXT NOT NULL,
      animation       TEXT NOT NULL CHECK (animation IN ('once', 'perpetual')),
      dx_cells        INTEGER NOT NULL DEFAULT 0 CHECK (dx_cells >= 0),
      dy_rows         INTEGER NOT NULL DEFAULT 0 CHECK (dy_rows >= 0),
      size_cells      INTEGER NOT NULL DEFAULT 2 CHECK (size_cells >= 1),
      image_hash      TEXT CHECK (image_hash IS NULL OR length(image_hash) = 64),
      caption         TEXT CHECK (caption IS NULL OR length(caption) BETWEEN 1 AND 60),
      at              TEXT NOT NULL,
      PRIMARY KEY (stable_id)
  ) STRICT
  SQL

private def v38r_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

private def v38r_columns(db : DB::Database) : Array(String)
  db.query_all("SELECT name FROM pragma_table_info('stamps')", as: String)
end

private def v38r_sql(db : DB::Database, name : String) : String?
  db.query_one?("SELECT sql FROM sqlite_schema WHERE name = ?", name, as: String)
end

# The whole schema, normalized as `migrate_spec`'s `schema_of` does, and a
# fresh file's to hold it against (`should_match_a_fresh_schema` there).
# Copies, because those are private to that file. The whole schema and not
# one table: `SchemaKnowledge` refuses a write over any object it does not
# declare, so a stray table or index left behind breaks the file just as
# the old shape did.
private def v38r_normalize_sql(sql : String?) : String?
  return nil unless sql
  sql.lines.map { |line| line.sub(/--.*$/, "") }.join(" ")
    .gsub(/\s+/, " ").gsub('"', "").gsub(/ ([,)])/, "\\1").strip
end

private def v38r_schema_of(db : DB::Database) : Array({String, String, String?})
  rows = [] of {String, String, String?}
  db.query("SELECT type, name, sql FROM sqlite_schema ORDER BY type, name") do |rs|
    rs.each { rows << {rs.read(String), rs.read(String), v38r_normalize_sql(rs.read(String?))} }
  end
  rows
end

private def v38r_fresh_schema : Array({String, String, String?})
  with_scratch_path do |fresh_path|
    fresh = Burl::Database.create(fresh_path)
    begin
      v38r_schema_of(fresh.db)
    ensure
      fresh.close
    end
  end
end

# Every schema object's text and every stamp, so "a second open changes
# nothing" is one comparison.
private def v38r_snapshot(db : DB::Database) : {Array(String), Array(String)}
  schema = db.query_all("SELECT type || ' ' || name || ' ' || coalesce(sql, '') FROM sqlite_schema ORDER BY type, name", as: String)
  stamps = db.query_all("SELECT stable_id || ',' || x || ',' || y || ',' || at FROM stamps ORDER BY stable_id", as: String)
  {schema, stamps}
end

# A file stamped 38 whose `stamps` is the old line shape, empty, as a master
# build between the STAMPS commit and 5abe533c5 wrote it: no build wrote a
# row in that shape. It holds the note "Stamped" with three lines.
private def v38r_old_shape_file(path : String) : Nil
  db = Burl::Database.create(path)
  Burl::Notes.new(db.db).create(nil, "Stamped", body: "one\ntwo\nthree")
  db.save
  db.close
  v38r_raw(path) do |raw|
    raw.exec "DROP TABLE stamps"
    raw.exec V38R_OLD_STAMPS
    raw.exec "CREATE INDEX stamps_note_idx ON stamps (note_stable_id)"
    raw.exec "CREATE INDEX stamps_block_idx ON stamps (block_stable_id)"
  end
end

# The stable ids of "Stamped" and of its lines, in order.
private def v38r_lines(raw : DB::Database) : {String, Array(String)}
  note = raw.query_one("SELECT stable_id FROM notes WHERE title = 'Stamped'", as: String)
  blocks = raw.query_all("SELECT stable_id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Stamped') " \
                         "ORDER BY ordinal", as: String)
  {note, blocks}
end

private def v38r_old_stamp(raw : DB::Database, id : String, note : String, block : String, dx : Int32, dy : Int32,
                           caption : String? = nil, image_hash : String? = nil) : Nil
  raw.exec "INSERT INTO stamps (stable_id, lineage, note_stable_id, block_stable_id, shader, animation, " \
           "dx_cells, dy_rows, size_cells, image_hash, caption, at) " \
           "VALUES (?, ?, ?, ?, 'fire', 'once', ?, ?, 3, ?, ?, '2026-11-26T12:00:00.000Z')",
    id, "lineage-#{id}", note, block, dx, dy, image_hash, caption
end

# Opens the file through `Burl::Database` and writes a note, which is what
# the old shape made impossible.
private def v38r_open_and_write(path : String, title : String) : Nil
  db = Burl::Database.open(path)
  begin
    Burl::Notes.new(db.db).create(nil, title, body: "x")
    db.save
  ensure
    db.close
  end
end

describe "Burl::Migrate v38 stamps reshape (plan 1857)" do
  # Predicted: the real case. Before the reshape the first write is refused
  # as unknown structure (`Burl::UnknownSchemaRefused`, measured on
  # 5ad378efa). After it the file takes the write, and its whole schema is
  # a fresh file's: `SchemaKnowledge` refuses on any extra object, and a
  # drain compares `stamps`' and its index's text, which are checked too.
  it "opens a v38 file with the old, empty line-shaped stamps and takes writes" do
    with_scratch_path do |path|
      v38r_old_shape_file(path)
      # The fixture fired: the old shape and its index, at 38.
      v38r_raw(path) do |raw|
        v38r_columns(raw).should contain("block_stable_id")
        v38r_sql(raw, "stamps_block_idx").should_not be_nil
        raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        # The comparison below can fail on this file: before the open its
        # schema is not a fresh one's.
        v38r_schema_of(raw).should_not eq(v38r_fresh_schema)
      end
      v38r_open_and_write(path, "Written after")
      v38r_raw(path) do |raw|
        v38r_schema_of(raw).should eq(v38r_fresh_schema)
        raw.scalar("SELECT count(*) FROM notes WHERE title = 'Written after'").as(Int64).should eq(1)
        v38r_sql(raw, "stamps").should eq(Burl::Migrate::IDENTITY_DDL["stamps"])
        v38r_sql(raw, "stamps_note_idx").should eq(Burl::Migrate::STAMPS_INDEXES["stamps_note_idx"])
        v38r_sql(raw, "stamps_block_idx").should be_nil
        v38r_sql(raw, "stamps_line_shape").should be_nil
        raw.scalar("SELECT count(*) FROM stamps").as(Int64).should eq(0)
        raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
      end
    end
  end

  # Predicted: a hand-made row keeps every field but its spot, which the
  # approximate rule gives: x is dx_cells cells, y is the line's index plus
  # dy_rows, in eighths of a cell, and a stamp whose line is gone goes to
  # the top.
  it "keeps a hand-made old-shape stamp, at the spot the approximate rule gives" do
    with_scratch_path do |path|
      v38r_old_shape_file(path)
      v38r_raw(path) do |raw|
        note, blocks = v38r_lines(raw)
        blocks.size.should eq(3)
        v38r_old_stamp(raw, "on-third", note, blocks[2], dx: 3, dy: 1, caption: "ship it", image_hash: "ab" * 32)
        v38r_old_stamp(raw, "line-gone", note, "0" * 32, dx: 2, dy: 4)
      end
      v38r_open_and_write(path, "Written after")
      v38r_raw(path) do |raw|
        note, _ = v38r_lines(raw)
        row = raw.query_one("SELECT lineage, note_stable_id, shader, animation, x, y, size_cells, image_hash, caption, at " \
                            "FROM stamps WHERE stable_id = 'on-third'",
          as: {String, String, String, String, Int64, Int64, Int64, String?, String?, String})
        row.should eq({"lineage-on-third", note, "fire", "once", 24_i64, 24_i64, 3_i64, "ab" * 32, "ship it",
                       "2026-11-26T12:00:00.000Z"})
        raw.query_one("SELECT x, y FROM stamps WHERE stable_id = 'line-gone'", as: {Int64, Int64}).should eq({16_i64, 0_i64})
        raw.scalar("SELECT count(*) FROM stamps").as(Int64).should eq(2)
      end
    end
  end

  # Predicted: the guard asks the schema, so once the table has the page
  # shape another open changes neither the schema nor a stamp.
  it "changes nothing on a second open" do
    with_scratch_path do |path|
      v38r_old_shape_file(path)
      v38r_raw(path) do |raw|
        note, blocks = v38r_lines(raw)
        v38r_old_stamp(raw, "kept", note, blocks[1], dx: 1, dy: 0)
      end
      v38r_open_and_write(path, "First")
      before = v38r_raw(path) { |raw| v38r_snapshot(raw) }
      # The fixture fired: the stamp came across at the rule's spot.
      before[1].should eq(["kept,8,8,2026-11-26T12:00:00.000Z"])
      db = Burl::Database.open(path)
      db.close
      v38r_raw(path) { |raw| v38r_snapshot(raw).should eq(before) }
    end
  end
end
