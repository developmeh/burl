require "./spec_helper"
require "digest/sha256"

# The two byte profiles `attachments_spec.cr` uses, for its reason: the
# compressible one exercises `sqlar`'s inflate-on-read path and the
# incompressible one its "stored as-is" convention, and a strip has to
# hash the *original* bytes down both.
private def compressible_bytes(size : Int32 = 20_000) : Bytes
  Bytes.new(size) { |i| (i % 7).to_u8 }
end

private def incompressible_bytes(size : Int32 = 20_000) : Bytes
  random = Random.new(4321)
  Bytes.new(size) { random.rand(256).to_u8 }
end

# A `.burl` on disk that the caller may publish from, plus a scratch
# directory for what it publishes -- and the source's SHA-256 taken on
# the way in, because "nothing is deleted from the source" is this
# ticket's central promise and the only way to check it that is worth
# anything is to hash the file.
private def with_source(&)
  dir = File.tempname("burl-strip-spec", "")
  Dir.mkdir_p(dir)
  path = File.join(dir, "source.burl")
  db = Burl::Database.create(path)
  begin
    yield db, path, dir
  ensure
    db.close
    FileUtils.rm_rf(dir)
  end
end

private def sha256_of(path : String) : String
  Digest::SHA256.hexdigest(File.read(path))
end

private def count(path : String, table : String) : Int64
  db = DB.open("sqlite3://#{path}")
  begin
    db.scalar("SELECT COUNT(*) FROM #{table}").as(Int64)
  ensure
    db.close
  end
end

private def roots_of(path : String) : Hash(String, String)
  out = {} of String => String
  db = DB.open("sqlite3://#{path}")
  begin
    db.query("SELECT name, hash FROM merkle_roots") do |rs|
      rs.each { out[rs.read(String)] = rs.read(Bytes).hexstring }
    end
  ensure
    db.close
  end
  out
end

