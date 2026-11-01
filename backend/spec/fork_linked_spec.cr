require "./spec_helper"

# Plan 412, slice F2b: what a fork does to the notes it carried only as
# links (Paul, item 3: "Yes, as item 5 ruled"), where a note made inside
# *Linked from home* lands (item 1: "Under the forked note"), and the
# forks v1.68.0 wrote, which carry no `fork_of` pin. Every fork here is
# written by `Burl::Fork.write!` and drained with the import a person runs.

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def note_titled?(db : Burl::Database, title : String) : Burl::Note?
  Burl::Notes.new(db.db).all.find { |note| note.title == title }
end

private def edit(db : Burl::Database, title : String, text : String) : Nil
  Burl::Blocks.new(db.db).set_text(Burl::Blocks.new(db.db).of(note_titled(db, title).id)[0].stable_id, text)
end

# Home: Rules > Plan > Plan child, Second child. Plan links to Roadmap and
# Design, which live under Product; Left out and Untouched are not carried.
private def seed(home : Burl::Database) : Nil
  notes = Burl::Notes.new(home.db)
  rules = notes.create(nil, "Rules", body: "rules line")
  plan = notes.create(rules.id, "Plan", body: "plan line\nsee [[Roadmap]] and [[Design]]")
  notes.create(plan.id, "Plan child", body: "child line")
  notes.create(plan.id, "Second child", body: "second line")
  product = notes.create(nil, "Product", body: "product line")
  notes.create(product.id, "Roadmap", body: "roadmap line")
  notes.create(product.id, "Design", body: "design line")
  notes.create(nil, "Left out", body: "left line")
  notes.create(nil, "Untouched", body: "untouched line")
  home.save
end

# Home forks Plan; the block gets home, the fork's path and its copy id,
# and opens the fork itself with `in_fork`.
private def with_fork(&)
  with_test_db do |home|
    seed(home)
    with_scratch_path do |fork_path|
      written = Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path)
      yield home, fork_path, written.copy_id
    end
  end
end

private def in_fork(path : String, &)
  fork = Burl::Database.open(path)
  begin
    yield fork, Burl::Notes.new(fork.db)
    fork.save
  ensure
    fork.close
  end
end

# The fork as v1.68.0's `Fork.write!` wrote it: the same notes, and no
# `fork_of` pin (master a568506a's fork.cr differs from F2a's only in that
# write). Its tree is recomputed in the fork, and home's record of it --
# the row and the `fork:` pin -- is pointed at that tree, as v1.68.0 would
# have left it.
private def v1_68!(home : Burl::Database, fork_path : String, copy_id : String) : String
  root = ""
  in_fork(fork_path) do |fork, _|
    Burl::FileSettings.new(fork.db, fork.merkle).unset!("fork_of")
    root = fork.merkle.root_hash
    fork.db.exec("UPDATE published_copies SET fork_root = :r WHERE copy_id = :c", Burl::Merkle.bin(root), copy_id)
    fork.merkle.pin!("fork:#{copy_id}", root)
  end
  home.db.exec("ATTACH DATABASE :p AS v168", fork_path)
  begin
    home.db.exec("INSERT OR IGNORE INTO objects SELECT * FROM v168.objects")
    home.db.exec("INSERT OR IGNORE INTO object_edges SELECT * FROM v168.object_edges")
  ensure
    home.db.exec("DETACH DATABASE v168")
  end
  home.db.exec("UPDATE published_copies SET fork_root = :r WHERE copy_id = :c", Burl::Merkle.bin(root), copy_id)
  home.merkle.pin!("fork:#{copy_id}", root)
  home.db.exec("DELETE FROM merkle_roots WHERE name = :n", "fork-written:#{copy_id}")
  home.save
  root
end

