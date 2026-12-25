require "./spec_helper"

# ADR-0052: remarks travel, under two note tags.
#
# The coordinator's conditions (2026-10-05) are what this file is for:
# a drained copy carries a remark (plan 185's AC), every reader that
# assumed one note tag is held to both, and an older build meets an
# annotated note by refusing rather than by rewriting it.
private AUTHOR = "ann-travel-device"

# The tag set a build from before ADR-0052 carries -- no `burl-note-v8`
# and no annotation kinds -- so a spec can stand in for that build.
private OLD_TAGS = {"burl-note-v7", "burl-tree-v3", "burl-block-v1",
                    "burl-settings-v1", "burl-guidance-v1"}

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def line_of(db : Burl::Database, title : String, index : Int32) : String
  Burl::Notes.new(db.db).blocks.of(note_titled(db, title).id)[index].stable_id
end

private def remarks(db : Burl::Database, title : String) : Array(Burl::Annotations::Annotation)
  Burl::Notes.new(db.db).annotations(note_titled(db, title).id)
end

private def tag_of(db : Burl::Database, note : Burl::Note) : String
  db.merkle.object_tag(db.merkle.hash_of(note.id).not_nil!).not_nil!
end

# Home with one note, published to a copy that shares its history.
private def with_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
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

describe "ADR-0052: annotations travel" do
  describe "serialisation" do
    it "leaves an unannotated note burl-note-v7 and moves an annotated one to v8" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        plain = notes.create(nil, "Plain", body: "a")
        marked = notes.create(nil, "Marked", body: "b")
        tag_of(db, marked).should eq("burl-note-v7")

        notes.annotate(marked.id, notes.blocks.of(marked.id)[0].stable_id, "remark", AUTHOR)

        tag_of(db, plain).should eq("burl-note-v7")
        tag_of(db, marked).should eq("burl-note-v8")
        db.merkle.stale_notes.should be_empty
      end
    end

    # The byte-identity claim, inside one build: the hash a note had
    # before the annotations table could change anything is the hash it
    # has after the table exists and is empty for it. The cross-build
    # half (master's bytes against this build's) is measured on a backup
    # of burl.burl, and recorded in the commit that lands this.
    it "hashes an unannotated note exactly as it did before any remark existed" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "A", body: "one\ntwo")
        b = notes.create(nil, "B", body: "three")
        before = db.merkle.hash_of(a.id)

        notes.annotate(b.id, notes.blocks.of(b.id)[0].stable_id, "on B only", AUTHOR)

        db.merkle.hash_of(a.id).should eq(before)
        db.merkle.recompute!(a.id).should eq(before)
      end
    end

    it "parses a v8 note's annotations edge and members back" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one\ntwo")
        Burl::Guidance.new(db.db).set(note.id, ["be brief"])
        line = notes.blocks.of(note.id)[1].stable_id
        made = notes.annotate(note.id, line, "why?", AUTHOR)

        object = db.merkle.note_object(db.merkle.hash_of(note.id).not_nil!)
        object.guidance.should_not be_nil
        object.annotations.should_not be_nil
        object.blocks.size.should eq(2)
        members = db.merkle.annotations_of(object)
        members.map(&.stable_id).should eq([made.stable_id])
        members[0].line_stable_id.should eq(line)
        members[0].line_text.should eq("two")
        members[0].at.should eq(made.at)
      end
    end

    # `retired_at` is outside the hash (the coordinator's ruling): a
    # remark retiring moves the note's hash only through the block that
    # went, never through the retirement.
    it "does not hash retired_at" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one")
        made = notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "x", AUTHOR)
        before = db.merkle.hash_of(note.id)
        db.db.exec "UPDATE annotations SET retired_at = '2020-01-01T00:00:00.000Z' WHERE stable_id = ?",
          made.stable_id
        db.merkle.recompute!(note.id).should eq(before)
      end
    end
  end

  describe "the drain" do
    # Plan 185 slice 1's spec, named in the brief: a copy drained into
    # home carries the annotation.
    it "carries a remark written in a copy into home" do
      with_fork do |home, copy_path|
        made = nil.as(Burl::Annotations::Annotation?)
        with_copy(copy_path) do |copy, notes|
          made = notes.annotate(note_titled(copy, "Alpha").id, line_of(copy, "Alpha", 1),
            "theirs: why two?", AUTHOR)
        end

        result = home.import_from!(copy_path)

        result.nothing_to_do.should be_false
        result.conflict_count.should eq(0)
        got = remarks(home, "Alpha")
        got.map(&.stable_id).should eq([made.not_nil!.stable_id])
        got[0].text.should eq("theirs: why two?")
        got[0].line_text.should eq("two")
        got[0].line_stable_id.should eq(line_of(home, "Alpha", 1))
        got[0].retired?.should be_false
        home.merkle.stale_notes.should be_empty
      end
    end

    it "keeps both sides' remarks: a union by id" do
      with_fork do |home, copy_path|
        with_copy(copy_path) do |copy, notes|
          notes.annotate(note_titled(copy, "Alpha").id, line_of(copy, "Alpha", 0), "theirs", AUTHOR)
        end
        Burl::Notes.new(home.db).annotate(note_titled(home, "Alpha").id,
          line_of(home, "Alpha", 2), "mine", AUTHOR)
        home.save

        result = home.import_from!(copy_path)

        result.conflict_count.should eq(0)
        remarks(home, "Alpha").map(&.text).sort.should eq(["mine", "theirs"])
      end
    end

    # `Import#write_blocks` deletes and re-inserts a rewritten note's
    # blocks and never calls `WriteConflicts.sweep!`. The retire trigger
    # is what notices the line theirs removed.
    it "retires a home remark whose line theirs deleted, through Import#write_blocks" do
      with_fork do |home, copy_path|
        made = Burl::Notes.new(home.db).annotate(note_titled(home, "Alpha").id,
          line_of(home, "Alpha", 2), "about three", AUTHOR)
        home.save
        with_copy(copy_path) do |copy, notes|
          notes.set_body(note_titled(copy, "Alpha").id, "one\ntwo")
        end

        home.import_from!(copy_path)

        row = remarks(home, "Alpha").find! { |a| a.stable_id == made.stable_id }
        row.retired?.should be_true
        row.line_text.should eq("three")
      end
    end

    # The anchor's three-way: theirs moved it (a re-mint followed in the
    # copy), mine did not, so theirs' anchor wins.
    it "takes theirs' anchor when only theirs moved it" do
      with_fork do |home, copy_path|
        made = Burl::Notes.new(home.db).annotate(note_titled(home, "Alpha").id,
          line_of(home, "Alpha", 1), "about two", AUTHOR)
        home.save
        home.publish_copy_to(copy_path)
        with_copy(copy_path) do |copy, notes|
          notes.set_body(note_titled(copy, "Alpha").id, "one\nTWO\nthree")
        end

        home.import_from!(copy_path)

        row = remarks(home, "Alpha").find! { |a| a.stable_id == made.stable_id }
        row.line_stable_id.should eq(line_of(home, "Alpha", 1))
        Burl::Notes.new(home.db).blocks.of(note_titled(home, "Alpha").id)[1].text.should eq("TWO")
        row.retired?.should be_false
      end
    end

    # Decision 6's refusal. A remark's text is immutable, so two copies
    # disagreeing on it is a hand-edited file -- and the drain refuses
    # whole, leaving home as it was.
    # The source read asks whether `annotations` EXISTS (ADR-0052's
    # 2026-10-07 amendment, plan 280). It used to take any SQLite error
    # from the read as "the source has no annotations table", so a table
    # that is there but cannot be read drained as "no remarks" -- the
    # copy's remark never arrived and nothing said so. A table missing a
    # column is that case: present, and unreadable.
    it "refuses a drain whose copy's annotations table is present but unreadable" do
      with_fork do |home, copy_path|
        with_copy(copy_path) do |copy, notes|
          alpha = note_titled(copy, "Alpha")
          notes.annotate(alpha.id, notes.blocks.of(alpha.id)[0].stable_id, "from the copy", AUTHOR)
        end
        raw = DB.open("sqlite3://#{copy_path}")
        begin
          %w[annotations_follow_au annotations_retire_ad annotations_revive_ai].each { |t| raw.exec "DROP TRIGGER #{t}" }
          raw.exec "CREATE TABLE broken AS SELECT id, stable_id, note_stable_id, line_stable_id, at, " \
                   "line_text, text, retired_at FROM annotations"
          raw.exec "DROP TABLE annotations"
          raw.exec "ALTER TABLE broken RENAME TO annotations"
        ensure
          raw.close
        end
        root_before = home.merkle.root_hash

        expect_raises(Exception, /author/) do
          home.import_from!(copy_path)
        end

        remarks(home, "Alpha").should be_empty
        home.merkle.root_hash.should eq(root_before)
      end
    end

    it "refuses a drain whose copy changed an immutable field, and leaves home untouched" do
      with_fork do |home, copy_path|
        made = Burl::Notes.new(home.db).annotate(note_titled(home, "Alpha").id,
          line_of(home, "Alpha", 0), "original", AUTHOR)
        home.save
        home.publish_copy_to(copy_path)
        with_copy(copy_path) do |copy, _|
          copy.db.exec "UPDATE annotations SET text = 'tampered' WHERE stable_id = ?", made.stable_id
          copy.merkle.recompute!(note_titled(copy, "Alpha").id)
          copy.merkle.update_root!
        end
        root_before = home.merkle.root_hash

        expect_raises(Burl::Import::Error, /differs between the two copies/) do
          home.import_from!(copy_path)
        end

        remarks(home, "Alpha").map(&.text).should eq(["original"])
        home.merkle.root_hash.should eq(root_before)
      end
    end
  end

  describe "revert" do
    it "restores the target's remarks, through Checkout.apply!" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one\ntwo")
        notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "kept", AUTHOR)
        db.save
        target = db.merkle.retain!("before the second remark")
        tree = db.merkle.root_hash
        notes.annotate(note.id, notes.blocks.of(note.id)[1].stable_id, "after the target", AUTHOR)
        db.save

        Burl::Checkout.revert!(db, target)

        notes.annotations(note.id).map(&.text).should eq(["kept"])
        db.merkle.root_hash.should eq(tree)
      end
    end
  end

  # The six readers that assumed one note tag, each held to both. The
  # three marked MUTANT are the ones whose failure is silent or
  # destructive; their mutants are run by hand and recorded in the
  # commit.
  describe "the readers of the note tag" do
    it "Merkle.note_tags is exactly v7 and v8, ADR-0056's v9 and v10, and ADR-0066's v11 to v14" do
      Burl::Merkle.note_tags.should eq({"burl-note-v7", "burl-note-v8", "burl-note-v9", "burl-note-v10",
                                        "burl-note-v11", "burl-note-v12", "burl-note-v13", "burl-note-v14"})
      Burl::Merkle.accepted_tags("note").should eq(["burl-note-v7", "burl-note-v8", "burl-note-v9", "burl-note-v10",
                                                    "burl-note-v11", "burl-note-v12", "burl-note-v13", "burl-note-v14"])
    end

    # MUTANT: `Migrate.current_tag_prefixes` without v8 deletes every
    # annotated note object on open.
    it "Migrate keeps every annotated note object (drop_superseded_objects!)" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one")
        notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "x", AUTHOR)
        notes.blocks.set_text(notes.blocks.of(note.id)[0].stable_id, "one, again")
        v8 = db.merkle.note_object_hashes(note.stable_id)
        v8.size.should be > 1

        Burl::Migrate.run(db.db).should be_false

        db.merkle.note_object_hashes(note.stable_id).should eq(v8)
      end
    end

    # MUTANT: a v7-only prefix finds no delta of an annotated note, and
    # a compaction keeps its whole chain.
    it "a compaction drops an archived annotated note's old v8 versions" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: (1..60).map { |i| "line #{i}" }.join('\n'))
        line = notes.blocks.of(note.id)[1].stable_id
        notes.annotate(note.id, line, "x", AUTHOR)
        8.times { |i| notes.blocks.set_text(line, "two, take #{i}") }
        Burl::Archive.archive!(notes, note.id)
        db.merkle.prune_checkpoints!(0, 0, 0)
        release_note_log!(db)
        live = db.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?", note.id, as: Bytes)
        # The fixture fired: the live version is a delta.
        db.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq = -1", live).as(Int64).should eq(1)
        before = db.merkle.note_object_hashes(note.stable_id)

        db.merkle.gc!

        db.merkle.note_object_hashes(note.stable_id).size.should be < before.size
        db.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq = -1", live).as(Int64).should eq(0)
      end
    end

    # MUTANT: `other_note_tag?` on `NOTE_TAG` alone hands back no
    # guidance for a note the moment it is annotated.
    it "Guidance#object_for still finds guidance on an annotated note" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one")
        guidance = Burl::Guidance.new(db.db)
        guidance.set(note.id, ["be brief"])
        guidance.object_for(note.id).should_not be_nil
        notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "x", AUTHOR)
        guidance.object_for(note.id).should_not be_nil
      end
    end

    it "other_note_tag? calls every current tag current, and v6 and v11 other" do
      {"burl-note-v7", "burl-note-v8", "burl-note-v9", "burl-note-v10"}.each { |t| Burl::Merkle.other_note_tag?(t).should be_false }
      Burl::Merkle.other_note_tag?("burl-note-v6").should be_true
      Burl::Merkle.other_note_tag?("burl-note-v99").should be_true
      Burl::Merkle.other_note_tag?("burl-block-v1").should be_false
    end

    # `live_tree_current?`: an annotated live tree is current, so a
    # second open migrates nothing.
    it "Migrate finds an annotated tree current and rehashes nothing" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one")
        notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "x", AUTHOR)
        root = db.merkle.root_hash
        Burl::Migrate.run(db.db).should be_false
        db.merkle.root_hash.should eq(root)
      end
    end

    it "#tag_mismatches reports nothing for an annotated file" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one")
        notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "x", AUTHOR)
        db.merkle.tag_mismatches.should be_empty
      end
    end

    it "ALL_TAGS knows v8, so this build's own annotated tree is not from the future" do
      Burl::Merkle.tag_from_the_future?("burl-note-v8").should be_false
      Burl::Merkle.tag_from_the_future?("burl-note-v10").should be_false
      Burl::Merkle.tag_from_the_future?("burl-note-v99").should be_true
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "A", body: "one")
        notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "x", AUTHOR)
        db.merkle.live_tree_from_the_future?.should be_false
      end
    end
  end

  # #563's path, met by an older build (the coordinator's condition 5).
  describe "an older build" do
    it "sees an unannotated file as current, so it is not refused" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "A", body: "one")
        db.merkle.live_tree_from_the_future?(OLD_TAGS).should be_false
      end
    end

    it "opens a file with one annotated note read-only and does not rewrite it" do
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Plain", body: "a")
        note = notes.create(nil, "Marked", body: "b")
        notes.annotate(note.id, notes.blocks.of(note.id)[0].stable_id, "x", AUTHOR)
        db.save
        db.merkle.live_tree_from_the_future?(OLD_TAGS).should be_true
        objects = db.db.query_all("SELECT hex(hash) FROM objects ORDER BY hash", as: String)
        root = db.merkle.root_hash

        Burl::Migrate.run(db.db, known_tags: OLD_TAGS).should be_false

        db.db.query_all("SELECT hex(hash) FROM objects ORDER BY hash", as: String).should eq(objects)
        db.merkle.root_hash.should eq(root)
        db.close
      end
    end
  end
end
