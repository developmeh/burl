require "./spec_helper"
require "../src/burl/cli"

# BUG MERKLEORPHAN (plan 280, note 970). A note that is unmatched at its
# own level on both sides of a diff -- at the top in one tree, under a
# note only the other tree has -- pairs up only after `Merkle::Diff`
# expands a level down, and expanding put its children among the
# unmatched. They stayed there after the note paired, and were reported
# Removed (or Added) beside their real comparison. On a drain that
# deleted them at home.
#
# Files at rest, as `cli_spec.cr` keeps them, so the same fixture can be
# drained through `Database#import_from!` and through `burl-backend
# merge`.

private record Run, status : Int32, stdout : String, stderr : String

private def cli(*argv : String) : Run
  captured_out, captured_err = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv.to_a, captured_out, captured_err)
  Run.new(status, captured_out.to_s, captured_err.to_s)
end

private def editing(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db, Burl::Notes.new(db.db)
  ensure
    db.save
    db.close
  end
end

private def reading(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def titles(db : Burl::Database) : Array(String)
  Burl::Notes.new(db.db).all.map(&.title).sort
end

private def parent_title(db : Burl::Database, title : String) : String?
  note = note_titled(db, title)
  note.parent_id.try { |id| Burl::Notes.new(db.db).find(id).not_nil!.title }
end

private def set_first_line(db : Burl::Database, title : String, text : String) : Nil
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(note_titled(db, title).id)[0].stable_id, text)
end

# Home: Holder > Plan > Plan child, Second child; a published copy of it.
private def with_copy(&)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      home = Burl::Database.create(home_path)
      notes = Burl::Notes.new(home.db)
      holder = notes.create(nil, "Holder", body: "holder line")
      plan = notes.create(holder.id, "Plan", body: "plan line")
      notes.create(plan.id, "Plan child", body: "child line")
      notes.create(plan.id, "Second child", body: "second line")
      home.save
      home.publish_copy_to(copy_path)
      home.close
      yield home_path, copy_path
    end
  end
end

# The copy makes Wrapper at the top and moves Holder under it. Holder is
# then at the top in the base and under a note the base lacks in theirs.
private def wrap_in_copy(copy_path : String) : Nil
  editing(copy_path) do |db, notes|
    wrapper = notes.create(nil, "Wrapper", body: "wrapper line")
    notes.move(note_titled(db, "Holder").id, wrapper.id, notes.next_sort_key(wrapper.id))
  end
end

private ALL = ["Holder", "Plan", "Plan child", "Second child"]

describe "a note moved under a parent the other side lacks (BUG MERKLEORPHAN)" do
  it "keeps its children at home when the copy did the move, through import_from!" do
    with_copy do |home_path, copy_path|
      wrap_in_copy(copy_path)
      editing(home_path) do |home, _|
        report = home.import_report(copy_path)
        report.notes.map { |c| {c.kind, c.title} }.sort
          .should eq([{"created", "Wrapper"}, {"moved", "Holder"}])
        home.import_from!(copy_path)
        titles(home).should eq((ALL + ["Wrapper"]).sort)
        parent_title(home, "Holder").should eq("Wrapper")
        parent_title(home, "Plan child").should eq("Plan")
      end
    end
  end

  it "keeps its children at home when the copy did the move, through burl-backend merge" do
    with_copy do |home_path, copy_path|
      wrap_in_copy(copy_path)
      cli("merge", home_path, copy_path).status.should eq(Burl::CLI::OK)
      reading(home_path) do |home|
        titles(home).should eq((ALL + ["Wrapper"]).sort)
        parent_title(home, "Second child").should eq("Plan")
      end
    end
  end

  it "reports a child edited under the moved note once, as a change" do
    with_copy do |home_path, copy_path|
      wrap_in_copy(copy_path)
      editing(copy_path) { |db, _| set_first_line(db, "Plan child", "child line, edited in the copy") }
      editing(home_path) do |home, _|
        report = home.import_report(copy_path)
        report.notes.none? { |c| c.kind == "deleted" }.should be_true
        report.blocks.map(&.note_title).should eq(["Plan child"])
        home.import_from!(copy_path)
        note_titled(home, "Plan child").body.should eq("child line, edited in the copy")
      end
    end
  end

  # The same shape on home's side: home moved the subtree, the copy edited
  # a child. The home-side diff must not read home as having deleted it.
  it "takes the copy's edit to a child when home did the move" do
    with_copy do |home_path, copy_path|
      wrap_in_copy(home_path)
      editing(copy_path) { |db, _| set_first_line(db, "Plan child", "child line, edited in the copy") }
      editing(home_path) do |home, _|
        home.import_from!(copy_path)
        titles(home).should eq((ALL + ["Wrapper"]).sort)
        note_titled(home, "Plan child").body.should eq("child line, edited in the copy")
        parent_title(home, "Holder").should eq("Wrapper")
        Burl::Conflicts.pending(home).should be_empty
      end
    end
  end

  # The mirror image: the copy moves Plan out of Holder to the top and
  # deletes Holder. Plan is under Holder in the base and at the top in
  # theirs, so it pairs late from the other direction, and its children
  # were reported Added -- a create of notes home already has.
  it "moves a subtree out of a parent the copy deleted without creating its children again" do
    with_copy do |home_path, copy_path|
      editing(copy_path) do |db, notes|
        notes.move(note_titled(db, "Plan").id, nil, notes.next_sort_key(nil))
        notes.delete(note_titled(db, "Holder").id)
      end
      editing(home_path) do |home, _|
        report = home.import_report(copy_path)
        report.notes.map { |c| {c.kind, c.title} }.sort
          .should eq([{"deleted", "Holder"}, {"moved", "Plan"}])
        home.import_from!(copy_path)
        titles(home).should eq(["Plan", "Plan child", "Second child"])
        parent_title(home, "Plan").should be_nil
        parent_title(home, "Plan child").should eq("Plan")
      end
    end
  end
end

# The generated case. One database, its tree pinned as the base, then a
# random run of creates, moves (under new and old notes, and to the top),
# deletes and edits. The truth is read off the rows before and after, not
# off the tree: a note is Removed when its stable id is gone, Added when
# it is new, and Modified when its parent, place, title or lines differ.
#
# Every seed is printed in the failure, and MERKLE_ORPHAN_SEED runs one.

private alias Row = {String?, String, String, String}

private def rows(db : Burl::Database) : Hash(String, Row)
  by_id = {} of Int64 => String
  db.db.query("SELECT id, stable_id FROM notes") do |rs|
    rs.each { by_id[rs.read(Int64)] = rs.read(String) }
  end
  found = {} of String => Row
  Burl::Notes.new(db.db).all(including_views: true).each do |note|
    lines = Burl::Blocks.new(db.db).of(note.id).map { |b| "#{b.stable_id}=#{b.text}" }.join("\n")
    found[note.stable_id] = {note.parent_id.try { |p| by_id[p] }, note.sort_key, note.title, lines}
  end
  found
end

private def descendant?(notes : Burl::Notes, id : Int64, of ancestor : Int64) : Bool
  while note = notes.find(id)
    return true if note.id == ancestor
    id = note.parent_id || return false
  end
  false
end

private def scramble(db : Burl::Database, random : Random, steps : Int32) : Nil
  notes = Burl::Notes.new(db.db)
  steps.times do |step|
    all = notes.all
    break if all.empty?
    pick = all.sample(random)
    case random.rand(5)
    when 0
      notes.create(random.rand(3) == 0 ? nil : pick.id, "made #{step}", body: "new #{step}")
    when 1
      # The bug's shape: a new note, and an old one moved under it.
      fresh = notes.create(random.rand(2) == 0 ? nil : all.sample(random).id, "wrap #{step}")
      next if descendant?(notes, fresh.id, of: pick.id)
      notes.move(pick.id, fresh.id, notes.next_sort_key(fresh.id))
    when 2
      target = random.rand(3) == 0 ? nil : all.sample(random).id
      next if target && descendant?(notes, target, of: pick.id)
      notes.move(pick.id, target, notes.next_sort_key(target))
    when 3
      notes.delete(pick.id)
    else
      lines = Burl::Blocks.new(db.db).of(pick.id)
      Burl::Blocks.new(db.db).set_text(lines[0].stable_id, "edited #{step}") unless lines.empty?
    end
  end
end

private def check_seed(seed : Int64) : Nil
  with_test_db do |db|
    random = Random.new(seed)
    notes = Burl::Notes.new(db.db)
    made = [] of Int64
    (4 + random.rand(12)).times do |i|
      parent = made.empty? || random.rand(4) == 0 ? nil : made.sample(random)
      made << notes.create(parent, "n#{i}", body: "line #{i}").id
    end
    db.merkle.pin!("generated-base")
    base_root = db.merkle.root_hash_named("generated-base").not_nil!
    before = rows(db)
    scramble(db, random, 1 + random.rand(6))
    after = rows(db)

    changes = Burl::Merkle::Diff.between_roots(db.merkle, base_root, db.merkle, db.merkle.root_hash)
    seen = changes.map(&.stable_id)
    dup = seen.tally.select { |_, n| n > 1 }.keys
    removed = changes.select(&.kind.removed?).map(&.stable_id).sort
    added = changes.select(&.kind.added?).map(&.stable_id).sort
    modified = changes.select(&.kind.modified?).map(&.stable_id).sort
    want_removed = (before.keys - after.keys).sort
    want_added = (after.keys - before.keys).sort
    want_modified = (before.keys & after.keys).select { |sid| before[sid] != after[sid] }.sort

    unless dup.empty? && removed == want_removed && added == want_added && modified == want_modified
      fail "seed #{seed} (rerun with MERKLE_ORPHAN_SEED=#{seed}): reported twice #{dup}; " \
           "removed #{removed} want #{want_removed}; added #{added} want #{want_added}; " \
           "modified #{modified} want #{want_modified}"
    end
  end
end

describe "Merkle::Diff on generated trees (BUG MERKLEORPHAN)" do
  it "reports every note once, and Removed only for a note that is gone" do
    seeds = ENV["MERKLE_ORPHAN_SEED"]?.try { |s| [s.to_i64] } || (1_i64..300_i64).to_a
    seeds.each { |seed| check_seed(seed) }
  end
end
