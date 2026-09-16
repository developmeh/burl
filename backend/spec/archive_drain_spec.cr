require "./spec_helper"

# What a drain does with an archived note (#538).
#
# These two examples were built as a *measurement* rather than as a
# suite: the question was whether `archived` has to enter
# `Merkle.serialize_note`, and the only honest way to answer it was to
# run the same fixtures with the flag inside the hash and outside it.
# What is left here is the half that was decided, plus a `pending` for
# the half that is somebody's rule rather than a consequence.
#
# Every example asserts its own setup before it asserts anything about
# the drain. A fixture that passes because the world was never built
# looks exactly like one that passes because the code is right, and on
# this pair the setup is four separate acts across two files.

private def fork_with_alpha(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "untouched")
      home.save
      copy_id = home.publish_copy_to(copy_path)
      yield home, copy_path, copy_id
    end
  end
end

private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db), Burl::Blocks.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

private def titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == title }.not_nil!
end

describe "#538: a drain and an archived note" do
  # **The example that decided `burl-note-v6`.**
  #
  # `parent` has been inside the note hash since the beginning, so the
  # reparent under the Archive section travels on its own. With
  # `archived` *outside* the hash, measured: the note arrives at home
  # inside the Archive section with `archived = 0` -- still editable,
  # and the two halves of one decision arriving separately. With it
  # inside, the flag arrives too.
  #
  # The direction is copy -> home and not the reverse, which is not a
  # detail: `#import_from!` refuses a source that was never published
  # from the importing database (`import_spec`'s "refuses a file that
  # was never published from this database"), so home -> copy is not a
  # verb and the mirror is the fixture that runs.
  it "carries the archived flag home, not only the reparent" do
    fork_with_alpha do |home, copy_path, _|
      with_copy(copy_path) do |copy, cnotes, _|
        Burl::Archive.archive!(cnotes, titled(copy, "Alpha").id)
        # Setup control, on the side that did the archiving: both halves
        # of the transition really happened before anything was drained.
        titled(copy, "Alpha").archived?.should be_true
        titled(copy, "Alpha").parent_id.should eq(cnotes.archive_section!.id)
      end

      # Setup control, on the side that has not learned it yet. Without
      # this the example passes on a home that was archived all along.
      notes = Burl::Notes.new(home.db)
      titled(home, "Alpha").archived?.should be_false
      notes.resolve_stable_id(Burl::Archive::SECTION_STABLE_ID).should be_nil

      home.import_from!(copy_path).conflict_count.should eq(0)

      section_id = notes.resolve_stable_id(Burl::Archive::SECTION_STABLE_ID)
      section_id.should_not be_nil
      after = titled(home, "Alpha")
      after.parent_id.should eq(section_id)
      # The assertion the hash decision rests on, and the one that was
      # false before `burl-note-v6`.
      after.archived?.should be_true
      # Unedited on either side, so the body is evidence the drain
      # carried a *state* rather than rewriting content.
      after.body.should eq("one\ntwo\nthree")
    end
  end

  # **Paul's Drain A, and it is not built.** The ruling stands -- an edit
  # arriving for a note archived at home is queued in `merge_conflicts`
  # for a person rather than applied -- but #538's acceptance criterion
  # presents that as a consequence of how archiving is stored, and it is
  # not one.
  #
  # Measured both ways while deciding the hash question, and the two
  # outcomes are byte-identical: `conflicts=0`, theirs' edit applied
  # into the archived note, the flag left true. Theirs never writes
  # `archived`, so it is an uncontested scalar mine changed alone and
  # there is no collision; the block edit is uncontested from the other
  # side, so it applies. **Hashing the flag changes what the note object
  # says and nothing about which fields collide.**
  #
  # So this is a rule somebody writes in `Import`, not an answer any
  # storage choice produces -- which is a correction owed to the ticket
  # before the rule is built, or the code becomes the criterion. Left
  # `pending` rather than asserted: an example encoding today's
  # behaviour here would assert the defect, and this repo has the scar
  # from the last time one did.
  pending "queues an edit to an archived note instead of applying it (#538 Drain A)"
end
