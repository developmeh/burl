require "./spec_helper"

# Plan 247, FORKCLOSURE (storage fix A, Paul 2026-11-27: "A, then B, then
# C", and "A in v1.80.0"). A fork and a drain add to home only what home
# will go on reaching.
#
# Before this, both added much more. A fork copied each attachment through
# `Attachments#add`, which rehashes the note and its ancestors and names a
# checkpoint every time. So a fork of a note with 1,217 attachments held
# 1,222 whole-tree checkpoints, owning 912,762 of its 975,573 edge rows. The
# fork stamped every row of that file into home. A drain then adopted every
# object the copy held that home lacked, reachable or not. Measured on a
# copy of burl.burl: one phone fork after a compaction added 911,518 edge
# rows to home, where the fork's own tree needed 727.
#
# A drain never copies the copy's `merkle_roots` into home, so an object
# home takes in that home's own roots do not reach is garbage the moment it
# lands. Each example below asks exactly that: home's garbage count is the
# same after the operation as before it.

private def attach_many(db : Burl::Database, note_id : Int64, n : Int32, tag : String) : Nil
  attachments = Burl::Attachments.new(db.db)
  n.times do |i|
    attachments.add(note_id, "#{tag}-#{i}.txt", "#{tag} attachment #{i}\n".to_slice, "text/plain")
  end
end

