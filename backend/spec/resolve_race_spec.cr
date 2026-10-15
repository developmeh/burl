require "./spec_helper"

# Plan 280's backlog (burl-ff, 2026-10-14, break pass on lane-280cd): a
# resolver that loses the claim must not have written its answer. Two
# resolvers -- the panel and `burl-backend resolve` -- answer one row
# differently; the note must hold the text of the answer the queue
# records, never the other one's.
#
# The race is made deterministic: the other resolver's claim is injected
# into the losing `#resolve!` just after its read of the open rows (the
# read that decided the row was open), which is the window two real
# resolvers interleave in. It is off (nil) everywhere but here.
module RaceInjection
  class_property winner : Proc(Nil)? = nil
  class_property fired = 0
end

module Burl::Conflicts
  def self.pending(db : Database) : Array(Pending)
    rows = previous_def
    if win = RaceInjection.winner
      RaceInjection.winner = nil
      win.call
      RaceInjection.fired += 1
    end
    rows
  end
end

# Home and its copy, forked, with one conflict queued by `edit`'s two
# halves (copy first, then home), and the row.
private def with_one_conflict(edit : Proc(Burl::Database, Bool, Nil), &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      note = notes.create(nil, "Alpha", body: "one")
      Burl::Guidance.new(home.db).set(note.id, ["a rule"])
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        edit.call(copy, true)
      ensure
        copy.save
        copy.close
      end
      edit.call(home, false)
      home.save
      home.import_from!(copy_path).conflict_count.should eq(1)
      rows = home.pending_conflicts
      rows.size.should eq(1)
      yield home, rows.first
    end
  end
end

private def alpha(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == "Alpha" }
end

private def block_text(db : Burl::Database) : String
  Burl::Blocks.new(db.db).of(alpha(db).id)[0].text
end

private def guidance_text(db : Burl::Database) : String
  Burl::Guidance.new(db.db).of(alpha(db).id)[0].text
end

# The loser answers `answer` while the winner's `Mine` lands first; the
# loser is told, and the queue records Mine.
private def lose_race(home : Burl::Database, row : Burl::Conflicts::Pending,
                      answer : Burl::Conflicts::Resolution, edited : String? = nil) : Nil
  RaceInjection.fired = 0
  RaceInjection.winner = -> {
    Burl::Conflicts.claim_resolution!(home, row.id, Burl::Conflicts::Resolution::Mine).should be_true
    nil
  }
  expect_raises(Burl::Conflicts::Error, /resolved by another writer/) do
    Burl::Conflicts.resolve!(home, row.id, answer, edited)
  end
  RaceInjection.fired.should eq(1)
  home.db.scalar("SELECT resolution FROM merge_conflicts WHERE id = ?", row.id).should eq("mine")
end

describe "two resolvers answering one conflict differently (plan 280 backlog, after #415)" do
  block_edit = ->(db : Burl::Database, copy : Bool) {
    blocks = Burl::Blocks.new(db.db)
    blocks.set_text(blocks.of(alpha(db).id)[0].stable_id, copy ? "THEIRS on the train" : "MINE at the desk")
    nil
  }

  it "leaves a block holding mine's text when a Theirs loses the claim" do
    with_one_conflict(block_edit) do |home, row|
      block_text(home).should eq("MINE at the desk")
      lose_race(home, row, Burl::Conflicts::Resolution::Theirs)
      block_text(home).should eq("MINE at the desk")
    end
  end

  it "leaves a block holding mine's text when an Edited loses the claim" do
    with_one_conflict(block_edit) do |home, row|
      lose_race(home, row, Burl::Conflicts::Resolution::Edited, "typed in the resolver [[Alpha]]")
      block_text(home).should eq("MINE at the desk")
      # ...and no edge from the losing text's link either.
      home.db.scalar("SELECT COUNT(*) FROM links").should eq(0)
    end
  end

  it "leaves a guidance line holding mine's text when a Theirs loses the claim" do
    guidance_edit = ->(db : Burl::Database, copy : Bool) {
      g = Burl::Guidance.new(db.db)
      g.set_line(g.of(alpha(db).id)[0].stable_id, copy ? "theirs rewrote this rule" : "mine rewrote it")
      nil
    }
    with_one_conflict(guidance_edit) do |home, row|
      row.guidance?.should be_true
      lose_race(home, row, Burl::Conflicts::Resolution::Theirs)
      guidance_text(home).should eq("mine rewrote it")
    end
  end

  it "leaves a note's scalar as mine's when a Theirs loses the claim" do
    scalar_edit = ->(db : Burl::Database, copy : Bool) {
      Burl::Notes.new(db.db).set_extension(alpha(db).id, copy ? "cr" : "py")
      nil
    }
    with_one_conflict(scalar_edit) do |home, row|
      row.scalar?.should be_true
      alpha(home).extension.should eq("py")
      lose_race(home, row, Burl::Conflicts::Resolution::Theirs)
      alpha(home).extension.should eq("py")
    end
  end

  # The control: with no other resolver, the same answers land.
  it "applies a Theirs that wins (the control)" do
    with_one_conflict(block_edit) do |home, row|
      Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)
      block_text(home).should eq("THEIRS on the train")
    end
  end
end
