require "./spec_helper"

# Plan 188 R1: an undo reverses the bindings a title wrote. A rename or a
# create binds every waiting `[[Title]]` elsewhere to the note
# (`#resync_referrers!` -> `#bind_link_ids!`); the editor's undo records
# those writes with `#recording_bindings` and hands them to `#unbind!`.
# These are the backend halves; the editor's order (rename back first,
# delete first) and the user-visible results are the `renameundo-*`
# render scenarios.
describe Burl::Notes do
  describe "#recording_bindings and #unbind!" do
    it "reverses a rename's bindings once the rename is undone, edge and all" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        x = notes.create(nil, "Second root note")
        host = notes.create(nil, "Host", body: "Host [[Ghost]] here.")
        notes.links_out(host.id).should be_empty

        _, bound = notes.recording_bindings { notes.rename(x.id, "Ghost") }
        notes.find(host.id).not_nil!.body.should eq("Host [[Ghost::#{x.stable_id}]] here.")
        bound.map(&.note_id).should eq([host.id])

        notes.rename(x.id, "Second root note")
        # The rename back leaves the binding -- this is the bug, and the
        # reason the record exists.
        notes.find(host.id).not_nil!.body.should eq("Host [[Ghost::#{x.stable_id}]] here.")
        notes.unbind!(bound)

        notes.find(host.id).not_nil!.body.should eq("Host [[Ghost]] here.")
        notes.links_out(host.id).should be_empty
      end
    end

    it "reverses a create's bindings after the note is deleted, so a later note can answer" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        host = notes.create(nil, "Host", body: "Host [[Ghost]] here.")
        ghost, bound = notes.recording_bindings { notes.create(nil, "Ghost") }
        notes.find(host.id).not_nil!.body.should eq("Host [[Ghost::#{ghost.stable_id}]] here.")

        notes.delete(ghost.id)
        notes.unbind!(bound)
        notes.find(host.id).not_nil!.body.should eq("Host [[Ghost]] here.")

        real = notes.create(nil, "Ghost")
        notes.links_out(host.id).map(&.id).should eq([real.id])
      end
    end

    it "leaves a note with rich spans alone when a line it bound has changed since" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        x = notes.create(nil, "Second root note")
        host = notes.create(nil, "Host", body: "Host [[Ghost]] here.\nAnd [[Ghost]] again.", format: "richtext")
        notes.set_rich_spans(host.id, %([{"start":0,"len":4,"kind":"bold"}]))
        _, bound = notes.recording_bindings { notes.rename(x.id, "Ghost") }
        bound.first.lines.size.should eq(2)
        bound.first.spans_after.should_not be_nil

        blocks = notes.blocks.of(host.id)
        edited = "Host [[Ghost::#{x.stable_id}]] here, edited."
        notes.set_body_lines(host.id, [{blocks[0].stable_id, edited}, {blocks[1].stable_id, blocks[1].text}])
        notes.rename(x.id, "Second root note")
        notes.unbind!(bound)

        # All or nothing for a note with spans: the untouched line stays
        # bound too, rather than half the note reverting under spans that
        # describe the other half.
        notes.find(host.id).not_nil!.body
          .should eq("#{edited}\nAnd [[Ghost::#{x.stable_id}]] again.")
      end
    end

    # Plan 188's backlog AC: a note with no rich spans reverts line by
    # line, so an edit to one bound line no longer keeps the others bound
    # to the note the undo took away.
    it "reverts a span-less note's untouched bound lines and leaves the edited one as written" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        x = notes.create(nil, "Second root note")
        host = notes.create(nil, "Host", body: "Host [[Ghost]] here.\nAnd [[Ghost]] again.")
        _, bound = notes.recording_bindings { notes.rename(x.id, "Ghost") }
        bound.first.lines.size.should eq(2)
        bound.first.spans_after.should be_nil

        blocks = notes.blocks.of(host.id)
        edited = "Host [[Ghost::#{x.stable_id}]] here, edited."
        notes.set_body_lines(host.id, [{blocks[0].stable_id, edited}, {blocks[1].stable_id, blocks[1].text}])
        notes.rename(x.id, "Second root note")
        notes.unbind!(bound)

        notes.find(host.id).not_nil!.body.should eq("#{edited}\nAnd [[Ghost]] again.")
        # The edge follows the text: the edited line still binds x.
        notes.links_out(host.id).map(&.id).should eq([x.id])
      end
    end

    it "records only inside a recording, and an inner recording sees only its own" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Host", body: "[[Ghost]] and [[Phantom]]")
        notes.create(nil, "Ghost")
        _, outer = notes.recording_bindings do
          _, inner = notes.recording_bindings { notes.create(nil, "Phantom") }
          inner.size.should eq(1)
        end
        outer.should be_empty
      end
    end
  end
end