describe "a fork's linked notes and its folder (plan 412, F2b)" do
  it "deletes a linked note at home when the fork deletes it" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) { |fork, notes| notes.delete(note_titled(fork, "Roadmap").id) }
      home.save
      home.import_report(fork_path).notes.map { |c| {c.kind, c.title} }.should eq([{"deleted", "Roadmap"}])
      home.import_from!(fork_path)
      note_titled?(home, "Roadmap").should be_nil
      note_titled(home, "Design").parent_id.should eq(note_titled(home, "Product").id)
    end
  end

  it "deletes every linked note at home when the fork deletes the folder" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) { |fork, notes| notes.delete(note_titled(fork, Burl::Fork::LINKED_FOLDER).id) }
      home.save
      home.import_report(fork_path).notes.map { |c| {c.kind, c.title} }.sort
        .should eq([{"deleted", "Design"}, {"deleted", "Roadmap"}])
      home.import_from!(fork_path)
      note_titled?(home, "Roadmap").should be_nil
      note_titled?(home, "Design").should be_nil
      note_titled(home, "Product").should_not be_nil
    end
  end

  it "keeps a linked note home edited meanwhile, as a copy's drain would" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) { |fork, notes| notes.delete(note_titled(fork, "Roadmap").id) }
      edit(home, "Roadmap", "roadmap line, edited at home")
      home.save
      home.import_from!(fork_path)
      note_titled(home, "Roadmap").body.should start_with("roadmap line, edited at home")
      note_titled(home, "Roadmap").parent_id.should eq(note_titled(home, "Product").id)
    end
  end

  # BUG DELETEOVERMOVE (plan 280): a deletion wins over a move alone
  # (Paul, 2026-10-31: "Deletion wins").
  it "deletes a linked note home only moved, when the fork deletes it" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) { |fork, notes| notes.delete(note_titled(fork, "Roadmap").id) }
      notes = Burl::Notes.new(home.db)
      left = note_titled(home, "Left out")
      notes.move(note_titled(home, "Roadmap").id, left.id, notes.next_sort_key(left.id))
      note_titled(home, "Roadmap").parent_id.should eq(left.id)
      home.save
      home.import_report(fork_path).notes.map { |c| {c.kind, c.title} }.should eq([{"deleted", "Roadmap"}])
      home.import_from!(fork_path)
      note_titled?(home, "Roadmap").should be_nil
    end
  end

  it "deletes a carried note home only moved, when the fork deletes it" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) { |fork, notes| notes.delete(note_titled(fork, "Plan child").id) }
      notes = Burl::Notes.new(home.db)
      rules = note_titled(home, "Rules")
      notes.move(note_titled(home, "Plan child").id, rules.id, notes.next_sort_key(rules.id))
      note_titled(home, "Plan child").parent_id.should eq(rules.id)
      home.save
      home.import_report(fork_path).notes.map { |c| {c.kind, c.title} }.should eq([{"deleted", "Plan child"}])
      home.import_from!(fork_path)
      note_titled?(home, "Plan child").should be_nil
    end
  end

  it "moves a linked note at home when the fork moves it out of the folder" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) do |fork, notes|
        plan = note_titled(fork, "Plan")
        notes.move(note_titled(fork, "Roadmap").id, plan.id, notes.next_sort_key(plan.id))
      end
      home.save
      home.import_from!(fork_path)
      note_titled(home, "Roadmap").parent_id.should eq(note_titled(home, "Plan").id)
      note_titled(home, "Design").parent_id.should eq(note_titled(home, "Product").id)
    end
  end

  it "keeps a linked note where home has it when the fork only reorders it in the folder" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) do |fork, notes|
        folder = note_titled(fork, Burl::Fork::LINKED_FOLDER)
        notes.move(note_titled(fork, "Roadmap").id, folder.id, notes.next_sort_key(folder.id))
      end
      home.save
      before = note_titled(home, "Roadmap")
      home.import_from!(fork_path)
      after = note_titled(home, "Roadmap")
      after.parent_id.should eq(before.parent_id)
      after.sort_key.should eq(before.sort_key)
    end
  end

  it "lands a note made inside the folder under the forked note, and never brings the folder home" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) do |fork, notes|
        notes.create(note_titled(fork, Burl::Fork::LINKED_FOLDER).id, "Made in the folder", body: "new")
      end
      home.save
      home.import_from!(fork_path)
      note_titled(home, "Made in the folder").parent_id.should eq(note_titled(home, "Plan").id)
      note_titled?(home, Burl::Fork::LINKED_FOLDER).should be_nil
    end
  end

  # Measured on F2a (ae63351e): a rename is theirs' edit of a note home
  # never had, which reads as home's deletion, and an edit beats a
  # deletion -- so the folder came home under its new name.
  it "never brings the folder home when the fork renames it" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) do |fork, notes|
        notes.rename(note_titled(fork, Burl::Fork::LINKED_FOLDER).id, "Links")
      end
      home.save
      home.import_from!(fork_path)
      note_titled?(home, "Links").should be_nil
      note_titled(home, "Roadmap").parent_id.should eq(note_titled(home, "Product").id)
    end
  end

  # The folder is found in the tree the fork was written as, which a
  # rename in the fork never touches -- also on a later drain, whose base
  # is the fork's tree at the last one and carries the new name.
  it "still finds the renamed folder on a later drain" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) do |fork, notes|
        notes.rename(note_titled(fork, Burl::Fork::LINKED_FOLDER).id, "Links")
        edit(fork, "Plan child", "child line, edited in the fork")
      end
      home.save
      home.import_from!(fork_path)
      home.save
      in_fork(fork_path) { |fork, notes| notes.delete(note_titled(fork, "Roadmap").id) }
      home.import_from!(fork_path)
      note_titled?(home, "Roadmap").should be_nil
      note_titled?(home, "Links").should be_nil
    end
  end

  # The control for the folder rules: a note home lacks that is not the
  # folder -- one the fork made at its top level -- still comes home.
  it "control: brings home a note the fork made at its own top level" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) { |_, notes| notes.create(nil, "Made at the top", body: "new") }
      home.save
      home.import_from!(fork_path)
      note_titled(home, "Made at the top").parent_id.should be_nil
    end
  end

  # Both sides changed a linked note, so the drain merges it field by
  # field from the objects: home's edit stays, the fork's move out of the
  # folder wins, and nothing is queued about where it sits.
  it "moves a linked note home edited, when the fork moves it out of the folder" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) do |fork, notes|
        plan = note_titled(fork, "Plan")
        notes.move(note_titled(fork, "Roadmap").id, plan.id, notes.next_sort_key(plan.id))
      end
      edit(home, "Roadmap", "roadmap line, edited at home")
      home.save
      home.import_from!(fork_path)
      roadmap = note_titled(home, "Roadmap")
      roadmap.parent_id.should eq(note_titled(home, "Plan").id)
      roadmap.body.should start_with("roadmap line, edited at home")
      Burl::Conflicts.pending(home).should be_empty
    end
  end

  # ...and one the fork left in the folder keeps home's placement, with
  # nothing queued, when both sides edited it.
  it "keeps a linked note where home has it when both sides edited it in place" do
    with_fork do |home, fork_path, _|
      in_fork(fork_path) { |fork, notes| notes.rename(note_titled(fork, "Roadmap").id, "Roadmap, renamed in the fork") }
      edit(home, "Roadmap", "roadmap line, edited at home")
      home.save
      home.import_from!(fork_path)
      roadmap = note_titled(home, "Roadmap, renamed in the fork")
      roadmap.parent_id.should eq(note_titled(home, "Product").id)
      Burl::Conflicts.pending(home).should be_empty
    end
  end
