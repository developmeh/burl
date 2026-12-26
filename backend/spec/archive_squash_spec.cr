require "./spec_helper"

# Squash A (#538), as Paul ruled it on 2026-12-25
# (burl://note/01a2af41ad437d8f88c6d681c76ce421): an archive reads no
# history, and the next compaction drops an archived note's old versions
# that nothing holds. Reachability is what it always was, so a version a
# pin, a queued conflict, a checkpoint, a history point or the note log
# names is kept, and no drain is refused because somebody archived a note.

# What a compaction collected before it rewrote any delta, which is what
# an older burl still does to a file this one archived a note in.
private def old_gc(db : Burl::Database) : Nil
  kept = reachable(db).map(&.hexstring).to_set
  delete_objects(db, objects(db).reject { |hash| kept.includes?(hash) })
end

private def delete_objects(db : Burl::Database, hashes : Array(String)) : Nil
  db.db.exec "INSERT INTO object_delete_allowed DEFAULT VALUES"
  hashes.each { |hash| db.db.exec "DELETE FROM objects WHERE hash = ?", hash.hexbytes }
  db.db.exec "DELETE FROM object_delete_allowed"
end

private def reachable(db : Burl::Database) : Array(Bytes)
  db.db.query_all("#{Burl::Merkle::REACHABLE_CTE} SELECT hash FROM reachable", as: Bytes)
end

private def objects(db : Burl::Database) : Array(String)
  db.db.query_all("SELECT hash FROM objects ORDER BY hash", as: Bytes).map(&.hexstring)
end

private def deltas(db : Burl::Database) : Array(String)
  db.db.query_all("SELECT parent_hash FROM object_edges WHERE seq = -1 ORDER BY parent_hash", as: Bytes).map(&.hexstring)
end

private def body(name : String) : String
  String.build do |io|
    30.times { |i| io << name << " line " << i << '\n' }
    # The same text in every note, so their blocks are shared.
    io << "a line every note has"
  end
end

private def edit(db : Burl::Database, note : Burl::Note, line : Int32, text : String) : Nil
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(note.id)[line].stable_id, text)
end

# A folder with notes under it, one of them a folder, each edited enough
# to be stored as deltas. `still` is never edited after it is made, so the
# folder's newest version names it only by a copy from an older one. A pin
# and a logged version each name an old version; `other` is never
# archived.
private def with_family(db : Burl::Database, &)
  notes = Burl::Notes.new(db.db)
  folder = notes.create(nil, "Folder", body: body("folder"))
  edited = notes.create(folder.id, "Edited", body: body("edited"))
  inner = notes.create(folder.id, "Inner", body: body("inner"))
  under = notes.create(inner.id, "Under", body: body("under"))
  still = notes.create(folder.id, "Still", body: body("still"))
  other = notes.create(nil, "Other", body: body("other"))
  family = [folder, edited, inner, under, still]
  changed = [folder, edited, inner, under, other]

  6.times { |i| changed.each { |n| edit(db, n, 1, "#{n.title} #{i}") } }
  db.merkle.pin!("kept")
  6.times { |i| changed.each { |n| edit(db, n, 2, "#{n.title} #{i}") } }
  named = db.db.query_one("SELECT version FROM note_log WHERE version IS NOT NULL ORDER BY rowid DESC LIMIT 1", as: Bytes)
  6.times { |i| changed.each { |n| edit(db, n, 3, "#{n.title} #{i}") } }

  db.merkle.prune_checkpoints!(0, 0, 0)
  release_note_log!(db)
  db.db.exec("UPDATE note_log SET version = ? WHERE rowid = (SELECT min(rowid) FROM note_log)", named)
  yield notes, family
end

# A copy of `db`'s file as it stands, opened and closed around the block.
private def with_copy(db : Burl::Database, &)
  with_scratch_path do |path|
    db.save_copy_to(path)
    copy = Burl::Database.open(path)
    begin
      yield copy
    ensure
      copy.close
    end
  end
end

# What the store names a version by (every root: live, checkpoint, history
# point, pin; and the note log), and what each name reads as. Lists are
# read as a reader reads them (`Merkle#edges_of` resolves a delta), never
# through a delta's base.
private def named(db : Burl::Database) : Hash(String, Hash(String, Array(String)))
  names = db.db.query_all("SELECT kind || ' ' || name, hash FROM merkle_roots", as: {String, Bytes}) +
          db.db.query_all("SELECT 'log ' || rowid, version FROM note_log WHERE version IS NOT NULL", as: {String, Bytes})
  names.to_h { |name, hash| {name, read_as(db, Burl::Merkle.hex(hash))} }
end

private def read_as(db : Burl::Database, root : String) : Hash(String, Array(String))
  seen = {} of String => Array(String)
  queue = [root]
  while hash = queue.pop?
    next if seen.has_key?(hash)
    db.merkle.object(hash).should_not be_nil
    seen[hash] = db.merkle.edges_of(hash)
    queue.concat(seen[hash])
  end
  seen
end

