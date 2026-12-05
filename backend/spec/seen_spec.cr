require "./spec_helper"

# ADR-0053: "what changed since you looked", the half with nothing drawn.
private def seen_fixture(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield db, notes, Burl::Seen.new(db.db, notes, "device-a")
  end
end

# Turned on as the app turns it on, for device-a. It was the bare setting,
# which since Q11 is a switch-on this device has not adopted, and marks
# nothing until it is (burl-ff's N1).
private def switch_on(db) : Nil
  Burl::Seen.new(db.db, Burl::Notes.new(db.db), "device-a").enable!
end

private def lines_of(notes : Burl::Notes, id : Int64) : Array({String?, String})
  notes.blocks.of(id).map { |block| {block.stable_id.as(String?), block.text} }
end

private def kinds(changes : Array(Burl::Seen::Change)?) : Array({Burl::Seen::Kind, String})?
  changes.try &.map { |change| {change.kind, change.text} }
end

# The rows that are notes' looks: every row but the catch-up mark
# (REVIEW 1135 item 4), which a switch-on puts down beside them.
private def look_rows(db, where = "1") : Int64
  db.db.query_one("SELECT count(*) FROM note_seen WHERE note_stable_id != ? AND #{where}",
    Burl::Seen::CATCH_UP_MARK, as: Int64)
end

describe Burl::Seen do
  it "records nothing and answers nothing while the file's switch is off, which is the default" do
    seen_fixture do |db, notes, seen|
      note = notes.create(nil, "Doc", body: "alpha\nbeta")
      seen.enabled?.should be_false
      seen.mark!(note.id).should be_false
      db.db.query_one("SELECT count(*) FROM note_seen", as: Int64).should eq 0
      notes.set_body(note.id, "alpha\nBETA")
      seen.changes(note.id).should be_nil
      seen.unseen?(note.id).should be_false
    end
  end

  # Q6 (b) records every note at switch-on. On a device that has not
  # caught up with REVIEW 1135 item 4 -- rows an older build wrote -- a
  # note made afterwards has no row, and nothing is marked. Once caught
  # up, the same note is new, every line added (seen_new_notes_spec.cr).
  it "marks nothing on a note with no row, on a device that has not caught up with item 4" do
    seen_fixture do |db, notes, seen|
      seen.enable!
      db.db.exec("DELETE FROM note_seen WHERE note_stable_id = ?", Burl::Seen::CATCH_UP_MARK)
      note = notes.create(nil, "Doc", body: "alpha\nbeta")
      notes.set_body(note.id, "alpha\nBETA")
      seen.changes(note.id).should be_nil
      seen.unseen?(note.id).should be_false
    end
  end

  it "answers no changes for a note as you left it, and records one row per note per device" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "alpha\nbeta")
      seen.mark!(note.id).should be_true
      seen.mark!(note.id).should be_true
      seen.changes(note.id).should eq [] of Burl::Seen::Change
      look_rows(db).should eq 1
    end
  end

  it "reports added, changed and removed lines in the note's order, each removal after the line it now follows" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "# List\none\ntwo\nthree\nfour")
      seen.mark!(note.id)
      ids = notes.blocks.of(note.id).map(&.stable_id)

      # An agent's edit, by line identity: "one" rewritten, a line added
      # before "two", "three" gone, and "four" untouched. (A line added in
      # the very slot of a removed one reads as that line changed: the
      # example after this one.)
      notes.set_body_lines(note.id, [
        {ids[0].as(String?), "# List"}, {ids[1].as(String?), "ONE"}, {nil.as(String?), "added"},
        {ids[2].as(String?), "two"}, {ids[4].as(String?), "four"},
      ])

      changes = seen.changes(note.id).not_nil!
      kinds(changes).should eq [
        {Burl::Seen::Kind::Changed, "ONE"},
        {Burl::Seen::Kind::Added, "added"},
        {Burl::Seen::Kind::Removed, "three"},
      ]
      removed = changes.find! { |change| change.kind.removed? }
      removed.after.should eq ids[2] # after "two", where "three" was
      # A changed line carries what it said when you looked (F4b draws it
      # struck over the new one); nothing else does.
      changes.map(&.before).should eq ["one", nil, nil]
      seen.unseen?(note.id).should be_true

      # Leaving the note again re-baselines it.
      seen.mark!(note.id)
      seen.changes(note.id).should eq [] of Burl::Seen::Change
    end
  end

  it "files a removal at the top with no line before it" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "first\nsecond")
      seen.mark!(note.id)
      ids = notes.blocks.of(note.id).map(&.stable_id)
      notes.set_body_lines(note.id, [{ids[1].as(String?), "second"}])
      changes = seen.changes(note.id).not_nil!
      kinds(changes).should eq [{Burl::Seen::Kind::Removed, "first"}]
      changes.first.after.should be_nil
    end
  end

  # `Notes#set_body` gives an edited line a new id in the same slot. One
  # edited line is one changed line, not one removed and one added.
  it "reports a line a whole-body writer re-minted as changed, not as removed and added" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "alpha\nbeta\ngamma")
      seen.mark!(note.id)
      before = notes.blocks.of(note.id).map(&.stable_id)
      notes.set_body(note.id, "alpha\nBETA\ngamma")
      after = notes.blocks.of(note.id).map(&.stable_id)
      after[1].should_not eq before[1] # the premise: it really was re-minted

      kinds(seen.changes(note.id)).should eq [{Burl::Seen::Kind::Changed, "BETA"}]
      seen.changes(note.id).not_nil!.first.before.should eq "beta" # through the successor, not the new id
    end
  end

  it "does not count a rename as a change: the diff is by line" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "alpha")
      seen.mark!(note.id)
      old_hash = seen.seen_hash(note.stable_id)
      notes.rename(note.id, "Renamed")
      notes.find_with_hash(note.id).not_nil![1].should_not eq old_hash # the premise: the hash moved
      seen.changes(note.id).should eq [] of Burl::Seen::Change
      seen.unseen?(note.id).should be_false
    end
  end

  it "draws no marks when the version last looked at is gone from the object store (ADR-0053 §7)" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "alpha")
      notes.set_body(note.id, "alpha\nbeta")
      # A row naming a version no object holds, as a compaction leaves it.
      db.db.exec("INSERT INTO note_seen (note_stable_id, device, seen_hash) VALUES (?, ?, ?)",
        note.stable_id, "device-a", Burl::Merkle.bin("ab" * 32))
      seen.changes(note.id).should be_nil
      seen.mark!(note.id).should be_true
      seen.changes(note.id).should eq [] of Burl::Seen::Change
    end
  end

  it "keeps each device's rows to itself: another machine's look is not this one's" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "alpha")
      Burl::Seen.new(db.db, notes, "device-b").mark!(note.id)
      # Still new here: device-b's look is not device-a's (item 4).
      kinds(seen.changes(note.id)).should eq [{Burl::Seen::Kind::Added, "alpha"}]
      seen.mark!(note.id)
      notes.set_body_lines(note.id, lines_of(notes, note.id) + [{nil.as(String?), "beta"}])
      kinds(seen.changes(note.id)).should eq [{Burl::Seen::Kind::Added, "beta"}]
      look_rows(db).should eq 2
    end
  end