end

describe "a fork v1.68.0 wrote, with no fork_of pin (plan 412, F2b)" do
  # A v1.68.0 fork has no `fork-written:` pin. Its first drain here pins
  # the tree it was written as, so a folder the fork renamed before that
  # drain is still found after both files have compacted.
  it "keeps finding a folder renamed before the first drain, after both files compact" do
    with_fork do |home, fork_path, copy_id|
      written = v1_68!(home, fork_path, copy_id)
      in_fork(fork_path) do |fork, notes|
        notes.rename(note_titled(fork, Burl::Fork::LINKED_FOLDER).id, "Links")
        edit(fork, "Plan child", "child line, edited in the fork")
      end
      home.import_from!(fork_path)
      home.save
      home.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
        checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0)
      in_fork(fork_path) do |fork, notes|
        notes.delete(note_titled(fork, "Roadmap").id)
        fork.save
        fork.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
          checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0)
        fork.db.query_one?("SELECT 1 FROM objects WHERE hash = :h", Burl::Merkle.bin(written), as: Int64).should be_nil
      end
      home.merkle.root_hash_named("fork-written:#{copy_id}").should eq(written)
      home.import_from!(fork_path)
      note_titled?(home, "Roadmap").should be_nil
      note_titled?(home, "Links").should be_nil
    end
  end

  it "deletes the forked note at home when the fork deletes it, found from home's record" do
    with_fork do |home, fork_path, copy_id|
      v1_68!(home, fork_path, copy_id)
      in_fork(fork_path) { |fork, notes| notes.delete(note_titled(fork, "Plan").id) }
      home.import_report(fork_path).notes.map { |c| {c.kind, c.title} }.sort
        .should eq([{"deleted", "Plan"}, {"deleted", "Plan child"}, {"deleted", "Second child"}])
      home.import_from!(fork_path)
      note_titled?(home, "Plan").should be_nil
      note_titled(home, "Rules").should_not be_nil
    end
  end

  it "deletes a linked note at home when the fork deletes it" do
    with_fork do |home, fork_path, copy_id|
      v1_68!(home, fork_path, copy_id)
      in_fork(fork_path) { |fork, notes| notes.delete(note_titled(fork, "Roadmap").id) }
      home.import_from!(fork_path)
      note_titled?(home, "Roadmap").should be_nil
    end
  end

  it "names the forked note in the preview" do
    with_fork do |home, fork_path, copy_id|
      v1_68!(home, fork_path, copy_id)
      in_fork(fork_path) { |fork, _| edit(fork, "Plan child", "child line, edited in the fork") }
      home.import_report(fork_path).fork.not_nil!.note_title.should eq("Plan")
    end
  end

  # The fixture is what it says: the fork carries no `fork_of`.
  it "control: the v1.68.0 fixture carries no fork_of" do
    with_fork do |home, fork_path, copy_id|
      v1_68!(home, fork_path, copy_id)
      in_fork(fork_path) do |fork, _|
        Burl::FileSettings.new(fork.db, fork.merkle).get("fork_of").should be_nil
      end
    end
  end
