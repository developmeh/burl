require "./spec_helper"
require "../src/burl/mcp"

# Plan 430, slice 3's undo, written ahead of it: every verb's `#run`
# returns a `Done`, and its `#undo` puts back exactly what the run
# changed, or refuses when a note the run wrote changed since
# (burl-coordinator, 2026-11-18; signature agreed with burl-recipekind).
#
# Predicted before the first run: for every verb but note.archive, run
# then undo leaves the Merkle root and every note's title, body, parent,
# archived flag and attachment names exactly as before.
# note.archive too.
# Every undo after a later edit to a note it wrote is refused and
# changes nothing.

private alias VuRow = {String, String, Int64?, Bool, Array(String)}

private def vu_state(db : Burl::Database, notes : Burl::Notes) : {String, Hash(Int64, VuRow)}
  attachments = notes.attachments
  rows = notes.all.to_h do |n|
    {n.id, {n.title, n.body, n.parent_id, n.archived?, attachments.list(n.id).map(&.filename).sort!}}
  end
  {db.merkle.root_hash, rows}
end

private def vu_args(json : String) : Burl::Verbs::Args
  Burl::Verbs::Args.new(JSON.parse(json))
end

# Runs `name`, undoes it, and checks the notebook is as it was before the
# run, and that the run did change something (or the undo proved nothing).
private def vu_round_trip(db : Burl::Database, notes : Burl::Notes, name : String, json : String) : Burl::Verbs::Done
  verb = Burl::Verbs.find(name).not_nil!
  before = vu_state(db, notes)
  done = verb.run(notes, vu_args(json))
  vu_state(db, notes).should_not eq(before)
  # Kept as a run would keep it, and read back as JSON.
  verb.undo(notes, JSON.parse(done.undo.to_json))
  vu_state(db, notes).should eq(before)
  db.merkle.consistent?.should be_true
  done
end

private def vu_tasks(notes : Burl::Notes) : {Burl::Note, Burl::Note}
  from = notes.create(nil, "Yesterday", format: "todotxt", body: "Ship +work\n  x 2026-11-17 Draft +work\nBuy milk\nCall Ana +work")
  to = notes.create(nil, "Today", format: "todotxt", body: "Water plants")
  {from, to}
end

