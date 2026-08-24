require "./spec_helper"

# The claim this file has to prove is not "the exporter produced some
# text" -- it is that the text is a database. So every meaningful
# assertion here goes the long way round: export, replay the script into
# a blank SQLite file with `sqlite3_exec` (`replay_sql_script`), and then
# open *that* with `Burl::Database.open` and ask `Burl::Notes` the same
# questions the app would.
#
# One thing worth stating plainly, because it was an open question going
# in: `Database.open` cannot be pointed at a `.sql` file. The export is
# SQL text, not a SQLite image, so it has to be replayed into a real file
# first -- and once it has been, the result is an ordinary `.burl` that
# `Database.open` reads with no special handling at all. It has no ZIP
# tail until something calls `#save` on it, which is correct: the tail is
# derived (ADR-0011) and no `.sql` export carries one.
describe Burl::SqlExport do
  it "round-trips notes through a replayed export" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root", body: "hello world")
      child = notes.create(root.id, "Child", body: "it's a body with \"quotes\"\nand a newline")
      notes.create(child.id, "Todo", body: "x done", format: "todotxt")

      sql = String.build { |io| Burl::SqlExport.write(db.db, io) }

      with_scratch_path do |scratch|
        replay_sql_script(sql, into: scratch)
        replayed = Burl::Database.open(scratch)
        begin
          restored = Burl::Notes.new(replayed.db)
          restored.all.map(&.title).sort.should eq(["Child", "Root", "Todo"])
          restored.find(child.id).not_nil!.body.should eq("it's a body with \"quotes\"\nand a newline")
          restored.children(root.id).map(&.title).should eq(["Child"])
        ensure
          replayed.close
        end
      end
    end
  end

  it "preserves ids, sort keys, timestamps and format" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      # A long, deeply-nested fractional key rather than a short one:
      # `sort_key` is what carries the whole sibling order, so the thing
      # worth proving about the export is that it round-trips the awkward
      # values, not the tidy ones. This used to be `1.0 / 3.0` for the
      # same reason, back when the column was a REAL and "awkward" meant
      # "needs every digit of the mantissa".
      awkward = "V000001"
      12.times { awkward = Burl::SortKey.key_between(nil, awkward, "device-a") }
      original = notes.create(nil, "Precision", sort_key: awkward, format: "richtext")
      notes.set_rich_spans(original.id, %([{"from":0,"to":4,"bold":true}]))
      original = notes.find(original.id).not_nil!

      sql = String.build { |io| Burl::SqlExport.write(db.db, io) }

      with_scratch_path do |scratch|
        replay_sql_script(sql, into: scratch)
        replayed = Burl::Database.open(scratch)
        begin
          restored = Burl::Notes.new(replayed.db).find(original.id).not_nil!
          restored.id.should eq(original.id)
          restored.title.should eq(original.title)
          restored.sort_key.should eq(original.sort_key)
          restored.format.should eq("richtext")
          restored.rich_spans.should eq(original.rich_spans)
          # The `notes_set_updated_at` trigger rewrites this on any
          # update, which is the whole reason the export defers every
          # trigger until after the last INSERT -- create the triggers
          # first and these two timestamps would silently become the
          # import's own wall clock.
          restored.created_at.should eq(original.created_at)
          restored.updated_at.should eq(original.updated_at)
        ensure
          replayed.close
        end
      end
    end
  end

  it "rebuilds the FTS5 index rather than dumping its shadow tables" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Searchable", body: "quantifiers and polyglots")

      sql = String.build { |io| Burl::SqlExport.write(db.db, io) }

      sql.should contain("CREATE VIRTUAL TABLE notes_fts")
      sql.should contain(%(INSERT INTO "notes_fts"("notes_fts") VALUES('rebuild');))
      # The shadow tables are FTS5's private storage; exporting them
      # would need `PRAGMA writable_schema=ON` on the importing side (see
      # `SqlExport`'s own comment on what the sqlite3 shell does here).
      sql.should_not contain("notes_fts_data")
      sql.should_not contain("writable_schema")

      with_scratch_path do |scratch|
        replay_sql_script(sql, into: scratch)
        replayed = Burl::Database.open(scratch)
        begin
          hits = Burl::Notes.new(replayed.db).search("polyglots")
          hits.map(&.title).should eq(["Searchable"])
        ensure
          replayed.close
        end
      end
    end
  end

  it "keeps working after the replayed database is edited, so the triggers really landed" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "First", body: "original body")

      sql = String.build { |io| Burl::SqlExport.write(db.db, io) }

      with_scratch_path do |scratch|
        replay_sql_script(sql, into: scratch)
        replayed = Burl::Database.open(scratch)
        begin
          restored = Burl::Notes.new(replayed.db)
          added = restored.create(nil, "Second", body: "afterwards")
          restored.search("afterwards").map(&.id).should eq([added.id])
          # ...and the cascade/foreign-key wiring survived too: a child
          # inserted under `First` disappears with it.
          child = restored.create(added.id, "Under second")
          restored.delete(added.id)
          restored.find(child.id).should be_nil
        ensure
          replayed.close
        end
      end
    end
  end

  it "round-trips blob columns byte for byte" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Has an attachment")
      blob = Bytes[0, 1, 2, 250, 255, 13, 10, 39] # includes NUL, a quote and CRLF bytes
      db.db.exec <<-SQL, note.id, blob.size, blob
        INSERT INTO sqlar (name, note_id, filename, sz, data)
        VALUES ('notes/' || :note_id || '/blob.bin', :note_id, 'blob.bin', :sz, :data)
        SQL

      sql = String.build { |io| Burl::SqlExport.write(db.db, io) }

      with_scratch_path do |scratch|
        replay_sql_script(sql, into: scratch)
        replayed = Burl::Database.open(scratch)
        begin
          data = replayed.db.scalar("SELECT data FROM sqlar").as(Bytes)
          data.should eq(blob)
        ensure
          replayed.close
        end
      end
    end
  end

  it "exports an empty database as a replayable schema" do
    with_test_db do |db|
      sql = String.build { |io| Burl::SqlExport.write(db.db, io) }

      with_scratch_path do |scratch|
        replay_sql_script(sql, into: scratch)
        replayed = Burl::Database.open(scratch)
        begin
          Burl::Notes.new(replayed.db).count.should eq(0)
        ensure
          replayed.close
        end
      end
    end
  end