end

describe "Burl::Seen#enable! (Q6 (b))" do
  it "records every note as seen, now, on this machine, so a change after switch-on shows without a look first" do
    seen_fixture do |db, notes, seen|
      first = notes.create(nil, "First", body: "alpha")
      second = notes.create(nil, "Second", body: "beta")
      seen.enable!
      seen.enabled?.should be_true
      look_rows(db, "device = 'device-a'").should eq notes.all.size
      notes.set_body_lines(first.id, lines_of(notes, first.id) + [{nil.as(String?), "gamma"}])
      kinds(seen.changes(first.id)).should eq [{Burl::Seen::Kind::Added, "gamma"}]
      seen.changes(second.id).should eq [] of Burl::Seen::Change
      # Another machine's baseline is its own: adopting the switch records
      # every note as seen from there, now, gamma included, rather than
      # inheriting this machine's look from before it.
      device_b = Burl::Seen.new(db.db, notes, "device-b")
      device_b.adopt!.should be_true
      device_b.changes(first.id).should eq [] of Burl::Seen::Change
    end
  end

  it "re-records from now when switched off and on again, and records nothing while off" do
    seen_fixture do |db, notes, seen|
      note = notes.create(nil, "Doc", body: "alpha")
      seen.enable!
      seen.disable!
      notes.set_body_lines(note.id, lines_of(notes, note.id) + [{nil.as(String?), "beta"}])
      seen.mark!(note.id).should be_false
      seen.changes(note.id).should be_nil
      seen.enable!
      seen.changes(note.id).should eq [] of Burl::Seen::Change
    end
  end

  # burl-ff's F1, burl-fb's ruling: the setting and the snapshot are one
  # write. A snapshot that fails -- a trigger here, standing in for a crash
  # between the two -- leaves the switch off and the old row as it was.
  # Split, the switch stayed on, and the row from the earlier on-period
  # marked "BETA" against a look nobody took since.
  it "leaves the switch off and the old row as it was when the snapshot fails" do
    seen_fixture do |db, notes, seen|
      note = notes.create(nil, "Doc", body: "alpha\nbeta")
      seen.enable!
      seen.mark!(note.id).should be_true
      seen.disable!
      row = "SELECT hex(seen_hash) FROM note_seen WHERE device = 'device-a' AND note_stable_id = '#{note.stable_id}'"
      before = db.db.query_one(row, as: String)
      notes.set_body(note.id, "alpha\nBETA")
      # TEMP: a trigger in the file is a schema change the write guard refuses.
      db.db.exec "CREATE TEMP TRIGGER snapshot_fails BEFORE INSERT ON note_seen BEGIN SELECT RAISE(ABORT, 'snapshot failed'); END"
      expect_raises(Exception, "snapshot failed") { seen.enable! }
      db.db.exec "DROP TRIGGER temp.snapshot_fails"
      seen.enabled?.should be_false
      seen.changes(note.id).should be_nil
      db.db.query_one(row, as: String).should eq before
    end
  end