describe "a verb's undo (plan 430, slice 3)" do
  it "takes back task.move, the moved lines returning under their own ids" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from, to = vu_tasks(notes)
      ids = notes.blocks.of(from.id).map(&.stable_id)
      done = vu_round_trip(db, notes, "task.move", %({"project":"work","from":#{from.id},"to":#{to.id}}))
      done.wrote.keys.sort.should eq([from.id, to.id].sort)
      notes.blocks.of(from.id).map(&.stable_id).should eq(ids)
    end
  end

  it "takes back task.move into a target that was empty" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from = notes.create(nil, "Yesterday", format: "todotxt", body: "Call Ana +work\nBuy milk")
      to = notes.create(nil, "Today", format: "todotxt", body: "")
      vu_round_trip(db, notes, "task.move", %({"project":"work","from":#{from.id},"to":#{to.id}}))
    end
  end

  it "takes back attachment.rename on each tier" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip")
      a = notes.attachments
      a.add_sqlar(note.id, "shot.png", "png".to_slice)
      a.add_chunked(note.id, "talk.pdf", "pdf".to_slice)
      a.add_shortcut(note.id, "/tmp/burl-spec-elsewhere.mov", "clip.mov")
      {"shot.png", "talk.pdf", "clip.mov"}.each do |file|
        vu_round_trip(db, notes, "attachment.rename", %({"file":#{file.to_json},"note":#{note.id},"name":"renamed"}))
      end
    end
  end

  it "takes back attachment.rename's body rewrite, the lines returning under their own ids" do
    # Predicted: the run rewrites line 2 (S1-1), the undo restores the
    # name and the body, and every line keeps the id it had.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "A day out.\n\n![](shot.png) and [it](shot.png)")
      notes.attachments.add_sqlar(note.id, "shot.png", "png".to_slice)
      ids = notes.blocks.of(note.id).map(&.stable_id)
      verb = Burl::Verbs.find("attachment.rename").not_nil!
      before = vu_state(db, notes)
      done = verb.run(notes, vu_args(%({"file":"shot.png","note":#{note.id},"name":"beach.png"})))
      notes.find(note.id).not_nil!.body.should eq("A day out.\n\n![](beach.png) and [it](beach.png)")
      notes.blocks.of(note.id).map(&.stable_id).should eq(ids)
      verb.undo(notes, JSON.parse(done.undo.to_json))
      vu_state(db, notes).should eq(before)
      notes.blocks.of(note.id).map(&.stable_id).should eq(ids)
      db.merkle.consistent?.should be_true
    end
  end

  it "takes back a shared large file's rename on every note, bodies included (S1-2)" do
    # Predicted: both notes' names and rewritten bodies return, under
    # their own line ids.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "[talk](talk.pdf)")
      other = notes.create(nil, "Talk notes", format: "markdown", body: "Intro\n[deck](talk.pdf)")
      notes.attachments.add_chunked(note.id, "talk.pdf", "pdf".to_slice)
      notes.attachments.add_chunked(other.id, "talk.pdf", "pdf".to_slice)
      ids = notes.blocks.of(other.id).map(&.stable_id)
      done = vu_round_trip(db, notes, "attachment.rename", %({"file":"talk.pdf","note":#{note.id},"name":"keynote.pdf"}))
      done.wrote.keys.sort.should eq([note.id, other.id].sort)
      notes.blocks.of(other.id).map(&.stable_id).should eq(ids)
    end
  end

  it "refuses a shared rename's undo when another note began sharing the file since (P1)" do
    # Predicted: Album attaches the same bytes after the run, so the undo
    # would rename it there too; refused by name, and nothing changes.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip")
      other = notes.create(nil, "Talk notes")
      notes.attachments.add_chunked(note.id, "talk.pdf", "pdf".to_slice)
      notes.attachments.add_chunked(other.id, "talk.pdf", "pdf".to_slice)
      verb = Burl::Verbs.find("attachment.rename").not_nil!
      done = verb.run(notes, vu_args(%({"file":"talk.pdf","note":#{note.id},"name":"keynote.pdf"})))
      album = notes.create(nil, "Album")
      notes.attachments.add_chunked(album.id, "keynote.pdf", "pdf".to_slice)
      after = vu_state(db, notes)
      error = expect_raises(Burl::Verbs::Refused) { verb.undo(notes, JSON.parse(done.undo.to_json)) }
      error.message.should eq("\"keynote.pdf\" is now shared with \"Album\" too, so renaming it back would rename it there")
      vu_state(db, notes).should eq(after)
    end
  end

  # burl-support's break pass on S1-2 (item 3): a sharer archived after
  # the rename. Archiving does not change who shares the file, so P1's
  # check passes; it moves the note and flags it, so the note's hash moves
  # and `Verbs.check!` refuses first, by name. The archived-sharer sentence
  # (`Attachments#check_rename!`) is never reached on this path. Pinned so
  # that a change to either check says which one now answers.
  it "refuses a shared rename's undo by name when a sharer was archived since, before the archived-sharer check" do
    # Predicted: '"Talk notes" changed since the run wrote it',
    # not "Move it out of the Archive"; nothing changes.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip")
      other = notes.create(nil, "Talk notes")
      notes.attachments.add_chunked(note.id, "talk.pdf", "pdf".to_slice)
      notes.attachments.add_chunked(other.id, "talk.pdf", "pdf".to_slice)
      verb = Burl::Verbs.find("attachment.rename").not_nil!
      done = verb.run(notes, vu_args(%({"file":"talk.pdf","note":#{note.id},"name":"keynote.pdf"})))
      Burl::Archive.archive!(notes, other.id)
      after = vu_state(db, notes)
      error = expect_raises(Burl::Verbs::Refused) { verb.undo(notes, JSON.parse(done.undo.to_json)) }
      error.message.should eq("\"Talk notes\" changed since the run wrote it, so undoing it " \
                              "would overwrite that change; nothing was undone")
      vu_state(db, notes).should eq(after)
    end
  end

  it "takes back attachment.move on each tier" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip")
      album = notes.create(nil, "Album")
      a = notes.attachments
      a.add_sqlar(trip.id, "shot.png", "png".to_slice)
      a.add_chunked(trip.id, "talk.pdf", "pdf".to_slice)
      a.add_shortcut(trip.id, "/tmp/burl-spec-elsewhere.mov", "clip.mov")
      {"shot.png", "talk.pdf", "clip.mov"}.each do |file|
        vu_round_trip(db, notes, "attachment.move", %({"file":#{file.to_json},"note":#{trip.id},"to":#{album.id}}))
      end
    end
  end

  it "takes back note.retitle, links it bound in other notes included" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Old")
      notes.create(nil, "B", body: "see [[Old]] here")
      notes.create(nil, "C", body: "waiting for [[Fresh]]")
      vu_round_trip(db, notes, "note.retitle", %({"id":#{note.id},"title":"Fresh"}))
    end
  end

  it "takes back note.archive with every older version of its notes still there" do
    # Predicted: each note holds every version it held before the run,
    # versions nothing names included.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.archive_section!
      folder = notes.create(nil, "Folder", body: "folder")
      child = notes.create(folder.id, "Child", body: "child")
      5.times { |i| {folder, child}.each { |n| notes.set_body(n.id, "#{n.title} take #{i}") } }
      db.merkle.prune_checkpoints!(0, 0, 0)
      release_note_log!(db)
      held = {folder, child}.map { |n| db.merkle.note_object_hashes(n.stable_id) }
      held.each(&.size.should(be > 1))

      vu_round_trip(db, notes, "note.archive", %({"id":#{folder.id}}))

      {folder, child}.map_with_index { |n, i| held[i] - db.merkle.note_object_hashes(n.stable_id) }
        .each(&.should(be_empty))
    end
  end

  it "takes back note.archive: parent, flags and stale marks, under an existing section" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.archive_section!
      folder = notes.create(nil, "Folder", format: "markdown", body: "No questions.")
      notes.create(folder.id, "Child", format: "markdown", body: "## Ship? {single}\n\n- [ ] Yes\n- [ ] No")
      vu_round_trip(db, notes, "note.archive", %({"id":#{folder.id}}))
    end
  end

  it "refuses an undo when a note the run wrote changed since, and changes nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from, to = vu_tasks(notes)
      verb = Burl::Verbs.find("task.move").not_nil!
      done = verb.run(notes, vu_args(%({"project":"work","from":#{from.id},"to":#{to.id}})))
      notes.append_body(to.id, "Feed the cat")
      after_edit = vu_state(db, notes)
      expect_raises(Burl::Verbs::Refused, %("Today" changed since the run wrote it)) do
        verb.undo(notes, done.undo)
      end
      vu_state(db, notes).should eq(after_edit)
    end
  end

  it "refuses each verb's undo the same way after its note is edited" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip")
      album = notes.create(nil, "Album")
      notes.attachments.add_sqlar(trip.id, "shot.png", "png".to_slice)
      notes.attachments.add_sqlar(trip.id, "talk.png", "png".to_slice)
      retitled = notes.create(nil, "Old")
      {
        {"attachment.rename", %({"file":"shot.png","note":#{trip.id},"name":"beach.png"}), trip.id},
        {"attachment.move", %({"file":"talk.png","note":#{trip.id},"to":#{album.id}}), album.id},
        {"note.retitle", %({"id":#{retitled.id},"title":"New"}), retitled.id},
      }.each do |(name, json, edited)|
        verb = Burl::Verbs.find(name).not_nil!
        done = verb.run(notes, vu_args(json))
        notes.append_body(edited, "an edit since")
        after_edit = vu_state(db, notes)
        expect_raises(Burl::Verbs::Refused, "changed since the run wrote it") { verb.undo(notes, done.undo) }
        vu_state(db, notes).should eq(after_edit)
      end
    end
  end

  it "records nothing to undo for a task.move that moved nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from, to = vu_tasks(notes)
      verb = Burl::Verbs.find("task.move").not_nil!
      before = vu_state(db, notes)
      done = verb.run(notes, vu_args(%({"project":"garden","from":#{from.id},"to":#{to.id}})))
      done.wrote.should be_empty
      verb.undo(notes, done.undo)
      vu_state(db, notes).should eq(before)
    end
  end
  it "refuses note.archive's undo by name when the old parent is gone or archived since (F2)" do
    # Predicted: two refusals naming the parent, and nothing changed by
    # either; before the fix the first raised a bare foreign-key error and
    # the second the archive's own read-only wording.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.archive_section!
      verb = Burl::Verbs.find("note.archive").not_nil!
      {"gone", "archived"}.each do |fate|
        parent = notes.create(nil, "Parent #{fate}")
        child = notes.create(parent.id, "Child #{fate}")
        done = verb.run(notes, vu_args(%({"id":#{child.id}})))
        fate == "gone" ? notes.delete(parent.id) : Burl::Archive.archive!(notes, parent.id)
        after = vu_state(db, notes)
        expect_raises(Burl::Verbs::Refused, fate == "gone" ? "which is gone" : "which is archived now") do
          verb.undo(notes, done.undo)
        end
        vu_state(db, notes).should eq(after)
      end
    end
  end
end
