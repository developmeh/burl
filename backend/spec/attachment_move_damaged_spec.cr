require "./spec_helper"
require "digest/sha256"

# A merge into a notebook that already holds a damaged file goes on, a merge
# still stops for contents it would itself lose, and contents that stay where
# they are get no copy. A merge takes changed notes in stable id order, so
# each case fixes which of its two notes comes first. Helpers are prefixed
# `mvd_`.

private KEPT   = "moved words".to_slice
private BROKEN = "stored words".to_slice
private LONG   = ("stored words " * 100).to_slice

private def mvd_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def mvd_file(db : Burl::Database, title : String, name : String) : Burl::Attachment
  Burl::Attachments.new(db.db).list(mvd_note(db, title).id).find! { |a| a.filename == name }
end

private def mvd_names(db : Burl::Database, title : String) : Array(String)
  Burl::Attachments.new(db.db).list(mvd_note(db, title).id).map(&.filename).sort!
end

private def mvd_add(db : Burl::Database, title : String, name : String, contents : Bytes) : Nil
  Burl::Attachments.new(db.db).add(mvd_note(db, title).id, name, contents)
end

private def mvd_move(db : Burl::Database, name : String) : Nil
  Burl::Attachments.new(db.db).move(mvd_file(db, "Older", name), mvd_note(db, "Newer").id)
end

private def mvd_rename(db : Burl::Database, name : String) : Nil
  Burl::Attachments.new(db.db).rename(mvd_file(db, "Older", name), "renamed-#{name}")
end

# `name`'s embedded row no longer unpacks, or unpacks to other contents than
# its digest names.
private def mvd_damage(db : Burl::Database, name : String, unreadable : Bool) : Nil
  sql = unreadable ? "sz = 200, data = x'00112233445566778899'" : "sz = 5, data = CAST('other' AS BLOB)"
  db.db.exec "UPDATE sqlar SET #{sql} WHERE filename = ?", name
end

# Older and Newer, titled by their stable ids: a merge takes Older first, or
# Newer when `receiver_first`.
private def mvd_notes(db : Burl::Database, receiver_first : Bool) : Nil
  notes = Burl::Notes.new(db.db)
  two = [notes.create(nil, "One", body: "one"), notes.create(nil, "Two", body: "two")]
  first, second = two.sort_by! do |note|
    db.db.query_one("SELECT stable_id FROM notes WHERE id = ?", note.id, as: String)
  end
  notes.rename(first.id, receiver_first ? "Newer" : "Older")
  notes.rename(second.id, receiver_first ? "Older" : "Newer")
end

