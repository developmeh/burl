require "./spec_helper"

# ADR-0056 NH-1, outside a drain: which tag a note is written in, that a
# large file's name moves its holders' hashes, the guard an older build
# obeys, and the rebuild a stale tree gets on open. Each prediction is
# written beside its example, before the first run.

private def nh_tag(db : Burl::Database, id : Int64) : String
  hash = db.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?", id, as: Bytes)
  body = db.db.query_one("SELECT body FROM objects WHERE hash = ?", hash, as: String)
  body[0, body.index(',').not_nil! + 1]
end

private def nh_hash(db : Burl::Database, id : Int64) : Bytes
  db.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?", id, as: Bytes)
end

describe "ADR-0056: a large file's name is hashed" do
  it "writes -v9 only for a note holding a large file, and leaves every other note's bytes as -v7" do
    # Predicted: Plain and Small stay -v7, Big becomes -v9.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      plain = notes.create(nil, "Plain", body: "x")
      small = notes.create(nil, "Small")
      big = notes.create(nil, "Big")
      notes.attachments.add_sqlar(small.id, "a.png", "png".to_slice)
      notes.attachments.add_chunked(big.id, "talk.pdf", "pdf".to_slice)
      {plain.id => "12:burl-note-v7,", small.id => "12:burl-note-v7,", big.id => "12:burl-note-v9,"}.each do |id, tag|
        nh_tag(db, id).should eq(tag)
      end
      db.merkle.consistent?.should be_true
    end
  end

  it "writes -v10 for an annotated note holding a large file, and keeps it on the next open" do
    # Predicted: -v10; reopening the file leaves the object and its tag as
    # they were (a superseded-tag sweep that forgot -v10 would delete it).
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      notes = Burl::Notes.new(db.db)
      both = notes.create(nil, "Both", body: "line")
      notes.attachments.add_chunked(both.id, "talk.pdf", "pdf".to_slice)
      notes.annotate(both.id, notes.blocks.of(both.id)[0].stable_id, "remark", "spec")
      nh_tag(db, both.id).should eq("13:burl-note-v10,")
      hash = nh_hash(db, both.id)
      db.close
      reopened = Burl::Database.open(path)
      begin
        nh_tag(reopened, both.id).should eq("13:burl-note-v10,")
        reopened.db.scalar("SELECT count(*) FROM objects WHERE hash = ?", hash).should eq(1)
      ensure
        reopened.close
      end
    end
  end

  it "moves every holder's hash when a shared large file's name changes (decision 3a)" do
    # Predicted: both holders' hashes change; an unrelated note's do not.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a, b, c = notes.create(nil, "A"), notes.create(nil, "B"), notes.create(nil, "C")
      notes.attachments.add_chunked(a.id, "talk.pdf", "pdf".to_slice)
      notes.attachments.add_chunked(b.id, "talk.pdf", "pdf".to_slice)
      before = {a.id, b.id, c.id}.map { |id| nh_hash(db, id) }
      db.db.exec "UPDATE files SET name_hint = 'deck.pdf'"
      db.db.exec "UPDATE note_files SET filename = 'deck.pdf'"
      {a.id, b.id}.each { |id| db.merkle.touch!(id) }
      after = {a.id, b.id, c.id}.map { |id| nh_hash(db, id) }
      after[0].should_not eq(before[0])
      after[1].should_not eq(before[1])
      after[2].should eq(before[2])
    end
  end

  it "keeps a -v9 or -v10 object an older build would drop, with the reworded guard (decision 3b)" do
    # Predicted: deleting a -v9 object raises the guard's sentence, which
    # now says history, not annotations.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      big = notes.create(nil, "Big")
      notes.attachments.add_chunked(big.id, "talk.pdf", "pdf".to_slice)
      hash = nh_hash(db, big.id)
      error = expect_raises(SQLite3::Exception) { db.db.exec "DELETE FROM objects WHERE hash = ?", hash }
      error.message.to_s.should contain("this file holds history written by a NEWER burl")
      tag10 = "13:burl-note-v10,"
      db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (randomblob(32), 'note', 20, ?)", "#{tag10}x"
      expect_raises(SQLite3::Exception, /NEWER burl/) do
        db.db.exec "DELETE FROM objects WHERE substr(body, 1, 17) = ?", tag10
      end
    end
  end

  it "replaces an older guard on open, whatever the file's version" do
    # Predicted: a file holding the pre-ADR-0056 guard has it replaced by
    # the current one when it is next opened.
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      db.db.exec "DROP TRIGGER objects_keep_annotated"
      db.db.exec <<-SQL
        CREATE TRIGGER objects_keep_annotated BEFORE DELETE ON objects
            WHEN (OLD.kind IN ('annotations', 'annotation') OR substr(OLD.body, 1, 16) = '12:burl-note-v8,')
             AND NOT EXISTS (SELECT 1 FROM object_delete_allowed)
            BEGIN SELECT RAISE(ABORT, 'old'); END
        SQL
      db.close
      reopened = Burl::Database.open(path)
      begin
        sql = reopened.db.query_one("SELECT sql FROM sqlite_schema WHERE name = 'objects_keep_annotated'", as: String)
        sql.should contain("13:burl-note-v10,")
      ensure
        reopened.close
      end
    end
  end

  it "leaves a wider guard a newer build wrote as it is, schema and all (plan 285 F1b)" do
    # Predicted: a guard listing a tag this build does not know is a newer
    # build's. The open keeps its SQL and does not change the schema, where
    # 1.80.2, comparing text alone, narrowed v39's guard (ADR-0066).
    with_scratch_path do |path|
      newer = Burl::Migrate::OBJECTS_KEEP_ANNOTATED.sub(
        "'13:burl-note-v14,')", "'13:burl-note-v14,', '13:burl-note-v15,')")
      newer.should_not eq(Burl::Migrate::OBJECTS_KEEP_ANNOTATED)
      db = Burl::Database.create(path)
      db.db.exec "DROP TRIGGER objects_keep_annotated"
      db.db.exec newer
      sql = db.db.query_one("SELECT sql FROM sqlite_schema WHERE name = 'objects_keep_annotated'", as: String)
      cookie = db.db.scalar("PRAGMA schema_version").as(Int64)
      db.close
      reopened = Burl::Database.open(path)
      begin
        reopened.db.query_one("SELECT sql FROM sqlite_schema WHERE name = 'objects_keep_annotated'", as: String).should eq(sql)
        reopened.db.scalar("PRAGMA schema_version").as(Int64).should eq(cookie)
      ensure
        reopened.close
      end
    end
  end

  it "compares guards by the kinds and tags they list, not by their text (plan 285 F1b)" do
    current = Burl::Migrate::OBJECTS_KEEP_ANNOTATED
    Burl::Migrate.guard_replaceable?(nil).should be_true
    Burl::Migrate.guard_replaceable?(current).should be_false
    Burl::Migrate.guard_replaceable?(current.sub("RAISE(ABORT, 'burl:", "RAISE(ABORT, 'reworded:")).should be_true
    Burl::Migrate.guard_replaceable?(current.sub(", '13:burl-note-v14,'", "")).should be_true
    Burl::Migrate.guard_replaceable?(current.sub("'annotation')", "'annotation', 'stamp')")).should be_false
  end

  it "rebuilds a tree whose note is in the wrong pair of tags, in either direction, on open (decision 3)" do
    # Predicted: a -v9 note whose large file was detached without a rehash
    # goes back to -v7 on the next open; a -v7 note given a large file
    # behind the hash's back goes to -v9.
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      notes = Burl::Notes.new(db.db)
      was_big = notes.create(nil, "Was big")
      now_big = notes.create(nil, "Now big")
      notes.attachments.add_chunked(was_big.id, "talk.pdf", "pdf".to_slice)
      # Behind the hashes' back: the file moves from one note to the other
      # by raw rows, held throughout so nothing collects it.
      file = db.db.query_one("SELECT id FROM files", as: Int64)
      db.db.exec "INSERT INTO note_files (note_id, file_id, filename) VALUES (?, ?, 'talk.pdf')", now_big.id, file
      db.db.exec "DELETE FROM note_files WHERE note_id = ?", was_big.id
      nh_tag(db, was_big.id).should eq("12:burl-note-v9,")
      nh_tag(db, now_big.id).should eq("12:burl-note-v7,")
      db.close
      reopened = Burl::Database.open(path)
      begin
        nh_tag(reopened, was_big.id).should eq("12:burl-note-v7,")
        nh_tag(reopened, now_big.id).should eq("12:burl-note-v9,")
        reopened.merkle.consistent?.should be_true
      ensure
        reopened.close
      end
    end
  end

  # v44 (#418-b, plan 280): a note object carries the name its own note
  # shows the file under, not the file's one `name_hint`, so two notes
  # holding the same bytes under two names hash two names.
  it "hashes each note's own name for shared bytes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a, b = notes.create(nil, "A"), notes.create(nil, "B")
      notes.attachments.add_chunked(a.id, "alpha.pdf", "pdf".to_slice)
      notes.attachments.add_chunked(b.id, "beta.pdf", "pdf".to_slice)
      {a.id => "alpha.pdf", b.id => "beta.pdf"}.each do |id, name|
        object = db.merkle.note_object(Burl::Merkle.hex(nh_hash(db, id)))
        object.attached.linked.map(&.name).should eq([name])
      end
    end
  end
end
