require "./spec_helper"

# BUG STALEUI (plan 284). `SchemaKnowledge.recheck!` refuses a write once
# another process has moved the file past this build, but the open's own
# answers (`.from_the_future?`, `.unknown_objects_for`) were taken before
# that and never change, so burl-ui went on looking writable while every
# write was refused. The refusal is now remembered per pool, and
# `.refused_while_open?` answers it, for each of `#recheck!`'s three arms.

# A second connection on the file, outside this `Database`'s pool: the
# newer burl, in another process.
private def rwo_other(db : Burl::Database, &)
  DB.open("sqlite3://#{URI.encode_path(db.path)}") { |other| yield other }
end

# One write through `WriteTransaction`, as every write tool and gesture
# makes one. A remark, which the write log never keeps (ADR-0070
# section 2): a create or a save would be kept instead of refused
# (WLOG-2, WLOG-6), and this spec is about the refusal.
private def rwo_write(notes : Burl::Notes) : Nil
  note = notes.all.first
  notes.annotate(note.id, notes.blocks.of(note.id).first.stable_id, "Written after")
end

private def rwo_db(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Written by this build", body: "a line")
    yield db, notes
  end
end

describe "a file moved past this build while it is open (BUG STALEUI)" do
  it "is not refused while open until something moves it: the control" do
    rwo_db do |db, notes|
      rwo_write(notes)
      Burl::SchemaKnowledge.refused_while_open?(db.db).should be_false
    end
  end

  it "is remembered as refused once a newer format number refuses a write" do
    rwo_db do |db, notes|
      rwo_other(db) { |other| other.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 2}" }
      expect_raises(Burl::NewerFormatRefused) { rwo_write(notes) }
      Burl::SchemaKnowledge.refused_while_open?(db.db).should be_true
      Burl::SchemaKnowledge.from_the_future?(db.db).should be_false # the open's answer is left as it was
      expect_raises(Burl::NewerFormatRefused) { rwo_write(notes) }  # and later writes refuse as before
    end
  end

  it "is remembered as refused once a newer schema refuses a write" do
    rwo_db do |db, notes|
      rwo_other(db) { |other| other.exec "CREATE TABLE from_a_newer_burl (x INTEGER)" }
      expect_raises(Burl::UnknownSchemaRefused) { rwo_write(notes) }
      Burl::SchemaKnowledge.refused_while_open?(db.db).should be_true
    end
  end

  it "is remembered as refused once a newer merkle tag refuses a write" do
    rwo_db do |db, notes|
      rwo_other(db) do |other|
        tag = other.query_one(<<-SQL, as: String)
          SELECT substr(body, instr(body, ':') + 1, instr(body, ',') - instr(body, ':') - 1)
            FROM objects WHERE kind = 'note' LIMIT 1
          SQL
        other.exec(<<-SQL, tag, "burl-note-v99")
          INSERT INTO objects (hash, kind, size, body)
          SELECT CASE typeof(hash) WHEN 'blob' THEN randomblob(length(hash))
                                   ELSE lower(hex(randomblob(length(hash) / 2))) END,
                 kind, size, replace(body, :old, :new)
            FROM objects WHERE kind = 'note' LIMIT 1
          SQL
      end
      expect_raises(Burl::NewerTagRefused) { rwo_write(notes) }
      Burl::SchemaKnowledge.refused_while_open?(db.db).should be_true
    end
  end

  it "is forgotten when the pool closes, so a reopen asks the open's questions again" do
    rwo_db do |db, notes|
      rwo_other(db) { |other| other.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 2}" }
      expect_raises(Burl::NewerFormatRefused) { rwo_write(notes) }
      pool = db.db
      Burl::SchemaKnowledge.forget(pool)
      Burl::SchemaKnowledge.refused_while_open?(pool).should be_false
    end
  end

  # The file is the newer build's now, so this one does not rewrite it: a
  # save's checkpoint and tail, and a compaction, would both write a file
  # in a format this build does not write.
  it "refuses a save and a compaction once a write has been refused, and issues neither" do
    rwo_db do |db, notes|
      before = db.saves_issued
      db.save # the control: a save before the upgrade is issued
      db.saves_issued.should eq(before + 1)
      saves, compactions = db.saves_issued, db.compactions_issued
      rwo_other(db) { |other| other.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 2}" }
      expect_raises(Burl::NewerFormatRefused) { rwo_write(notes) }
      expect_raises(Burl::NewerFileRefused) { db.save }
      expect_raises(Burl::NewerFileRefused) { db.compact! }
      {db.saves_issued, db.compactions_issued}.should eq({saves, compactions})
    end
  end
end