describe "#538: an archive reads no history, and a compaction drops it" do
  it "drops no object and rewrites no delta at the archive" do
    with_test_db do |db|
      with_family(db) do |notes, family|
        held = objects(db)
        chains = deltas(db)
        chains.should_not be_empty

        Burl::Archive.archive!(notes, family.first.id)

        (held - objects(db)).should be_empty
        (chains - deltas(db)).should be_empty
      end
    end
  end

  it "leaves, after a compaction, the objects the archive used to leave after one" do
    with_test_db do |db|
      with_family(db) do |notes, family|
        Burl::Archive.archive!(notes, family.first.id)
        with_copy(db) do |click|
          with_copy(db) do |plain|
            family.each { |n| squash_as_1_85(click, n.stable_id) }
            old_gc(click)
            old_gc(plain)

            db.merkle.gc!.should be > 0

            objects(db).should eq(objects(click))
            # The fixture holds versions only a delta's chain holds: a
            # collection that rewrites nothing keeps them.
            objects(plain).size.should be > objects(db).size
          end
        end
      end
    end
  end

  it "drops them at the first compaction after an older burl's" do
    with_test_db do |db|
      with_family(db) do |notes, family|
        Burl::Archive.archive!(notes, family.first.id)
        with_copy(db) do |fresh|
          old_gc(db)
          held = objects(db).size
          db.merkle.gc!
          fresh.merkle.gc!
          objects(db).size.should be < held
          objects(db).should eq(objects(fresh))
        end
      end
    end
  end

  it "rewrites nothing of a note un-archived before the compaction" do
    with_test_db do |db|
      with_family(db) do |notes, family|
        done = Burl::Archive.archive!(notes, family.first.id)
        notes.move(family.first.id, nil, family.first.sort_key)
        done.flagged.each { |id| notes.set_archived(id, false) }
        chains = deltas(db)
        with_copy(db) do |plain|
          old_gc(plain)
          db.merkle.gc!
          objects(db).should eq(objects(plain))
          deltas(db).should eq(deltas(plain))
          deltas(db).should_not be_empty
          (deltas(db) - chains).should be_empty
        end
      end
    end
  end

  it "keeps a delta whose base something else holds" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Alpha", body: body("alpha"))
      6.times { |i| edit(db, note, 1, "take #{i}") }
      Burl::Archive.archive!(notes, note.id)
      chains = deltas(db)
      chains.should_not be_empty
      # Every version is in the note log, so every base is held.
      db.merkle.gc!
      deltas(db).should eq(chains)
    end
  end

  it "reads every version History, a pin or a sync names the same, before and after" do
    with_test_db do |db|
      with_scratch_path do |copy_path|
        with_family(db) do |notes, family|
          edit(db, family[1], 4, "before the history point")
          db.merkle.retain!("before")
          db.save
          db.publish_copy_to(copy_path)
          edit(db, family[1], 4, "after the copy was published")
          db.save

          Burl::Archive.archive!(notes, family.first.id)
          before = named(db)
          %w(live checkpoint history pin log).each do |kind|
            before.keys.any?(&.starts_with?("#{kind} ")).should be_true
          end

          db.merkle.gc!.should be > 0

          named(db).should eq(before)
        end
      end
    end
  end

  # A list that does not resolve costs that version and no more: the
  # compaction goes on, and keeps what the broken delta names.
  it "finishes past a held delta that does not resolve, and keeps it and its base" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      broken = notes.create(nil, "Broken", body: body("broken"))
      sound = notes.create(nil, "Sound", body: body("sound"))
      8.times { |i| {broken, sound}.each { |n| edit(db, n, 1, "#{n.title} #{i}") } }
      {broken, sound}.each { |n| Burl::Archive.archive!(notes, n.id) }
      db.merkle.prune_checkpoints!(0, 0, 0)
      release_note_log!(db)

      held = db.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?", broken.id, as: Bytes)
      base = db.db.query_one("SELECT child_hash FROM object_edges WHERE parent_hash = ? AND seq = -1", held, as: Bytes)
      db.db.exec("UPDATE edge_copies SET len = len + 1000 WHERE parent_hash = ?", held).rows_affected.should be > 0
      expect_raises(Burl::EdgeLists::Damaged) { Burl::EdgeLists.resolve(db.db, held) }
      sound_versions = db.merkle.note_object_hashes(sound.stable_id).size

      db.merkle.gc!.should be > 0

      deltas(db).should contain(held.hexstring)
      objects(db).should contain(base.hexstring)
      db.merkle.note_object_hashes(sound.stable_id).size.should be < sound_versions
    end
  end

  it "keeps every object something names, and each note's current version" do
    with_test_db do |db|
      with_family(db) do |notes, family|
        Burl::Archive.archive!(notes, family.first.id)
        current = db.db.query_all("SELECT hash FROM note_hashes", as: Bytes).map(&.hexstring)
        db.merkle.gc!
        (current - objects(db)).should be_empty
        (reachable(db).map(&.hexstring) - objects(db)).should be_empty
        db.db.scalar("SELECT count(*) FROM object_delete_allowed").should eq(0)
      end
    end
  end

  # `Import.require_base!` refuses a drain whose base object is missing,
  # so a compaction that ignored a pin would make archiving a note break
  # the next drain of a copy published before it.
  it "keeps a version a fork pin still names, and the drain proceeds" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        blocks = Burl::Blocks.new(home.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
        sid = note.stable_id
        home.save
        home.publish_copy_to(copy_path)

        pinned = home.merkle.note_object_hashes(sid)
        pinned.size.should eq(1)

        blocks.set_text(blocks.of(note.id)[1].stable_id, "two, at home")
        home.merkle.prune_checkpoints!(0, 0, 0)
        release_note_log!(home)
        Burl::Archive.archive!(notes, note.id)
        home.merkle.gc!

        (pinned - home.merkle.note_object_hashes(sid)).should be_empty

        copy = Burl::Database.open(copy_path)
        begin
          cnotes = Burl::Notes.new(copy.db)
          cblocks = Burl::Blocks.new(copy.db)
          alpha = cnotes.all.find { |n| n.title == "Alpha" }.not_nil!
          cblocks.set_text(cblocks.of(alpha.id)[1].stable_id, "two, on the copy")
        ensure
          copy.save
          copy.close
        end

        home.import_from!(copy_path)
      end
    end
  end
end
