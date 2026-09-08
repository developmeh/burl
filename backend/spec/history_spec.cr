require "./spec_helper"

# Retention and revert (ticket #153, ADR-0026). The claims under test
# are the two the ticket states as its success criteria -- a deleted
# note's objects survive a `compact!` and reconstruct from the retained
# root -- plus the revert verb's round-trip guarantee, byte for byte
# against the Merkle root rather than field by field against memory.
#
# "Byte for byte" is carried by one assertion shape used throughout:
# `stored_root_hash == the named root's hash` after a revert. The root
# hash covers every note's identity, row fields, block identities, block
# text and sibling order transitively, so field-level checks below it
# are for *diagnosis* (which field went wrong), never the proof.

# Walk a retained root looking for one note, the way an undelete
# browser eventually will: from the root object down, no rows involved.
private def find_note(merkle : Burl::Merkle, root : String,
                      stable_id : String) : Burl::Merkle::NoteObject?
  merkle.root_children(root).each do |hash|
    if found = find_under(merkle, hash, stable_id)
      return found
    end
  end
  nil
end

private def find_under(merkle : Burl::Merkle, hash : String,
                       stable_id : String) : Burl::Merkle::NoteObject?
  note = merkle.note_object(hash)
  return note if note.stable_id == stable_id
  note.children.each do |child|
    if found = find_under(merkle, child, stable_id)
      return found
    end
  end
  nil
end

# The whole tree as comparable data: stable identity, position, row
# fields, and every block's identity and text, in tree order.
private def tree_fingerprint(notes : Burl::Notes) : Array(String)
  rows = [] of String
  fingerprint_under(notes, nil, rows)
  rows
end

private def fingerprint_under(notes : Burl::Notes, parent : Int64?,
                              rows : Array(String)) : Nil
  notes.children(parent).each do |note|
    blocks = notes.subtree_blocks(note.id).select { |b| b.note_id == note.id }
    rows << String.build do |io|
      io << note.stable_id << '|' << note.title << '|' << note.format
      io << '|' << note.icon << '|' << note.rich_spans << '|' << note.body
      blocks.each { |b| io << '|' << b.stable_id << ':' << b.text << ':' << b.rich_spans }
    end
    fingerprint_under(notes, note.id, rows)
  end
end

