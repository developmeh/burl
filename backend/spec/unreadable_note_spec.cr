require "./spec_helper"

# Plan 280 (lane-openbad). A note whose live object is in a note tag this
# build reads, but does not parse -- here an edge-less twin, whose body
# names a guidance object, two blocks and two children and has no edges.
# burl-ui used to read that object on every frame and die. Paul ruled
# (2026-10-31, "Open it; refuse the note", then frame A of REVIEW note
# 989): the notebook opens, the note's text draws from its rows, its
# guidance is not shown, and the footer names it. This file holds the
# backend half: which objects count as unreadable, and that guidance
# reads stay safe around one.

# "Parent" (with guidance, two lines, two children) and "Other". Yields
# Parent's id and the twin's hash once the twin, in `tag`, is live.
private def un_with_damaged(tag : String, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    parent = notes.create(nil, "Parent", "line one\nline two")
    notes.create(parent.id, "Child A", "a")
    notes.create(parent.id, "Child B", "b")
    Burl::Guidance.new(db.db).set(parent.id, ["be brief"])
    body = db.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                           "WHERE nh.note_id = ?", parent.id, as: String)
    twin = "#{tag.bytesize}:#{tag}," + body.byte_slice(body.index(',').not_nil! + 1)
    hash = Burl::Merkle.digest(Burl::Merkle.preimage(twin, [] of String))
    db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
      Burl::Merkle.bin(hash), twin.bytesize, twin
    db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(hash), parent.id
    yield db, parent.id, hash
  end
end

private def un_tag_past(edge : Int32) : String
  versions = Burl::Merkle.note_tags.map { |t| Burl::Merkle.split_tag(t).not_nil![1] }
  "burl-note-v#{edge > 0 ? versions.max + 1 : versions.min - 1}"
end

describe "a note object this build reads and cannot parse" do
  Burl::Merkle.note_tags.each do |tag|
    it "is unreadable in #{tag}, with the parse's reason, and draws no guidance" do
      un_with_damaged(tag) do |db, parent_id, hash|
        db.merkle.unreadable_note_reason(hash).not_nil!.should contain("edge(s)")
        Burl::Guidance.new(db.db).object_for(parent_id).should be_nil
        # The notes themselves still read, from their rows.
        Burl::Notes.new(db.db).find(parent_id).not_nil!.body.should eq("line one\nline two")
      end
    end
  end

  # **Fails closed.** The note carries guidance rows, so a cascade through
  # it must say it cannot read them rather than leave them out -- the rule
  # `Guidance#cascade` already keeps for rows with no object, which this
  # nil now reaches.
  it "blocks a cascade through it as unreadable rather than skipping it" do
    un_with_damaged(Burl::Merkle::NOTE_TAG) do |db, parent_id, _hash|
      child = Burl::Notes.new(db.db).children(parent_id).first
      result = Burl::Guidance.new(db.db).cascade(child.id)
      result.complete?.should be_false
      result.text.should be_nil
      blocked = result.blocked.not_nil!
      blocked.note_title.should eq("Parent")
      blocked.kind.should eq(Burl::Guidance::BlockedKind::Unreadable)
    end
  end

  it "is not reported for an honest note" do
    un_with_damaged(Burl::Merkle::NOTE_TAG) do |db, parent_id, _hash|
      child = Burl::Notes.new(db.db).children(parent_id).first
      db.merkle.unreadable_note_reason(db.merkle.hash_of(child.id).not_nil!).should be_nil
    end
  end

  # The tags `Guidance#object_for` already answers keep their answers, and
  # are not this case: both twins are edge-less, so a check that parsed
  # them would call them unreadable.
  it "leaves an older and a future note tag to their own answers" do
    {un_tag_past(-1), un_tag_past(1)}.each do |tag|
      un_with_damaged(tag) do |db, parent_id, hash|
        db.merkle.unreadable_note_reason(hash).should be_nil
        Burl::Guidance.new(db.db).object_for(parent_id).should be_nil
      end
    end
  end

  # A block in a note's slot is the wrong KIND of object, not a damaged
  # note, and `guidance_spec.cr` keeps it raising on ADR-0016 rule 4.
  it "does not call a block in a note's slot an unreadable note" do
    un_with_damaged(Burl::Merkle::BLOCK_TAG) do |db, _parent_id, hash|
      db.merkle.unreadable_note_reason(hash).should be_nil
    end
  end

  # The open no longer refuses (the first build of this lane did): the
  # notebook opens as any other, as burl-ui opens it.
  it "opens the notebook" do
    un_with_damaged(Burl::Merkle::NOTE_TAG) do |db, parent_id, _hash|
      db.save
      path = db.path
      opened = Burl::Database.open_or_hold(path)
      begin
        Burl::Notes.new(opened.db).find(parent_id).not_nil!.title.should eq("Parent")
      ensure
        opened.close
      end
    end
  end
end

# The stderr half of frame A: the parse's reason, once per object, since
# the frame asks every frame.
describe "Guidance.warn_unreadable_once" do
  it "says the reason once per object, and again for another object" do
    first = "e1" * 32
    second = "e2" * 32
    io = IO::Memory.new
    Burl::Guidance.warn_unreadable_once(first, "block count 2 is not between 0 and the 0 edge(s) there are", io).should be_true
    Burl::Guidance.warn_unreadable_once(first, "block count 2 is not between 0 and the 0 edge(s) there are", io).should be_false
    Burl::Guidance.warn_unreadable_once(second, "other reason", io).should be_true
    io.to_s.lines.should eq([
      "burl: note object e1e1e1e1e1e1... cannot be read, so its guidance is not shown: block count 2 is not between 0 and the 0 edge(s) there are",
      "burl: note object e2e2e2e2e2e2... cannot be read, so its guidance is not shown: other reason",
    ])
  end
end
