require "./spec_helper"

# The authorship-time guard on `merge_conflicts` (#377).
#
# `import_spec.cr` proves the engine queues the right *rows*;
# `conflicts_spec.cr` proves they can be read back and retired. This
# file is about the one property neither of those two can state, because
# it is a property of a call site that does not exist yet: **a row's
# hashes must be the kind of object the row's reader will hand them to.**
#
# The kind is settled by convention here and nowhere else in the store —
# `Conflicts.pending` reads all three hashes through `Merkle#note_object`
# when `block_stable_id == note_stable_id` and through
# `Merkle#block_object` otherwise — so a writer can get it wrong without
# anything noticing until the queue is next read, in another file, on
# another call. #358 was that, and it stayed silent from the moment the
# row was written until `pending_conflicts` raised on the line after the
# drain.
#
# Two halves, and both are the point:
#
# - the guard fires on every shape of wrong hash, at queue time; and
# - it does *not* fire on the three call sites the engine actually has,
#   which is checked by draining rather than by asserting about code.
#
# The second half is the one that makes this a guard rather than a
# tripwire: a check that a real drain trips is a check somebody deletes.

# Three hashes of three different kinds out of one seeded database, plus
# the stable ids a row would carry. Everything here comes from the real
# store — a forged hash would prove nothing about a guard whose whole job
# is to ask the store what a hash is.
private record Kinds,
  db : Burl::Database,
  note_sid : String,
  block_sid : String,
  note_hash : String,
  block_hash : String,
  root_hash : String

