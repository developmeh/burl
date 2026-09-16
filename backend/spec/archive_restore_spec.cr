require "./spec_helper"

# `Notes#restore` and the guarantee it makes about itself (#538, #558).
#
# Its own closing comment promises a restored note *"hashes to exactly
# what it hashed to before the delete"*. That sentence became false the
# day `archived` joined `Merkle.serialize_note` as `burl-note-v6` and
# did not join the INSERT beside it: the note came back with the flag
# cleared, therefore with a different hash, and `Merkle::Diff` reported
# field `archived` -- so **every peer read the undo of a delete as an
# edit nobody made**, arriving as a drain conflict on that field.
#
# The guarantee is what these examples assert. A spec that checked only
# the column would go green on a fix that restored the value and moved
# the hash anyway.
# Every column of `Note`, compared between the row that was deleted and
# the row that came back -- **except the ones named below, which are
# named because an exclusion has to be a decision rather than an
# omission.**
#
# A `def` because `TypeNode#instance_vars` refuses at top-level scope,
# which is `smart_view_spec.cr`'s note one file over.
private def every_column_restored(captured : Burl::Note, back : Burl::Note)
  {% for ivar in Burl::Note.instance_vars %}
    # `created_at` and `updated_at` are the schema's own defaults and
    # are absent from `Merkle.serialize_note`, so excluding them cannot
    # move the hash. An undo is a new write rather than a replayed one:
    # `#delete` captured a row, not a moment.
    {% unless ivar.name.stringify == "created_at" || ivar.name.stringify == "updated_at" %}
      back.@{{ ivar.name }}.should eq(captured.@{{ ivar.name }}),
        "restore lost {{ ivar.name }} -- `Notes#restore`'s INSERT does not carry it"
    {% end %}
  {% end %}
end

describe "#538: an undo puts an archived note back as it was" do
  it "restores the flag, the place, and the hash it had before the delete" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      blocks = Burl::Blocks.new(db.db)
      note = notes.create(nil, "Settled", body: "one\ntwo")
      Burl::Archive.archive!(notes, note.id)

      captured, before = notes.find_with_hash(note.id).not_nil!
      captured_blocks = blocks.of(note.id)
      # Setup control: the transition really happened, and the hash we
      # are about to compare is the hash of an *archived* note.
      captured.archived?.should be_true
      before.should_not be_nil

      notes.delete(note.id)
      notes.restore(captured, blocks: captured_blocks)

      back, after = notes.find_with_hash(captured.id).not_nil!
      # **The guarantee.** This is what was broken; the flag below is
      # how it broke.
      after.should eq(before)
      back.archived?.should be_true
      # And the place, which the INSERT already restored -- so before
      # this fix the row sat inside the Archive section with the flag
      # clear: counted by the tree, ignored by every refusal.
      back.parent_id.should eq(notes.archive_section!.id)
    end
  end

  # The control that stops the example above passing for the wrong
  # reason. A build where `#find_with_hash` returned the same value for
  # everything, or where the hash did not cover the flag at all, would
  # satisfy it -- so here the hash must *differ* when the note does.
  # The control that stops the example above passing for the wrong
  # reason: it says the *hash* is the test, so the hash has to be
  # sensitive to the flag and nothing else.
  #
  # **`Archive.archive!` cannot be used here, and the first draft of
  # this example used it.** The transition moves the note *and* sets the
  # flag, and `Merkle.serialize_note` carries `parent_stable_id` and
  # `sort_key` -- so the hash would move on a build whose serialisation
  # ignored `archived` entirely, and the example would be titled as
  # proving the opposite. Three variables changed and one credited.
  #
  # `#set_archived` alone is the only observation that isolates it.
  it "gives a different hash when the flag differs, which is why the hash is the test" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Settled", body: "one\ntwo")
      before, live = notes.find_with_hash(note.id).not_nil!

      notes.set_archived(note.id, true)
      after, archived = notes.find_with_hash(note.id).not_nil!

      # Nothing else moved: same parent, same sort key, same title,
      # same body. Asserted rather than assumed, because "only the flag
      # changed" is the entire claim.
      after.parent_id.should eq(before.parent_id)
      after.sort_key.should eq(before.sort_key)
      after.title.should eq(before.title)
      after.body.should eq(before.body)
      after.archived?.should_not eq(before.archived?)

      archived.should_not eq(live)
    end
  end

  it "restores the rendering a note was taken in" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      blocks = Burl::Blocks.new(db.db)
      note = notes.create(nil, "Tasks", body: "a task", format: "todotxt")
      notes.set_view(note.id, "matrix")

      captured = notes.find(note.id).not_nil!
      captured_blocks = blocks.of(note.id)
      captured.view.should eq("matrix")

      notes.delete(note.id)
      notes.restore(captured, blocks: captured_blocks)
      # `view` is the one restored column NOT in the hash, so this is
      # not the guarantee above -- it is the plainer claim that an undo
      # which hands a note back in a different rendering than it was
      # taken in has not put it back.
      notes.find(captured.id).not_nil!.view.should eq("matrix")
    end
  end

  # **The guard, and it is the deliverable.** The one-line fix without
  # it resets the clock: `archived` was lost because a column was added
  # to `notes` and nothing compared that list to the INSERT, and `view`
  # was lost the same way by the same generator. `notes_spec.cr`'s
  # restore examples check ids and two fields and never the column set.
  #
  # **It compares the columns themselves rather than a list of their
  # names.** A hand-kept `restored` array would bind to `Note`, not to
  # the SQL -- a person who added the name and forgot the INSERT would
  # be green, which is the same defect one level up. Iterating
  # `instance_vars` and comparing values measures the statement, needs
  # no list to keep in step, and covers a new column the day it lands
  # rather than the day somebody remembers.
  #
  # ## What it does NOT guarantee, and the case that proves the bound
  #
  # It guarantees every column **survives**. It guarantees nothing
  # about whether whoever wrote the INSERT understood what a column
  # means.
  #
  # `view` is the case: the report that found it missing described it
  # as a smart view's clauses, and it is not. A smart view is a note of
  # `format = 'view'` whose clauses are its **body**, restored through
  # the blocks and never at risk; `notes.view` is which *rendering* a
  # note opens in (#325), lives outside the content hash, and is what
  # was actually being lost. Two columns' worth of meaning behind one
  # word, and only opening both tells them apart.
  it "restores every column of the note it was given" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      blocks = Burl::Blocks.new(db.db)
      note = notes.create(nil, "Everything", body: "one\ntwo",
        icon: "flag", format: "code", extension: "cr")
      notes.set_rich_spans(note.id, %([{"start":0,"end":1,"kind":"bold"}]))
      notes.set_view(note.id, "matrix")
      Burl::Archive.archive!(notes, note.id)

      captured = notes.find(note.id).not_nil!
      captured_blocks = blocks.of(note.id)
      # Every column that can carry a non-default value does, so a
      # column restored as its default would fail rather than match by
      # coincidence. `archived` and `view` are the two this lane is
      # about; the rest are the population they were lost from.
      captured.archived?.should be_true
      captured.view.should eq("matrix")
      captured.extension.should eq("cr")
      captured.icon.should eq("flag")
      captured.rich_spans.should_not be_nil

      notes.delete(note.id)
      notes.restore(captured, blocks: captured_blocks)

      every_column_restored(captured, notes.find(captured.id).not_nil!)
    end
  end
end
