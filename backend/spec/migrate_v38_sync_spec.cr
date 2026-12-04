require "./spec_helper"

# v38's sync record (plan 247, slice B): `sync_peers` and `sync_peer_roots`,
# new, empty, outside the hash and local to the file. Paul ruled they ride
# v38 (2026-11-28), after master builds had already stamped files 38, so a
# file can read 38 and lack them. Helpers are prefixed `v38y_`, since every
# backend spec shares one binary.

private V38Y_TABLES = {"sync_peers", "sync_peer_roots"}

private def v38y_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

private def v38y_sql(db : DB::Database, name : String) : String?
  db.query_one?("SELECT sql FROM sqlite_schema WHERE name = ?", name, as: String)
end

# Every row of every table but the two under test, as text, so "keeps every
# row" is one comparison.
private def v38y_rows(db : DB::Database) : Hash(String, Array(String))
  names = db.query_all("SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' " \
                       "AND name NOT LIKE 'notes_fts%' ORDER BY name", as: String) - V38Y_TABLES.to_a
  names.to_h do |table|
    columns = db.query_all("SELECT name FROM pragma_table_info(?)", table, as: String)
    cells = columns.map { |c| "quote(\"#{c}\")" }.join(" || ',' || ")
    {table, db.query_all("SELECT #{cells} FROM \"#{table}\" ORDER BY 1", as: String)}
  end
end

private def v38y_record!(db : DB::Database, peer : String, roots : Array(String)) : Nil
  db.exec "INSERT INTO sync_peers (peer, scope, sync_id, synced_at) VALUES (?, '', 's1', '2026-11-28T10:00:00.000Z')", peer
  roots.each { |r| db.exec "INSERT INTO sync_peer_roots (peer, scope, root_name) VALUES (?, '', ?)", peer, r }
end

describe "Burl::Migrate v38 sync record (plan 247, slice B)" do
  # Predicted: a fresh file holds both tables, empty, with the DDL
  # `SYNC_DDL` spells, which is the text a migrated file must match.
  it "gives a fresh file both tables, empty, with SYNC_DDL's text" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Migrate::SYNC_DDL.each do |name, sql|
          v38y_sql(db.db, name).should eq(sql)
          db.db.scalar("SELECT count(*) FROM #{name}").as(Int64).should eq(0)
        end
      ensure
        db.close
      end
    end
  end

  # Predicted: a file stamped 38 without the tables (what a master build
  # before this slice wrote) opens, gains both with a fresh file's text,
  # stays 38, and keeps every row it had.
  it "gives a v38 file that lacks the tables both, and keeps every row" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      notes = Burl::Notes.new(db.db)
      parent = notes.create(nil, "Kept", body: "one\ntwo")
      notes.create(parent.id, "Child", body: "three")
      db.save
      db.close
      before = {} of String => Array(String)
      v38y_raw(path) do |raw|
        raw.exec "DROP TABLE sync_peer_roots"
        raw.exec "DROP TABLE sync_peers"
        raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        V38Y_TABLES.each { |t| v38y_sql(raw, t).should be_nil }
        before = v38y_rows(raw)
      end
      # The fixture fired: notes, blocks and a tree are there to keep.
      before["notes"].size.should eq(2)
      before["merkle_roots"].size.should be > 0
      db = Burl::Database.open(path)
      begin
        Burl::Migrate::SYNC_DDL.each { |name, sql| v38y_sql(db.db, name).should eq(sql) }
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
      ensure
        db.close
      end
      v38y_raw(path) { |raw| v38y_rows(raw).should eq(before) }
    end
  end

  # Predicted: once the tables exist, migration finds nothing to do, and a
  # record written between opens survives the next one.
  it "changes nothing on a second open" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      v38y_raw(path) do |raw|
        raw.exec "DROP TABLE sync_peer_roots"
        raw.exec "DROP TABLE sync_peers"
      end
      first = Burl::Database.open(path)
      v38y_record!(first.db, "SHA256:peer", ["checkpoint:a", "checkpoint:b"])
      first.close
      schema = v38y_raw(path) { |raw| raw.query_all("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY name", as: String) }
      second = Burl::Database.open(path)
      begin
        Burl::Migrate.run(second.db).should be_false
        second.db.scalar("SELECT count(*) FROM sync_peer_roots").as(Int64).should eq(2)
      ensure
        second.close
      end
      v38y_raw(path) do |raw|
        raw.query_all("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY name", as: String).should eq(schema)
      end
    end
  end

  # Predicted: one record per peer and scope, a root listed once per record,
  # no root without its record, and forgetting a peer forgets its roots.
  it "keeps one record per peer and scope, and its roots go with it" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        v38y_record!(db.db, "SHA256:peer", ["checkpoint:a"])
        expect_raises(Exception, /UNIQUE|PRIMARY/) do
          db.db.exec "INSERT INTO sync_peers (peer, scope, sync_id, synced_at) VALUES ('SHA256:peer', '', 's2', 'x')"
        end
        db.db.exec "INSERT INTO sync_peers (peer, scope, sync_id, synced_at) VALUES ('SHA256:peer', 'n1', 's2', 'x')"
        expect_raises(Exception, /UNIQUE|PRIMARY/) do
          db.db.exec "INSERT INTO sync_peer_roots (peer, scope, root_name) VALUES ('SHA256:peer', '', 'checkpoint:a')"
        end
        expect_raises(Exception, /FOREIGN KEY/) do
          db.db.exec "INSERT INTO sync_peer_roots (peer, scope, root_name) VALUES ('SHA256:other', '', 'checkpoint:a')"
        end
        db.db.exec "DELETE FROM sync_peers WHERE peer = 'SHA256:peer' AND scope = ''"
        db.db.scalar("SELECT count(*) FROM sync_peer_roots").as(Int64).should eq(0)
      ensure
        db.close
      end
    end
  end

  # Predicted: the record is this file's own. A drain from a copy that holds
  # one leaves home's tables empty, and a fork of a home that holds one
  # starts without it.
  it "is not carried by a drain or a fork" do
    with_test_db do |home|
      note = Burl::Notes.new(home.db).create(nil, "N", body: "one")
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        v38y_record!(copy.db, "SHA256:copy-peer", ["checkpoint:c"])
        Burl::Notes.new(copy.db).set_body(note.id, "one\ntwo")
        copy.save
        copy.close
        home.import_from!(copy_path)
        # The fixture fired: the drain carried the copy's edit.
        home.db.scalar("SELECT body FROM notes WHERE id = ?", note.id).as(String).should contain("two")
        V38Y_TABLES.each { |t| home.db.scalar("SELECT count(*) FROM #{t}").as(Int64).should eq(0) }
      end
      v38y_record!(home.db, "SHA256:home-peer", ["checkpoint:h"])
      with_scratch_path do |dest|
        Burl::Fork.write!(home, note.id, dest)
        fork = Burl::Database.open(dest)
        begin
          # The fixture fired: the fork holds the note.
          fork.db.scalar("SELECT count(*) FROM notes WHERE title = 'N'").as(Int64).should eq(1)
          V38Y_TABLES.each { |t| fork.db.scalar("SELECT count(*) FROM #{t}").as(Int64).should eq(0) }
        ensure
          fork.close
        end
      end
    end
  end
end