describe "history retention (ADR-0026)" do
  describe "capture" do
    it "retains a root at delete, and the deleted note survives compact!" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Keeper", body: "stays")
        doomed = notes.create(nil, "Doomed", body: "gone\nbut not forgotten")

        notes.delete(doomed.id)

        history = db.merkle.roots("history")
        history.size.should eq(1)
        history.first.reason.should eq("delete #{doomed.stable_id}")

        # The whole point of the ticket: compaction frees what nothing
        # names, and the retained root is now naming it.
        db.compact!

        found = find_note(db.merkle, history.first.hash, doomed.stable_id)
        found.should_not be_nil
        found.not_nil!.title.should eq("Doomed")
        # Through the blocks, for the reason the pinned-history spec in
        # merkle_spec.cr reads a body: a root that kept the note object
        # but lost its block objects would pass a title check and still
        # be unrecoverable.
        db.merkle.body_of(found.not_nil!).should eq("gone\nbut not forgotten")
        db.merkle.consistent?.should be_true
      end
    end

    it "retains the whole subtree a delete takes, not just the named note" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Parent", body: "top")
        child = notes.create(parent.id, "Child", body: "middle")
        grandchild = notes.create(child.id, "Grandchild", body: "deep leaf")

        notes.delete(parent.id)
        db.compact!

        root = db.merkle.roots("history").first.hash
        [parent, child, grandchild].each do |note|
          find_note(db.merkle, root, note.stable_id).should_not be_nil
        end
        db.merkle.body_of(
          find_note(db.merkle, root, grandchild.stable_id).not_nil!
        ).should eq("deep leaf")
      end
    end

    it "does not retain for a delete of a note that does not exist" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Only")
        notes.delete(999_i64)
        db.merkle.roots("history").should be_empty
      end
    end
  end

  describe "revert" do
    it "reverts to a retained root byte for byte, and retains what it replaced" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        root = notes.create(nil, "Root", body: "see [[Child]]")
        child = notes.create(root.id, "Child", body: "leaf text")
        # Creating "Child" bound the link in Root's body (ticket #43):
        # the byte-for-byte snapshot deliberately includes that invisible
        # half, and the round-trip below has to bring it back too.
        bound_body = "see [[Child::#{child.stable_id}]]"
        notes.find(root.id).not_nil!.body.should eq(bound_body)
        child_blocks = notes.subtree_blocks(child.id).map(&.stable_id)

        notes.delete(child.id)
        retained = db.merkle.roots("history").first
        notes.set_body(root.id, "moved on")

        pre_revert = db.revert_to!(retained.name)

        # Byte for byte: the rebuilt live root *is* the retained hash,
        # not a tree that merely reads the same.
        db.merkle.stored_root_hash.should eq(retained.hash)
        db.merkle.consistent?.should be_true

        restored = notes.all.find { |note| note.stable_id == child.stable_id }.not_nil!
        restored.title.should eq("Child")
        restored.body.should eq("leaf text")
        # The survivor kept its rowid; the resurrected note hangs under it.
        restored.parent_id.should eq(root.id)
        # Block identities came back from the store, not from a re-split
        # -- every peer would otherwise see each line deleted and retyped.
        notes.subtree_blocks(restored.id).map(&.stable_id).should eq(child_blocks)
        # The link graph was rebuilt over the new rowids: the root's
        # body names [[Child]] again, and the edge exists again.
        notes.find(root.id).not_nil!.body.should eq(bound_body)
        notes.backlinks(restored.id).map(&.id).should eq([root.id])

        # A revert is a destructive write, so it retained the tree it
        # replaced -- reverting the revert brings "moved on" back and
        # deletes the child again.
        db.revert_to!(pre_revert)
        db.merkle.consistent?.should be_true
        notes.find(root.id).not_nil!.body.should eq("moved on")
        notes.all.map(&.stable_id).includes?(child.stable_id).should be_false
      end
    end

    it "reverts to a sync pin the same way -- the merge-revert shape" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Draft", body: "agreed state")
        fork = db.merkle.root_hash
        db.merkle.pin!("fork-point")

        # Stand-in for a reintegration apply: after #149 lands, the
        # writes between pin and revert are an import's merge, and this
        # is the path that unwinds one.
        notes.set_body(note.id, "merged state, regretted")
        notes.create(nil, "Arrived in the merge", body: "and goes with it")

        db.revert_to!("fork-point")

        db.merkle.stored_root_hash.should eq(fork)
        db.merkle.consistent?.should be_true
        notes.find(note.id).not_nil!.body.should eq("agreed state")
        notes.all.map(&.title).should eq(["Draft"])
      end
    end

    it "round-trips structure: moves, renames, reorders and format changes" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "A", body: "alpha", icon: "star")
        b = notes.create(a.id, "B", body: "beta\ngamma")
        c = notes.create(b.id, "C", body: "x done", format: "todotxt")
        d = notes.create(nil, "D", body: "delta")
        notes.set_rich_spans(b.id, "[{\"from\":0,\"to\":4,\"bold\":true}]")

        before = tree_fingerprint(notes)
        checkpoint = db.merkle.retain!("spec checkpoint")

        # Every structural mutation the API offers, then some.
        notes.move(c.id, d.id, Burl::SortKey.key_between(nil, nil, "spec-device"))
        notes.rename(b.id, "B, renamed")
        notes.set_format(c.id, "markdown")
        notes.set_body(a.id, "alpha, edited")
        notes.delete(d.id) # takes the moved C with it
        notes.create(nil, "E", body: "epsilon, post-checkpoint")

        db.revert_to!(checkpoint)

        db.merkle.stored_root_hash.should eq(db.merkle.roots.find { |r| r.name == checkpoint }.not_nil!.hash)
        db.merkle.consistent?.should be_true
        tree_fingerprint(notes).should eq(before)
      end
    end

    it "preserves blocks exactly, trailing newlines and empty lines included" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        # A trailing newline and an interior blank line both have to
        # survive as blocks with empty text -- the same fidelity
        # `Migrate.seed_blocks` defends, checked here through a revert.
        note = notes.create(nil, "Edges", body: "one\n\ntwo\n")
        blocks_before = notes.subtree_blocks(note.id).map { |b| {b.stable_id, b.text} }
        checkpoint = db.merkle.retain!("edges")

        notes.set_body(note.id, "flattened")
        db.revert_to!(checkpoint)

        notes.find(note.id).not_nil!.body.should eq("one\n\ntwo\n")
        notes.subtree_blocks(note.id).map { |b| {b.stable_id, b.text} }.should eq(blocks_before)
      end
    end

    it "keeps a surviving note's rowid, and with it its attachments" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        attachments = Burl::Attachments.new(db.db)
        note = notes.create(nil, "Carrier", body: "has a file")
        attachments.add(note.id, "kept.bin", Bytes.new(64, 7_u8))
        checkpoint = db.merkle.retain!("with attachment")

        notes.set_body(note.id, "edited after")
        db.revert_to!(checkpoint)

        # Attachments are outside the store (#60), so this only holds
        # because the checkout UPDATEs a surviving row instead of
        # replacing it -- the rowid the attachment tables key on never
        # moved.
        notes.find(note.id).not_nil!.body.should eq("has a file")
        attachments.list(note.id).map(&.filename).should eq(["kept.bin"])
      end
    end

    it "reverts a deep chain without disturbing untouched siblings" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        untouched = notes.create(nil, "Untouched", body: "never edited")
        parent : Int64? = nil
        chain = [] of Burl::Note
        10.times do |i|
          note = notes.create(parent, "Depth #{i}", body: "level #{i}")
          chain << note
          parent = note.id
        end
        untouched_hash = db.merkle.hash_of(untouched.id).not_nil!
        checkpoint = db.merkle.retain!("deep")

        notes.set_body(chain.last.id, "rewritten leaf")
        db.revert_to!(checkpoint)

        notes.find(chain.last.id).not_nil!.body.should eq("level 9")
        # The untouched top-level note kept its very hash -- the
        # checkout descended only where hashes differed and never
        # rewrote a row it did not have to.
        db.merkle.hash_of(untouched.id).should eq(untouched_hash)
        db.merkle.consistent?.should be_true
      end
    end

    it "refuses a name that is not a root, and the live root" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Only", body: "note")
        expect_raises(Burl::Checkout::Error, /no root named/) do
          db.revert_to!("history:no-such-name")
        end
        expect_raises(Burl::Checkout::Error, /live root/) do
          db.revert_to!("live")
        end
      end
    end

    # Ticket #479, and this is the failure that was actually observed on
    # real data: `db.revert_to!("history:2a831322...")` against a copy of
    # this repository's own `burl.burl`. Nine `history:` roots there name
    # a `burl-note-v2` object, and reverting to one rebuilds that note
    # under the current tag -- a different hash, and a different root
    # hash -- so `rebuilt == target` refused a checkout that had applied
    # perfectly. #387 made the object *readable*; this makes the tree it
    # sits in *revertable*.
    it "reverts to a tree recorded in a superseded serialisation" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Only", body: "first")

        # Retain the current tree, then re-record that retention against
        # a root whose top-level note is stored as `burl-note-v2` -- the
        # shape `burl.burl` carries. The words are identical; only the
        # spelling of the note object has moved.
        checkpoint = db.merkle.retain!("before edit")
        stale_root = plant_v2_note_tree(db, db.merkle.root_hash_named(checkpoint).not_nil!)
        db.db.exec("UPDATE merkle_roots SET hash = ? WHERE name = ?", stale_root, checkpoint)

        notes.set_body(note.id, "second")
        Burl::Notes.new(db.db).find(note.id).not_nil!.body.should eq("second")

        # Before #479 this raised `rebuilt to X, not Y — rolled back`.
        db.revert_to!(checkpoint)

        # The revert did what a revert is for, and the tree it left is
        # spelled in current tags rather than the target's.
        Burl::Notes.new(db.db).find(note.id).not_nil!.body.should eq("first")
        db.merkle.consistent?.should be_true
        db.db.scalar("SELECT count(*) FROM objects WHERE body LIKE '12:burl-note-v2,%'")
          .as(Int64).should eq(1)
      end
    end

    # The other half, and the one that would make this fix worthless if
    # it failed: a checkout that genuinely does not reproduce its target
    # must still roll back. `#restated` restates the **target**, never
    # the rebuild, so a tree that has lost a note cannot restate its way
    # into agreeing with one that has not.
    it "still refuses a checkout that does not reproduce its target" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Kept", body: "one")
        extra = notes.create(nil, "Extra", body: "two")
        checkpoint = db.merkle.retain!("with both")

        # A target root that names the same note **twice**. It is a
        # well-formed root object over well-formed notes, so nothing
        # refuses it on the way in -- and no set of rows can reproduce
        # it, because one note is one row. `apply!` upserts it once,
        # `#rebuild!` spells a root with one child, and `#restated`
        # spells the target's two. A real disagreement, and the kind the
        # comparison exists to catch.
        kept = db.merkle.root_children(db.merkle.root_hash_named(checkpoint).not_nil!).first
        text = Burl::Merkle.serialize_root([kept, kept])
        doubled = Burl::Merkle.digest(text)
        db.db.exec("INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'root', ?, ?)",
          doubled, text.bytesize, text)
        db.db.exec("INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 0, ?)",
          doubled, kept)
        db.db.exec("INSERT INTO merkle_roots (name, hash, kind) VALUES ('history:mismatch', ?, 'history')",
          doubled)

        expect_raises(Burl::Checkout::Error, /rolled back/) do
          db.revert_to!("history:mismatch")
        end

        # Rolled back: both notes are still there.
        Burl::Notes.new(db.db).all.map(&.title).sort.should eq(["Extra", "Kept"])
        Burl::Notes.new(db.db).find(extra.id).should_not be_nil
      end
    end

    # Ticket #438. `Merkle#retain!` runs before `BEGIN IMMEDIATE` on
    # purpose (#317, so a revert refused under contention is refused as
    # a typed `WriteRefused` at the verb's first write), which means the
    # `ROLLBACK` cannot reach it. Every revert that raised used to leave
    # a `history:` row reading "revert to X" for a revert that never
    # happened -- a row that lies to #410's listing and holds a tree
    # against `#gc!` until `#prune_history!` ages it out, occupying one
    # of `HISTORY_KEEP_COUNT`'s slots in the meantime.
    #
    # This is deliberately not asserted through #387's `burl-note-v2`
    # object, which is how the defect was found: it fires for *any*
    # revert that raises inside the window, and a spec tied to one cause
    # would stop covering it the day that cause is repaired.
    it "leaves no history row behind when the revert raises" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Only", body: "note")

        revert_rows = -> do
          db.db.scalar(
            "SELECT count(*) FROM merkle_roots WHERE reason LIKE 'revert to %'").as(Int64)
        end

        # The control, and it runs first: a revert that *succeeds*
        # writes exactly one such row. Without it, the assertion below
        # would pass just as well against a build that had stopped
        # retaining anything at all -- an absence proves nothing unless
        # the same probe can show a presence.
        checkpoint = db.merkle.retain!("before edit")
        notes.set_body(note.id, "second")
        db.revert_to!(checkpoint)
        revert_rows.call.should eq(1)

        # A root whose tree cannot be resolved: the name points at a
        # *block* object, so `Checkout.apply!` raises in
        # `Merkle#root_children` before it has written anything. The
        # foreign key on `merkle_roots.hash` is satisfied, so the
        # fixture tests the verb rather than the schema.
        block = db.db.scalar("SELECT hash FROM objects WHERE kind = 'block' LIMIT 1").as(String)
        db.db.exec(<<-SQL, block)
          INSERT INTO merkle_roots (name, hash, kind)
          VALUES ('history:unresolvable', :hash, 'history')
          SQL
        expect_raises(Burl::Merkle::Error) { db.revert_to!("history:unresolvable") }

        # Still one, not two.
        revert_rows.call.should eq(1)
      end
    end

    it "is durable across close and reopen" do
      path = File.tempname("burl-spec", ".burl")
      begin
        checkpoint = ""
        db = Burl::Database.create(path)
        begin
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Persistent", body: "first")
          checkpoint = db.merkle.retain!("before edit")
          notes.set_body(note.id, "second")
          db.revert_to!(checkpoint)
          db.save
        ensure
          db.close
        end

        reopened = Burl::Database.open(path)
        begin
          notes = Burl::Notes.new(reopened.db)
          notes.all.map(&.body).should eq(["first"])
          reopened.merkle.consistent?.should be_true
          # The retained roots travelled with the file: the explicit
          # checkpoint plus the snapshot the revert itself took of the
          # tree it replaced.
          reopened.merkle.roots("history").size.should eq(2)
          reopened.merkle.root_hash_named(checkpoint).should_not be_nil
        ensure
          reopened.close
        end
      ensure
        File.delete(path) if File.exists?(path)
      end
    end
  end

  describe "pruning" do
    it "prunes history past the count bound at compact!" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        5.times do |i|
          note = notes.create(nil, "Note #{i}", body: "body #{i}")
          notes.delete(note.id)
        end
        db.merkle.roots("history").size.should eq(5)

        db.compact!(history_keep: 2)

        # Newest two survive; everything the dropped roots alone reached
        # was collected in the same pass.
        db.merkle.roots("history").size.should eq(2)
        db.merkle.garbage_count.should eq(0)
      end
    end

    it "prunes history past the age bound at compact!" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        2.times do |i|
          note = notes.create(nil, "Note #{i}", body: "body #{i}")
          notes.delete(note.id)
        end
        stale, fresh = db.merkle.roots("history").sort_by(&.created_at).map(&.name)
        # Specs cannot wait ninety days; the row's clock can move instead.
        db.db.exec(
          "UPDATE merkle_roots SET created_at = '2000-01-01T00:00:00.000Z' WHERE name = :name",
          stale)

        db.compact!

        names = db.merkle.roots("history").map(&.name)
        names.includes?(stale).should be_false
        names.includes?(fresh).should be_true
      end
    end

    it "never prunes the live root or a sync pin, whatever their age" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Note", body: "text")
        db.merkle.pin!("fork-point")
        db.db.exec("UPDATE merkle_roots SET created_at = '2000-01-01T00:00:00.000Z'")

        db.compact!(history_keep: 0)

        names = db.merkle.roots.map(&.name)
        names.includes?("live").should be_true
        names.includes?("fork-point").should be_true
      end
    end

    it "makes a pruned delete genuinely unrecoverable -- the pre-retention world" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        doomed = notes.create(nil, "Doomed", body: "not kept for long")
        doomed_hash = db.merkle.hash_of(doomed.id).not_nil!
        notes.delete(doomed.id)

        # Ticket #195's checkpoints retain on their own (much longer)
        # clock than `'history'`'s, and would otherwise keep `doomed`'s
        # object reachable through `#compact!`'s default dense window
        # regardless of `history_keep`. Cleared here so this stays a
        # spec about history's own pre-retention behaviour.
        db.compact!(history_keep: 0, checkpoint_dense_hours: 0,
          checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0)

        db.merkle.roots("history").should be_empty
        # This is what every delete looked like before #153, and what an
        # aged-out delete still looks like: the name is gone, so the
        # bytes are gone.
        db.merkle.object(doomed_hash).should be_nil
      end
    end
  end
end