describe Burl::Strip do
  it "leaves a tier-1 attachment's bytes behind and mints the handle sqlar never had" do
    with_source do |db, path, dir|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)
      bytes = compressible_bytes
      attachments.add(note.id, "notes.txt", bytes, "text/plain")
      db.save

      destination = File.join(dir, "light.burl")
      report = db.publish_stripped_snapshot_to(destination)

      report.attachments.should eq(1)
      report.handles.should eq(1)
      report.raw_bytes.should eq(bytes.size)

      # `sqlar` is emptied rather than hollowed out: a row with an empty
      # `data` would make `length(data) != sz`, which is exactly what
      # `sqlar_uncompress()` reads as "compressed", so the stock
      # extractor would produce a corrupt file and say nothing.
      count(destination, "sqlar").should eq(0)
      count(destination, "file_chunks").should eq(0)
      count(destination, "files").should eq(1)
      count(destination, "note_files").should eq(1)

      copy = Burl::Database.open(destination)
      begin
        listed = Burl::Attachments.new(copy.db).list(note.id)
        listed.size.should eq(1)
        listed[0].filename.should eq("notes.txt")
        listed[0].mime.should eq("text/plain")
        listed[0].size.should eq(bytes.size)
        listed[0].presence.should eq(Burl::Attachment::Presence::Absent)
        listed[0].absent?.should be_true
        # Still embedded: the tier says where the bytes belong, presence
        # says whether this file has them, and conflating the two is
        # what would make a stripped attachment look like a shortcut.
        listed[0].embedded?.should be_true

        # The handle is the SHA-256 of the *original* bytes -- the same
        # number `#add_chunked` computes and the same one anything else
        # in the world computes from the file. Hashed here rather than
        # read out of the source, so this cannot pass by copying a
        # mistake across.
        Burl::Attachments.new(copy.db).content_hash(listed[0])
          .should eq(Digest::SHA256.hexdigest(bytes))
      ensure
        copy.close
      end
    end
  end

  it "leaves a tier-2 attachment's chunks behind and keeps its files row" do
    with_source do |db, path, dir|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)
      bytes = incompressible_bytes
      attachments.add_chunked(note.id, "big.dat", bytes, "application/octet-stream")
      db.save

      destination = File.join(dir, "light.burl")
      report = db.publish_stripped_snapshot_to(destination)

      report.attachments.should eq(1)
      report.raw_bytes.should eq(bytes.size)
      report.bytes.should be > 0

      count(destination, "file_chunks").should eq(0)
      count(destination, "files").should eq(1)

      copy = Burl::Database.open(destination)
      begin
        listed = Burl::Attachments.new(copy.db).list(note.id)
        listed[0].presence.should eq(Burl::Attachment::Presence::Absent)
        # The content hash is untouched rather than recomputed: for tier
        # 2 the handle was already there, which is the half of #333's
        # premise that was right.
        Burl::Attachments.new(copy.db).content_hash(listed[0])
          .should eq(Digest::SHA256.hexdigest(bytes))
      ensure
        copy.close
      end
    end
  end

  it "does not delete anything from the source, proved by hashing the file" do
    with_source do |db, path, dir|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)
      attachments.add(note.id, "one.txt", compressible_bytes)
      attachments.add_chunked(note.id, "two.dat", incompressible_bytes)
      db.save

      before = sha256_of(path)
      before_size = File.size(path)

      db.publish_stripped_snapshot_to(File.join(dir, "a.burl"))
      db.publish_stripped_snapshot_to(File.join(dir, "b.burl"))

      # Byte-identical, twice over. The owner's phrasing on #333 was
      # explicit that attachments must not be deleted, and a count of
      # rows would not have caught a strip that ran against `@path` and
      # was then rolled back, or one that vacuumed the live file.
      sha256_of(path).should eq(before)
      File.size(path).should eq(before_size)

      # And the rows are still readable through the live connection the
      # publish never closed.
      listed = attachments.list(note.id)
      listed.size.should eq(2)
      listed.each(&.presence.should eq(Burl::Attachment::Presence::Present))
      attachments.open_bytes(listed[0]).size.should eq(20_000)
    end
  end

  it "shares every merkle root with its source, which is what keeps it reintegrable" do
    with_source do |db, path, dir|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      Burl::Attachments.new(db.db).add(note.id, "notes.txt", compressible_bytes)
      db.save

      destination = File.join(dir, "light.burl")
      db.publish_stripped_snapshot_to(destination)

      # The property #333 calls the one that makes the feature safe, and
      # it holds because `Merkle#serialize_note` reads no attachment
      # table at all -- attachments were left out of the hash and #60 is
      # open about it. So stripping moves no hash, the two files name
      # identical roots, and under ADR-0034 §2 that is the whole
      # definition of related.
      #
      # **If #60 ever puts attachments in the tree this fails**, which is
      # the point of asserting it rather than writing it down: the
      # property would otherwise stop being true in silence.
      roots_of(destination).should eq(roots_of(path))

      # And then the question a person actually has: take the light copy
      # somewhere, edit it, and drain it back. Asserted by *doing* it
      # rather than by checking that a report did not refuse, because
      # "no shared root" and "shared root, nothing changed" both report
      # `nothing_to_do` and only one of them is the property here.
      copy = Burl::Database.open(destination)
      begin
        Burl::Notes.new(copy.db).rename(note.id, "Edited elsewhere")
        copy.save
      ensure
        copy.close
      end

      report = db.import_report(destination)
      report.nothing_to_do.should be_false
      report.notes.map(&.title).should contain("Edited elsewhere")

      db.import_from!(destination)
      Burl::Notes.new(db.db).find(note.id).not_nil!.title.should eq("Edited elsewhere")

      # The drain did not resurrect the bytes and did not lose them: the
      # source still has its own attachment, because attachments are not
      # in the tree that was merged.
      listed = Burl::Attachments.new(db.db).list(note.id)
      listed.size.should eq(1)
      listed[0].presence.should eq(Burl::Attachment::Presence::Present)
    end
  end

  it "reports an absent attachment as absent, and refuses to open it by name" do
    with_source do |db, path, dir|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      bytes = compressible_bytes
      Burl::Attachments.new(db.db).add(note.id, "notes.txt", bytes)
      db.save

      destination = File.join(dir, "light.burl")
      db.publish_stripped_snapshot_to(destination)

      copy = Burl::Database.open(destination)
      begin
        store = Burl::Attachments.new(copy.db)
        attachment = store.list(note.id).first

        # Not "returns an empty slice", which is what reading no chunks
        # would otherwise do for a file whose `size_raw` says 20,000 --
        # the "looks corrupt rather than light" failure this whole
        # feature is arranged to avoid.
        error = expect_raises(Burl::Attachments::AbsentError) { store.open_bytes(attachment) }
        error.content_hash.should eq(Digest::SHA256.hexdigest(bytes))
        error.message.not_nil!.should contain("notes.txt")
        error.message.not_nil!.should contain("absent")
      ensure
        copy.close
      end
    end
  end

  it "keeps a shortcut exactly as it was, and calls it present" do
    with_source do |db, path, dir|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      Burl::Attachments.new(db.db).add_shortcut(note.id, "/tmp/elsewhere.pdf", "elsewhere.pdf")
      db.save

      destination = File.join(dir, "light.burl")
      report = db.publish_stripped_snapshot_to(destination)

      # A shortcut has no bytes here to leave behind, so it is not work
      # this did and reporting it would overstate what happened.
      report.attachments.should eq(0)
      count(destination, "shortcuts").should eq(1)
      # But counted, beside the handles (#420): a shortcut is a path on
      # this machine, so in the copy it is a row that can never open.
      report.shortcuts.should eq(1)

      copy = Burl::Database.open(destination)
      begin
        listed = Burl::Attachments.new(copy.db).list(note.id)
        listed[0].external_path.should eq("/tmp/elsewhere.pdf")
        # Present, because presence asks whether something was stripped
        # and nothing was. `#embedded?` is still false, and is still the
        # question that routes it.
        listed[0].presence.should eq(Burl::Attachment::Presence::Present)
        listed[0].embedded?.should be_false
      ensure
        copy.close
      end
    end
  end

  it "collapses two notes' identical bytes onto one handle and keeps both attachments" do
    with_source do |db, path, dir|
      notes = Burl::Notes.new(db.db)
      first = notes.create(nil, "First")
      second = notes.create(nil, "Second")
      attachments = Burl::Attachments.new(db.db)
      bytes = compressible_bytes
      attachments.add(first.id, "shared.txt", bytes)
      attachments.add(second.id, "shared.txt", bytes)
      db.save

      destination = File.join(dir, "light.burl")
      report = db.publish_stripped_snapshot_to(destination)

      # Two attachments, one handle: `files.content_hash` is UNIQUE, so
      # the dedup tier 2 was built for falls out of the promotion for
      # free. Each note keeps its own `note_files` row, and under the same
      # name nothing is renamed.
      report.attachments.should eq(2)
      report.handles.should eq(1)
      report.collapsed.should eq(0)
      report.renamed.should eq(0)
      count(destination, "files").should eq(1)
      count(destination, "note_files").should eq(2)

      copy = Burl::Database.open(destination)
      begin
        store = Burl::Attachments.new(copy.db)
        store.list(first.id).size.should eq(1)
        store.list(second.id).size.should eq(1)
      ensure
        copy.close
      end
    end
  end

  # #418, Paul 2026-09-08: "(a) now, (b) when #60 lands". (a) counted the
  # name a strip changed across notes; (b), v44's per-note filename, keeps
  # it, so each note comes out under its own name and the count is 0.
  it "keeps each note's name: two notes, the same bytes, two names" do
    with_source do |db, path, dir|
      notes = Burl::Notes.new(db.db)
      first = notes.create(nil, "First")
      second = notes.create(nil, "Second")
      attachments = Burl::Attachments.new(db.db)
      bytes = compressible_bytes
      attachments.add(first.id, "alpha.txt", bytes)
      attachments.add(second.id, "beta.txt", bytes)
      db.save

      destination = File.join(dir, "light.burl")
      report = db.publish_stripped_snapshot_to(destination)

      report.attachments.should eq(2)
      report.handles.should eq(1)
      report.collapsed.should eq(0)
      report.renamed.should eq(0)
      JSON.parse(report.to_json)["renamed"].as_i.should eq(0)
      count(destination, "files").should eq(1)
      count(destination, "note_files").should eq(2)

      copy = Burl::Database.open(destination)
      begin
        store = Burl::Attachments.new(copy.db)
        store.list(first.id).map(&.filename).should eq(["alpha.txt"])
        store.list(second.id).map(&.filename).should eq(["beta.txt"])
      ensure
        copy.close
      end
    end
  end

  it "counts the one case dedup does lose: identical bytes twice on one note" do
    with_source do |db, path, dir|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)
      bytes = compressible_bytes
      attachments.add(note.id, "a.txt", bytes)
      attachments.add(note.id, "b.txt", bytes)
      db.save

      destination = File.join(dir, "light.burl")
      report = db.publish_stripped_snapshot_to(destination)

      # `note_files`' primary key is `(note_id, file_id, role)`, so the
      # second one has nowhere to go. burl already refuses this in tier
      # 2 by raising on that key; here it is counted rather than raised,
      # because refusing a whole export over it would be worse and
      # nothing is lost from the source. **Counted, never silent** --
      # `render_snapshot` prints it and this is why the field exists.
      report.attachments.should eq(2)
      report.handles.should eq(1)
      report.collapsed.should eq(1)

      copy = Burl::Database.open(destination)
      begin
        Burl::Attachments.new(copy.db).list(note.id).size.should eq(1)
      ensure
        copy.close
      end
    end
  end

  it "produces a smaller file than the complete snapshot of the same database" do
    with_source do |db, path, dir|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      # Incompressible, so the saving is the bytes themselves rather
      # than an artefact of how well they deflate.
      Burl::Attachments.new(db.db).add(note.id, "blob.bin", incompressible_bytes(200_000))
      db.save

      whole = File.join(dir, "whole.burl")
      light = File.join(dir, "light.burl")
      db.publish_snapshot_to(whole)
      db.publish_stripped_snapshot_to(light)

      # The compaction half of #333: `Strip.apply!`'s own `VACUUM` is
      # what turns the freed pages into a smaller file, and without it
      # the deletes would leave a freelist exactly as big as the blobs.
      File.size(light).should be < File.size(whole) - 150_000
    end
  end

  it "writes a complete polyglot: the file opens, and its ZIP tail is intact" do
    with_source do |db, path, dir|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Root", "a line\n")
      Burl::Attachments.new(db.db).add(note.id, "notes.txt", compressible_bytes)
      db.save

      destination = File.join(dir, "light.burl")
      db.publish_stripped_snapshot_to(destination)

      # The tail is appended after the strip, and the strip's `VACUUM`
      # is what leaves the database image at exactly `page_count *
      # page_size` for it to be appended to. A tail written onto a file
      # with freelist slack still *reads* as a `.burl`, so this checks
      # the ZIP half rather than only the SQLite one.
      copy = Burl::Database.open(destination)
      begin
        Burl::Notes.new(copy.db).find(note.id).not_nil!.title.should eq("Root")
      ensure
        copy.close
      end

      bytes = File.read(destination)
      # The end-of-central-directory signature, which is what an
      # unzipper looks backwards from.
      bytes.should contain("PK")
      bytes.should contain("README.txt")
    end
  end

  it "refuses to publish onto the database it is publishing from" do
    with_source do |db, path, dir|
      expect_raises(ArgumentError, /publish elsewhere/) do
        db.publish_stripped_snapshot_to(path)
      end
    end
  end

  it "mints no lineage, so a stripped export costs the source no GC root" do
    with_source do |db, path, dir|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      Burl::Attachments.new(db.db).add(note.id, "notes.txt", compressible_bytes)
      db.save

      before = db.published_copies.size
      db.publish_stripped_snapshot_to(File.join(dir, "light.burl"))

      # ADR-0034 §3's rule, inherited rather than re-decided: a pin is a
      # GC root that holds its whole tree through every `compact!` until
      # somebody runs `forget_copy!`, and an export nobody has to retire
      # is the difference between a light copy and a permanent cost.
      db.published_copies.size.should eq(before)
      count(path, "published_copies").should eq(0)
    end
  end
end
