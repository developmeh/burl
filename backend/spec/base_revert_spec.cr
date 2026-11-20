require "./spec_helper"
require "../src/burl/cli"

# Plan 280, BUG BASEREVERT (lane-attachdrain-review, 2026-11-04; measured
# again on master 9cd0dfa7, 2026-11-20): a deletion that returns home's
# tree to an older tree the copy also holds is undone by the next drain.
# The copy is a snapshot (unstamped), so the drain discovers its base from
# the trees both files name. Home's revert writes new rows naming the old
# tree, and ranking by home's newest row picked that old tree as the base,
# so home's deletion read as "never happened" and the copy's older line
# came back.

# A home and an unstamped snapshot of it, with Alpha's history
# "one" -> "one\nadded" before the snapshot. Yields both paths and the
# two note ids.
private def with_snapshot_pair(&)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      db = Burl::Database.create(home_path)
      alpha = beta = 0_i64
      begin
        notes = Burl::Notes.new(db.db)
        alpha = notes.create(nil, "Alpha", body: "one").id
        beta = notes.create(nil, "Beta", body: "b").id
        db.save
        notes.set_body(alpha, "one\nadded")
        db.save
      ensure
        db.close
      end
      Burl::CLI.run(["snapshot", home_path, copy_path], IO::Memory.new, IO::Memory.new).should eq(Burl::CLI::OK)
      yield home_path, copy_path, alpha, beta
    end
  end
end

private def write(path : String, id : Int64, body : String) : Nil
  db = Burl::Database.open(path)
  begin
    Burl::Notes.new(db.db).set_body(id, body)
    db.save
  ensure
    db.close
  end
end

private def drained(home_path : String, copy_path : String, & : Burl::Notes ->) : Nil
  home = Burl::Database.open(home_path)
  begin
    home.import_from!(copy_path)
    yield Burl::Notes.new(home.db)
  ensure
    home.close
  end
end

describe "a drain's discovered base (plan 280, BUG BASEREVERT)" do
  it "keeps a deletion that returned home's tree to one the copy also holds" do
    with_snapshot_pair do |home, copy, alpha, beta|
      write(home, alpha, "one")          # home deletes "added": its tree is the older one again
      write(copy, beta, "b edited in B") # the copy changes something else
      drained(home, copy) do |notes|
        notes.find(alpha).not_nil!.body.should eq("one")
        notes.find(beta).not_nil!.body.should eq("b edited in B")
      end
    end
  end

  # The mirror: the copy is the side that went back. Its deletion arrives.
  it "brings home a deletion the copy made back to an older shared tree" do
    with_snapshot_pair do |home, copy, alpha, beta|
      write(copy, alpha, "one")
      write(home, beta, "b edited at home")
      drained(home, copy) do |notes|
        notes.find(alpha).not_nil!.body.should eq("one")
        notes.find(beta).not_nil!.body.should eq("b edited at home")
      end
    end
  end

  # The control: when the copy really did change Alpha after the snapshot,
  # its edit still arrives.
  it "still brings home an edit the copy made after the snapshot" do
    with_snapshot_pair do |home, copy, alpha, _beta|
      write(copy, alpha, "one\nadded\nmore from B")
      drained(home, copy) do |notes|
        notes.find(alpha).not_nil!.body.should eq("one\nadded\nmore from B")
      end
    end
  end
end
