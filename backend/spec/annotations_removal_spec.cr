require "./spec_helper"

# ADR-0052's amendment of 2026-10-07 (plan 185, removing a remark):
# removal is a state of the remark, carried by a per-annotation counter
# inside its hash, so it travels; undo revokes it.
#
# What these examples hold, and why each is here:
#
# - **The counter's parity is the state** for every row this build
#   writes (decision 8), so every example that acts ends by asserting it
#   over the whole table, not only on the row it touched.
# - **Undo restores the state, not the bytes** (decision 9). Nothing here
#   asserts a hash is restored; the examples assert what a reader lists.
# - **The merge** (decision 10) is driven through a real drain, with each
#   arm reached: a higher counter on either side, a same-state tie, and a
#   different-state tie that only a forged object can make.
private AUTHOR = "ann-removal-device"
private T1     = "2026-10-07T01:00:00.000Z"
private T2     = "2026-10-07T02:00:00.000Z"
private T3     = "2026-10-07T03:00:00.000Z"

private def all_rows(db : Burl::Database) : Array(Burl::Annotations::Annotation)
  Burl::Annotations.new(db.db).all(include_removed: true)
end

private def row_of(db : Burl::Database, stable_id : String) : Burl::Annotations::Annotation
  all_rows(db).find { |a| a.stable_id == stable_id } || raise "no annotation #{stable_id}"
end

# Decision 8's invariant, over every row: odd is removed, even present.
private def parity_holds(db : Burl::Database) : Nil
  all_rows(db).each do |a|
    {a.stable_id, a.removed?}.should eq({a.stable_id, a.removed_seq.odd?})
  end
end

# The body of the remark object the LIVE tree names -- not the first
# object naming the id, since history keeps every earlier version (an
# acted-on remark's v1 object stays in the store).
private def annotation_body(db : Burl::Database, note_id : Int64, stable_id : String) : String
  merkle = db.merkle
  note = merkle.note_object(merkle.hash_of(note_id).not_nil!)
  live = merkle.annotations_of(note).find { |a| a.stable_id == stable_id } ||
         raise "the live tree names no remark #{stable_id}"
  merkle.object(live.hash).not_nil!
end

# Home with one note and one remark on its first line, published to a
# copy that shares that history.
private def with_remarked_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      remark = notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "is this right?", AUTHOR, T1)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path, remark.stable_id
    end
  end
end

private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

