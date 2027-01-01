require "./spec_helper"

# The two writes to `write_conflicts` that are nobody's answer to a
# question: closing a row whose line already says the incoming text, at
# open, and dropping a copy's sent answers. Neither may reach a file this
# build may not write.

# What another program can do to a file that makes every later write
# refused.
private CHANGES = {
  "another program added a table" => "CREATE TABLE mystery_table (x)",
  "a newer burl migrated it"      => "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}",
}

# At open a file is "newer" when its notes are in a form this build does not
# know, not when `user_version` alone is higher (ADR-0025). A write on an
# open file also asks `user_version`, which `CHANGES` covers.
private OPEN_CHANGES = {
  "another program added a table"            => CHANGES["another program added a table"],
  "a newer burl wrote its notes in its form" => "UPDATE objects SET body = '13:burl-note-v99,' || " \
                                                "substr(body, instr(body, ',') + 1) WHERE kind = 'note'",
}

private def run_outside(db : Burl::Database, sql : String) : Nil
  other = DB.open("sqlite3://#{URI.encode_path(File.expand_path(db.path))}")
  other.exec sql
  other.close
end

# Another program's write lock, held for `block`.
private def holding_lock(db : Burl::Database, &) : Nil
  other = DB.open("sqlite3://#{URI.encode_path(File.expand_path(db.path))}")
  connection = other.checkout
  connection.exec "BEGIN IMMEDIATE"
  begin
    yield
  ensure
    connection.exec "ROLLBACK"
    connection.release
    other.close
  end
end

# One open row on the first line of a new note. Returns the line's id.
private def collide!(db : Burl::Database) : String
  notes = Burl::Notes.new(db.db)
  id = notes.create(nil, "Note", body: "shared\ntail").id
  base = notes.blocks.of(id)
  buffer = base.map { |block| {block.stable_id.as(String?), block.text} }
  buffer[0] = {buffer[0][0], "mine"}
  notes.blocks.set_text(base[0].stable_id, "theirs")
  notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
  base[0].stable_id
end

# The row as an older build left it: still open, though the line says the
# incoming text.
private def left_open_and_equal!(db : Burl::Database) : Nil
  run_outside(db, "UPDATE write_conflicts SET theirs_text = " \
                  "(SELECT text FROM blocks WHERE stable_id = write_conflicts.block_stable_id)")
end

private def resolutions(db : Burl::Database) : Array(String?)
  db.db.query_all("SELECT resolution FROM write_conflicts ORDER BY id", as: String?)
end

describe "closing the equal rows at open" do
  it "closes them in a file this build may write" do
    with_test_db do |db|
      collide!(db)
      left_open_and_equal!(db)
      opened = Burl::Database.open(db.path)
      resolutions(opened).should eq(["mine"])
      opened.close
    end
  end

  # The send side refuses this file (`CHANGES`). The open does not: it reads
  # `user_version` as the file's format, and a write after it is allowed.
  it "closes them after user_version alone was raised, as any write there may" do
    with_test_db do |db|
      collide!(db)
      left_open_and_equal!(db)
      run_outside(db, CHANGES["a newer burl migrated it"])
      opened = Burl::Database.open(db.path)
      resolutions(opened).should eq(["mine"])
      opened.close
    end
  end

  OPEN_CHANGES.each do |cause, sql|
    it "leaves them, and still opens, after #{cause}" do
      with_test_db do |db|
        collide!(db)
        left_open_and_equal!(db)
        run_outside(db, sql)
        opened = Burl::Database.open(db.path)
        resolutions(opened).should eq([nil] of String?)
        opened.close
      end
    end
  end
end

describe "dropping a copy's sent answers" do
  it "drops them in a file this build may write" do
    with_test_db do |db|
      Burl::WriteConflicts.resolve_line!(db, collide!(db), Burl::WriteConflicts::Resolution::Mine)
      Burl::WriteConflicts.confirm_answers!(db.db, Burl::WriteConflicts.last_answer(db.db))
      resolutions(db).should be_empty
    end
  end

  CHANGES.each do |cause, sql|
    it "keeps them, and does not fail the send, after #{cause}" do
      with_test_db do |db|
        Burl::WriteConflicts.resolve_line!(db, collide!(db), Burl::WriteConflicts::Resolution::Mine)
        covered = Burl::WriteConflicts.last_answer(db.db)
        run_outside(db, sql)
        Burl::WriteConflicts.confirm_answers!(db.db, covered)
        resolutions(db).should eq(["mine"])
      end
    end
  end
end

# Every open takes the write lock for the migration first, so a file that
# another program already holds is refused before any housekeeping.
describe "opening a file another program holds for writing" do
  it "is refused at the migration, and no row is closed", tags: "busy_wait" do
    with_test_db do |db|
      collide!(db)
      left_open_and_equal!(db)
      holding_lock(db) do
        expect_raises(Burl::Database::OpenBusy) { Burl::Database.open(db.path) }
      end
      resolutions(db).should eq([nil] of String?)
    end
  end
end

# Housekeeping is only reached by a lock taken after the migration. The
# write check then waits as the plain write it wraps did, and no longer.
describe "the write check on a held file" do
  # The bound is the busy timeout with a wide margin, so a loaded machine
  # does not turn it: a second wait of the same length would pass it.
  it "gives up after the busy timeout, and says busy", tags: "busy_wait" do
    with_test_db do |db|
      holding_lock(db) do
        began = Time.instant
        refused = expect_raises(Burl::WriteRefused) do
          Burl::WriteTransaction.open(db.db) { |conn| Burl::WriteConflicts.settle!(conn) }
        end
        (Time.instant - began).total_milliseconds.should be < Burl::Database::BUSY_TIMEOUT_MS + 4_000
        refused.code.should eq(5) # SQLITE_BUSY
      end
    end
  end
end

# A send takes long enough for the file to be moved or replaced under it.
# Home has everything by then, so the send is not reported as failed.
describe "dropping a copy's sent answers after its file went from its path" do
  {
    "moved away" => ->(path : String) { File.rename(path, "#{path}.away") },
    "replaced"   => ->(path : String) { File.copy(path, "#{path}.other"); File.rename("#{path}.other", path) },
  }.each do |what, gone|
    it "keeps them, and does not fail the send, once the file is #{what}" do
      with_test_db do |db|
        Burl::WriteConflicts.resolve_line!(db, collide!(db), Burl::WriteConflicts::Resolution::Mine)
        covered = Burl::WriteConflicts.last_answer(db.db)
        db.save
        gone.call(db.path)
        begin
          Burl::WriteConflicts.confirm_answers!(db.db, covered)
          resolutions(db).should eq(["mine"])
        ensure
          File.rename("#{db.path}.away", db.path) if File.exists?("#{db.path}.away")
        end
      end
    end
  end
end
