require "./spec_helper"

# Bytes that compress well (long runs) and bytes that do not (a pseudo-
# random stream), because the two take different paths through both
# storage tiers -- `sqlar`'s "store as-is when compression didn't help"
# convention and `files.codec = 'stored'` are only reached by the latter,
# and only the former ever exercises the inflate path on read.
private def compressible_bytes(size : Int32 = 20_000) : Bytes
  Bytes.new(size) { |i| (i % 7).to_u8 }
end

private def incompressible_bytes(size : Int32 = 20_000) : Bytes
  random = Random.new(1234) # seeded: a failing spec must fail the same way twice
  Bytes.new(size) { random.rand(256).to_u8 }
end

private def count(db, table : String) : Int64
  db.db.scalar("SELECT COUNT(*) FROM #{table}").as(Int64)
end

describe Burl::Attachments do
  it "embeds a small file as a tier-1 sqlar blob, compressed, with sz the original size" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)

      bytes = compressible_bytes
      attachment = attachments.add(note.id, "notes.txt", bytes, "text/plain")

      attachment.kind.should eq(Burl::Attachment::Kind::Sqlar)
      attachment.filename.should eq("notes.txt")
      attachment.mime.should eq("text/plain")
      attachment.size.should eq(bytes.size)
      attachment.file_id.should be_nil
      attachment.external_path.should be_nil
      attachment.sqlar_name.should eq("notes/#{note.id}/notes.txt")

      # `sz` is the original size and `data` is smaller than it -- the
      # compression actually happened, rather than "it round-tripped" being
      # true trivially because nothing was compressed.
      sz, stored = db.db.query_one("SELECT sz, length(data) FROM sqlar WHERE name = :name",
        attachment.sqlar_name, as: {Int64, Int64})
      sz.should eq(bytes.size)
      stored.should be < sz

      # Read back through `#list`'s SELECT as well as `add`'s RETURNING:
      # the two produce this struct by different routes and have disagreed
      # on a column's type before in this codebase (see
      # `Notes::RETURNING_NOTE`'s CAST comment).
      attachments.list(note.id).should eq([attachment])
    end
  end

  it "stores incompressible tier-1 bytes as-is, per sqlar's own length(data) = sz convention" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)

      bytes = incompressible_bytes
      attachment = attachments.add(note.id, "random.bin", bytes)

      sz, stored = db.db.query_one("SELECT sz, length(data) FROM sqlar WHERE name = :name",
        attachment.sqlar_name, as: {Int64, Int64})
      # Equal is exactly what `sqlar_uncompress()` reads as "not
      # compressed"; anything larger than `sz` here would mean burl had
      # stored a compressed blob that made the file bigger.
      stored.should eq(sz)
      attachments.open_bytes(attachment).should eq(bytes)
    end
  end

  it "round-trips both tiers byte-for-byte through open_bytes, compressed or stored" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)

      {"compressible"   => compressible_bytes(3_000_000),
       "incompressible" => incompressible_bytes(3_000_000)}.each do |name, bytes|
        tier1 = attachments.add(note.id, "#{name}-1.bin", bytes)
        tier2 = attachments.add_chunked(note.id, "#{name}-2.bin", bytes)

        tier1.kind.should eq(Burl::Attachment::Kind::Sqlar)
        tier2.kind.should eq(Burl::Attachment::Kind::Chunked)
        # Bigger than CHUNK_BYTES on purpose: a single-chunk file would
        # never prove the chunks come back in `seq` order.
        db.db.scalar("SELECT COUNT(*) FROM file_chunks WHERE file_id = :id", tier2.file_id)
          .as(Int64).should be > 1

        attachments.open_bytes(tier1).should eq(bytes)
        attachments.open_bytes(tier2).should eq(bytes)
      end

      # ...and the codec column says which of the two paths tier 2 took.
      codecs = [] of String
      db.db.query("SELECT codec FROM files ORDER BY id") { |rs| rs.each { codecs << rs.read(String) } }
      codecs.should eq(["deflate", "stored"])
    end
  end

  it "routes a file past sqlar's own 64 MiB CHECK to tier 2, and refuses to force it into tier 1" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)

      # Zeroed, so this stays a cheap spec: 64 MiB + 1 compresses to a few
      # KB, and what is under test is the routing decision and the CHECK,
      # not compression ratios.
      too_big = Bytes.new(Burl::Attachments::SQLAR_MAX_BYTES.to_i + 1)
      attachments.add(note.id, "huge.bin", too_big).kind.should eq(Burl::Attachment::Kind::Chunked)
      count(db, "sqlar").should eq(0)

      # Forcing tier 1 hits schema.sql's `CHECK (sz <= 67108864)` -- the
      # schema is the validator, so there is no Crystal-side check to
      # duplicate it (the same division `Notes#set_format` keeps).
      expect_raises(SQLite3::Exception) { attachments.add_sqlar(note.id, "huge2.bin", too_big) }

      # ...and exactly at the ceiling is tier 1, matching the CHECK's `<=`.
      attachments.add(note.id, "exact.bin", Bytes.new(Burl::Attachments::SQLAR_MAX_BYTES.to_i))
        .kind.should eq(Burl::Attachment::Kind::Sqlar)
    end
  end

  it "dedups tier-2 content by hash: one files row, one set of chunks, two note_files rows" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      one = notes.create(nil, "One")
      two = notes.create(nil, "Two")
      attachments = Burl::Attachments.new(db.db)

      bytes = incompressible_bytes(2_000_000)
      first = attachments.add_chunked(one.id, "report.pdf", bytes)
      chunks_after_first = count(db, "file_chunks")
      second = attachments.add_chunked(two.id, "same-report.pdf", bytes)

      second.file_id.should eq(first.file_id)
      count(db, "files").should eq(1)
      count(db, "note_files").should eq(2)
      count(db, "file_chunks").should eq(chunks_after_first) # nothing re-stored

      # Both notes read the same content back.
      attachments.open_bytes(second).should eq(bytes)
      # Each note keeps the name it attached (v44, #418-b, plan 280):
      # dedup means one `files` row, and the name is on each note's
      # `note_files` row. Until v44 the second note showed the first's
      # `name_hint`, and this line asserted that so the fix would fail it.
      attachments.list(one.id).map(&.filename).should eq(["report.pdf"])
      attachments.list(two.id).map(&.filename).should eq(["same-report.pdf"])
      second.filename.should eq("same-report.pdf")
    end
  end

  it "links instead of embedding above the caller's threshold, copying no bytes" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)

      with_scratch_path(".bin") do |path|
        File.write(path, Bytes.new(2 * 1024 * 1024))
        attachment = attachments.add_file(note.id, path, link_threshold_mb: 1)

        attachment.kind.should eq(Burl::Attachment::Kind::Shortcut)
        attachment.filename.should eq(File.basename(path))
        attachment.external_path.should eq(path)
        attachment.size.should be_nil # `shortcuts` stores no size
        attachment.shortcut_id.should_not be_nil
        count(db, "sqlar").should eq(0)
        count(db, "files").should eq(0)

        attachments.list(note.id).should eq([attachment])
      end
    end
  end

  it "embeds a file exactly at the threshold, and links the one byte above it" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)

      with_scratch_path(".bin") do |at|
        with_scratch_path(".bin") do |above|
          File.write(at, Bytes.new(1024 * 1024))
          File.write(above, Bytes.new(1024 * 1024 + 1))

          attachments.add_file(note.id, at, link_threshold_mb: 1).kind
            .should eq(Burl::Attachment::Kind::Sqlar)
          attachments.add_file(note.id, above, link_threshold_mb: 1).kind
            .should eq(Burl::Attachment::Kind::Shortcut)
        end
      end
    end
  end

  it "reads a real file's bytes verbatim, binary included" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)

      bytes = Bytes[0, 255, 10, 13, 0, 0x80, 0xFE, 26, 0]
      with_scratch_path(".bin") do |path|
        File.write(path, bytes)
        attachment = attachments.add_file(note.id, path, link_threshold_mb: 64, mime: "application/octet-stream")
        attachments.open_bytes(attachment).should eq(bytes)
      end
    end
  end

  it "lists all three storage shapes for one note, ordered by filename" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Root")
      other = notes.create(nil, "Other")
      attachments = Burl::Attachments.new(db.db)

      attachments.add(note.id, "c-small.txt", compressible_bytes(100))
      attachments.add_chunked(note.id, "b-large.bin", compressible_bytes(100))
      attachments.add_shortcut(note.id, "/mnt/media/a-movie.mkv")
      attachments.add(other.id, "z-elsewhere.txt", compressible_bytes(100))

      listed = attachments.list(note.id)
      listed.map(&.filename).should eq(["a-movie.mkv", "b-large.bin", "c-small.txt"])
      listed.map(&.kind).should eq([Burl::Attachment::Kind::Shortcut,
                                    Burl::Attachment::Kind::Chunked,
                                    Burl::Attachment::Kind::Sqlar])
      listed.map(&.embedded?).should eq([false, true, true])
      attachments.list(other.id).map(&.filename).should eq(["z-elsewhere.txt"])
    end
  end

  it "raises rather than inventing bytes for a shortcut" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)
      shortcut = attachments.add_shortcut(note.id, "/mnt/media/movie.mkv")

      expect_raises(Burl::Attachments::NotEmbeddedError, "movie.mkv") do
        attachments.open_bytes(shortcut)
      end
    end
  end

  it "refuses a second attachment of the same filename on the same note" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)
      bytes = compressible_bytes(100)

      attachments.add(note.id, "dup.txt", bytes)
      # Refused by name, whichever table holds the first.
      expect_raises(Burl::Attachments::Refused) { attachments.add(note.id, "dup.txt", bytes) }
      # ...and the same shape one tier up, on `note_files`' primary key.
      attachments.add_chunked(note.id, "dup2.bin", bytes)
      expect_raises(Burl::Attachments::Refused) { attachments.add_chunked(note.id, "dup2.bin", bytes) }
    end
  end

  it "removes a tier-1 blob and a shortcut by their own rows" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)

      blob = attachments.add(note.id, "gone.txt", compressible_bytes(100))
      shortcut = attachments.add_shortcut(note.id, "/mnt/media/gone.mkv")

      attachments.remove(blob)
      count(db, "sqlar").should eq(0)
      attachments.list(note.id).map(&.filename).should eq(["gone.mkv"])

      attachments.remove(shortcut)
      count(db, "shortcuts").should eq(0)
      attachments.list(note.id).should be_empty
    end
  end

  it "removes a tier-2 reference and lets the GC trigger drop the file with the last one" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      one = notes.create(nil, "One")
      two = notes.create(nil, "Two")
      attachments = Burl::Attachments.new(db.db)

      bytes = compressible_bytes(2_000_000)
      first = attachments.add_chunked(one.id, "shared.bin", bytes)
      second = attachments.add_chunked(two.id, "shared-too.bin", bytes)

      attachments.remove(first)
      count(db, "note_files").should eq(1)
      # Still referenced: the trigger must NOT have fired, or the other
      # note's attachment would have been destroyed under it.
      count(db, "files").should eq(1)
      attachments.open_bytes(second).should eq(bytes)

      attachments.remove(second)
      count(db, "note_files").should eq(0)
      count(db, "files").should eq(0)       # note_files_gc_delete
      count(db, "file_chunks").should eq(0) # ...and files' ON DELETE CASCADE
    end
  end

  it "loses every attachment shape with the note itself, GC trigger included" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Doomed")
      attachments = Burl::Attachments.new(db.db)

      attachments.add(note.id, "small.txt", compressible_bytes(100))
      attachments.add_chunked(note.id, "large.bin", compressible_bytes(2_000_000))
      attachments.add_shortcut(note.id, "/mnt/media/movie.mkv")

      notes.delete(note.id)

      count(db, "sqlar").should eq(0)
      count(db, "shortcuts").should eq(0)
      count(db, "note_files").should eq(0)
      # The cascade deletes `note_files`; the trigger on it is what
      # collects the now-unreferenced blob (schema.sql says SQLite fires
      # AFTER triggers on FK-action deletes -- this is that claim, run).
      count(db, "files").should eq(0)
      count(db, "file_chunks").should eq(0)
    end
  end

  # The one spec here that leaves Crystal. Everything above proves burl
  # can read what burl wrote, which is exactly what a `Compress::Deflate`
  # (raw, RFC 1951) implementation would also have proved -- and it would
  # have been unreadable by the stock tooling, silently breaking the
  # "recoverable with zero burl code" promise schema.sql and the lean
  # tail's own README both make for tier 1. So: write a real attachment
  # into a real `.burl`, save it (so the file on disk is the actual
  # polyglot, ZIP tail and all), then run the literal command the README
  # advertises -- `sqlite3 file.burl -A x` -- as a real subprocess and
  # compare the bytes it drops on the filesystem.
  it "extracts a tier-1 attachment with the stock sqlite3 shell's own archive extractor" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)

      bytes = compressible_bytes(200_000)
      attachment = attachments.add(note.id, "recoverable.txt", bytes, "text/plain")
      db.save

      with_scratch_path("") do |dir|
        Dir.mkdir_p(dir)
        output = IO::Memory.new
        # `chdir`, and no `-C dir` flag: the shell parses options only
        # before the archive command's own arguments, so `-A x -C dir`
        # makes it look for a file named "-C" *inside* the archive (and
        # still exits 0, which is why this spec compares bytes rather than
        # trusting the status). Running it from the directory keeps the
        # command identical to the one users are told to run.
        status = Process.run("sqlite3", [File.expand_path(db.path), "-A", "x"],
          chdir: dir, output: output, error: output)
        status.success?.should be_true
        output.to_s.should eq("")

        extracted = File.join(dir, "notes", note.id.to_s, "recoverable.txt")
        File.exists?(extracted).should be_true
        File.open(extracted, &.getb_to_end).should eq(bytes)
      end
    end
  end

  # The one thing about `#list` that no assertion on its *answer* can
  # reach. Ticket #65: `sqlar.created_at` is declared after `data BLOB`,
  # and SQLite walks a blob's whole overflow-page chain to read any column
  # behind it -- 44 ms for one 60 MB attachment, 264% of a 60 fps frame,
  # against 5.87 us for a note with none. `sqlar_list_idx` covers the
  # tier-1 arm so the row is never fetched.
  #
  # Losing that is invisible to every other spec in this file: a planner
  # that falls back to the table returns byte-identical rows, two orders of
  # magnitude slower. Add a column to `LIST_SQL` without adding it to the
  # index and this is what fails. Asserted against `LIST_SQL` itself rather
  # than a copy, so the plan being checked is the plan the app gets.
  #
  # The whole three-arm `UNION ALL` with its `ORDER BY filename`, not the
  # sqlar arm alone: the outer sort is what could plausibly defeat covering,
  # so measuring the arm in isolation would prove the wrong thing.
  it "answers #list's tier-1 arm from a covering index, never fetching the row" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      Burl::Attachments.new(db.db).add(note.id, "a.txt", compressible_bytes, "text/plain")

      details = [] of String
      db.db.query("EXPLAIN QUERY PLAN #{Burl::Attachments::LIST_SQL}", note.id) do |rs|
        rs.each do
          rs.read(Int64)
          rs.read(Int64)
          rs.read(Int64)
          details << rs.read(String)
        end
      end

      sqlar_step = details.find(&.includes?("sqlar"))
      sqlar_step.should_not be_nil
      sqlar_step.not_nil!.should contain("USING COVERING INDEX sqlar_list_idx")
    end
  end