# A home in a file: a note with children, several attachments on it and on
# one child, saved and collected, so it starts with no garbage.
private def with_attached_home(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      plan = notes.create(nil, "Plan", body: "one\ntwo\nthree")
      kids = (0...4).map { |i| notes.create(plan.id, "Child #{i}", body: "body #{i}\nmore #{i}") }
      notes.create(nil, "Elsewhere", body: "not forked")
      attach_many(db, plan.id, 8, "plan")
      attach_many(db, kids[0].id, 4, "kid")
      db.save
      db.merkle.gc!
      db.merkle.garbage_count.should eq(0)
      yield db, plan.id
    ensure
      db.close
    end
  end
end

# How many objects a root reaches in `db`, and how many objects `db` holds.
private def reached_and_held(db : Burl::Database, root : String) : {Int64, Int64}
  reached = db.db.scalar(<<-SQL, Burl::Merkle.bin(root)).as(Int64)
    WITH RECURSIVE r(hash) AS (
      SELECT ?
      UNION
      SELECT e.child_hash FROM r JOIN object_edges e ON e.parent_hash = r.hash
    )
    SELECT count(*) FROM r JOIN objects o ON o.hash = r.hash
    SQL
  {reached, db.db.scalar("SELECT count(*) FROM objects").as(Int64)}
end

describe "Fork stamps home with its tree only (plan 247, FORKCLOSURE)" do
  it "adds to home nothing the fork's pin does not reach" do
    with_attached_home do |home, plan_id|
      with_scratch_path do |dest|
        result = Burl::Fork.write!(home, plan_id, dest)
        home.merkle.root_hash_named("fork:#{result.copy_id}").should eq(result.root)
        home.merkle.garbage_count.should eq(0)
      end
    end
  end

  it "builds a fork file that holds only what its pin reaches" do
    with_attached_home do |home, plan_id|
      with_scratch_path do |dest|
        result = Burl::Fork.write!(home, plan_id, dest)
        fork = Burl::Database.open(dest)
        begin
          # The fixture fired: the fork carries the twelve attachments.
          fork.db.scalar("SELECT count(*) FROM sqlar").should eq(12)
          reached, held = reached_and_held(fork, result.root)
          held.should eq(reached)
          fork.merkle.root_hash_named("fork:#{result.copy_id}").should eq(result.root)
          fork.merkle.consistent?.should be_true
        ensure
          fork.close
        end
      end
    end
  end

  # The example above cannot see a build that rehashes per attachment and
  # then collects what that wrote: the store ends the same. The cost is the
  # build's time and the free pages left in the file a phone downloads. An
  # object written and collected leaves its rowid behind, so the gap
  # between the highest rowid and the count is what the build threw away
  # (rowids are not reused below the highest one).
  it "writes no tree per attachment while it builds" do
    with_attached_home do |home, plan_id|
      with_scratch_path do |dest|
        Burl::Fork.write!(home, plan_id, dest)
        fork = Burl::Database.open(dest)
        begin
          thrown = fork.db.scalar("SELECT max(rowid) - count(*) FROM objects").as(Int64)
          # Twelve attachments: a tree per attachment throws away at least
          # the note and the root for each.
          thrown.should be < 12
        ensure
          fork.close
        end
      end
    end
  end

  it "records with Fork.adopt! exactly what Fork.write! records" do
    with_attached_home do |home, plan_id|
      with_scratch_path do |dest|
        built = Burl::Fork.build_only!(home, plan_id, dest)
        Burl::Fork.adopt!(home, built.copy_id, dest)
        home.merkle.root_hash_named("fork:#{built.copy_id}").should eq(built.root)
        home.merkle.garbage_count.should eq(0)
      end
    end
  end
end

describe "A drain adopts only the copy's live tree (plan 247, FORKCLOSURE)" do
  it "leaves home with no garbage after draining a copy that holds its own history" do
    with_attached_home do |home, plan_id|
      with_scratch_path do |dest|
        result = Burl::Fork.write!(home, plan_id, dest)
        home.save
        # What the fork left is the examples above; this one is the drain.
        home.merkle.gc!
        copy = Burl::Database.open(dest)
        begin
          notes = Burl::Notes.new(copy.db)
          plan = notes.all.find! { |n| n.title == "Plan" }
          # Each write names a checkpoint in the copy: states home never
          # holds, whose objects the copy's live tree no longer reaches.
          5.times { |i| notes.set_body(plan.id, "one\ntwo\nthree\nedit #{i} in the copy") }
          attach_many(copy, plan.id, 3, "copy")
          copy.save
          # The fixture fired: the copy holds objects its live tree does not
          # reach, and home lacks them.
          reached, held = reached_and_held(copy, copy.merkle.root_hash)
          held.should be > reached
        ensure
          copy.close
        end

        before = home.merkle.garbage_count
        before.should eq(0)
        import = home.import_from!(dest)
        import.import_id.should_not be_nil
        home.merkle.garbage_count.should eq(before)
        home.merkle.consistent?.should be_true
        Burl::Notes.new(home.db).all.find! { |n| n.title == "Plan" }.body.should contain("edit 4 in the copy")
        home.db.scalar("SELECT count(*) FROM sqlar WHERE filename LIKE 'copy-%'").should eq(3)
        result.copy_id.should_not be_empty
      end
    end
  end

  # burl-coordinator's control: an unresolved conflict's hashes are roots
  # (`Merkle::REACHABLE_CTE`), so what the conflict names must arrive at
  # home and outlive a collection until it is resolved.
  it "keeps a queued conflict's objects through a collection, and resolves it after" do
    with_attached_home do |home, plan_id|
      with_scratch_path do |dest|
        Burl::Fork.write!(home, plan_id, dest)
        home.save
        home.merkle.gc!
        copy = Burl::Database.open(dest)
        begin
          blocks = Burl::Blocks.new(copy.db)
          plan = Burl::Notes.new(copy.db).all.find! { |n| n.title == "Plan" }
          blocks.set_text(blocks.of(plan.id)[1].stable_id, "two, as the copy has it")
          copy.save
        ensure
          copy.close
        end
        blocks = Burl::Blocks.new(home.db)
        blocks.set_text(blocks.of(plan_id)[1].stable_id, "two, as home has it")
        home.save

        home.import_from!(dest).conflict_count.should eq(1)
        home.merkle.garbage_count.should eq(0)
        # Home edits the line again, so mine leaves the live tree, then
        # history expires and the store is collected: only the queue holds
        # mine now (two_pending_imports_spec's shape).
        blocks.set_text(blocks.of(plan_id)[1].stable_id, "two, edited again at home")
        home.save
        home.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
          checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0)
        row = home.pending_conflicts.first
        row.theirs_text.should eq("two, as the copy has it")
        row.base_text.should eq("two")
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
        Burl::Notes.new(home.db).find(plan_id).not_nil!.body.should eq("one\ntwo, as the copy has it\nthree")
        home.merkle.consistent?.should be_true
      end
    end
  end

  # burl-coordinator's second control: a copy that comes home late, after
  # home moved on and compacted. The merge is the one bab9a8aad makes (this
  # example passes there; only the garbage line is new).
  it "merges a late drain after a compaction as before, leaving no garbage" do
    with_attached_home do |home, plan_id|
      with_scratch_path do |dest|
        Burl::Fork.write!(home, plan_id, dest)
        home.save
        copy = Burl::Database.open(dest)
        begin
          notes = Burl::Notes.new(copy.db)
          plan = notes.all.find! { |n| n.title == "Plan" }
          notes.set_body(plan.id, "one\ntwo\nthree\nwritten in the copy")
          kid = notes.all.find! { |n| n.title == "Child 1" }
          notes.set_body(kid.id, "body 1\nmore 1\nand the copy's line")
          copy.save
        ensure
          copy.close
        end
        home_notes = Burl::Notes.new(home.db)
        home_notes.set_body(plan_id, "ONE, at home\ntwo\nthree")
        3.times { |i| home_notes.create(plan_id, "Home child #{i}", body: "new #{i}") }
        home.save
        home.compact!

        home.import_from!(dest)
        home.pending_conflicts.should be_empty
        home_notes.find(plan_id).not_nil!.body.should eq("ONE, at home\ntwo\nthree\nwritten in the copy")
        kid = home_notes.all.find! { |n| n.title == "Child 1" }
        kid.body.should eq("body 1\nmore 1\nand the copy's line")
        home_notes.all.count(&.title.starts_with?("Home child")).should eq(3)
        home.merkle.consistent?.should be_true
        home.merkle.garbage_count.should eq(0)
      end
    end
  end
end