end

# A switch that arrives on (Paul's Q11 (b)): a drain, an import or a
# checkout writes `changes_enable`'s row as another copy wrote it. This
# machine had it on before, looked at "beta", turned it off, and "beta"
# became "BETA" while nothing was recorded. burl-ff's F1 measured the old
# rows then marking "BETA" against that earlier look.
private def switch_arrives(db, updated_at : String) : Nil
  db.db.exec(<<-SQL, updated_at, Burl::Seen::KEY)
    UPDATE file_settings SET value = 'true', device = 'device-b', updated_at = ? WHERE key = ?
    SQL
end

private def looked_then_off(notes, seen) : Burl::Note
  note = notes.create(nil, "Doc", body: "alpha\nbeta")
  seen.enable!
  seen.mark!(note.id).should be_true
  seen.disable!
  notes.set_body(note.id, "alpha\nBETA")
  note
end

describe "Burl::Seen#adopt! (Q11 (b))" do
  it "records every note as seen when the switch arrives on, then marks a change after it" do
    seen_fixture do |db, notes, seen|
      note = looked_then_off(notes, seen)
      switch_arrives(db, "2099-01-01T00:00:00.000Z")
      seen.adopt!.should be_true
      seen.changes(note.id).should eq [] of Burl::Seen::Change
      seen.unseen_ids.should be_empty
      notes.set_body(note.id, "alpha\nBETA\ngamma")
      kinds(seen.changes(note.id)).should eq [{Burl::Seen::Kind::Added, "gamma"}]
    end
  end

  # burl-fb: equality, not order. An arriving row written by a machine
  # whose clock is behind -- older than every row this one has -- is still
  # another switch-on.
  it "adopts an arriving switch whose timestamp is older than this machine's rows" do
    seen_fixture do |db, notes, seen|
      note = looked_then_off(notes, seen)
      switch_arrives(db, "2000-01-01T00:00:00.000Z")
      seen.adopt!.should be_true
      seen.changes(note.id).should eq [] of Burl::Seen::Change
      seen.unseen_ids.should be_empty
    end
  end

  # burl-ff's N1, burl-fb's ruling: an `adopt!` refused -- the file held
  # elsewhere, newer, or busy; a trigger here -- leaves rows from the
  # earlier look, and reading them is F1's wrong marks again. So nothing
  # is marked until a later refresh adopts.
  it "marks nothing while an arriving switch cannot be adopted, and adopts on a later refresh" do
    seen_fixture do |db, notes, seen|
      note = looked_then_off(notes, seen)
      switch_arrives(db, "2099-01-01T00:00:00.000Z")
      # TEMP: a trigger in the file is a schema change the write guard refuses.
      db.db.exec "CREATE TEMP TRIGGER adopt_fails BEFORE INSERT ON note_seen_baseline BEGIN SELECT RAISE(ABORT, 'adopt refused'); END"
      expect_raises(Exception, "adopt refused") { seen.adopt! }
      seen.changes(note.id).should be_nil
      seen.unseen_ids.should be_empty
      db.db.exec "DROP TRIGGER temp.adopt_fails"
      seen.adopt!.should be_true
      seen.changes(note.id).should eq [] of Burl::Seen::Change
    end
  end

  # The other way to get it wrong: adopting on every refresh would record
  # every note as seen each time, and nothing would ever be marked.
  it "adopts a switch once: the next refresh keeps what changed since" do
    seen_fixture do |db, notes, seen|
      note = notes.create(nil, "Doc", body: "alpha")
      seen.enable!
      seen.adopt!.should be_false
      notes.set_body(note.id, "alpha\nbeta")
      seen.adopt!.should be_false
      kinds(seen.changes(note.id)).should eq [{Burl::Seen::Kind::Added, "beta"}]
    end
  end
