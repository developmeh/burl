require "./spec_helper"

# `Database#saved_at` at open and at a held window's upgrade (plan 285,
# STRANDGAP). An attachment's `created_at` is stamped at INSERT, not at
# COMMIT, so `Attachments#added_since(saved_at)` lists a writer still
# open at the read only if the read came first. These examples hold a
# second writer open in the gap after `Migrate.run` commits, which is
# where the read used to be, and check that the away file's list names
# its attachment.
#
# The gap is reached through a tracer sink. `Tracer#span` calls the sink
# from its `ensure`, on the same fiber, so the end of the
# "burl.db.migrate" span runs after the migration's COMMIT and before
# the open goes on. No production code knows about it.

private SHA256_ABC = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

private def insert_sql(note_id : Int64, name : String) : String
  "INSERT INTO sqlar (name, note_id, filename, sz, data, content_hash) " \
  "VALUES ('notes/#{note_id}/#{name}', #{note_id}, '#{name}', 3, x'616263', '#{SHA256_ABC}')"
end

private def stamp_of(conn, name : String) : String
  conn.scalar("SELECT created_at FROM sqlar WHERE filename = ?", name).as(String)
end

private def listed(db : Burl::Database) : Array(String)
  Burl::Attachments.new(db.db).added_since(db.saved_at.not_nil!).map(&.filename)
end

# Runs the block with `writer` made to begin a transaction and insert
# "gap.txt" when the migrate span ends, and left open. The 5 ms pause puts
# the next clock read on a later millisecond, so a read taken after the
# migration is strictly later than the stamp and the example can fail.
private def with_writer_in_gap(writer : DB::Connection, note_id : Int64, &) : String
  stamped : String? = nil
  sink = ->(span : Burl::OTel::Span) {
    if stamped.nil? && span.name == "burl.db.migrate"
      writer.exec "BEGIN IMMEDIATE"
      writer.exec insert_sql(note_id, "gap.txt")
      stamped = stamp_of(writer, "gap.txt")
      sleep 5.milliseconds
    end
    nil
  }
  Burl::Trace.with_tracer(Burl::OTel::Tracer.new(sink)) { yield }
  # Copied out of the closure, where the compiler cannot narrow it.
  result = stamped
  raise "the migrate span never ended, so no writer was put in the gap" unless result
  result
end

private def second_pool(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}?busy_timeout=5000") do |pool|
    writer = pool.checkout
    begin
      yield writer
    ensure
      writer.release
    end
  end
end

describe "Database#saved_at at open and at upgrade (STRANDGAP)" do
  it "lists an attachment whose writer began after the migration and was still open at .open" do
    with_test_db do |seed|
      note = Burl::Notes.new(seed.db).create(nil, "Host", body: "x")
      seed.save
      second_pool(seed.path) do |writer|
        opened : Burl::Database? = nil
        stamped = with_writer_in_gap(writer, note.id) { opened = Burl::Database.open(seed.path) }
        db = opened.not_nil!
        begin
          writer.exec "COMMIT"
          # The presence control: committed after the open, listed either way.
          writer.exec insert_sql(note.id, "after.txt")
          listed(db).should eq(["after.txt", "gap.txt"])
          stamped.should be >= db.saved_at.not_nil!
        ensure
          db.close
        end
      end
    end
  end

  it "lists an attachment whose writer began after the migration and was still open at the upgrade" do
    with_test_db do |seed|
      note = Burl::Notes.new(seed.db).create(nil, "Host", body: "x")
      seed.save
      held : Burl::Database? = nil
      second_pool(seed.path) do |holder|
        holder.exec "BEGIN IMMEDIATE"
        held = Burl::Database.open_or_hold(seed.path)
        holder.exec "ROLLBACK"
      end
      h = held.not_nil!
      begin
        h.held?.should be_true
        second_pool(seed.path) do |writer|
          upgraded = false
          stamped = with_writer_in_gap(writer, note.id) { upgraded = h.upgrade_if_free! }
          upgraded.should be_true
          writer.exec "COMMIT"
          writer.exec insert_sql(note.id, "after.txt")
          listed(h).should eq(["after.txt", "gap.txt"])
          stamped.should be >= h.saved_at.not_nil!
        end
      ensure
        h.close
      end
    end
  end

  # The wide side, intended. The read comes before the migration takes the
  # lock, so an attachment committed between the two is listed, although
  # the file as opened already holds it. A list too wide costs one extra
  # line in the away file; too narrow loses an attachment without a word.
  #
  # A real `sqlite3` process holds the lock as the open begins. It then
  # spends a moment counting (a recursive CTE, so no `sleep` binary is
  # needed) before it inserts and commits. The open reads `saved_at` at
  # once, and the migration waits on the lock until that commit.
  it "lists an attachment committed after the read and before the migration took the lock" do
    with_test_db do |seed|
      note = Burl::Notes.new(seed.db).create(nil, "Host", body: "x")
      seed.save
      process = Process.new("sqlite3", [seed.path], input: :pipe, output: :pipe, error: :pipe)
      begin
        process.input.print ".timeout 5000\nBEGIN IMMEDIATE;\nSELECT 'locked';\n" \
                            "WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 2000000) SELECT 'counted:' || count(*) FROM c;\n" \
                            "#{insert_sql(note.id, "between.txt")};\nCOMMIT;\n" \
                            "SELECT 'committed:' || created_at FROM sqlar WHERE filename = 'between.txt';\n"
        process.input.flush
        process.output.gets.should eq("locked")

        db = Burl::Database.open(seed.path)
        begin
          process.output.gets.should eq("counted:2000000")
          committed = process.output.gets.not_nil!
          committed.should start_with("committed:")
          stamped = committed.lchop("committed:")
          # Stamped after the read, and committed before the open finished:
          # the migration could not take the lock until then.
          listed(db).should eq(["between.txt"])
          stamped.should be >= db.saved_at.not_nil!
        ensure
          db.close
        end
      ensure
        process.input.close
        process.wait
      end
    end
  end
end
