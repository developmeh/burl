require "./spec_helper"

# Plan 412, slice F1, step 1: does the existing drain take a fork that
# holds only some notes, if home's base for it is the fork's own tree?
#
# lane-412plan read the answer off `import.cr` and never ran it. The
# claim: pin the fork's tree as `fork:<copy_id>`, and the copy-side diff
# names only the notes the fork carried, while home's other notes read
# as home-side additions and plan nothing. The control is the base a
# whole-notebook copy has today, against which every note the fork left
# out reads as deleted by the fork.
#
# The fork is cut by hand here: a published copy, trimmed to the carried
# notes, with the linked note moved into a *Linked from home* folder.
# Only the base matters to this question, so how F1 will write the file
# is not under test.

private DEVICE = "fork-base-spec-device"

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def note_titled?(db : Burl::Database, title : String) : Burl::Note?
  Burl::Notes.new(db.db).all.find { |note| note.title == title }
end

private def block_sid(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(note_titled(db, title).id)[index].stable_id
end

# Home: a plan with a child, a note the plan links to that lives under a
# parent the fork leaves out, and two notes the fork never carries.
private def seed_home(home : Burl::Database) : Nil
  notes = Burl::Notes.new(home.db)
  plan = notes.create(nil, "Plan", body: "plan line\nsee [[Linked]]")
  notes.create(plan.id, "Plan child", body: "child line")
  elsewhere = notes.create(nil, "Elsewhere", body: "the linked note's home parent")
  notes.create(elsewhere.id, "Linked", body: "linked line")
  notes.create(nil, "Left out, edited at home", body: "left line")
  notes.create(nil, "Left out, untouched", body: "untouched line")
  home.save
end

# Trim a whole-notebook copy down to what F1 would write, and return the
# fork's tree. With `repin`, both files' `fork:<copy_id>` pins and home's
# `published_copies` row name that tree, and home's store holds its
# objects -- the base F1 is to record. Without it, the base stays the
# whole notebook at publish time, as for any copy today.
private def cut_fork(home : Burl::Database, copy_path : String, copy_id : String,
                     repin : Bool) : String
  fork_root = ""
  copy = Burl::Database.open(copy_path)
  begin
    notes = Burl::Notes.new(copy.db)
    folder = notes.create(nil, "Linked from home")
    notes.move(note_titled(copy, "Linked").id, folder.id, notes.next_sort_key(folder.id))
    notes.delete(note_titled(copy, "Elsewhere").id)
    notes.delete(note_titled(copy, "Left out, edited at home").id)
    notes.delete(note_titled(copy, "Left out, untouched").id)
    copy.save
    fork_root = copy.merkle.root_hash
    if repin
      copy.merkle.pin!("fork:#{copy_id}", fork_root)
      copy.db.exec("UPDATE published_copies SET fork_root = :root WHERE copy_id = :id",
        Burl::Merkle.bin(fork_root), copy_id)
    end
  ensure
    copy.save
    copy.close
  end

  if repin
    home.db.using_connection do |conn|
      conn.exec "ATTACH DATABASE ? AS fork", copy_path
      begin
        conn.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) SELECT hash, kind, size, body FROM fork.objects"
        conn.exec "INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) SELECT parent_hash, seq, child_hash FROM fork.object_edges"
      ensure
        conn.exec "DETACH DATABASE fork"
      end
    end
    home.merkle.pin!("fork:#{copy_id}", fork_root)
    home.db.exec("UPDATE published_copies SET fork_root = :root WHERE copy_id = :id AND is_copy = 0",
      Burl::Merkle.bin(fork_root), copy_id)
  end
  fork_root
end

# What happens on both sides after the fork is written: the fork edits a
# carried note, a linked note, and adds one note under the plan and one
# inside the folder; home edits a note the fork left out.
private def diverge(home : Burl::Database, copy_path : String) : Nil
  copy = Burl::Database.open(copy_path)
  begin
    notes = Burl::Notes.new(copy.db)
    blocks = Burl::Blocks.new(copy.db)
    blocks.set_text(block_sid(copy, "Plan", 0), "plan line, edited in the fork")
    blocks.set_text(block_sid(copy, "Linked", 0), "linked line, edited in the fork")
    notes.create(note_titled(copy, "Plan").id, "Made in the fork", body: "new")
    notes.create(note_titled(copy, "Linked from home").id, "Made in the folder", body: "new")
  ensure
    copy.save
    copy.close
  end

  Burl::Blocks.new(home.db).set_text(block_sid(home, "Left out, edited at home", 0),
    "left line, edited at home")
  home.save
end

private def with_drained_fork(repin : Bool, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      seed_home(home)
      copy_id = home.publish_copy_to(copy_path)
      cut_fork(home, copy_path, copy_id, repin)
      diverge(home, copy_path)
      Burl::Import.apply!(home, copy_path, DEVICE)
      yield home
    end
  end
end

describe "a partial fork drained against its own pinned tree (plan 412, F1 step 1)" do
  it "leaves every note the fork did not carry where it was" do
    with_drained_fork(repin: true) do |home|
      note_titled?(home, "Left out, untouched").should_not be_nil
      note_titled(home, "Left out, edited at home").body.should eq("left line, edited at home")
      elsewhere = note_titled(home, "Elsewhere")
      note_titled(home, "Linked").parent_id.should eq(elsewhere.id)
    end
  end

  it "takes the fork's edits and new notes, and drops the folder" do
    with_drained_fork(repin: true) do |home|
      note_titled(home, "Plan").body.lines.first.should eq("plan line, edited in the fork")
      note_titled(home, "Linked").body.should eq("linked line, edited in the fork")
      note_titled(home, "Made in the fork").parent_id.should eq(note_titled(home, "Plan").id)
      note_titled?(home, "Linked from home").should be_nil
      # Under the forked note, not at home's top level as F1 measured it
      # (Paul, plan 412 item 1: "Under the forked note"; F2b).
      note_titled(home, "Made in the folder").parent_id.should eq(note_titled(home, "Plan").id)
      Burl::Conflicts.pending(home).should be_empty
    end
  end

  # The control: the same fork, drained against the whole notebook at
  # publish time. If this deleted nothing, the assertions above would
  # pass without the pin doing anything.
  it "control: against a whole-notebook base, the untouched left-out note is deleted" do
    with_drained_fork(repin: false) do |home|
      note_titled?(home, "Left out, untouched").should be_nil
      note_titled?(home, "Elsewhere").should be_nil
      # Deletion loses to an edit, so home's edit keeps this one.
      note_titled?(home, "Left out, edited at home").should_not be_nil
    end
  end
end