end

# The one reading the diff cannot tell apart: a line removed and another
# added in the very same position is indistinguishable, in what is stored,
# from a whole-body writer re-minting an edited line, and is read as that
# line changed -- `Blocks#merge_buffer`'s successor rule, kept on purpose
# so the diff and the merge agree on what "the same line" means.
describe "Burl::Seen.diff, a removal and an addition in the same slot" do
  it "reads them as one line changed" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "one\ntwo\nthree")
      seen.mark!(note.id)
      ids = notes.blocks.of(note.id).map(&.stable_id)
      notes.set_body_lines(note.id, [{ids[0].as(String?), "one"}, {nil.as(String?), "new"}, {ids[2].as(String?), "three"}])
      kinds(seen.changes(note.id)).should eq [{Burl::Seen::Kind::Changed, "new"}]
    end
  end
end

# burl-ff's finding on cff7927d, and burl-fb's ruling: a whole-body writer
# re-mints ids, so lines are matched by text where their ids cannot be
# (`Seen.diff`). Each example asserts its premise -- the lines in question
# really were re-minted -- since without it the identity path answers and
# the example tests nothing. Not every id: `set_body` kept an unchanged
# first line's (measured: the premise "no id survives" failed on the two
# examples below the first), so those two assert it of the lines after it.
describe "Burl::Seen.diff after a whole-body write, which re-mints ids" do
  it "reads one line inserted at the top as one line added, not every line below it changed" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "a\nb\nc\nd")
      seen.mark!(note.id)
      before = notes.blocks.of(note.id).map(&.stable_id)
      notes.set_body(note.id, "x\na\nb\nc\nd")
      (notes.blocks.of(note.id).map(&.stable_id) & before).should be_empty # the premise

      kinds(seen.changes(note.id)).should eq [{Burl::Seen::Kind::Added, "x"}]
    end
  end

  it "reads an insertion and a later edit as one added and one changed" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "a\nb\nc")
      seen.mark!(note.id)
      before = notes.blocks.of(note.id).map(&.stable_id)
      notes.set_body(note.id, "a\nnew\nb\nC")
      (notes.blocks.of(note.id).map(&.stable_id) & before[1..]).should be_empty

      kinds(seen.changes(note.id)).should eq [{Burl::Seen::Kind::Added, "new"}, {Burl::Seen::Kind::Changed, "C"}]
      # The changes view puts a changed line's old text back: here from the
      # slot it was paired by, not from an id.
      seen.changes(note.id).not_nil!.map(&.before).should eq [nil, "c"]
    end
  end

  it "reads a line taken out of the middle as one removal, after the line it now follows" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "a\nb\nc")
      seen.mark!(note.id)
      before = notes.blocks.of(note.id).map(&.stable_id)
      notes.set_body(note.id, "a\nc")
      now = notes.blocks.of(note.id)
      (now.map(&.stable_id) & before[1..]).should be_empty

      changes = seen.changes(note.id).not_nil!
      kinds(changes).should eq [{Burl::Seen::Kind::Removed, "b"}]
      changes.first.after.should eq now[0].stable_id
    end
  end

  # burl-ff's case against the old 250,000-cell cap: 600 lines rewritten
  # whole with one line added at each end, so the common ends cannot
  # shrink the gap. Capped, it read as 602 changes; Myers has no cap.
  it "reads a line added at each end of a long note as two lines added" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      lines = (0...600).map { |i| "line #{i}" }
      note = notes.create(nil, "Doc", body: lines.join("\n"))
      seen.mark!(note.id)
      before = notes.blocks.of(note.id).map(&.stable_id)
      notes.set_body(note.id, (["top"] + lines + ["bottom"]).join("\n"))
      (notes.blocks.of(note.id).map(&.stable_id)[1..] & before[1..]).size.should be < 600 # the premise: re-minted

      kinds(seen.changes(note.id)).should eq [{Burl::Seen::Kind::Added, "top"}, {Burl::Seen::Kind::Added, "bottom"}]
    end
  end
