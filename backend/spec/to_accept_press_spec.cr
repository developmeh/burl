require "./spec_helper"
require "../src/burl/to_accept_press"

# One press for the To accept list (REVIEW 3101): it accepts each text as
# the list showed it, all in one write, or none. Helpers are prefixed
# `tap_`, since every backend spec shares one binary.

private TAP_SCHEDULED = "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]"
private TAP_TODAY     = "2099-01-05"

private record TapCase, db : Burl::Database, notes : Burl::Notes, work : Burl::Note, plans : Burl::Note,
  tidy : Burl::Note do
  def guidance : Burl::Guidance
    Burl::Guidance.new(db.db)
  end

  def acceptance : Burl::Recipe::Acceptance
    Burl::Recipe::Acceptance.new(db.db, notes)
  end

  def press : Burl::ToAccept::Press
    Burl::ToAccept::Press.new(db.db, notes)
  end

  # What the list shows now: the two guidance notes, then the recipe.
  def shown : Array(Burl::ToAccept::Shown)
    guided = Burl::ToAccept.unaccepted_guidance(notes, guidance, Set{work.id, plans.id})
    list = Burl::ToAccept.read(notes, guided, acceptance, TAP_TODAY)
    (list.guidance + list.recipes).compact_map { |row| press.shown(row) }
  end

  def guidance_accepted?(note : Burl::Note) : Bool
    hash = guidance.hash_for(note.id) || return false
    guidance.accepted?(note.stable_id, hash)
  end

  def rows : Int64
    db.db.scalar("SELECT (SELECT count(*) FROM guidance_acceptance) + (SELECT count(*) FROM recipe_acceptance)").as(Int64)
  end
end

# Two notes with guidance and one recipe with a schedule, none accepted.
private def with_tap(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox")
    work = notes.create(nil, "Work")
    plans = notes.create(nil, "Plans")
    guidance = Burl::Guidance.new(db.db)
    guidance.set(work.id, ["Ask before you push."])
    guidance.set(plans.id, ["A plan has slices."])
    tidy = notes.create(nil, "Tidy", body: TAP_SCHEDULED, format: "recipe")
    yield TapCase.new(db, notes, work, plans, tidy)
  end
end

# Keys that sign `good` times and then cannot.
private class TapFailingKeys < Burl::AcceptSignature::Keys
  def initialize(@inner : Burl::AcceptSignature::Keys, @good : Int32)
  end

  def signing : Burl::Serve::HostKeyPair
    raise Burl::Serve::HostKey::Error.new("could not read its key") if @good <= 0
    @good -= 1
    @inner.signing
  end

  def checking : Burl::Serve::HostKeyPair?
    @inner.checking
  end
end

private def tap_keys(keys : Burl::AcceptSignature::Keys, &)
  saved = Burl::AcceptSignature.keys
  Burl::AcceptSignature.keys = keys
  begin
    yield
  ensure
    Burl::AcceptSignature.keys = saved
  end
end

describe Burl::ToAccept::Press do
  it "accepts every text the list showed, guidance and recipe, at one press" do
    with_tap do |c|
      shown = c.shown
      shown.map(&.note).should eq([c.work.id, c.plans.id, c.tidy.id])
      pressed = c.press.accept!(shown)
      pressed.accepted.should eq([c.work.id, c.plans.id, c.tidy.id])
      pressed.left.should be_empty
      c.guidance_accepted?(c.work).should be_true
      c.guidance_accepted?(c.plans).should be_true
      c.acceptance.accepted?(c.tidy.id).should be_true
      c.shown.should be_empty
    end
  end

  it "leaves out a guidance text that changed after it was shown, and accepts the rest" do
    with_tap do |c|
      shown = c.shown
      c.guidance.set(c.plans.id, ["A plan has slices.", "Push without asking."])
      pressed = c.press.accept!(shown)
      pressed.accepted.should eq([c.work.id, c.tidy.id])
      pressed.left.should eq([c.plans.id])
      c.guidance_accepted?(c.work).should be_true
      c.guidance_accepted?(c.plans).should be_false
      c.guidance.press(c.plans.stable_id).should be_nil
    end
  end

  it "leaves out a recipe whose text changed after it was shown" do
    with_tap do |c|
      shown = c.shown
      c.notes.set_body(c.tidy.id, TAP_SCHEDULED + "\n  Archive [[Work]]")
      pressed = c.press.accept!(shown)
      pressed.left.should eq([c.tidy.id])
      c.acceptance.accepted?(c.tidy.id).should be_false
      c.guidance_accepted?(c.work).should be_true
    end
  end

  it "leaves out a note that is gone, and one shown at another place among the signed writes" do
    with_tap do |c|
      shown = c.shown
      moved = shown.map { |one| one.note == c.work.id ? one.copy_with(top: one.top + 1) : one }
      c.notes.delete(c.tidy.id)
      pressed = c.press.accept!(moved)
      pressed.accepted.should eq([c.plans.id])
      pressed.left.should eq([c.work.id, c.tidy.id])
      c.guidance_accepted?(c.work).should be_false
    end
  end

  it "accepts nothing when this computer has no key to sign with" do
    with_tap do |c|
      shown = c.shown
      with_scratch_path(".file") do |blocker|
        File.write(blocker, "")
        tap_keys(Burl::AcceptSignature::FileKeys.new(File.join(blocker, "serve_host_key_ed25519"))) do
          error = expect_raises(Burl::AcceptSignature::NoKey) { c.press.accept!(shown) }
          error.message.to_s.should start_with("Not accepted: burl ")
        end
      end
      c.rows.should eq(0)
      c.shown.size.should eq(3)
    end
  end

  it "accepts nothing when a signature cannot be made part way through" do
    with_tap do |c|
      shown = c.shown
      # One read before the write window, one signature for Work, then none.
      tap_keys(TapFailingKeys.new(Burl::AcceptSignature.keys, 2)) do
        expect_raises(Burl::AcceptSignature::NoKey) { c.press.accept!(shown) }
      end
      c.rows.should eq(0)
      c.guidance_accepted?(c.work).should be_false
    end
  end

  it "gives nothing to press for a row of dated todo lines" do
    with_tap do |c|
      row = Burl::ToAccept::Row.new(c.tidy.id, c.tidy.stable_id, "Tidy", "1 line waits", c.tidy.id,
        Burl::ToAccept::Kind::Lines, "digest")
      c.press.shown(row).should be_nil
    end
  end

  it "shows a recipe by its text and every verb note it reaches, and guidance by its hash" do
    with_tap do |c|
      work, _, tidy = c.shown
      work.hash.should eq(c.guidance.hash_for(c.work.id))
      work.top.should eq(0)
      tidy.hash.should eq(c.acceptance.fingerprint(c.tidy.body)[0])
      tidy.reach.should eq(c.acceptance.fingerprint(c.tidy.body)[1])
    end
  end
end

describe "Burl::Guidance#accept! with what was shown" do
  it "writes no press when the text or its place is not what was shown" do
    with_tap do |c|
      hash = c.guidance.hash_for(c.work.id) || fail "Work has no guidance to hash"
      c.guidance.accept!(c.work.id, {"0" * 64, 0_i64}).should be_nil
      c.guidance.accept!(c.work.id, {hash, 1_i64}).should be_nil
      c.guidance.press(c.work.stable_id).should be_nil
      c.guidance.accept!(c.work.id, {hash, 0_i64}).should eq(hash)
      c.guidance_accepted?(c.work).should be_true
    end
  end
end
