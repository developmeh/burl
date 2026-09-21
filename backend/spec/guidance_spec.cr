require "./spec_helper"

# #525's storage, drain and revert slice.
#
# Paul's scope, 2026-09-12, was one question with two halves:
#
# > I want to poc the change hung off with history and merge. if that
# > turns out to be too hard we can flip back
#
# So: can an object of its own kind, hung off a note by a named field,
# **three-way merge on a drain** and **be reverted by `Checkout`**?
# Both answers are yes, and on 2026-09-21 Paul ruled that this shape
# lands. Everything else #525 describes — acceptance, the cascade, the
# `enable` pin, the MCP tool, the UI — is deliberately absent, and its
# absence is the scope of this slice rather than an omission.
#
# ## Why the fixtures go through the real verbs
#
# `import_spec.cr`'s rule, for its reason: the tiers are defined over
# **line identity**, so a fixture that minted identities by hand would
# prove nothing about the drain. `Guidance#set` replaces a document and
# re-mints every id; `Guidance#set_line` is the editor-shaped edit that
# keeps one. A merge fixture that reached for `#set` on both sides would
# leave the two with no line in common, the three-way tiers would never
# fire, and it would pass while testing nothing.
private DEVICE = "guidance-poc-device"

private def with_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      Burl::Guidance.new(home.db).set(note.id,
        ["prefer short sentences", "cite the ticket", "never guess a number"])
      home.save
      copy_id = home.publish_copy_to(copy_path)
      yield home, copy_path, copy_id
    end
  end
end

private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db), Burl::Guidance.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def guidance_of(db : Burl::Database, title : String) : Array(String)
  Burl::Guidance.new(db.db).of(note_titled(db, title).id).map(&.text)
end

private def guidance_line_sid(db : Burl::Database, title : String, index : Int32) : String
  Burl::Guidance.new(db.db).of(note_titled(db, title).id)[index].stable_id
end