end

describe Burl::Database do
  describe "#export_sql" do
    it "writes the script to the chosen path" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Exported")
        with_scratch_path(".sql") do |path|
          db.export_sql(path)
          File.read(path).should contain("INSERT INTO \"notes\"")
        end
      end
    end

    it "refuses to overwrite an existing file" do
      with_test_db do |db|
        with_scratch_path(".sql") do |path|
          File.write(path, "do not clobber me")
          expect_raises(Burl::Database::AlreadyExistsError) { db.export_sql(path) }
          File.read(path).should eq("do not clobber me")
        end
      end
    end

    # #229, the single-file half. `#save_copy_to`'s shape, not
    # `#export_markdown`'s -- there is one file and one open, so the
    # `File.exists?` refusal just above is proof enough that whatever
    # this call left behind is its own to remove. `with_file_size_limit`
    # is #223's own technique: an unmodified `RLIMIT_FSIZE` delivers the
    # same `EFBIG` a full disk or an exceeded quota would, to code that
    # has no idea it is being tested. The limit is small enough that the
    # very first flush overruns it, well before `SqlExport.write` gets
    # anywhere near a row -- the file still exists, empty or short, the
    # instant `File.open` creates it, which is exactly the wreck the
    # ticket is about.
    it "leaves nothing behind when the export cannot be finished" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Exported", body: "some body text")

        with_scratch_path(".sql") do |path|
          expect_raises(IO::Error) do
            with_file_size_limit(64) { db.export_sql(path) }
          end

          File.exists?(path).should be_false

          # The point of all of it: the retry at the path the user
          # actually chose, unlimited, succeeds and is a whole export.
          db.export_sql(path)
          File.read(path).should contain("INSERT INTO \"notes\"")
        end
      end
    end
  end
end