describe "ADR-0052 amendment: removing a remark" do
  describe "#remove_annotation and #restore_annotation" do
    it "leaves a removed remark out of every reader unless asked, flagged and counted" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one\ntwo")
        lines = notes.blocks.of(note.id).map(&.stable_id)
        gone = notes.annotate(note.id, lines[0], "gone", AUTHOR, T1)
        kept = notes.annotate(note.id, lines[1], "kept", AUTHOR, T1)
        annotations = Burl::Annotations.new(db.db)
        annotations.remarked_line_count.should eq(2)

        notes.remove_annotation(gone.stable_id, T2)

        notes.annotations(note.id).map(&.text).should eq(["kept"])
        annotations.all.map(&.text).should eq(["kept"])
        annotations.remarked_line_count.should eq(1)
        row = row_of(db, gone.stable_id)
        {row.removed?, row.removed_seq, row.removed_at}.should eq({true, 1_i64, T2})
        annotations.of(note.id, include_removed: true).map(&.text).sort.should eq(["gone", "kept"])
        row_of(db, kept.stable_id).removed_seq.should eq(0)
        parity_holds(db)
      end
    end

    it "restores a removed remark as the next act, and a no-op act does not count" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one")
        remark = notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "r", AUTHOR, T1)

        notes.restore_annotation(remark.stable_id, T2) # present already: a no-op
        row_of(db, remark.stable_id).removed_seq.should eq(0)
        notes.remove_annotation(remark.stable_id, T2)
        notes.remove_annotation(remark.stable_id, T3) # removed already: a no-op
        {row_of(db, remark.stable_id).removed_seq, row_of(db, remark.stable_id).removed_at}.should eq({1_i64, T2})

        notes.restore_annotation(remark.stable_id, T3)

        notes.annotations(note.id).map(&.text).should eq(["r"])
        row = row_of(db, remark.stable_id)
        {row.removed?, row.removed_seq, row.removed_at}.should eq({false, 2_i64, T3})
        parity_holds(db)
      end
    end

    it "refuses an archived note and an unknown remark, and changes nothing" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one")
        remark = notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "r", AUTHOR, T1)
        expect_raises(Burl::Annotations::Error, /no annotation/) do
          notes.remove_annotation("0" * 32, T2)
        end
        db.db.exec "UPDATE notes SET archived = 1 WHERE id = ?", note.id
        root = db.merkle.root_hash

        expect_raises(Burl::Annotations::Error, /archived/) do
          notes.remove_annotation(remark.stable_id, T2)
        end
        row_of(db, remark.stable_id).removed_seq.should eq(0)
        db.merkle.root_hash.should eq(root)
      end
    end

    # The held file: another process holds the write lock, so the act
    # waits out the busy timeout and refuses -- F4's shape, which the
    # amendment ships documented (about 5 s, note 379).
    it "refuses on a held file and changes nothing" do
      with_short_busy_timeout do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "A", body: "one")
          remark = notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "r", AUTHOR, T1)
          db.save
          other = Burl::Database.open(db.path)
          begin
            other.db.exec "BEGIN IMMEDIATE"
            expect_raises(Burl::WriteRefused) do
              notes.remove_annotation(remark.stable_id, T2)
            end
            other.db.exec "ROLLBACK"
          ensure
            other.close
          end
          row_of(db, remark.stable_id).removed_seq.should eq(0)
        end
      end
    end

    # Frame O1: an orphan has no card, and its CONTEXT row removes it.
    it "removes a retired orphan, which stays retired" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one\ntwo")
        line = notes.blocks.of(note.id)[1].stable_id
        remark = notes.annotate(note.id, line, "orphan", AUTHOR, T1)
        notes.set_body(note.id, "one")
        row_of(db, remark.stable_id).retired?.should be_true

        notes.remove_annotation(remark.stable_id, T2)

        row = row_of(db, remark.stable_id)
        {row.retired?, row.removed?}.should eq({true, true})
        notes.annotations(note.id).should be_empty
        parity_holds(db)
      end
    end

    # Plan 185 mechanics 4: revive honours removal. The revive trigger
    # clears `retired_at` and nothing else, so a removed orphan whose line
    # comes back is live and still removed. MUTANT: a revive trigger that
    # also clears `removed` turns this red.
    it "keeps a revived orphan removed" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one\ntwo")
        line = notes.blocks.of(note.id)[1].stable_id
        remark = notes.annotate(note.id, line, "orphan", AUTHOR, T1)
        saved = notes.blocks.of(note.id)
        notes.blocks.delete(line)
        row_of(db, remark.stable_id).retired?.should be_true
        notes.remove_annotation(remark.stable_id, T2)

        notes.blocks.restore_all(note.id, saved)

        row = row_of(db, remark.stable_id)
        {row.retired?, row.removed?, row.removed_seq}.should eq({false, true, 1_i64})
        notes.annotations(note.id).should be_empty
        parity_holds(db)
      end
    end
  end

  describe "serialisation (decision 9)" do
    # Decision 9's two-tag rule, held where `note_tags` is held for notes:
    # every reader that decides whether an annotation object is current
    # asks for exactly these two.
    it "names exactly two current annotation tags" do
      Burl::Merkle.annotation_tags.should eq({"burl-annotation-v1", "burl-annotation-v2"})
      Burl::Merkle.accepted_tags("annotation").should eq(["burl-annotation-v1", "burl-annotation-v2"])
    end

    it "keeps a remark never acted on burl-annotation-v1, and writes v2 once acted on, undo included" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one\ntwo")
        lines = notes.blocks.of(note.id).map(&.stable_id)
        untouched = notes.annotate(note.id, lines[0], "untouched", AUTHOR, T1)
        acted = notes.annotate(note.id, lines[1], "acted", AUTHOR, T1)
        v1 = annotation_body(db, note.id, untouched.stable_id)
        v1.should start_with("18:burl-annotation-v1,")
        root = db.merkle.root_hash

        notes.remove_annotation(acted.stable_id, T2)
        db.merkle.root_hash.should_not eq(root)
        annotation_body(db, note.id, acted.stable_id).should start_with("18:burl-annotation-v2,")
        notes.restore_annotation(acted.stable_id, T3)

        annotation_body(db, note.id, acted.stable_id).should start_with("18:burl-annotation-v2,")
        annotation_body(db, note.id, untouched.stable_id).should eq(v1)
        db.merkle.consistent?.should be_true
      end
    end
  end

  # Decision 9's destructive site. `Migrate`'s open-time sweep deletes an
  # annotation object whose tag it does not count as current, and the
  # delete guard then aborts the open. MUTANT: `SUPERSEDED_PREDICATE`
  # without its `'annotation'` second arm turns this red at the reopen.
  describe "reopening a file that holds a removed remark" do
    it "opens, keeps the remark removed and the tree consistent" do
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one")
        remark = notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "r", AUTHOR, T1)
        notes.remove_annotation(remark.stable_id, T2)
        db.save
        db.close

        again = Burl::Database.open(path)
        begin
          row = Burl::Annotations.new(again.db).all(include_removed: true).find { |a| a.stable_id == remark.stable_id }.not_nil!
          {row.removed?, row.removed_seq}.should eq({true, 1_i64})
          annotation_body(again, note.id, remark.stable_id).should start_with("18:burl-annotation-v2,")
          again.merkle.consistent?.should be_true
        ensure
          again.close
        end
      end
    end
  end

  describe "the drain (decision 10)" do
    it "carries a removal, and an undo made after the removal had drained" do
      with_remarked_fork do |home, copy_path, sid|
        with_copy(copy_path) { |_, notes| notes.remove_annotation(sid, T2) }
        home.import_from!(copy_path)
        row_of(home, sid).removed?.should be_true

        with_copy(copy_path) { |_, notes| notes.restore_annotation(sid, T3) }
        home.import_from!(copy_path)

        row = row_of(home, sid)
        {row.removed?, row.removed_seq, row.removed_at}.should eq({false, 2_i64, T3})
        parity_holds(home)
      end
    end

    it "keeps the higher counter on either side: more acts wins" do
      with_remarked_fork do |home, copy_path, sid|
        notes = Burl::Notes.new(home.db)
        notes.remove_annotation(sid, T1)
        notes.restore_annotation(sid, T2)
        notes.remove_annotation(sid, T2) # home: seq 3, removed
        with_copy(copy_path) do |_, theirs|
          theirs.remove_annotation(sid, T3)
          theirs.restore_annotation(sid, T3) # copy: seq 2, present, later clock
        end

        home.import_from!(copy_path)

        {row_of(home, sid).removed?, row_of(home, sid).removed_seq}.should eq({true, 3_i64})
        parity_holds(home)
      end
    end

    it "takes theirs when theirs has acted more" do
      with_remarked_fork do |home, copy_path, sid|
        Burl::Notes.new(home.db).remove_annotation(sid, T3) # home: seq 1
        with_copy(copy_path) do |_, theirs|
          theirs.remove_annotation(sid, T1)
          theirs.restore_annotation(sid, T1) # copy: seq 2, earlier clock
        end

        home.import_from!(copy_path)

        row = row_of(home, sid)
        {row.removed?, row.removed_seq, row.removed_at}.should eq({false, 2_i64, T1})
      end
    end

    it "lands a remark both copies removed as removed, with the smaller removed_at" do
      with_remarked_fork do |home, copy_path, sid|
        Burl::Notes.new(home.db).remove_annotation(sid, T3)
        with_copy(copy_path) { |_, theirs| theirs.remove_annotation(sid, T2) }

        home.import_from!(copy_path)

        row = row_of(home, sid)
        {row.removed?, row.removed_seq, row.removed_at}.should eq({true, 1_i64, T2})
      end
    end

    # Equal counter, different states: burl's verbs cannot make this
    # (parity), so the copy's row is forged by hand and rehashed. The rule
    # keeps the remark present, with the present side's removed_at.
    it "keeps a remark present on a forged equal-counter tie with different states" do
      with_remarked_fork do |home, copy_path, sid|
        Burl::Notes.new(home.db).remove_annotation(sid, T2) # home: seq 1, removed
        with_copy(copy_path) do |copy, theirs|
          note = theirs.all.find { |n| n.title == "Alpha" }.not_nil!
          copy.db.exec("UPDATE annotations SET removed = 0, removed_seq = 1, removed_at = ? WHERE stable_id = ?", T3, sid)
          copy.merkle.touch!(note.id)
        end

        home.import_from!(copy_path)

        row = row_of(home, sid)
        {row.removed?, row.removed_seq, row.removed_at}.should eq({false, 1_i64, T3})
      end
    end
  end

  describe "revert" do
    it "restores the removal state the target held" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one")
        remark = notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "r", AUTHOR, T1)
        notes.remove_annotation(remark.stable_id, T2)
        db.save
        target = db.merkle.retain!("removed")
        notes.restore_annotation(remark.stable_id, T3)
        db.save

        Burl::Checkout.revert!(db, target)

        row = row_of(db, remark.stable_id)
        {row.removed?, row.removed_seq, row.removed_at}.should eq({true, 1_i64, T2})
        notes.annotations(note.id).should be_empty
      end
    end
  end
end