private def with_kinds(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
    db.save

    note_hash = db.merkle.hash_of(note.id).not_nil!
    note_object = db.merkle.note_object(note_hash)
    block_hash = note_object.blocks.first
    block_sid = db.merkle.block_object(block_hash).stable_id

    yield Kinds.new(db, note_object.stable_id, block_sid,
      note_hash, block_hash, db.merkle.root_hash)
  end
end

# A conflicted drain of each of the three shapes the engine queues, run
# for its side effects on `merge_conflicts`. Deliberately the same
# fixtures `conflicts_spec.cr` builds by hand rather than a forged row:
# the tiers are defined over block identity, so only a real publish and
# a real drain put the engine on the path the guard now sits in.
private def with_block_conflict(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      home.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      begin
        copy_blocks = Burl::Blocks.new(copy.db)
        copy_note = Burl::Notes.new(copy.db).all.find { |n| n.title == "Alpha" }.not_nil!
        copy_blocks.set_text(copy_blocks.of(copy_note.id)[0].stable_id, "THEIRS on the train")
      ensure
        copy.save
        copy.close
      end

      home_blocks = Burl::Blocks.new(home.db)
      home_note = notes.all.find { |n| n.title == "Alpha" }.not_nil!
      home_blocks.set_text(home_blocks.of(home_note.id)[0].stable_id, "MINE at the desk")
      home.save

      yield home, home.import_from!(copy_path)
    end
  end
end

private def with_scalar_conflict(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      home.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_note = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
        copy_notes.set_extension(copy_note.id, "cr")
      ensure
        copy.save
        copy.close
      end

      home_note = notes.all.find { |n| n.title == "Alpha" }.not_nil!
      notes.set_extension(home_note.id, "py")
      home.save

      yield home, home.import_from!(copy_path)
    end
  end
end

# #358's own drain: mine moves Beta under Alpha, theirs moves Alpha under
# Beta, no tree holds both. This is the branch that queued a
# `burl-tree-v1` where a note object belongs, and it is the reason the
# guard exists — so it is the one drain here whose absence would make the
# rest of this file decorative.
private def with_cycle_conflict(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "alpha")
      beta = notes.create(nil, "Beta", body: "beta")
      home.save
      home.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_alpha = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
        copy_beta = copy_notes.all.find { |n| n.title == "Beta" }.not_nil!
        copy_notes.move(copy_alpha.id, copy_beta.id, copy_alpha.sort_key)
      ensure
        copy.save
        copy.close
      end

      notes.move(beta.id, alpha.id, beta.sort_key)
      home.save

      yield home, home.import_from!(copy_path)
    end
  end
end

# Every queued row, asked the question the guard asks — which is also the
# question `Conflicts.pending` answers by simply doing it. Reading the
# columns back rather than trusting `Import::Result` because the table is
# what the next session opens.
private def queued_kinds(db : Burl::Database) : Array(Tuple(Bool, Array(String)))
  # Read out whole, then resolved: `#object_kind` is another query, and
  # this suite's databases pin their pool to few enough connections that
  # asking one while a result set is still open is not worth finding out
  # about.
  raw = [] of Tuple(Bool, Array(String))
  db.db.query(<<-SQL) do |rs|
    SELECT note_stable_id, block_stable_id, base_hash, mine_hash, theirs_hash
    FROM merge_conflicts ORDER BY id
    SQL
    rs.each do
      note_sid = rs.read(String)
      block_sid = rs.read(String)
      hashes = [hash_hex?(rs.read(Bytes?)), hash_hex?(rs.read(Bytes?)),
                hash_hex(rs.read(Bytes))].compact
      raw << {note_sid == block_sid, hashes}
    end
  end
  raw.map do |(scalar, hashes)|
    {scalar, hashes.map { |h| db.merkle.object_kind(h) || "<absent>" }}
  end
end

describe "Merkle#object_kind" do
  it "names each of the three object kinds without reading a body" do
    with_kinds do |k|
      k.db.merkle.object_kind(k.note_hash).should eq("note")
      k.db.merkle.object_kind(k.block_hash).should eq("block")
      k.db.merkle.object_kind(k.root_hash).should eq("root")
    end
  end

  it "is nil for a hash the store does not hold" do
    with_kinds do |k|
      k.db.merkle.object_kind("0" * 64).should be_nil
    end
  end

  # The counter backs `merkle_spec`'s and `merkle_diff_spec`'s bounds on
  # how much of a tree a diff descends into. Asking what a hash *is* is
  # not descending into anything, and a guard that ran on every queued
  # row would otherwise move a number measuring something else.
  it "does not count against objects_read" do
    with_kinds do |k|
      before = k.db.merkle.objects_read
      k.db.merkle.object_kind(k.note_hash)
      k.db.merkle.object_kind(k.block_hash)
      k.db.merkle.objects_read.should eq(before)
    end
  end
end

describe "Burl::Import.assert_conflict_kinds!" do
  # #358 exactly: a `burl-tree-v1` in `theirs_hash` on a row whose two
  # stable ids are equal. This is the example the whole ticket is about.
  it "refuses a tree root as theirs on a note-scalar row" do
    with_kinds do |k|
      message = expect_raises(Burl::Import::Error) do
        Burl::Import.assert_conflict_kinds!(k.db.merkle, k.note_sid, k.note_sid,
          nil, k.note_hash, k.root_hash)
      end.message.not_nil!
      message.should contain("theirs_hash")
      message.should contain("note object (#{Burl::Merkle::NOTE_TAG})")
      message.should contain("root object (burl-tree-v3)")
      # Named in the words of the crash it prevents, so the two are
      # recognisable as one bug rather than as two.
      message.should contain("#358")
    end
  end

  it "refuses a block object on a note-scalar row" do
    with_kinds do |k|
      expect_raises(Burl::Import::Error, /base_hash.*note object/) do
        Burl::Import.assert_conflict_kinds!(k.db.merkle, k.note_sid, k.note_sid,
          k.block_hash, k.note_hash, k.note_hash)
      end
    end
  end

  it "refuses a note object on a block row" do
    with_kinds do |k|
      expect_raises(Burl::Import::Error, /mine_hash.*block object/) do
        Burl::Import.assert_conflict_kinds!(k.db.merkle, k.note_sid, k.block_sid,
          k.block_hash, k.note_hash, k.block_hash)
      end
    end
  end

  # The same defect one step earlier (#361): a row whose hash the store
  # does not hold cannot be read back at all.
  it "refuses a hash the object store does not hold" do
    with_kinds do |k|
      message = expect_raises(Burl::Import::Error) do
        Burl::Import.assert_conflict_kinds!(k.db.merkle, k.note_sid, k.note_sid,
          nil, nil, "f" * 64)
      end.message.not_nil!
      message.should contain("does not hold it")
      message.should contain("no object #{"f" * 64}")
    end
  end

  it "accepts a well-formed row of each shape" do
    with_kinds do |k|
      Burl::Import.assert_conflict_kinds!(k.db.merkle, k.note_sid, k.note_sid,
        k.note_hash, k.note_hash, k.note_hash)
      Burl::Import.assert_conflict_kinds!(k.db.merkle, k.note_sid, k.block_sid,
        k.block_hash, k.block_hash, k.block_hash)
    end
  end

  # `base_hash` nil is "no common ancestor"; `mine_hash` nil is "mine
  # deleted the block, theirs edited it". Neither is a kind question —
  # there is no object to be the wrong kind — and a guard that refused
  # them would refuse two rows the engine is right to write.
  it "skips nil base and mine hashes rather than refusing them" do
    with_kinds do |k|
      Burl::Import.assert_conflict_kinds!(k.db.merkle, k.note_sid, k.block_sid,
        nil, nil, k.block_hash)
    end
  end
end

# The failure the guard *moves*, shown at both ends. A row that reaches
# the table with #358's shape is accepted by SQLite, survives the commit,
# and is met on the next read — in `Conflicts`, about a tag, with no
# hint that a drain wrote it. The guard's contribution is not a new
# error; it is the same error, one transaction earlier, with the writer
# on the stack.
#
# **#567 changed what the read end does, and this example records it
# rather than being quietly repaired.** It used to assert that
# `pending_conflicts` RAISES on such a row. It no longer does: the
# listing now catches `Merkle::Error` per row and returns the row marked
# unreadable, because one malformed row taking the whole panel down hid
# every other queued conflict in the file. So the read end is no longer
# a detonation — it is a row nobody can resolve, refused cleanly at
# `resolve!`.
#
# **That weakens the argument for the queue-time guard and does not
# remove it.** A row caught at queue time names its writer; a row caught
# at read time is a greyed line a person cannot act on and cannot
# explain. Both halves are still asserted below, which is the point: the
# guard is why the second one stays hypothetical.
describe "a wrong-kind row that reaches the table anyway" do
  it "lists as unreadable at read time, which is what queue time pre-empts" do
    with_kinds do |k|
      k.db.db.exec(<<-SQL, hash_bin(k.root_hash), hash_bin(k.root_hash), hash_bin(k.root_hash))
        INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root)
        VALUES ('forged', 'copy', :fork_root, :theirs_root, :pre_import_root)
        SQL
      k.db.db.exec(<<-SQL, k.note_sid, k.note_sid, hash_bin(k.root_hash))
        INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash)
        VALUES ('forged', :note_sid, :block_sid, :theirs_hash)
        SQL

      # Nothing objected on the way in.
      k.db.db.scalar("SELECT COUNT(*) FROM merge_conflicts").as(Int64).should eq(1)

      # And this is the panel the app opens after a drain: it lists,
      # rather than raising, and says the side cannot be read. The tag
      # in the reason is the root's, which is the #358 shape showing
      # through -- a root object where a note object belongs.
      rows = k.db.pending_conflicts
      rows.size.should eq(1)
      rows.first.unreadable?.should be_true
      rows.first.unreadable_reason.not_nil!.should contain(Burl::Merkle::ROOT_TAG)

      # The identical row, asked at the point of authorship instead.
      expect_raises(Burl::Import::Error, /malformed at queue time/) do
        Burl::Import.assert_conflict_kinds!(k.db.merkle, k.note_sid, k.note_sid,
          nil, nil, k.root_hash)
      end
    end
  end
end

# The other half, and the half that keeps this honest: the three call
# sites the engine has today all queue rows the guard accepts, so a
# conflicted drain of every shape still lands and still reads back.
describe "the drains the guard must not refuse" do
  it "queues a block conflict whose hashes are block objects" do
    with_block_conflict do |home, result|
      result.conflict_count.should eq(1)
      rows = queued_kinds(home)
      rows.size.should eq(1)
      scalar, kinds = rows.first
      scalar.should be_false
      kinds.should eq(["block", "block", "block"])
      home.pending_conflicts.size.should eq(1)
    end
  end

  it "queues a note-scalar conflict whose hashes are note objects" do
    with_scalar_conflict do |home, result|
      result.conflict_count.should eq(1)
      rows = queued_kinds(home)
      rows.size.should eq(1)
      scalar, kinds = rows.first
      scalar.should be_true
      kinds.should eq(["note", "note", "note"])
      home.pending_conflicts.size.should eq(1)
    end
  end

  # The branch #358 broke, run end to end. It queues from inside the
  # apply, where the plan's objects are long out of scope, which is
  # precisely why it was the one that got the kind wrong.
  it "queues a cycle conflict whose hashes are note objects" do
    with_cycle_conflict do |home, result|
      result.conflict_count.should eq(1)
      rows = queued_kinds(home)
      rows.size.should eq(1)
      scalar, kinds = rows.first
      scalar.should be_true
      kinds.should eq(["note", "note", "note"])

      pending = home.pending_conflicts
      pending.size.should eq(1)
      pending.first.scalar?.should be_true
    end
  end

  # The dry run runs the same `Pass` on a mirror, so it walks the same
  # guard — and it is the call `burl_merge_report` and the merge dialog
  # make *before* anyone commits to a drain. A guard that only the real
  # apply ran would leave the preview able to succeed where the drain
  # fails.
  it "reports a cycle drain without the guard refusing the mirror" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        alpha = notes.create(nil, "Alpha", body: "alpha")
        beta = notes.create(nil, "Beta", body: "beta")
        home.save
        home.publish_copy_to(copy_path)

        copy = Burl::Database.open(copy_path)
        begin
          copy_notes = Burl::Notes.new(copy.db)
          copy_alpha = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
          copy_beta = copy_notes.all.find { |n| n.title == "Beta" }.not_nil!
          copy_notes.move(copy_alpha.id, copy_beta.id, copy_alpha.sort_key)
        ensure
          copy.save
          copy.close
        end

        notes.move(beta.id, alpha.id, beta.sort_key)
        home.save

        Burl::Import.report(home, copy_path).conflict_count.should eq(1)
      end
    end
  end
end