# Home with `names` on Older and a copy of that. A merge takes Older first,
# or Newer when `receiver_first`.
private def mvd_fork(names : Array({String, Bytes}), receiver_first : Bool = false, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      mvd_notes(home, receiver_first)
      names.each { |(name, contents)| mvd_add(home, "Older", name, contents) }
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def mvd_key(conn : DB::Connection, filename : String) : String
  conn.query_one("SELECT name FROM sqlar WHERE filename = ?", filename, as: String)
end

# A large-format record of `contents` with none of its bytes; its id.
private def mvd_empty_record(conn : DB::Connection, name : String, contents : Bytes) : Int64
  id = Burl::Attachments.store_file(conn, name, contents, nil)[0]
  conn.exec "DELETE FROM file_chunks WHERE file_id = ?", id
  id
end

private def mvd_deflated : Bytes
  sink = IO::Memory.new
  Compress::Zlib::Writer.open(sink, &.write(LONG))
  sink.to_slice
end

# An embedded row of `data` stating `size`, which unpacking refuses with
# `error`, is removed, and the empty record beside it stays empty.
private def mvd_drops(data : Bytes, size : Int32, error : T.class) : Nil forall T
  mvd_fork([{"broken.bin", BROKEN}]) do |home, _|
    home.db.using_connection do |conn|
      key = mvd_key(conn, "broken.bin")
      conn.exec "UPDATE sqlar SET sz = ?, data = ? WHERE name = ?", size, data, key
      id = mvd_empty_record(conn, "broken.bin", BROKEN)
      expect_raises(error) { Burl::Attachments.new(conn).sqlar_bytes?(key) }
      Burl::Attachments.drop_sqlar!(conn, key)
      Burl::Attachments.chunks?(conn, id).should be_false
      conn.scalar("SELECT COUNT(*) FROM sqlar").should eq(0)
    end
  end
end

# `change` made on the copy, and the copy merged into home with the contents
# of its files left out when `names_only`.
private def mvd_merge(home : Burl::Database, copy_path : String, names_only : Bool,
                      change : Burl::Database ->) : Nil
  with_scratch_path do |light_path|
    copy = Burl::Database.open(copy_path)
    begin
      change.call(copy)
      copy.save
      copy.publish_stripped_snapshot_to(light_path) if names_only
    ensure
      copy.close
    end
    home.import_from!(names_only ? light_path : copy_path)
    home.save
  end
end

# The `files` rows there are once the merge's writes are through.
private def mvd_rows_made(&) : Int64
  made = -1_i64
  Burl::Import.before_trigger_return = ->(conn : DB::Connection) do
    made = conn.scalar("SELECT COUNT(*) FROM files").as(Int64)
    nil
  end
  begin
    yield
  ensure
    Burl::Import.before_trigger_return = nil
  end
  made
end

describe "a merge into a notebook that holds a damaged file" do
  { {true, "that cannot be unpacked"}, {false, "with other contents than its digest"} }.each do |(unreadable, what)|
    { {true, false, "moved, the giving note first"},
     {true, true, "moved, the receiving note first"},
     {false, false, "renamed where it is"} }.each do |(moved, receiver_first, how)|
      {false, true}.each do |names_only|
        it "goes on where a file #{what} is #{how}#{names_only ? ", from names alone" : ""}" do
          mvd_fork([{"broken.bin", BROKEN}], receiver_first) do |home, copy_path|
            mvd_damage(home, "broken.bin", unreadable)
            mvd_merge(home, copy_path, names_only, ->(copy : Burl::Database) do
              moved ? mvd_move(copy, "broken.bin") : mvd_rename(copy, "broken.bin")
            end)
            mvd_names(home, moved ? "Newer" : "Older").should eq([moved ? "broken.bin" : "renamed-broken.bin"])
          end
        end
      end
    end

    it "still stops for contents it would lose beside a file #{what}" do
      mvd_fork([{"broken.bin", BROKEN}, {"kept.bin", KEPT}]) do |home, copy_path|
        mvd_damage(home, "broken.bin", unreadable)
        # Stands for a fault of the merge: the moved contents go.
        Burl::Import.before_trigger_return = ->(conn : DB::Connection) do
          conn.exec "DELETE FROM file_chunks WHERE file_id IN (SELECT id FROM files WHERE content_hash = ?)",
            Digest::SHA256.hexdigest(KEPT)
          nil
        end
        begin
          expect_raises(Burl::Import::Refused, "The contents of kept.bin") do
            mvd_merge(home, copy_path, true, ->(copy : Burl::Database) do
              mvd_move(copy, "kept.bin")
              mvd_rename(copy, "broken.bin")
            end)
          end
        ensure
          Burl::Import.before_trigger_return = nil
        end
        mvd_names(home, "Older").should eq(["broken.bin", "kept.bin"])
      end
    end
  end

  it "stops, with nothing written, where the database fails to read a file" do
    mvd_fork([{"kept.bin", KEPT}]) do |home, copy_path|
      Burl::Import.before_contents_read = ->(conn : DB::Connection) do
        conn.exec "SELECT 1 FROM no_such_table"
        nil
      end
      begin
        expect_raises(SQLite3::Exception, "no_such_table") do
          mvd_merge(home, copy_path, true, ->(copy : Burl::Database) { mvd_move(copy, "kept.bin") })
        end
      ensure
        Burl::Import.before_contents_read = nil
      end
      mvd_names(home, "Older").should eq(["kept.bin"])
      mvd_names(home, "Newer").should be_empty
      Burl::Attachments.new(home.db).open_bytes(mvd_file(home, "Older", "kept.bin")).should eq(KEPT)
    end
  end

  it "goes on in a notebook that has no trigger for unlinked files" do
    mvd_fork([{"kept.bin", KEPT}]) do |home, copy_path|
      home.db.exec "DROP TRIGGER note_files_gc_delete"
      mvd_merge(home, copy_path, true, ->(copy : Burl::Database) { mvd_move(copy, "kept.bin") })
      mvd_names(home, "Newer").should eq(["kept.bin"])
      home.db.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE name = 'note_files_gc_delete'").should eq(0)
    end
  end
end

# The removal every merge, pull, checkout and undo goes through.
describe "Attachments.drop_sqlar!, with an empty record of the same contents" do
  it "removes a file with no zlib header and leaves the record empty" do
    mvd_drops(Bytes[0, 17, 34, 51, 68, 85], 200, Compress::Zlib::Error)
  end

  it "removes a file cut short in its stream and leaves the record empty" do
    mvd_drops(mvd_deflated[0, mvd_deflated.size // 2], LONG.size, Compress::Deflate::Error)
  end

  it "removes a file cut short in its checksum and leaves the record empty" do
    mvd_drops(mvd_deflated[0, mvd_deflated.size - 1], LONG.size, IO::EOFError)
  end

  it "removes a file that runs past its size and leaves the record empty" do
    mvd_drops(mvd_deflated, LONG.size - 1, Burl::Attachments::Refused)
  end

  it "raises, and removes nothing, where the database fails to read the file" do
    mvd_fork([{"kept.bin", KEPT}]) do |home, _|
      home.db.using_connection do |conn|
        mvd_empty_record(conn, "kept.bin", KEPT)
        key = mvd_key(conn, "kept.bin")
        # Reading `data`, and no other column, is an error of SQLite's own.
        conn.exec "ALTER TABLE sqlar RENAME TO sqlar_held"
        conn.exec "CREATE VIEW sqlar AS SELECT name, filename, sz, " \
                  "json(CAST(data AS TEXT)) AS data, content_hash FROM sqlar_held"
        expect_raises(SQLite3::Exception, "malformed JSON") do
          Burl::Attachments.drop_sqlar!(conn, key)
        end
        conn.scalar("SELECT COUNT(*) FROM sqlar_held").should eq(1)
      end
    end
  end
end

describe "a merge of a note with several files" do
  several = (1..5).map { |i| {"file#{i}.bin", "contents #{i}".to_slice} }

  it "makes no copy of the files that stay when one is added" do
    mvd_fork(several) do |home, copy_path|
      made = mvd_rows_made do
        mvd_merge(home, copy_path, false, ->(copy : Burl::Database) { mvd_add(copy, "Older", "added.bin", KEPT) })
      end
      made.should eq(0)
      mvd_names(home, "Older").size.should eq(6)
    end
  end

  it "copies the moved file alone when one is moved" do
    mvd_fork(several) do |home, copy_path|
      made = mvd_rows_made do
        mvd_merge(home, copy_path, true, ->(copy : Burl::Database) { mvd_move(copy, "file3.bin") })
      end
      made.should eq(1)
      mvd_names(home, "Newer").should eq(["file3.bin"])
    end
  end
end
