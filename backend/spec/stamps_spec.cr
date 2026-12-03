require "./spec_helper"

# Plan 1857 STAMPS (ADR-0062, design F): placing, moving and removing a stamp,
# and the drawing rule `Stamps#live`. A stamp is a spot on a note's page; no
# row names a line.
#
# Helpers are prefixed `st_`, since every backend spec shares one binary.

private def st_note(db : Burl::Database, body : String = "one\ntwo\nthree")
  notes = Burl::Notes.new(db.db)
  note = notes.create(nil, "Alpha", body: body)
  {notes, note, Burl::Stamps.new(db.db)}
end

describe Burl::Stamps do
  describe "#place" do
    it "stores a stamp whose lineage is its own id, at the spot it was given" do
      with_test_db do |db|
        _, note, stamps = st_note(db)
        stamp = stamps.place(note.id, "drift", 72, 40, "perpetual", size_cells: 3)
        stamp.lineage.should eq(stamp.stable_id)
        stamp.note_stable_id.should eq(note.stable_id)
        live = stamps.live(note.stable_id)
        live.map(&.stable_id).should eq([stamp.stable_id])
        {live.first.x, live.first.y, live.first.size_cells, live.first.animation}.should eq({72, 40, 3, "perpetual"})
      end
    end

    it "refuses an animation that is neither once nor perpetual, a negative spot and a zero size" do
      with_test_db do |db|
        _, note, stamps = st_note(db)
        expect_raises(Burl::Stamps::Error, /once or perpetual/) { stamps.place(note.id, "drift", 0, 0, "twice") }
        expect_raises(Burl::Stamps::Error, /not negative/) { stamps.place(note.id, "drift", -1, 0) }
        expect_raises(Burl::Stamps::Error, /not negative/) { stamps.place(note.id, "drift", 0, -1) }
        expect_raises(Burl::Stamps::Error, /at least one/) { stamps.place(note.id, "drift", 0, 0, size_cells: 0) }
        expect_raises(Burl::Stamps::Error, /needs a shader/) { stamps.place(note.id, "", 0, 0) }
        stamps.rows(note.stable_id).should be_empty
      end
    end

    it "refuses a note that is not there and one that is archived" do
      with_test_db do |db|
        notes, note, stamps = st_note(db)
        expect_raises(Burl::Stamps::Error, /no note/) { stamps.place(note.id + 999, "drift", 0, 0) }
        notes.set_archived(note.id, true)
        expect_raises(Burl::Stamps::Error, /archived/) { stamps.place(note.id, "drift", 0, 0) }
      end
    end

    it "takes a picture's hash and a caption, and refuses a malformed one" do
      with_test_db do |db|
        _, note, stamps = st_note(db)
        stamp = stamps.place(note.id, "picture", 0, 0, image_hash: "ab" * 32, caption: "ship it")
        {stamp.image_hash, stamp.caption}.should eq({"ab" * 32, "ship it"})
        expect_raises(Burl::Stamps::Error, /64-character/) { stamps.place(note.id, "picture", 0, 0, image_hash: "abc") }
        expect_raises(Burl::Stamps::Error, /64-character/) { stamps.place(note.id, "picture", 0, 0, image_hash: "AB" * 32) }
        expect_raises(Burl::Stamps::Error, /1 to 60/) { stamps.place(note.id, "picture", 0, 0, caption: "") }
        expect_raises(Burl::Stamps::Error, /1 to 60/) { stamps.place(note.id, "picture", 0, 0, caption: "x" * 61) }
        stamps.rows(note.stable_id).size.should eq(1)
      end
    end
  end

  # Design F's promise: a stamp keeps its spot when the text changes, because
  # it is not on a line. Nothing here touches `Blocks`.
  describe "when the text changes" do
    it "keeps its spot through edits above it, to its own line, and to the whole body" do
      with_test_db do |db|
        notes, note, stamps = st_note(db)
        stamp = stamps.place(note.id, "drift", 33, 99)
        notes.blocks.replace_all(note.id, "ONE\ntwo\nthree")
        notes.blocks.replace_all(note.id, "ONE\nTWO\nthree\nfour")
        notes.blocks.replace_all(note.id, "")
        live = stamps.live(note.stable_id)
        live.map(&.stable_id).should eq([stamp.stable_id])
        {live.first.x, live.first.y}.should eq({33, 99})
        stamps.rows(note.stable_id).size.should eq(1)
      end
    end
  end

  describe "#move" do
    it "adds a row for the same lineage at the new spot, keeping everything else, and the new row is the one drawn" do
      with_test_db do |db|
        _, note, stamps = st_note(db)
        stamp = stamps.place(note.id, "drift", 8, 16, "perpetual", size_cells: 4, image_hash: "cd" * 32, caption: "hi",
          at: "2026-11-27T10:00:00.000Z")
        stamps.move(stamp.lineage, 80, 160, "2026-11-27T11:00:00.000Z").should be_true
        stamps.rows(note.stable_id).size.should eq(2)
        live = stamps.live(note.stable_id)
        live.size.should eq(1)
        moved = live.first
        {moved.lineage, moved.x, moved.y, moved.shader, moved.animation, moved.size_cells, moved.image_hash, moved.caption}
          .should eq({stamp.lineage, 80, 160, "drift", "perpetual", 4, "cd" * 32, "hi"})
        moved.stable_id.should_not eq(stamp.stable_id)
      end
    end

    it "wins over a row written by a machine whose clock is ahead" do
      with_test_db do |db|
        _, note, stamps = st_note(db)
        stamp = stamps.place(note.id, "drift", 8, 16, at: "2999-01-01T00:00:00.000Z")
        stamps.move(stamp.lineage, 24, 32).should be_true
        stamps.live(note.stable_id).map { |s| {s.x, s.y} }.should eq([{24, 32}])
        stamps.live(note.stable_id).first.at.should eq("2999-01-01T00:00:00.001Z")
      end
    end

    it "moves again from where it was moved to, and refuses a negative spot, an unknown stamp and a removed one" do
      with_test_db do |db|
        _, note, stamps = st_note(db)
        stamp = stamps.place(note.id, "drift", 1, 1, at: "2026-11-27T10:00:00.000Z")
        stamps.move(stamp.lineage, 2, 2, "2026-11-27T10:00:01.000Z")
        stamps.move(stamp.lineage, 3, 3, "2026-11-27T10:00:02.000Z")
        stamps.live(note.stable_id).map { |s| {s.x, s.y} }.should eq([{3, 3}])
        expect_raises(Burl::Stamps::Error, /not negative/) { stamps.move(stamp.lineage, -1, 0) }
        stamps.move("nope", 1, 1).should be_false
        stamps.remove(stamp.lineage)
        stamps.move(stamp.lineage, 9, 9).should be_false
      end
    end

    # Zero is a spot, the body's first row and first column: only below
    # it is refused (RESULTS 2083, stamps.cr:87).
    it "moves to the top-left corner, where x and y are 0" do
      with_test_db do |db|
        _, note, stamps = st_note(db)
        stamp = stamps.place(note.id, "drift", 5, 5, at: "2026-11-27T10:00:00.000Z")
        stamps.move(stamp.lineage, 7, 0, "2026-11-27T10:00:01.000Z").should be_true
        stamps.move(stamp.lineage, 0, 0, "2026-11-27T10:00:02.000Z").should be_true
        stamps.live(note.stable_id).map { |s| {s.x, s.y} }.should eq([{0, 0}])
      end
    end
  end

  describe "#remove" do
    it "hides every row of the stamp, however often it was moved" do
      with_test_db do |db|
        _, note, stamps = st_note(db)
        stamp = stamps.place(note.id, "drift", 1, 1)
        stamps.move(stamp.lineage, 5, 5)
        stamps.remove(stamp.lineage).should be_true
        stamps.live(note.stable_id).should be_empty
        stamps.rows(note.stable_id).size.should eq(2)
        # Removing again is a no-op, and an unknown stamp is false.
        stamps.remove(stamp.lineage).should be_false
        stamps.remove("nope").should be_false
        db.db.scalar("SELECT count(*) FROM stamp_removals").as(Int64).should eq(1)
      end
    end
  end

  describe "#live" do
    it "draws one row per lineage, the newest by at then stable_id" do
      with_test_db do |db|
        _, note, stamps = st_note(db)
        stamp = stamps.place(note.id, "drift", 1, 1, at: "2026-11-27T10:00:00.000Z")
        # A drain that kept two moves of one stamp made on two machines
        # leaves the lineage on two rows with the same clock.
        db.db.using_connection do |conn|
          {"aaa" => 10, "bbb" => 20}.each do |id, x|
            Burl::Stamps.insert(conn, Burl::Stamps::Stamp.new(id, stamp.lineage, note.stable_id,
              "drift", "once", x, 0, 2, nil, nil, "2026-11-27T11:00:00.000Z"))
          end
        end
        live = stamps.live(note.stable_id)
        live.size.should eq(1)
        {live.first.stable_id, live.first.x}.should eq({"bbb", 20})
      end
    end

    it "draws oldest first, and only the note's own" do
      with_test_db do |db|
        notes, note, stamps = st_note(db)
        other = notes.create(nil, "Beta", body: "x")
        a = stamps.place(note.id, "drift", 1, 1, at: "2026-11-27T10:00:00.000Z")
        b = stamps.place(note.id, "fire", 2, 2, at: "2026-11-27T09:00:00.000Z")
        stamps.place(other.id, "party", 3, 3)
        stamps.live(note.stable_id).map(&.stable_id).should eq([b.stable_id, a.stable_id])
      end
    end
  end

  # Plan 1857 PICTURE-REOPEN (Paul's answers on the "Earlier pictures"
  # review, items 1 to 3: B, A, newest first): the pictures the sticker
  # panel offers again when it reopens.
  describe "#pictures_used" do
    it "lists each picture any sticker in the file has used once, newest use first, removed stickers included" do
      with_test_db do |db|
        notes, note, stamps = st_note(db)
        other = notes.create(nil, "Beta", body: "x")
        a, b, c = "a" * 64, "b" * 64, "c" * 64
        stamps.place(note.id, "picture", 0, 0, image_hash: a, at: "2026-01-01T00:00:00.000Z")
        stamps.place(other.id, "picture", 0, 0, image_hash: b, at: "2026-01-02T00:00:00.000Z")
        removed = stamps.place(note.id, "picture", 8, 8, image_hash: c, at: "2026-01-03T00:00:00.000Z")
        stamps.remove(removed.lineage).should be_true
        # A shader sticker names no picture.
        stamps.place(note.id, "fire", 0, 0, at: "2026-01-05T00:00:00.000Z")
        stamps.pictures_used.should eq([c, b, a])
        # Used again later, on another note: its newest use moves it first.
        stamps.place(other.id, "picture", 16, 0, image_hash: a, at: "2026-01-04T00:00:00.000Z")
        stamps.pictures_used.should eq([a, c, b])
      end
    end

    it "counts a move as a use, since a move is a newer row of the same sticker" do
      with_test_db do |db|
        _, note, stamps = st_note(db)
        a, b = "a" * 64, "b" * 64
        first = stamps.place(note.id, "picture", 0, 0, image_hash: a, at: "2026-01-01T00:00:00.000Z")
        stamps.place(note.id, "picture", 0, 0, image_hash: b, at: "2026-01-02T00:00:00.000Z")
        stamps.move(first.lineage, 8, 8, at: "2026-01-03T00:00:00.000Z").should be_true
        stamps.pictures_used.should eq([a, b])
      end
    end

    it "is empty in a file with no picture stickers" do
      with_test_db do |db|
        _, note, stamps = st_note(db)
        stamps.pictures_used.should be_empty
        stamps.place(note.id, "fire", 0, 0)
        stamps.pictures_used.should be_empty
      end
    end
  end

  # Burl's own drain, not a simulation: a copy moves a stamp and removes
  # another, home takes the copy in, and home draws what the copy did.
  describe "across a drain" do
    it "carries a move, and every copy draws the same row" do
      with_test_db do |home|
        _, note, stamps = st_note(home)
        stamp = stamps.place(note.id, "drift", 8, 8, at: "2026-11-27T10:00:00.000Z")
        home.save
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          Burl::Stamps.new(copy.db).move(stamp.lineage, 64, 96, "2026-11-27T12:00:00.000Z").should be_true
          copy.save
          copy.close
          home.import_from!(copy_path)
          live = stamps.live(note.stable_id)
          live.size.should eq(1)
          {live.first.lineage, live.first.x, live.first.y}.should eq({stamp.lineage, 64, 96})
        end
      end
    end

    it "carries a removal, and the stamp is hidden at home" do
      with_test_db do |home|
        _, note, stamps = st_note(home)
        stamp = stamps.place(note.id, "drift", 8, 8)
        home.save
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          Burl::Stamps.new(copy.db).remove(stamp.lineage).should be_true
          copy.save
          copy.close
          home.import_from!(copy_path)
          stamps.live(note.stable_id).should be_empty
        end
      end
    end
  end
end