end

describe "a fork whose folder cannot be identified (plan 412, F2b)" do
  # A fork that names its note (F2a's `fork_of`) drained first by a home
  # before F2b, which kept no `fork-written:` pin. Home compacted after
  # it, and so did the fork -- a drain adopts the fork's objects, so while
  # the fork still holds the tree it was written as, home gets it back --
  # so that tree is gone from both files. The fork had renamed its folder
  # before that drain, so no tree home holds names it. A deletion of a
  # linked note then stays at home, as before F2b, and the preview says
  # why.
  it "leaves linked notes alone and says so" do
    with_fork do |home, fork_path, copy_id|
      written = Burl::Merkle.hex(home.db.query_one(
        "SELECT fork_root FROM published_copies WHERE copy_id = :c", copy_id, as: Bytes))
      in_fork(fork_path) do |fork, notes|
        notes.rename(note_titled(fork, Burl::Fork::LINKED_FOLDER).id, "Links")
        edit(fork, "Plan child", "child line, edited in the fork")
      end
      home.import_from!(fork_path)
      home.db.exec("DELETE FROM merkle_roots WHERE name = :n", "fork-written:#{copy_id}")
      home.save
      home.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
        checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0)
      in_fork(fork_path) do |fork, notes|
        notes.delete(note_titled(fork, "Roadmap").id)
        fork.save
        fork.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
          checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0)
        fork.db.query_one?("SELECT 1 FROM objects WHERE hash = :h", Burl::Merkle.bin(written), as: Int64).should be_nil
      end
      # The fixture fired: the tree the fork was written as is gone here too.
      home.db.query_one?("SELECT 1 FROM objects WHERE hash = :h", Burl::Merkle.bin(written), as: Int64).should be_nil

      report = home.import_report(fork_path)
      report.fork.not_nil!.linked_unidentified.should be_true
      home.import_from!(fork_path)
      note_titled(home, "Roadmap").parent_id.should eq(note_titled(home, "Product").id)
    end
  end
end

describe "what is not a fork (plan 412, F2b)" do
  # A whole-notebook copy of a notebook with one top-level note looks,
  # tree for tree, like a fork of that note with nothing linked. A copy
  # never re-roots a note, and that note is at home's top level, so it is
  # not taken for a fork: the preview says "a copy", and no tree is pinned
  # for it.
  it "control: a Save As copy of a one-root notebook is not a fork" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      only = notes.create(nil, "Only", body: "only line")
      notes.create(only.id, "Under it", body: "under line")
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        in_fork(copy_path) { |copy, _| edit(copy, "Under it", "under line, edited in the copy") }
        home.import_report(copy_path).fork.should be_nil
        home.import_from!(copy_path)
        home.db.scalar("SELECT count(*) FROM merkle_roots WHERE name LIKE 'fork-written:%'").should eq(0)
      end
    end
  end

  it "pins the tree a fork was written as at its first drain" do
    with_fork do |home, fork_path, copy_id|
      in_fork(fork_path) { |fork, _| edit(fork, "Plan child", "child line, edited in the fork") }
      home.merkle.root_hash_named("fork-written:#{copy_id}").should be_nil
      home.import_from!(fork_path)
      home.merkle.root_hash_named("fork-written:#{copy_id}").should_not be_nil
    end
  end

  # Found here as BUG FORGETFK: until v30 every drain's `imports` row
  # referenced the `published_copies` row, so forgetting a drained fork
  # raised FOREIGN KEY constraint failed.
  it "forget releases the tree a fork was written as" do
    with_fork do |home, fork_path, copy_id|
      in_fork(fork_path) { |fork, _| edit(fork, "Plan child", "child line, edited in the fork") }
      home.import_from!(fork_path)
      home.merkle.root_hash_named("fork-written:#{copy_id}").should_not be_nil
      home.forget_copy!(copy_id).should be_true
      home.merkle.root_hash_named("fork-written:#{copy_id}").should be_nil
    end
  end
