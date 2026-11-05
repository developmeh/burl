require "./spec_helper"

# Schema 33 (ADR-0055): `merge_conflicts` rebuilt so `kind` admits
# `attachment`, and `shortcuts.origin`, `imports.carried_attachments` and
# `imports.skipped_attachments` added. The rebuild copies every row by
# naming every column, so a column left out of that copy is a value
# silently lost; this holds each one.

private def with_raw(path : String, &)
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# A fresh file put back to schema 32's shape for these three tables, with
# one row in each.
private def with_v32_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
      db.save
      note_id = note.id
    ensure
      db.close
    end
    with_raw(path) do |raw|
      raw.exec "DROP TABLE merge_conflicts"
      raw.exec Burl::Migrate::MERGE_CONFLICTS_V31
      raw.exec Burl::Migrate::MERGE_CONFLICTS_ONE_PER_CELL
      raw.exec "ALTER TABLE shortcuts DROP COLUMN origin"
      raw.exec "ALTER TABLE imports DROP COLUMN skipped_attachments"
      raw.exec "ALTER TABLE imports DROP COLUMN carried_attachments"
      raw.exec "INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root) " \
               "VALUES ('imp', 'copy', x'01', x'02', x'03')"
      raw.exec "INSERT INTO merge_conflicts (id, import_id, note_stable_id, block_stable_id, base_hash, " \
               "mine_hash, theirs_hash, resolved_at, resolution, created_at, block_set, cell, kind, " \
               "decided_by, undo_root) VALUES (7, 'imp', 'n', 'b', x'0a', x'0b', x'0c', 'then', 'mine', " \
               "'2026-11-04', 'guidance', 2, 'order', 'person', 'history:x')"
      raw.exec "INSERT INTO shortcuts (note_id, filename, external_path) VALUES (?, 'huge.mov', '/x/huge.mov')",
        note_id
      raw.exec "PRAGMA user_version = 32"
    end
    yield path
  end
end

describe "schema 33 (ADR-0055)" do
  it "keeps every column of an existing conflict row through the rebuild" do
    with_v32_file do |path|
      Burl::Database.open(path).close
      with_raw(path) do |raw|
        raw.scalar("PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
        row = raw.query_one(<<-SQL, as: String)
          SELECT #{%w[id import_id note_stable_id block_stable_id hex(base_hash) hex(mine_hash)
                     hex(theirs_hash) resolved_at resolution created_at block_set cell kind
                     decided_by undo_root attachment].map { |c| "IFNULL(#{c}, 'null')" }.join(" || ',' || ")}
            FROM merge_conflicts
          SQL
        row.should eq("7,imp,n,b,0A,0B,0C,then,mine,2026-11-04,guidance,2,order,person,history:x,null")
      end
    end
  end

  it "admits an attachment row after the rebuild" do
    with_v32_file do |path|
      Burl::Database.open(path).close
      with_raw(path) do |raw|
        raw.exec "INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash, " \
                 "kind, attachment) VALUES ('imp', 'n', 'k', x'0d', 'attachment', 'keep.bin')"
        raw.scalar("SELECT attachment FROM merge_conflicts WHERE kind = 'attachment'").should eq("keep.bin")
      end
    end
  end

  it "marks every drain before 33 as one that carried no attachments" do
    with_v32_file do |path|
      Burl::Database.open(path).close
      with_raw(path) do |raw|
        raw.scalar("SELECT carried_attachments FROM imports WHERE import_id = 'imp'").should eq(0)
        raw.scalar("SELECT skipped_attachments IS NULL FROM imports WHERE import_id = 'imp'").should eq(1)
        raw.scalar("SELECT origin IS NULL FROM shortcuts").should eq(1)
      end
    end
  end
end
