require "./spec_helper"

# Schema 34 (plan 430, slice 2): `notes.format` admits `recipe`, by
# rebuilding `notes`. The rebuild copies every row by naming every
# column, so a column left out is a value silently lost, and it drops
# every trigger on the table, so a trigger left out is a behaviour
# silently lost. Each example's comment says what was predicted.

private def with_raw34(path : String, &)
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

private V34_COLUMNS = %w[id parent_id sort_key title body icon created_at updated_at format
  rich_spans stable_id extension view archived]

private def v34_rows(raw) : Array(String)
  rows = [] of String
  raw.query("SELECT #{V34_COLUMNS.map { |c| "IFNULL(#{c}, 'null')" }.join(" || '|' || ")} FROM notes ORDER BY id") do |rs|
    rs.each { rows << rs.read(String) }
  end
  rows
end

# A fresh file whose `notes` CHECK is put back to schema 33's, holding a
# note with every optional column set, an archived note and a child.
private def with_v33_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      parent = notes.create(nil, "Parent", body: "findme alpha")
      notes.create(parent.id, "Child", body: "two", format: "code")
      db.save
    ensure
      db.close
    end
    with_raw34(path) do |raw|
      raw.exec "UPDATE notes SET icon = 'i', rich_spans = '[]', extension = '.cr', view = 'matrix' WHERE title = 'Child'"
      raw.exec "UPDATE notes SET archived = 1 WHERE title = 'Child'"
      raw.exec "PRAGMA writable_schema = ON"
      raw.exec "UPDATE sqlite_schema SET sql = replace(sql, ', ''recipe''', '') WHERE type = 'table' AND name = 'notes'"
      raw.exec "PRAGMA writable_schema = OFF"
      raw.exec "PRAGMA user_version = 33"
    end
    yield path
  end
end

describe "schema 34 (plan 430 slice 2)" do
  # Predicted: the v33 fixture's CHECK lacks recipe (the control that it
  # really is v33's; an INSERT refused there surfaces only when the
  # statement closes, outside any expect_raises), and after opening the
  # file admits a recipe note.
  it "admits the recipe format once migrated, and not before" do
    with_v33_file do |path|
      with_raw34(path) do |raw|
        ddl = raw.scalar("SELECT sql FROM sqlite_schema WHERE name = 'notes'").as(String)
        ddl.should contain("'code', 'view')")
        ddl.should_not contain("recipe")
      end
      Burl::Database.open(path).close
      with_raw34(path) do |raw|
        raw.scalar("PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
        raw.exec "INSERT INTO notes (sort_key, title, format, stable_id) VALUES ('a', 'R', 'recipe', 'sid-r')"
      end
    end
  end

  # Predicted: every column of every row is byte-identical after the
  # rebuild, including archived, view and extension.
  it "keeps every column of every row" do
    with_v33_file do |path|
      before = with_raw34(path) { |raw| v34_rows(raw) }
      before.join('\n').should contain("matrix")
      Burl::Database.open(path).close
      with_raw34(path) { |raw| v34_rows(raw).should eq(before) }
    end
  end

  # Predicted: the two indexes and the four triggers are back, and they
  # work: the archived flag still moves updated_at, and Find still finds
  # a body. The open runs the whole ladder, so v36's two indexes on
  # `notes` (plan 1509) are there as well, after v34's rebuild.
  it "puts back the table's indexes and triggers" do
    with_v33_file do |path|
      Burl::Database.open(path).close
      with_raw34(path) do |raw|
        names = [] of String
        raw.query("SELECT name FROM sqlite_schema WHERE tbl_name = 'notes' AND type IN ('index', 'trigger') " \
                  "AND name NOT LIKE 'sqlite_%' ORDER BY name") { |rs| rs.each { names << rs.read(String) } }
        names.should eq(%w[notes_archived_idx notes_deleted_idx notes_fts_ad notes_fts_ai notes_fts_au notes_parent_id_idx
          notes_set_updated_at notes_title_nocase_idx notes_updated_at_idx])
        raw.exec "UPDATE notes SET updated_at = 'old' WHERE title = 'Parent'"
        raw.exec "UPDATE notes SET archived = 1 WHERE title = 'Parent'"
        raw.scalar("SELECT updated_at FROM notes WHERE title = 'Parent'").should_not eq("old")
        raw.scalar("SELECT count(*) FROM notes_fts WHERE notes_fts MATCH 'findme'").should eq(1)
      end
    end
  end

  # Predicted: a second open finds the CHECK current and rewrites
  # nothing, so the table's DDL is the same text.
  it "is a no-op on a file already carrying recipe" do
    with_v33_file do |path|
      Burl::Database.open(path).close
      ddl = -> { with_raw34(path) { |raw| raw.scalar("SELECT sql FROM sqlite_schema WHERE name = 'notes'").as(String) } }
      first = ddl.call
      Burl::Database.open(path).close
      ddl.call.should eq(first)
    end
  end
end

describe "schema 34's recipe acceptance (plan 430 slice 3)" do
  # Predicted: a file v34 already reached with slice 2's migration (the
  # format, no acceptance table) gains the table on its next open, and a
  # second open changes nothing.
  it "adds recipe_acceptance to a v34 file without it" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      with_raw34(path) do |raw|
        raw.exec "DROP TABLE recipe_acceptance"
        raw.scalar("SELECT count(*) FROM sqlite_schema WHERE name = 'recipe_acceptance'").should eq(0)
      end
      Burl::Database.open(path).close
      with_raw34(path) do |raw|
        raw.scalar("SELECT count(*) FROM sqlite_schema WHERE name = 'recipe_acceptance'").should eq(1)
        raw.scalar("PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
      end
    end
  end
end