describe "#525: guidance as an object hung off a note" do
  describe "the object" do
    # The premise everything else rests on. If guidance did not enter
    # the note's hash, the drain could not see it and `Checkout` would
    # have nothing to restore — both halves below would be testing a
    # feature that does not exist.
    it "enters the note's hash, so a guidance edit moves the tree" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        guidance = Burl::Guidance.new(db.db)
        merkle = Burl::Merkle.new(db.db)

        bare = merkle.hash_of(note.id)
        guidance.set(note.id, ["prefer short sentences"])
        with_guidance = merkle.hash_of(note.id)
        with_guidance.should_not eq(bare)

        # And the body did not move: this is a field of its own, not
        # text smuggled into the note.
        note_titled(db, "Alpha").body.should eq("one")
      end
    end

    it "is an object of kind 'guidance' that the note names in a field" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        Burl::Guidance.new(db.db).set(note.id, ["a", "b"])
        merkle = Burl::Merkle.new(db.db)

        object = merkle.note_guidance(merkle.hash_of(note.id).not_nil!)
        object.should_not be_nil
        object.not_nil!.blocks.size.should eq(2)
        merkle.object_kind(object.not_nil!.hash).should eq("guidance")

        # Its members are ordinary block objects, which is what buys the
        # line-level merge a scalar field could not have.
        object.not_nil!.blocks.each do |block_hash|
          merkle.object_kind(block_hash).should eq("block")
        end
      end
    end

    # A note with no guidance must serialise the way it did before the
    # field existed — a `-` marker and no object. Otherwise every note
    # in every file would acquire a guidance object on rehash, and the
    # store would grow by one object per note for a feature nobody used.
    it "costs a note without guidance nothing but a marker" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        merkle = Burl::Merkle.new(db.db)
        merkle.note_object(merkle.hash_of(note.id).not_nil!).guidance.should be_nil
        merkle.note_guidance(merkle.hash_of(note.id).not_nil!).should be_nil
      end
    end

    # The rebuild and the incremental path reach a note's guidance by
    # different queries — `#guidance_blob` per note against
    # `#all_guidance_blocks` in one — and they have to spell the same
    # bytes. This is the question `#consistent?` exists to ask.
    it "hashes identically through the incremental path and the rebuild" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        guidance = Burl::Guidance.new(db.db)
        a = notes.create(nil, "Alpha", body: "one")
        b = notes.create(nil, "Beta", body: "two")
        guidance.set(a.id, ["only on alpha"])
        guidance.set(b.id, ["only on beta", "second line"])
        Burl::Merkle.new(db.db).consistent?.should be_true
      end
    end
  end

  # ------------------------------------------------------------------
  # HALF 1: does it merge on a drain?
  # ------------------------------------------------------------------
  describe "the drain" do
    it "carries theirs' guidance edit when mine did not touch it" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, guidance|
          guidance.set_line(guidance_line_sid(copy, "Alpha", 1), "cite the ticket URL")
        end
        # Home moves elsewhere, so the merged tree is genuinely a merge
        # rather than theirs' tree adopted whole.
        Burl::Notes.new(home.db).rename(note_titled(home, "Alpha").id, "Alpha renamed")
        home.save

        result = home.import_from!(copy_path)
        result.nothing_to_do.should be_false
        result.conflict_count.should eq(0)
        guidance_of(home, "Alpha renamed").should eq(
          ["prefer short sentences", "cite the ticket URL", "never guess a number"])
      end
    end

    # The tier that makes this shape worth having at all. Both sides
    # edit guidance, on **different lines**, and both edits survive —
    # which is exactly what a scalar field could not do: last-writer
    # wins would silently discard one of them.
    it "merges both sides' guidance edits line by line" do
      with_fork do |home, copy_path, _|
        theirs_sid = ""
        with_copy(copy_path) do |copy, _, guidance|
          theirs_sid = guidance_line_sid(copy, "Alpha", 2)
          guidance.set_line(theirs_sid, "never guess a number, measure it")
        end
        Burl::Guidance.new(home.db).set_line(
          guidance_line_sid(home, "Alpha", 0), "prefer short sentences, always")
        home.save

        result = home.import_from!(copy_path)
        result.conflict_count.should eq(0)
        # Mine's line 0 edit AND theirs' line 2 edit, both present.
        guidance_of(home, "Alpha").should eq([
          "prefer short sentences, always",
          "cite the ticket",
          "never guess a number, measure it",
        ])
      end
    end

    # A guidance edit with **no body edit at all** is the case the
    # planner's early `return` would have swallowed: that branch fires
    # when theirs' body did not move. Kept as its own example because a
    # fixture that also edited the body would pass whether or not the
    # guidance branch ran.
    it "sees a guidance-only divergence, with no body change on either side" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, guidance|
          guidance.set_line(guidance_line_sid(copy, "Alpha", 0), "prefer SHORT sentences")
        end
        Burl::Guidance.new(home.db).set_line(
          guidance_line_sid(home, "Alpha", 2), "never guess a number, ever")
        home.save

        before = note_titled(home, "Alpha").body
        result = home.import_from!(copy_path)
        result.nothing_to_do.should be_false
        guidance_of(home, "Alpha").should eq([
          "prefer SHORT sentences",
          "cite the ticket",
          "never guess a number, ever",
        ])
        # Nothing touched the body on either side, and nothing did here.
        note_titled(home, "Alpha").body.should eq(before)
      end
    end

    it "carries guidance on a note that arrives whole" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, notes, guidance|
          fresh = notes.create(nil, "Gamma", body: "new over there")
          guidance.set(fresh.id, ["gamma's own rule"])
        end
        Burl::Notes.new(home.db).rename(note_titled(home, "Alpha").id, "Alpha renamed")
        home.save

        home.import_from!(copy_path)
        # A note arriving whole arrives with everything it has. Dropping
        # guidance here would be silent: the note would land looking
        # complete, with no conflict and nothing in the report.
        guidance_of(home, "Gamma").should eq(["gamma's own rule"])
      end
    end

    # **The finding this slice is proudest of, asserted rather than
    # written down.** A guidance line's three sides are ordinary block
    # objects, so `Import.assert_conflict_kinds!` finds a queued
    # guidance conflict *well-formed* — it checks `objects.kind`. But
    # `merge_conflicts` has no column naming which block set a row
    # belongs to, and `Conflicts.resolve!` resolves through
    # `Blocks#set_text`, which writes `blocks`. Queued, that row would
    # raise on Theirs, raise on Edited, and silently succeed on Mine.
    #
    # So the drain refuses at queue time instead, and this example pins
    # the refusal so nobody mistakes it for an unfinished edge.
    #
    # **This example is meant to go RED, once.** Paul ruled on
    # 2026-09-21 that a guidance conflict gets a column on
    # `merge_conflicts` naming its block set; the lane that adds it
    # deletes the refusal, and this example failing is how that lane
    # knows the column took over the path rather than sitting beside
    # it. Until then a drain carrying a guidance conflict stops, which
    # is the whole point: the alternative is a person clicking Theirs
    # and meeting `Blocks::Error`, which no rescue list names.
    it "REFUSES a guidance conflict rather than queueing one it cannot resolve" do
      with_fork do |home, copy_path, _|
        sid = guidance_line_sid(home, "Alpha", 0)
        with_copy(copy_path) do |copy, _, guidance|
          guidance.set_line(guidance_line_sid(copy, "Alpha", 0), "theirs rewrote this line")
        end
        Burl::Guidance.new(home.db).set_line(sid, "mine rewrote it differently")
        home.save

        expect_raises(Burl::Import::Error, /nowhere to queue it/) do
          home.import_from!(copy_path)
        end
      end
    end
  end

  # ------------------------------------------------------------------
  # HALF 2: can `Checkout` revert it?
  # ------------------------------------------------------------------
  describe "revert" do
    # `Checkout.revert!` refuses unless the tree it rebuilds *is* the
    # target, so a revert that restored the note rows and left guidance
    # alone would not quietly do the wrong thing — it would refuse. That
    # makes this example's green a stronger statement than the
    # assertions below alone: the equality gate had to pass first.
    it "restores guidance a later edit changed" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        guidance = Burl::Guidance.new(db.db)
        guidance.set(note.id, ["the original rule"])
        db.save
        target = db.merkle.retain!("before the guidance moved")

        guidance.set(note.id, ["a rule somebody changed", "and a second line"])
        db.save
        guidance.text(note.id).should eq("a rule somebody changed\nand a second line")

        Burl::Checkout.revert!(db, target)
        guidance.text(note.id).should eq("the original rule")
      end
    end

    it "removes guidance a note did not have at the target" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        db.save
        target = db.merkle.retain!("before the guidance moved")

        Burl::Guidance.new(db.db).set(note.id, ["added after the target"])
        db.save

        Burl::Checkout.revert!(db, target)
        Burl::Guidance.new(db.db).of(note.id).should be_empty
      end
    end

    it "restores guidance to a note whose body also moved" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo")
        guidance = Burl::Guidance.new(db.db)
        guidance.set(note.id, ["keep it short"])
        db.save
        target = db.merkle.retain!("before the guidance moved")

        Burl::Blocks.new(db.db).set_text(
          Burl::Blocks.new(db.db).of(note.id)[0].stable_id, "one, edited")
        guidance.set(note.id, ["keep it long"])
        db.save

        Burl::Checkout.revert!(db, target)
        note_titled(db, "Alpha").body.should eq("one\ntwo")
        guidance.text(note.id).should eq("keep it short")
      end
    end
  end
end
