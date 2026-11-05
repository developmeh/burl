require "./spec_helper"

# Plan 369 slice 2, REVIEW 1135 item 4 (Paul, 2026-11-05): a note created
# since you last looked is an update, with every line counted as added --
# in the bell, the popup, the tree's bold title and the changes view
# alike. On first run each device marks the notes it has no baseline for
# as seen, once, as switch-on does, so the list does not open with every
# note an agent wrote before this build (436 on burl.burl). ADR-0053 §5,
# amended.
#
# "Once" is a sentinel row in `note_seen` under the device
# (`Seen::CATCH_UP_MARK`), not a schema step (burl-coordinator,
# 2026-11-05): a step would refuse every running holder of the file.

private def snn_fixture(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield db, notes, Burl::Seen.new(db.db, notes, "device-a")
  end
end

private def snn_kinds(changes : Array(Burl::Seen::Change)?) : Array({Burl::Seen::Kind, String})?
  changes.try &.map { |change| {change.kind, change.text} }
end

private def snn_rows(db, device = "device-a") : Hash(String, String)
  rows = {} of String => String
  db.db.query_each("SELECT note_stable_id, hex(seen_hash) FROM note_seen WHERE device = ?", device) do |rs|
    rows[rs.read(String)] = rs.read(String)
  end
  rows
end

# A device whose rows were written before this build: a switch-on
# snapshot with no catch-up mark, which is what an older build's
# `enable!` or `adopt!` leaves.
private def snn_before_this_build(db) : Nil
  db.db.exec("DELETE FROM note_seen WHERE note_stable_id = ? AND device = ?",
    Burl::Seen::CATCH_UP_MARK, "device-a")
end

describe "Burl::Seen, a note created since you looked (REVIEW 1135 item 4)" do
  it "counts a note created after switch-on as changed, every line added, in its order" do
    snn_fixture do |db, notes, seen|
      seen.enable!
      note = notes.create(nil, "New", body: "# Heading\none\ntwo")
      snn_kinds(seen.changes(note.id)).should eq [
        {Burl::Seen::Kind::Added, "# Heading"},
        {Burl::Seen::Kind::Added, "one"},
        {Burl::Seen::Kind::Added, "two"},
      ]
      seen.unseen?(note.id).should be_true
      seen.unseen_ids.should eq [note.id]
    end
  end

  # The absence control for the example above: the same note, looked at,
  # is as you left it.
  it "stops counting the new note once it is left" do
    snn_fixture do |db, notes, seen|
      seen.enable!
      note = notes.create(nil, "New", body: "one")
      seen.mark!(note.id).should be_true
      seen.changes(note.id).should eq [] of Burl::Seen::Change
      seen.unseen_ids.should be_empty
    end
  end

  it "does not count an empty new note: it has no line to call added" do
    snn_fixture do |db, notes, seen|
      seen.enable!
      note = notes.create(nil, "Empty", body: "")
      seen.unseen?(note.id).should be_false
      seen.unseen_ids.should be_empty
    end
  end

  it "answers nothing for a new note while the switch is off" do
    snn_fixture do |db, notes, seen|
      seen.enable!
      seen.disable!
      note = notes.create(nil, "New", body: "one")
      seen.changes(note.id).should be_nil
      seen.unseen_ids.should be_empty
    end
  end
end

describe "Burl::Seen#catch_up!, once per device (REVIEW 1135 item 4)" do
  # Before the catch-up, a device keeps ADR-0053 §5's old rule -- a note
  # with no row has no baseline -- so the first refresh after this build
  # does not show every note an agent wrote before it.
  it "marks nothing on a no-row note until this device has caught up, then marks those notes seen" do
    snn_fixture do |db, notes, seen|
      seen.enable!
      before = notes.create(nil, "Before the build", body: "one")
      snn_before_this_build(db)

      seen.changes(before.id).should be_nil
      seen.unseen_ids.should be_empty

      seen.catch_up!.should be_true
      seen.changes(before.id).should eq [] of Burl::Seen::Change
      seen.unseen_ids.should be_empty

      after = notes.create(nil, "After the build", body: "two")
      snn_kinds(seen.changes(after.id)).should eq [{Burl::Seen::Kind::Added, "two"}]
      seen.unseen_ids.should eq [after.id]
    end
  end

  it "runs once: a second catch-up does not mark a newer note seen" do
    snn_fixture do |db, notes, seen|
      seen.enable!
      snn_before_this_build(db)
      seen.catch_up!.should be_true
      note = notes.create(nil, "New", body: "one")
      seen.catch_up!.should be_false
      seen.unseen_ids.should eq [note.id]
    end
  end

  it "is already done on a device whose switch-on ran in this build" do
    snn_fixture do |db, notes, seen|
      seen.enable!
      seen.catch_up!.should be_false
    end
  end

  # burl-coordinator's condition on the sentinel: an older build's
  # snapshot drops it, and the catch-up that then re-runs may only add
  # rows for notes with none. It must never move a row, so a change
  # recorded since stays marked.
  it "never moves an existing row: a re-run after an older build dropped the mark keeps every change" do
    snn_fixture do |db, notes, seen|
      changed = notes.create(nil, "Changed", body: "alpha\nbeta")
      seen.enable!
      snn_before_this_build(db)
      notes.set_body(changed.id, "alpha\nBETA")
      fresh = notes.create(nil, "Fresh", body: "one")
      rows = snn_rows(db)
      seen.unseen_ids.should eq [changed.id] # the fixture fired: a change, and the old rule for Fresh

      seen.catch_up!.should be_true

      snn_rows(db).select { |sid, _| rows.has_key?(sid) }.should eq rows
      snn_kinds(seen.changes(changed.id)).should eq [{Burl::Seen::Kind::Changed, "BETA"}]
      seen.unseen_ids.should eq [changed.id]
      seen.changes(fresh.id).should eq [] of Burl::Seen::Change
    end
  end

  it "keeps each device's catch-up to itself" do
    snn_fixture do |db, notes, seen|
      seen.enable!
      other = Burl::Seen.new(db.db, notes, "device-b")
      other.adopt!.should be_true
      note = notes.create(nil, "New", body: "one")
      other.mark!(note.id)
      db.db.exec("DELETE FROM note_seen WHERE note_stable_id = ? AND device = ?",
        Burl::Seen::CATCH_UP_MARK, "device-b")

      other.catch_up!.should be_true
      seen.unseen_ids.should eq [note.id] # device-a's look is its own
    end
  end

  it "does nothing while the switch is off or not yet adopted here" do
    snn_fixture do |db, notes, seen|
      seen.catch_up!.should be_false
      db.db.query_one("SELECT count(*) FROM note_seen", as: Int64).should eq 0

      Burl::Seen.new(db.db, notes, "device-b").enable!
      seen.catch_up!.should be_false
      snn_rows(db).should be_empty
    end
  end

  # The mark is a row in a table of notes, so it must never read as one.
  it "names its mark so no note can have it, and the mark never reaches the tree" do
    snn_fixture do |db, notes, seen|
      seen.enable!
      snn_rows(db).has_key?(Burl::Seen::CATCH_UP_MARK).should be_true
      note = notes.create(nil, "Doc", body: "one")
      note.stable_id.matches?(/\A[0-9a-f]{32}\z/).should be_true
      Burl::Seen::CATCH_UP_MARK.matches?(/\A[0-9a-f]{32}\z/).should be_false
      seen.seen_hash(Burl::Seen::CATCH_UP_MARK).should be_nil
      seen.unseen_ids.should eq [note.id]
    end
  end
end
