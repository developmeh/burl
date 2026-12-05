require "./spec_helper"

# Squash A (#538), Paul's ruling: at archive time drop the note's old
# objects **except** those still reachable from a pin, a queued conflict
# or a retained checkpoint/history root -- the same reachability
# `Merkle#gc!` already uses. So the shrink arrives as pins and roots age
# out rather than at the click, and no drain is ever refused because
# somebody archived a note.
#
# The two examples are one probe pointed at two worlds, and that is the
# whole design: **the same call drops thirty versions in the first and
# nothing at all in the second.** A squash spec with only the first arm
# cannot tell a correct squash from one that deletes whatever it is
# handed.

private def versions(db : Burl::Database, stable_id : String) : Array(String)
  db.merkle.note_object_hashes(stable_id)
end

# A note with real history: one line rewritten thirty times, each
# rewrite a new note object. Long text so the objects are worth pages
# rather than bytes.
private def with_edited_alpha(db : Burl::Database, &)
  notes = Burl::Notes.new(db.db)
  blocks = Burl::Blocks.new(db.db)
  note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
  line = blocks.of(note.id)[1].stable_id
  30.times { |i| blocks.set_text(line, "two, take #{i} " + "x" * 200) }
  yield notes, note
end

describe "#538: archiving squashes a note's unpinned history" do
  it "drops every old version nothing names, and keeps the one the tree does" do
    with_test_db do |db|
      with_edited_alpha(db) do |notes, note|
        sid = note.stable_id
        # Every write publishes a checkpoint, so the versions are all
        # still reachable here. Ageing those roots out is what makes
        # them *unpinned* -- and it is the real API rather than a
        # DELETE, because "a file whose checkpoints have thinned" is a
        # state this app reaches on its own.
        db.merkle.prune_checkpoints!(0, 0, 0)
        release_note_log!(db)

        db.db.exec "VACUUM"
        pages_before = db.db.scalar("PRAGMA page_count").as(Int64)
        objects_before = db.db.scalar("SELECT count(*) FROM objects").as(Int64)
        edges_before = db.db.scalar("SELECT count(*) FROM object_edges").as(Int64)
        before = versions(db, sid)

        # **The positive control, and it is the whole example.** A
        # fixture with nothing to lose returns the same "counts dropped"
        # answer as a squash that does not work, so the arm that can
        # fail is the one where there is history in the file at the
        # moment of the click.
        before.size.should be > 1

        Burl::Archive.archive!(notes, note.id)

        after = versions(db, sid)
        # Exactly one pre-archive version survives -- the one the live
        # root named when the transition started. Asserted as a *set*
        # intersection rather than as a count, because "three survived"
        # is satisfied by any three and this says which.
        (before & after).size.should eq(1)
        db.db.scalar("SELECT count(*) FROM objects").as(Int64).should be < objects_before
        db.db.scalar("SELECT count(*) FROM object_edges").as(Int64).should be < edges_before

        # **`PRAGMA page_count`, not `File.size`.** Measured: the file
        # is byte-identical across this VACUUM while the database
        # inside it loses four pages, because a `.burl` carries a ZIP
        # lean tail that only `Database#compact!`'s
        # `rebuild_lean_tail` rewrites (ADR-0011). `File.size` is the
        # wrong instrument for this question and answers it wrongly
        # rather than refusing.
        db.db.exec "VACUUM"
        db.db.scalar("PRAGMA page_count").as(Int64).should be < pages_before
      end
    end
  end

  # **The fails-safe arm, and the one that can actually go red.**
  # `Import.require_base!` refuses a drain whose base object is missing
  # ("no common root to merge from"), so a squash that ignored
  # reachability would make archiving a note break the next drain of a
  # copy published before it.
  it "keeps a version a fork pin still names, and the drain proceeds" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        blocks = Burl::Blocks.new(home.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
        sid = note.stable_id
        home.save
        home.publish_copy_to(copy_path)

        # What the fork pin holds: the version that was live when the
        # copy was published. Captured before home diverges, so the
        # assertion below names a specific object rather than "some
        # object survived".
        pinned = versions(home, sid)
        pinned.size.should eq(1)

        blocks.set_text(blocks.of(note.id)[1].stable_id, "two, at home")
        # The same ageing-out as the first example, so the only thing
        # left holding an old version is the pin itself. Without this
        # the example passes on a squash that never looks at
        # reachability, because the checkpoints would be keeping
        # everything anyway.
        home.merkle.prune_checkpoints!(0, 0, 0)
        home.db.scalar("SELECT count(*) FROM merkle_roots WHERE kind = 'pin'")
          .as(Int64).should eq(1)

        Burl::Archive.archive!(notes, note.id)

        after = versions(home, sid)
        (pinned - after).should be_empty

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

        # The assertion: it does not raise. `Import::Refused` with "no
        # common root to merge from" is what a squash that dropped the
        # pinned base would produce here.
        home.import_from!(copy_path)
      end
    end
  end
end