end

# `Attachment::Presence` (#333, ADR-0037). The absent half is exercised
# against real stripped files in `strip_spec.cr`; what belongs here is
# the other half -- that everything this class writes is present, and
# that the one row shape which could have been mistaken for a stripped
# handle is not.
describe Burl::Attachment::Presence do
  it "calls every attachment this class writes present, in all three tiers" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)

      one = attachments.add(note.id, "tier1.txt", compressible_bytes)
      two = attachments.add_chunked(note.id, "tier2.dat", incompressible_bytes)
      three = attachments.add_shortcut(note.id, "/tmp/somewhere.pdf", "somewhere.pdf")

      # Off the `RETURNING` clauses, which spell `'present'` as a
      # literal...
      {one, two, three}.each(&.presence.should eq(Burl::Attachment::Presence::Present))
      # ...and off `LIST_SQL`, which computes it. The two have to agree
      # or a row would change state by being read a second way.
      attachments.list(note.id).each(&.presence.should eq(Burl::Attachment::Presence::Present))
    end
  end

  it "calls a zero-byte tier-2 file present, though it too has no chunks" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)

      # `#chunk` of an empty slice returns no chunks, so this is a
      # `files` row with no `file_chunks` -- the exact shape absence is
      # defined as, arrived at with nothing missing. It is why
      # `LIST_SQL`'s predicate carries `size_raw > 0`, and it is
      # reachable only through `#add_chunked`, which is public on
      # purpose (`#add` sends everything under 64 MiB to tier 1).
      empty = attachments.add_chunked(note.id, "empty.dat", Bytes.empty)
      empty.size.should eq(0)
      db.db.scalar("SELECT COUNT(*) FROM file_chunks").as(Int64).should eq(0)

      listed = attachments.list(note.id).first
      listed.presence.should eq(Burl::Attachment::Presence::Present)
      # And it reads back as the empty file it is, rather than raising
      # `AbsentError` at a caller who asked for nothing and got a
      # refusal.
      attachments.open_bytes(listed).size.should eq(0)
    end
  end
