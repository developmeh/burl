require "./spec_helper"

# The resolution surface over `Burl::Import`'s queue (#149, ADR-0026).
#
# `import_spec.cr` proves the engine *queues* the right rows; this proves
# they can be read back and retired. The two halves are specced apart
# because they fail apart: an engine that queued a wrong hash and a
# resolver that resolved the wrong side both show up as "the text is
# wrong afterwards", and only separate examples say which.
#
# Fixtures go through the real verbs for `import_spec.cr`'s reason — the
# tiers are defined over block identity, so a forged fixture would prove
# nothing about the app.

private def with_queued_conflict(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      copy_id = home.publish_copy_to(copy_path)

      # Both sides rewrite the *same* block, in ways no character-region
      # merge can compose: `Diff3` conflicts and the row queues with mine
      # left in place.
      copy = Burl::Database.open(copy_path)
      begin
        copy_blocks = Burl::Blocks.new(copy.db)
        copy_note = Burl::Notes.new(copy.db).all.find { |n| n.title == "Alpha" }.not_nil!
        copy_blocks.set_text(copy_blocks.of(copy_note.id)[0].stable_id, "THEIRS on the train")
      ensure
        copy.save
        copy.close
      end

      home_blocks = Burl::Blocks.new(home.db)
      home_note = notes.all.find { |n| n.title == "Alpha" }.not_nil!
      home_blocks.set_text(home_blocks.of(home_note.id)[0].stable_id, "MINE at the desk")
      home.save

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(1)
      yield home, copy_id, home_note.id
    end
  end
end

describe Burl::Conflicts do
  it "reads all three sides back out of the object store" do
    with_queued_conflict do |home, _, _|
      pending = home.pending_conflicts
      pending.size.should eq(1)
      row = pending.first
      # The point of the queue storing hashes rather than text: base is
      # the *forked* state, not either side's current one.
      row.base_text.should eq("one")
      row.mine_text.should eq("MINE at the desk")
      row.theirs_text.should eq("THEIRS on the train")
      row.scalar?.should be_false
      row.note_title.should eq("Alpha")
    end
  end

  it "keeps mine without touching the block" do
    with_queued_conflict do |home, _, note_id|
      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)

      Burl::Blocks.new(home.db).of(note_id)[0].text.should eq("MINE at the desk")
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  it "writes theirs over the block when theirs is taken" do
    with_queued_conflict do |home, _, note_id|
      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)

      Burl::Blocks.new(home.db).of(note_id)[0].text.should eq("THEIRS on the train")
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  # The engine's module comment promises "a future resolution surface
  # retires them when the last conflict resolves", and those two pins are
  # not decoration: each one holds a whole tree against `Merkle#gc!`, so a
  # resolver that left them would turn every conflicted import into a
  # permanent leak of two roots.
  it "retires the import's base and theirs pins once its queue is empty" do
    with_queued_conflict do |home, _, _|
      names = home.merkle.roots.map(&.name)
      names.count { |n| n.starts_with?("import:") }.should eq(2)

      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)

      after = home.merkle.roots.map(&.name)
      after.count { |n| n.starts_with?("import:") }.should eq(0)
      # The `history` root the apply retained stays: it is what makes the
      # import revertible, and reverting a resolved import is exactly as
      # legitimate as reverting an unresolved one.
      after.count { |n| n.starts_with?("history:") }.should be > 0
    end
  end

  it "refuses an id that is not an unresolved row" do
    with_queued_conflict do |home, _, _|
      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)
      # Resolving twice is the realistic version of this: two clicks on a
      # panel that has not repainted. It must not silently re-apply.
      expect_raises(Burl::Conflicts::Error) do
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
      end
    end
  end

  it "counts without building the list" do
    with_queued_conflict do |home, _, _|
      home.pending_conflict_count.should eq(1)
      home.pending_conflicts.size.should eq(home.pending_conflict_count)
    end
  end

  # Taking theirs is a text write, so an incoming `[[Wiki link]]` has to
  # become a real edge — otherwise a link that arrived through a merge
  # would render as text and appear in no backlink list, which is the
  # kind of wrong nothing reports.
  it "syncs links when theirs brings a wiki link in" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        notes.create(nil, "Target", body: "the target")
        source = notes.create(nil, "Source", body: "plain line")
        home.save
        home.publish_copy_to(copy_path)

        copy = Burl::Database.open(copy_path)
        begin
          cb = Burl::Blocks.new(copy.db)
          cn = Burl::Notes.new(copy.db).all.find { |n| n.title == "Source" }.not_nil!
          cb.set_text(cb.of(cn.id)[0].stable_id, "see [[Target]] now")
        ensure
          copy.save
          copy.close
        end

        hb = Burl::Blocks.new(home.db)
        hb.set_text(hb.of(source.id)[0].stable_id, "a different line entirely")
        home.save

        home.import_from!(copy_path).conflict_count.should eq(1)
        row = home.pending_conflicts.first
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)

        target = notes.all.find { |n| n.title == "Target" }.not_nil!
        notes.backlinks(target.id).map(&.title).should contain("Source")
      end
    end
  end
end