end

# burl-ff: the §7 example above plants a hash no version ever had, so the
# path where a real looked-at version is compacted away went unexercised.
describe "Burl::Seen#changes when compaction frees the version last looked at (ADR-0053 §7)" do
  it "draws no marks, and the next look re-baselines" do
    seen_fixture do |db, notes, seen|
      switch_on(db)
      note = notes.create(nil, "Doc", body: "alpha")
      seen.mark!(note.id)
      looked = Burl::Merkle.bin(seen.seen_hash(note.stable_id).not_nil!)
      notes.set_body(note.id, "alpha\nbeta")
      held = -> { db.db.scalar("SELECT COUNT(*) FROM objects WHERE hash = ?", looked).as(Int64) }
      held.call.should eq 1                   # the premise: the version is an object...
      seen.changes(note.id).should_not be_nil # ...and answers before the compaction

      release_note_log!(db)
      db.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0)
      held.call.should eq 0 # the premise: it really was freed
      seen.changes(note.id).should be_nil
      seen.unseen?(note.id).should be_false

      seen.mark!(note.id).should be_true
      seen.changes(note.id).should eq [] of Burl::Seen::Change
    end
  end
end

# The tree's bold set (F1 option b). Four notes, one per way a note can
# stand, so a filter that keyed on the hash alone, or that forgot the
# device, or answered while off, each puts the wrong id in or leaves the
# right one out. "Late", created after switch-on, is new, every line
# added (REVIEW 1135 item 4).
describe "Burl::Seen#unseen_ids" do
  it "names only notes with a changed line since this machine looked, and new notes: not a rename" do
    seen_fixture do |db, notes, seen|
      edited = notes.create(nil, "Edited", body: "alpha")
      renamed = notes.create(nil, "Renamed", body: "beta")
      notes.create(nil, "Untouched", body: "gamma")
      seen.unseen_ids.should eq [] of Int64 # off: nothing, before a row exists
      seen.enable!
      late = notes.create(nil, "Late", body: "delta")
      notes.set_body_lines(edited.id, lines_of(notes, edited.id) + [{nil.as(String?), "more"}])
      notes.rename(renamed.id, "Renamed again")
      notes.set_body_lines(late.id, lines_of(notes, late.id) + [{nil.as(String?), "more"}])
      seen.unseen_ids.should eq [edited.id, late.id]
      # Another machine, once it has adopted the switch (its first refresh,
      # Q11 (b)), sees none of this machine's looks: its own rows are all
      # from now. Unadopted, the N1 guard would answer [] before the join
      # was asked anything (burl-ff, measured).
      device_b = Burl::Seen.new(db.db, notes, "device-b")
      device_b.adopt!.should be_true
      device_b.unseen_ids.should eq [] of Int64
      seen.disable!
      seen.unseen_ids.should eq [] of Int64
    end
  end