end

# The tier-2 offset map (#398): `file_chunks.size_raw`, what it is for,
# and -- as much of the point -- the files it deliberately cannot answer
# for.
#
# `#add_chunked` is called directly throughout, for the reason the
# ticket's own examples give: `#add` sends everything at or under 64 MiB
# to tier 1, so a fixture big enough to reach tier 2 honestly would be a
# 64 MiB spec.
describe "Burl::Attachments, seeking inside a tier-2 file" do
  # Three chunks and change, in each direction the codec can go.
  chunked = ->(db : Burl::Database, bytes : Bytes) do
    note = Burl::Notes.new(db.db).create(nil, "Root")
    attachments = Burl::Attachments.new(db.db)
    attachments.add_chunked(note.id, "big.bin", bytes)
    hash = Digest::SHA256.hexdigest(bytes)
    {attachments, attachments.chunked_blob_for_hash?(hash).not_nil!}
  end

  big_compressible = compressible_bytes(3 * Burl::Attachments::CHUNK_BYTES + 4_321)
  big_incompressible = incompressible_bytes(3 * Burl::Attachments::CHUNK_BYTES + 4_321)

  it "reads the map off the covering index, not off the rows" do
    # The assertion schema.sql's comment on `file_chunks_map_idx` exists
    # for, and the only one here that would notice the difference: a
    # plan that visits the table walks the overflow chain of the
    # megabyte sitting in front of `size_raw`, which was measured at
    # 68 ms against 0.2 ms over 300 chunks. Every other example in this
    # file would pass either way.
    with_test_db do |db|
      _, blob = chunked.call(db, big_incompressible)
      details = [] of String
      db.db.query("EXPLAIN QUERY PLAN #{Burl::Attachments::CHUNK_MAP_SQL}", blob.file_id) do |rs|
        rs.each do
          3.times { rs.read(Int64) }
          details << rs.read(String)
        end
      end
      details.join(" ").should contain("USING COVERING INDEX file_chunks_map_idx")
    end
  end

  it "places a byte in the chunk that holds it, under either codec" do
    {big_compressible, big_incompressible}.each do |bytes|
      with_test_db do |db|
        attachments, blob = chunked.call(db, bytes)
        chunk = Burl::Attachments::CHUNK_BYTES

        # Byte 0 needs no seek and is answered as one: nothing to skip.
        attachments.chunk_start?(blob, 0_i64).should be_nil
        attachments.chunk_start?(blob, (chunk - 1).to_i64).should eq({0, 0_i64})
        attachments.chunk_start?(blob, chunk.to_i64).should eq({1, chunk.to_i64})
        attachments.chunk_start?(blob, (2 * chunk + 17).to_i64)
          .should eq({2, (2 * chunk).to_i64})
        # The last chunk is the short one, and its own first byte is
        # still where the map says it is.
        attachments.chunk_start?(blob, (blob.size - 1)).should eq({3, (3 * chunk).to_i64})
        # Past the end is not a seek, it is a 416 somebody else answers.
        attachments.chunk_start?(blob, blob.size).should be_nil
      end
    end
  end

  it "reads a range without touching the chunks in front of it" do
    # The proof, and it is deliberately not a counter: chunks 0 and 1
    # are overwritten with bytes that are not valid zlib, so a reader
    # that inflated them would raise rather than merely be slow. The
    # file is compressible, so `codec` is `deflate` and there is no
    # `length(data)` shortcut -- this is the case `file_chunks.size_raw`
    # was added for.
    with_test_db do |db|
      attachments, blob = chunked.call(db, big_compressible)
      blob.codec.should eq("deflate")

      db.db.exec "UPDATE file_chunks SET data = X'0000' WHERE file_id = :id AND seq < 2",
        blob.file_id

      # The poison is potent: reading from the start now raises.
      expect_raises(Exception) do
        attachments.chunked_read(blob) { |_| }
      end

      # And reading from chunk 2 does not, because chunks 0 and 1 are
      # never fetched.
      seq, start = attachments.chunk_start?(blob, (2 * Burl::Attachments::CHUNK_BYTES).to_i64).not_nil!
      out = IO::Memory.new
      attachments.chunked_read(blob, from_seq: seq) { |slice| out.write(slice) }
      out.to_slice.should eq(big_compressible[start, big_compressible.size - start])
    end
  end

  it "answers for a pre-#398 stored file off length(data), which is exact there" do
    # Every row written before the column has a NULL in it and nothing
    # backfills them -- schema.sql says why. A `stored` file needs no
    # backfill: its stored length is its original length.
    with_test_db do |db|
      attachments, blob = chunked.call(db, big_incompressible)
      blob.codec.should eq("stored")
      db.db.exec "UPDATE file_chunks SET size_raw = NULL WHERE file_id = :id", blob.file_id

      attachments.chunk_start?(blob, (2 * Burl::Attachments::CHUNK_BYTES + 9).to_i64)
        .should eq({2, (2 * Burl::Attachments::CHUNK_BYTES).to_i64})
    end
  end

  it "refuses to seek a pre-#398 deflate file, and reads it whole instead" do
    # The population that has no answer on disk, and the reason
    # `#chunk_start?` returns nil rather than guessing `CHUNK_BYTES`: a
    # guess would be right on every file this build wrote and wrong on
    # one written under a different constant, silently.
    with_test_db do |db|
      attachments, blob = chunked.call(db, big_compressible)
      blob.codec.should eq("deflate")
      db.db.exec "UPDATE file_chunks SET size_raw = NULL WHERE file_id = :id", blob.file_id

      attachments.chunk_start?(blob, (2 * Burl::Attachments::CHUNK_BYTES).to_i64).should be_nil

      # Still reads back whole, which is what "no seek" costs and all it
      # costs.
      out = IO::Memory.new
      attachments.chunked_read(blob) { |slice| out.write(slice) }
      out.to_slice.should eq(big_compressible)
    end
  end

  it "refuses a map that does not add up to the length it is about to serve" do
    # A `files` row and its chunks disagreeing is the one way a map can
    # be exact per row and wrong in total, and answering from it would
    # produce a transfer of the right length made of the wrong bytes.
    # Walking is still correct on such a file, so the refusal is a
    # fallback rather than an error.
    with_test_db do |db|
      attachments, blob = chunked.call(db, big_incompressible)
      db.db.exec "UPDATE file_chunks SET size_raw = size_raw - 1 WHERE file_id = :id AND seq = 0",
        blob.file_id

      attachments.chunk_start?(blob, (2 * Burl::Attachments::CHUNK_BYTES).to_i64).should be_nil
    end
  end

  it "records a chunk's original length on a re-hydrated file too" do
    # `#fill!` writes the same rows `#add_chunked` would have (ADR-0038),
    # and that has to include this column or a stripped-and-refilled
    # attachment would be the one shape that lost its seekability by
    # travelling.
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)
      attachments.add_chunked(note.id, "big.bin", big_compressible)

      # Strip it down to the handle the way `Burl::Strip` does, then
      # fill it back.
      db.db.exec "DELETE FROM file_chunks"
      db.db.exec "UPDATE files SET size_stored = 0, codec = 'stored'"
      handle = attachments.absent_handles.first
      attachments.fill!(handle, big_compressible).should be_true

      blob = attachments.chunked_blob_for_hash?(handle.content_hash).not_nil!
      attachments.chunk_start?(blob, (2 * Burl::Attachments::CHUNK_BYTES).to_i64)
        .should eq({2, (2 * Burl::Attachments::CHUNK_BYTES).to_i64})
    end
  end

  # #60 / ADR-0042: attachments are inside the note hash, and reaching
  # the tree is the write path's job rather than the caller's.
  describe "attachments in the note hash" do
    it "moves the note's hash and the root when a file is attached" do
      # The bug in one example. Before #60 two files differing only by
      # an attachment compared **identical**, so the difference never
      # travelled and was never reported as a conflict -- silent, and in
      # the direction that loses data.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Has files", body: "one")
        before_note = db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring
        before_root = db.merkle.stored_root_hash

        Burl::Attachments.new(db.db).add_sqlar(note.id, "plan.txt", "hello".to_slice, "text/plain")

        db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring
          .should_not eq(before_note)
        # The root moved too, which is what makes the difference visible
        # to a comparison between two files rather than only locally.
        db.merkle.stored_root_hash.should_not eq(before_root)
        db.merkle.consistent?.should be_true
      end
    end

    it "moves it for all three kinds, and back again when each is removed" do
      # One example per kind would let two of them rot while the third
      # kept the describe green. Each kind is attached, asserted to have
      # moved the hash, removed, and asserted to have put it back --
      # which is a stronger claim than "it changed", because a write
      # that hashed something arbitrary would pass the first half.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        attachments = Burl::Attachments.new(db.db)
        note = notes.create(nil, "Has files", body: "one")
        empty = db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring

        [
          -> { attachments.add_sqlar(note.id, "a.txt", "hello".to_slice, "text/plain") },
          -> { attachments.add_chunked(note.id, "b.bin", "chunked".to_slice, nil) },
          -> { attachments.add_shortcut(note.id, "/tmp/elsewhere/c.pdf", "c.pdf") },
        ].each_with_index do |attach, i|
          made = attach.call
          after = db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring
          after.should_not eq(empty), "kind #{i} did not move the note hash"
          attachments.remove(made)
          db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring
            .should eq(empty), "kind #{i} did not put the note hash back"
        end
      end
    end

    it "hashes an attachment's CONTENT, not merely that it has one" do
      # **The count is hashed outside the loop**, so "attaching moved the
      # hash" is satisfied by `net(io, sorted_files.size.to_s)` alone.
      # Measured: with the bodies of all three attachment loops in
      # `#serialize_note` emptied -- filename, mime, content hash, role,
      # shortcut name, every field gone -- both examples above stay
      # green, because 0 -> 1 moves the count either way.
      #
      # So this one holds the note AND the count fixed and varies only
      # the bytes: same note, same filename, same mime, one attachment
      # throughout, different content. That is #60's actual claim, and
      # it is the half a count cannot make.
      #
      # **It compares one note with itself across two states, not two
      # notes.** Two notes never share a `stable_id`, which is hashed,
      # so a two-note version of this passes whatever the attachment
      # code does -- an assertion that cannot fail. That was the first
      # draft here and the mutation above is what exposed it.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        attachments = Burl::Attachments.new(db.db)
        note = notes.create(nil, "Same shape", body: "same")
        hash_now = -> {
          db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring
        }

        first = attachments.add_sqlar(note.id, "plan.txt", "alpha".to_slice, "text/plain")
        with_alpha = hash_now.call
        attachments.remove(first)
        attachments.add_sqlar(note.id, "plan.txt", "omega".to_slice, "text/plain")

        hash_now.call.should_not eq(with_alpha)
      end
    end

    it "hashes a tier-2 attachment's content too, with the count held fixed" do
      # The same claim for the other storage tier. `add_chunked` is
      # content-addressed and deduped, so `linked` carries a content
      # hash and a role -- and a count of one says nothing about which
      # content.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        attachments = Burl::Attachments.new(db.db)
        note = notes.create(nil, "Same shape", body: "same")
        hash_now = -> {
          db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring
        }

        first = attachments.add_chunked(note.id, "b.bin", "alpha".to_slice, nil)
        with_alpha = hash_now.call
        attachments.remove(first)
        attachments.add_chunked(note.id, "b.bin", "omega".to_slice, nil)

        hash_now.call.should_not eq(with_alpha)
      end
    end

    it "gives a shortcut the same hash whatever path it points at" do
      # Paul's rule (ADR-0042): a shortcut outside burl's storage
      # matches **in name only**, because the path is the part that is
      # about the machine rather than about the notebook.
      # `/home/me/doc.pdf` and `/Users/me/doc.pdf` are one shortcut seen
      # from two places, and hashing the path would manufacture a
      # conflict on every laptop-to-desktop sync.
      #
      # One database, not two: a note's `stable_id` is minted per
      # database and is inside its hash, so two files built separately
      # differ for a reason that has nothing to do with shortcuts. The
      # first version of this example compared across two and failed
      # for exactly that.
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Same note", body: "one")
        attachments = Burl::Attachments.new(db.db)
        note_hash = -> { db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring }

        first = attachments.add_shortcut(note.id, "/home/me/doc.pdf", "doc.pdf")
        linux = note_hash.call
        attachments.remove(first)

        second = attachments.add_shortcut(note.id, "/Users/me/doc.pdf", "doc.pdf")
        mac = note_hash.call
        attachments.remove(second)

        mac.should eq(linux)

        # And the control, so this is name-only rather than
        # shortcuts-not-hashed-at-all: a different *filename* is a
        # different shortcut.
        attachments.add_shortcut(note.id, "/home/me/doc.pdf", "elsewhere.pdf")
        note_hash.call.should_not eq(linux)
      end
    end
  end
