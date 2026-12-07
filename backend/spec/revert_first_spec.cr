require "./spec_helper"
require "../src/burl/cli"

# REVERT-FIRST (burl-coordinator, 2026-12-07; found building MR-UNDO, plan
# 280): reverting a copy's first drain used to clear home's consumed
# record. The next drain was then a first drain again, which needs the
# copy's fork pin to equal home's, and a writable copy had advanced its
# own pin on that first drain: "fork pins disagree ... no common root",
# for good. Helpers are prefixed `rvf_`, since every backend spec shares
# one binary.

private def rvf_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |note| note.title == title }
end

private def rvf_set(db : Burl::Database, title : String, text : String) : Nil
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(rvf_note(db, title).id).first.stable_id, text)
end

private def rvf_first(db : Burl::Database, title : String) : String
  Burl::Blocks.new(db.db).of(rvf_note(db, title).id).first.text
end

private def rvf_copy(path : String, &)
  copy = Burl::Database.open(path)
  begin
    yield copy
  ensure
    copy.save
    copy.close
  end
end

# Home with Alpha, a writable copy of it that edits Alpha, drained once
# and that drain reverted.
private def rvf_reverted(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
      home.save
      home.publish_copy_to(copy_path)
      rvf_copy(copy_path) { |copy| rvf_set(copy, "Alpha", "one, the copy's") }
      id = home.import_from!(copy_path).import_id.not_nil!
      rvf_first(home, "Alpha").should eq("one, the copy's")
      home.revert_to!(home.merkle.roots("history").find! { |r| r.reason == "import #{id}" }.name)
      rvf_first(home, "Alpha").should eq("one")
      yield home, copy_path
    end
  end
end

describe "Reverting a copy's first drain (REVERT-FIRST)" do
  it "lets the copy drain again, bringing its change back" do
    rvf_reverted do |home, copy_path|
      home.import_from!(copy_path)
      rvf_first(home, "Alpha").should eq("one, the copy's")
    end
  end

  it "still lists the copy as never drained" do
    rvf_reverted do |home, _copy_path|
      path = home.path
      home.save
      listed = IO::Memory.new
      Burl::CLI.run(["copies", path], listed, IO::Memory.new).should eq(Burl::CLI::OK)
      listed.to_s.should contain("never drained")
      listed.to_s.should_not contain("drained 20")
    end
  end

  # With the copy's history compacted away, the base chosen is the tree
  # both files still name, the copy's first drain, so the copy's new line
  # is contested and waits: asked, not lost and not refused.
  it "still drains after the copy compacted its history, asking about what both changed" do
    rvf_reverted do |home, copy_path|
      rvf_copy(copy_path) do |copy|
        rvf_set(copy, "Alpha", "one, again")
        copy.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
          checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0)
      end
      home.import_from!(copy_path).conflict_count.should eq(1)
      rvf_first(home, "Alpha").should eq("one")
      Burl::Conflicts.pending(home).map(&.theirs_text).should eq(["one, again"])
    end
  end
end