end

# burl-ff measured the uncached diff at ~1.6 ms a changed note, paid on
# every refresh; burl-fb ruled the cache (`Seen::Memo`).
describe "Burl::Seen::Memo" do
  it "keeps a diff by its two versions, re-diffs a note whose hash moved, and holds only what the last refresh asked for" do
    seen_fixture do |db, notes, _|
      switch_on(db)
      memo = Burl::Seen::Memo.new
      seen = Burl::Seen.new(db.db, notes, "device-a", memo: memo)
      note = notes.create(nil, "Doc", body: "alpha")
      seen.mark!(note.id)
      notes.set_body_lines(note.id, lines_of(notes, note.id) + [{nil.as(String?), "beta"}])

      kinds(seen.changes(note.id)).should eq [{Burl::Seen::Kind::Added, "beta"}]
      seen.unseen_ids.should eq [note.id]
      memo.size.should eq 1 # the open note and the tree asked the same versions
      memo.sweep!

      notes.set_body_lines(note.id, lines_of(notes, note.id) + [{nil.as(String?), "gamma"}])
      kinds(seen.changes(note.id)).should eq [{Burl::Seen::Kind::Added, "beta"}, {Burl::Seen::Kind::Added, "gamma"}]
      memo.size.should eq 2 # a new current hash is a new entry, diffed afresh
      memo.sweep!
      memo.size.should eq 1 # and the version the autosave moved past is dropped
    end
  end

  # Also the witness that the memo is consulted at all: with the version
  # freed, only a kept entry can still answer.
  it "answers a kept diff after its looked-at version is freed, until cleared, which is why the app clears it after a compaction" do
    seen_fixture do |db, notes, _|
      switch_on(db)
      memo = Burl::Seen::Memo.new
      seen = Burl::Seen.new(db.db, notes, "device-a", memo: memo)
      note = notes.create(nil, "Doc", body: "alpha")
      seen.mark!(note.id)
      looked = Burl::Merkle.bin(seen.seen_hash(note.stable_id).not_nil!)
      notes.set_body(note.id, "alpha\nbeta")
      seen.changes(note.id).should_not be_nil

      # The looked-at version is held by the checkpoint its edit wrote.
      # The dense cutoff used to be strict, so in the compaction's own
      # millisecond that checkpoint was kept, and the prune counts back
      # from 1 ms past the newest one. The cutoff is inclusive now (Paul,
      # #381, plan 281), and the pin stays as a control. Still open: a
      # create and compact either side of midnight UTC keep both
      # checkpoints, each its own day's newest.
      #
      # The checkpoints are also given a millisecond each, in the order
      # they were written. Written in one millisecond, they tie, and the
      # dense pass keeps the day's newest by `created_at DESC, name DESC`,
      # where the name is a random UUID: it could keep the looked-at
      # version's checkpoint, and the premise below would fail (13 of 40
      # with the tie forced, burl-support). The product fix, an explicit
      # sequence to break the tie, is on plan 281's backlog.
      spread_checkpoint_times(db)
      after = db.db.scalar(<<-SQL).as(String)
        SELECT strftime('%Y-%m-%dT%H:%M:%fZ', MAX(created_at), '+0.001 seconds')
        FROM merkle_roots WHERE kind = 'checkpoint'
        SQL
      release_note_log!(db)
      db.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0, checkpoint_now: after)
      db.db.scalar("SELECT COUNT(*) FROM objects WHERE hash = ?", looked).should eq 0 # the premise
      seen.changes(note.id).should_not be_nil
      memo.clear!
      seen.changes(note.id).should be_nil
    end
  end