end

# Plan 418 slice 1b, burl-ff's F4: rewriting an SVG's hrefs was a remove
# then an add, in two write windows, and a refusal between the two lost
# the SVG. `#replace` is the one-window form.
describe "Burl::Attachments#replace" do
  it "swaps an attachment's bytes under the same name and note" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)
      old = attachments.add(note.id, "frame.svg", "<svg>old</svg>".to_slice, "image/svg+xml")
      new = attachments.replace(old, "<svg>new, longer</svg>".to_slice)
      new.filename.should eq("frame.svg")
      new.mime.should eq("image/svg+xml")
      listed = attachments.list(note.id)
      listed.map(&.filename).should eq(["frame.svg"])
      String.new(attachments.open_bytes(listed.first)).should eq("<svg>new, longer</svg>")
    end
  end

  # The failure is injected on the insert, after the delete has run in
  # the same window: the note must still hold the old bytes.
  it "keeps the original when the insert fails" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)
      old = attachments.add(note.id, "frame.svg", "<svg>old</svg>".to_slice, "image/svg+xml")
      # TEMP: a trigger in the file is a schema change the write guard refuses.
      db.db.exec "CREATE TEMP TRIGGER f4_refuse BEFORE INSERT ON sqlar BEGIN SELECT RAISE(ABORT, 'f4 injected'); END"
      raised = false
      begin
        attachments.replace(old, "<svg>new</svg>".to_slice)
      rescue ex
        raised = true
        (ex.message || "").should contain("f4 injected")
      end
      db.db.exec "DROP TRIGGER temp.f4_refuse"
      # The fixture fired: the insert really was refused.
      raised.should be_true
      kept = attachments.list(note.id)
      kept.map(&.filename).should eq(["frame.svg"])
      String.new(attachments.open_bytes(kept.first)).should eq("<svg>old</svg>")
    end
  end

  it "refuses a link, which has no bytes to replace" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)
      link = attachments.add_shortcut(note.id, "/somewhere/big.mov", "big.mov")
      expect_raises(ArgumentError) { attachments.replace(link, "x".to_slice) }
      attachments.list(note.id).map(&.filename).should eq(["big.mov"])
    end
  end

  describe ".regular_file_bytes" do
    it "gives a file's bytes at the limit, and nil, unread, one byte over it" do
      with_scratch_path(".txt") do |path|
        File.write(path, "12345")
        Burl::Attachments.regular_file_bytes(path, 5_i64).should eq("12345".to_slice)
        Burl::Attachments.regular_file_bytes(path, 4_i64).should be_nil
      end
    end

    it "gives an empty file as no bytes" do
      with_scratch_path(".txt") do |path|
        File.write(path, "")
        Burl::Attachments.regular_file_bytes(path, 5_i64).should eq(Bytes.empty)
      end
    end

    # A file under /proc says 0 bytes and gives what it has.
    it "refuses a file that gives more than the limit after stating less" do
      pending!("needs /proc (Linux)") unless File.exists?("/proc/self/status")
      File.size("/proc/self/status").should eq(0)
      expect_raises(Burl::Attachments::Refused, /more bytes than the size it states/) do
        Burl::Attachments.regular_file_bytes("/proc/self/status", 5_i64)
      end
    end

    it "names a path it cannot open" do
      expect_raises(File::NotFoundError, /no-such-file/) do
        Burl::Attachments.regular_file_bytes("/no-such-file", 5_i64)
      end
    end
  end
end
