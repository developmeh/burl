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
      # `content_hash` is minted here rather than left out because the
      # column is `NOT NULL` since v20 (#60) -- and computing it with
      # the real helper rather than a literal keeps this row a row
      # `Attachments#add_sqlar` could have written, which is what makes
      # the round trip below a statement about the exporter.
      db.db.exec <<-SQL, note.id, blob.size, blob, Burl::Attachments.content_digest(blob)
        INSERT INTO sqlar (name, note_id, filename, sz, data, content_hash)
        VALUES ('notes/' || :note_id || '/blob.bin', :note_id, 'blob.bin', :sz, :data, :content_hash)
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

  # Ticket #55. `PRAGMA user_version` lives in the database *header*, and
  # this export is built by walking `sqlite_schema`, which does not
  # describe the header -- so a replay used to produce a file reading 0
  # while holding a perfectly modern schema.
  #
  # The read has to happen **before** `Burl::Database.open` touches the
  # file. `Burl::Migrate.run` stamps forward on the way in, so opening
  # first would hide the entire bug behind the repair for it; what this
  # asserts is the number a stock `sqlite3` sees on the restored file.
  it "carries the source file's schema stamp through a replay (#55)" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Stamped", body: "some body text")
      source_version = db.db.scalar("PRAGMA user_version").as(Int64)
      source_version.should eq(Burl::Migrate::CURRENT_VERSION)

      sql = String.build { |io| Burl::SqlExport.write(db.db, io) }
      sql.should contain("PRAGMA user_version = #{source_version};\n")
      # Inside the transaction, so a replay that dies half way leaves
      # neither the rows nor a stamp claiming to describe them.
      stamp = sql.index("PRAGMA user_version").not_nil!
      sql.index("BEGIN TRANSACTION;").not_nil!.should be < stamp
      stamp.should be < sql.index("COMMIT;").not_nil!

      with_scratch_path do |scratch|
        replay_sql_script(sql, into: scratch)
        raw_user_version(scratch).should eq(source_version)
      end
    end
  end

  # ADR-0025's rule applied to the export: the stamp is bookkeeping with
  # three uncoordinated allocators behind it, and "a file another lineage
  # carried to 12 keeps 12". So the export reproduces the number the file
  # carries -- substituting `Migrate::CURRENT_VERSION` would be inventing
  # a fact about somebody else's file, and would read as correct on every
  # database this build itself wrote.
  it "emits the file's own number, not this build's constant (#55)" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "From another lineage")
      foreign = Burl::Migrate::CURRENT_VERSION + 7
      db.db.exec "PRAGMA user_version = #{foreign}"

      sql = String.build { |io| Burl::SqlExport.write(db.db, io) }
      sql.should contain("PRAGMA user_version = #{foreign};\n")
      sql.should_not contain("PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION};\n")

      with_scratch_path do |scratch|
        replay_sql_script(sql, into: scratch)
        raw_user_version(scratch).should eq(foreign)
      end
    end
  end

  # The hazard #55 had to not create: "the restore is correctly stamped"
  # quietly becoming "the migration guards stop being exercised".
  #
  # It cannot, and the reason is structural rather than careful --
  # ADR-0025 removed the number from every step, so `#stable_id_column?`,
  # `#table?`, `#column?` and `#live_tree_current?` are answered by the
  # schema and see no stamp at all. This asserts that instead of trusting
  # it, by putting the *same* modern schema through `Migrate.run` twice:
  # once stamped, once with the pragma line stripped back out, which is
  # exactly what every `.sql` file written before #55 still is and what
  # every one already on somebody's disk still restores to. Both answers
  # have to be identical, and both have to be "nothing to do".
  it "still runs the guards, stamped or not, and repairs neither (ADR-0025)" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Kept", body: "survives a restore")

      stamped = String.build { |io| Burl::SqlExport.write(db.db, io) }
      pre_55 = stamped.gsub(/PRAGMA user_version = \d+;\n/, "")
      pre_55.should_not contain("PRAGMA user_version")

      cases = [
        {stamped, Burl::Migrate::CURRENT_VERSION.to_i64},
        {pre_55, 0_i64},
      ]
      cases.each do |(script, expected)|
        with_scratch_path do |scratch|
          replay_sql_script(script, into: scratch)
          raw_user_version(scratch).should eq(expected)

          # On the raw file, before `Database.open` can migrate it for us:
          # every probe finds what it looks for, so no step runs and
          # nothing is rewritten -- at 0 exactly as at `CURRENT_VERSION`.
          # This is also what refutes #55's own cost claim: the tree comes
          # back in the dump like any other rows, so a restore pays no
          # rehash and never did.
          with_raw_sql_db(scratch) { |raw| Burl::Migrate.run(raw).should be_false }

          reopened = Burl::Database.open(scratch)
          begin
            Burl::Notes.new(reopened.db).all.map(&.title).should eq(["Kept"])
            # Forward-only, and it lands on the same number from either
            # side: the stamp is the migration's output, not its input.
            reopened.db.scalar("PRAGMA user_version").as(Int64)
              .should eq(Burl::Migrate::CURRENT_VERSION)
          ensure
            reopened.close
          end
        end
      end
    end
  end

  # The author card names the writer whose `line_attributions` row arrived
  # last, by rowid (Paul, 2026-11-06: "You first, else last arrived"). That
  # table has no rowid column for the dump to carry, so a replay numbers
  # its rows in the order the dump wrote them, and the dump has to write
  # them in rowid order. A bare `SELECT *` scans in rowid order today, but
  # no query plan promises it (plan 411's backlog). With SQLite's
  # `reverse_unordered_selects` on, a query with no ORDER BY runs
  # backwards: the switch exists to catch code that leans on an order it
  # never asked for. It is set per connection, so the export is handed a
  # handle with exactly one.
  it "keeps which writer a line's card names, whatever order an unordered scan returns" do
    with_scratch_path do |path|
      source = Burl::Database.create(path)
      begin
        note = Burl::Notes.new(source.db, writer: nil).create(nil, "Alpha", body: "alpha")
        line = Burl::Blocks.new(source.db).of(note.id).first
        hash = Burl::Attribution.content_hash(line.stable_id, line.text, line.rich_spans)
        # "w-z" arrives first and "w-a" last, so arrival order and the
        # key's order disagree (attribution_spec's "arrival order" plants
        # the same pair).
        {"w-z" => "pauls-air", "w-a" => "pauls-mbp"}.each do |write_id, machine|
          source.db.exec("INSERT INTO attribution_writes (write_id, author, client, host) VALUES (?, ?, 'ui', ?)",
            write_id, machine, machine)
          source.db.exec("INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES (?, ?, 0, ?)",
            line.stable_id, hash, write_id)
        end
        Burl::Attribution.line_author(source.db, line.stable_id, line.text, line.rich_spans).not_nil!.name.should eq("pauls-mbp")

        one = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}?max_pool_size=1")
        sql = begin
          one.exec("PRAGMA reverse_unordered_selects = ON")
          String.build { |io| Burl::SqlExport.write(one, io) }
        ensure
          one.close
        end

        with_scratch_path do |scratch|
          replay_sql_script(sql, into: scratch)
          replayed = Burl::Database.open(scratch)
          begin
            back = Burl::Blocks.new(replayed.db).of(note.id).first
            Burl::Attribution.line_author(replayed.db, back.stable_id, back.text, back.rich_spans).not_nil!.name.should eq("pauls-mbp")
          ensure
            replayed.close
          end
        end
      ensure
        source.close
      end
    end
  end
end

# The stamp a stock `sqlite3` would read off `path`, opened raw so that
# nothing migrates it on the way past.
private def raw_user_version(path : String) : Int64
  with_raw_sql_db(path) { |raw| raw.scalar("PRAGMA user_version").as(Int64) }
end

private def with_raw_sql_db(path : String, &)
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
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