end

# burl-support's K1 on F2b: two whole-notebook copies shaped like a fork
# with nothing linked. Neither has the folder, so neither is a fork, and
# the preview says nothing about linked notes.
describe "a whole-notebook copy shaped like a fork (plan 412, F2b)" do
  it "is not a fork when home has since nested the copy's one top-level note" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      root = notes.create(nil, "Root", body: "root line")
      notes.create(root.id, "Under root", body: "under line")
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        top = notes.create(nil, "Top", body: "top line")
        notes.move(root.id, top.id, notes.next_sort_key(top.id))
        home.save
        in_fork(copy_path) { |copy, _| edit(copy, "Under root", "under line, edited in the copy") }
        report = home.import_report(copy_path)
        report.fork.should be_nil
        home.import_from!(copy_path)
        note_titled(home, "Under root").body.should eq("under line, edited in the copy")
        home.db.scalar("SELECT count(*) FROM merkle_roots WHERE name LIKE 'fork-written:%'").should eq(0)
      end
    end
  end

  it "is not a fork after compaction, with a note home deleted still in the copy" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      a = notes.create(nil, "A", body: "a line")
      notes.create(a.id, "Under A", body: "under line")
      b = notes.create(nil, "B", body: "b line")
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        notes.delete(b.id)
        n = notes.create(nil, "N", body: "n line")
        notes.move(a.id, n.id, notes.next_sort_key(n.id))
        home.save
        in_fork(copy_path) { |copy, _| edit(copy, "Under A", "under line, edited once") }
        home.import_from!(copy_path)
        home.save
        keep_none = {history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
                     checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0}
        home.compact!(**keep_none)
        in_fork(copy_path) do |copy, _|
          edit(copy, "Under A", "under line, edited twice")
          copy.save
          copy.compact!(**keep_none)
        end
        report = home.import_report(copy_path)
        report.fork.should be_nil
        home.import_from!(copy_path)
        note_titled(home, "Under A").body.should eq("under line, edited twice")
      end
    end
  end
end

# burl-support's C-a on F2b: a fork carries a linked note without its
# children. Measured as first built, deleting it in the fork deleted it at
# home and lifted its children there to its parent. Paul ruled it on plan
# 412's item-3 follow-up, 2026-10-31: "Keep it at home". A linked note
# with a note under it at home that the fork never carried stays at home,
# and the preview says so.
describe "a linked note with children at home (plan 412, F2b)" do
  it "stays at home, with a row saying why, when the fork never carried its children" do
    with_fork do |home, fork_path, _|
      notes = Burl::Notes.new(home.db)
      notes.create(note_titled(home, "Roadmap").id, "Roadmap detail", body: "detail line")
      home.save
      in_fork(fork_path) { |fork, fork_notes| fork_notes.delete(note_titled(fork, "Roadmap").id) }
      home.import_report(fork_path).notes.map { |c| {c.kind, c.title} }
        .should eq([{"kept", "Roadmap -- has notes under it the fork never saw"}])
      home.import_from!(fork_path)
      note_titled(home, "Roadmap").parent_id.should eq(note_titled(home, "Product").id)
      note_titled(home, "Roadmap detail").parent_id.should eq(note_titled(home, "Roadmap").id)
    end
  end

  # The other construction: the note under it is one the fork carried --
  # Design, linked too, sits under Roadmap at home -- so the fork held all
  # of it and the deletion reaches home.
  it "is deleted at home when the fork carried every note under it" do
    with_test_db do |home|
      seed(home)
      notes = Burl::Notes.new(home.db)
      roadmap = note_titled(home, "Roadmap")
      notes.move(note_titled(home, "Design").id, roadmap.id, notes.next_sort_key(roadmap.id))
      home.save
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path)
        in_fork(fork_path) { |fork, fork_notes| fork_notes.delete(note_titled(fork, "Roadmap").id) }
        home.import_report(fork_path).notes.map(&.kind).should_not contain("kept")
        home.import_from!(fork_path)
        note_titled?(home, "Roadmap").should be_nil
        note_titled(home, "Design").should_not be_nil
      end
    end
  end
end