end

# `Seen.text_matches` is Myers' diff transcribed; this holds it to what it
# must be, on random inputs over a small alphabet (so lines repeat): pairs
# increasing in both, equal texts, and as many as a brute-force LCS finds.
private def lcs_length(a : Array(String), b : Array(String)) : Int32
  table = Array.new(a.size + 1) { Array.new(b.size + 1, 0) }
  (a.size - 1).downto(0) do |i|
    (b.size - 1).downto(0) do |j|
      table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : {table[i + 1][j], table[i][j + 1]}.max
    end
  end
  table[0][0]
end

describe "Burl::Seen.text_matches (Myers)" do
  it "finds a longest common subsequence on 2,000 random pairs of line lists" do
    random = Random.new(409)
    2000.times do
      a = Array.new(random.rand(0..14)) { %w(a b c d)[random.rand(4)] }
      b = Array.new(random.rand(0..14)) { %w(a b c d)[random.rand(4)] }
      pairs = Burl::Seen.text_matches(a, b)
      pairs.each { |(i, j)| a[i].should eq(b[j]) }
      pairs.each_cons_pair { |p, q| (p[0] < q[0] && p[1] < q[1]).should be_true }
      pairs.size.should eq(lcs_length(a, b))
    end
  end
end

# What the window compares, bump to bump, to skip a seen refresh that would
# find nothing new (plan 285's backlog, lane-reparse2).
describe "Burl::Seen#clock" do
  it "moves when this device records a look at a new version, and when the switch is turned off" do
    seen_fixture do |db, notes, seen|
      note = notes.create(nil, "Doc", body: "alpha")
      switch_on(db)
      before = seen.clock
      notes.set_body(note.id, "alpha\nbeta")
      seen.clock.should eq(before)
      seen.mark!(note.id).should be_true
      seen.clock.should_not eq(before)
      off = seen.clock
      seen.disable!
      seen.clock.should_not eq(off)
    end
  end

  # The case `seen_at` cannot see: a look stamped no later than the latest
  # one, as a second mark in the same millisecond is, or any mark after the
  # wall clock stepped back (burl-support, C1).
  it "moves for a look stamped earlier than the latest one" do
    seen_fixture do |db, notes, seen|
      early = notes.create(nil, "Early", body: "alpha")
      late = notes.create(nil, "Late", body: "alpha")
      switch_on(db)
      notes.set_body(early.id, "alpha\nbeta")
      notes.set_body(late.id, "alpha\nbeta")
      seen.mark!(late.id).should be_true
      seen.unseen?(early.id).should be_true
      before = seen.clock
      db.db.exec(<<-SQL, early.stable_id)
        UPDATE note_seen
           SET seen_hash = (SELECT h.hash FROM note_hashes h JOIN notes n ON n.id = h.note_id
                             WHERE n.stable_id = note_seen.note_stable_id),
               seen_at = '2000-01-01T00:00:00.000Z'
         WHERE note_stable_id = ? AND device = 'device-a'
        SQL
      seen.unseen?(early.id).should be_false
      seen.clock.should_not eq(before)
    end
  end

  it "stays put for another device's look and for a note write" do
    seen_fixture do |db, notes, seen|
      note = notes.create(nil, "Doc", body: "alpha")
      switch_on(db)
      before = seen.clock
      Burl::Seen.new(db.db, notes, "device-b").mark!(note.id).should be_true
      notes.set_body(note.id, "alpha\nbeta")
      seen.clock.should eq(before)
    end
  end
end
