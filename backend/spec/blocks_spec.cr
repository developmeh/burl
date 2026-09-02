require "./spec_helper"

# Content blocks (ADR-0016 part 3, ticket #40).
#
# Three groups of claim, and they fail in very different ways:
#
#   - the **round trip** is lossless. This is first because it is the one
#     that damages a person's file rather than a feature: the migration
#     splits every body in a `.burl` somebody already wrote, and any body
#     that does not come back byte for byte has been silently reshaped,
#     with no error anywhere and nothing to compare against afterwards.
#   - the **materialisation** keeps `notes.body` and `notes_fts` true.
#     `body` going stale is visible the moment somebody looks; the search
#     index going stale is not, which is why it is asserted with a real
#     query rather than by reading the trigger.
#   - **every write path goes through blocks.** The ADR-0015-class
#     invariant, and the one #43-meets-#45 already got wrong once: a spec
#     asserting something over "every mutation" only covers the mutations
#     that existed when it was written, so this one is a loop over the
#     list and the list is the thing to grow.

# The bodies worth being sure about. Ordinary prose is not on this list
# because ordinary prose is not what breaks: what breaks is a trailing
# newline (does the empty last line survive?), a run of blank lines (are
# they blocks or an absence?) and a body that is nothing but newlines.
AWKWARD_BODIES = {
  "empty"                        => "",
  "one empty line"               => "\n",
  "two empty lines"              => "\n\n",
  "one line, no newline"         => "single",
  "one line with a newline"      => "single\n",
  "two lines"                    => "first\nsecond",
  "trailing newline"             => "first\nsecond\n",
  "two trailing newlines"        => "first\nsecond\n\n",
  "leading blank line"           => "\nfirst",
  "a run of blank lines"         => "a\n\n\n\nb",
  "blank lines at both ends"     => "\n\na\n\n",
  "whitespace-only lines"        => "a\n   \n\tb\n",
  "unicode and a wide grapheme"  => "Ünïcode ✓\n👋 hello\n",
  "text that looks like framing" => "7:gotcha,\n+12:not a field,\n",
  "a windows line ending"        => "kept\r\nas one line's tail\r\n",
}

describe Burl::Blocks do
  describe "the round trip" do
    # Pure, and first: `.split` and `.join` are the only two functions in
    # the design that a wrong answer from cannot be recovered.
    it "joins back to exactly what it split, for every awkward body" do
      AWKWARD_BODIES.each do |name, body|
        Burl::Blocks.join(Burl::Blocks.split(body)).should eq(body), "#{name}: #{body.inspect}"
      end
    end

    it "makes a blank line a block with empty text, not an absence" do
      # The decision the whole encoding rests on, stated as an assertion
      # so it cannot be quietly changed into "skip the empties".
      Burl::Blocks.split("").should eq([""])
      Burl::Blocks.split("\n").should eq(["", ""])
      Burl::Blocks.split("a\n\nb").should eq(["a", "", "b"])
      Burl::Blocks.split("a\n").should eq(["a", ""])
    end

    it "never puts a newline inside a block" do
      AWKWARD_BODIES.each_value do |body|
        Burl::Blocks.split(body).each { |text| text.should_not contain('\n') }
      end
    end

    it "survives the database, not just the two functions" do
      # The half that matters to a user: through `notes.body`, the
      # materialising triggers and `blocks` rows, and back. A `.split`
      # that is its own inverse in memory proves nothing if SQLite's
      # `group_concat` disagrees about the empty string.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        AWKWARD_BODIES.each do |name, body|
          note = notes.create(nil, "Round trip: #{name}", body: body)
          notes.find(note.id).not_nil!.body.should eq(body), "create #{name}"
          notes.blocks.text_of(note.id).should eq(body), "blocks #{name}"

          # And again through the setter, from a body of a different
          # shape, so the *replacement* path is covered rather than only
          # the seeding one.
          notes.set_body(note.id, "something else entirely\nwith two lines")
          notes.set_body(note.id, body)
          notes.find(note.id).not_nil!.body.should eq(body), "set_body #{name}"
          notes.blocks.text_of(note.id).should eq(body), "set_body blocks #{name}"
        end
      end
    end

    it "gives an empty note exactly one empty block, not none" do
      # Zero blocks and one empty block both materialise to `""`, so the
      # column cannot tell them apart -- which is exactly why the rule has
      # to be written down somewhere, and here is somewhere.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Empty")
        notes.blocks.count(note.id).should eq(1)
        notes.blocks.of(note.id).first.text.should eq("")
      end
    end
  end

  describe "the materialisation" do
    it "rewrites notes.body when a block is edited" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Materialised", body: "alpha\nbeta\ngamma")
        middle = notes.blocks.of(note.id)[1]

        notes.blocks.set_text(middle.stable_id, "BETA")
        notes.find(note.id).not_nil!.body.should eq("alpha\nBETA\ngamma")
      end
    end

    it "keeps notes_fts answering after a block edit" do
      # **The failure this exists for is silent.** `notes_fts` is
      # external-content over `notes(title, body)` and is only ever
      # updated by its own triggers on `notes`; whether those fire from
      # inside the `blocks` trigger is a question about SQLite's
      # `recursive_triggers`, and the answer was measured rather than
      # reasoned (they do -- that pragma only stops a trigger re-entering
      # *itself*). If it were wrong, search would go on returning the old
      # text with nothing raising anywhere.
      #
      # A real MATCH, not an inspection of the trigger, and both
      # directions: the new word findable and the old word gone.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Birds", body: "one cormorant\ntwo pelicans")
        notes.search("pelicans").map(&.id).should eq([note.id])

        second = notes.blocks.of(note.id)[1]
        notes.blocks.set_text(second.stable_id, "two flamingos")

        notes.search("flamingos").map(&.id).should eq([note.id])
        notes.search("pelicans").should be_empty
        notes.search("cormorant").map(&.id).should eq([note.id])
      end
    end

    it "keeps notes_fts answering after an inserted and a deleted block" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Birds", body: "kestrel")
        notes.blocks.append(note.id, "wheatear")
        notes.search("wheatear").map(&.id).should eq([note.id])

        notes.blocks.delete(notes.blocks.of(note.id).first.stable_id)
        notes.search("kestrel").should be_empty
        notes.find(note.id).not_nil!.body.should eq("wheatear")
      end
    end

    it "moves updated_at, because a block edit is a note edit" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Stamped", body: "before")
        db.db.exec "UPDATE notes SET updated_at = '1999-01-01T00:00:00.000Z' WHERE id = :id", note.id

        notes.blocks.set_text(notes.blocks.of(note.id).first.stable_id, "after")
        notes.find(note.id).not_nil!.updated_at.should_not eq("1999-01-01T00:00:00.000Z")
      end
    end

    it "empties the body when the last block goes, rather than failing NOT NULL" do
      # `group_concat` over zero rows is NULL, and `body` is NOT NULL.
      # Without the COALESCE in the trigger this raises out of a delete.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Emptied", body: "one line")
        notes.blocks.of(note.id).each { |block| notes.blocks.delete(block.stable_id) }
        notes.find(note.id).not_nil!.body.should eq("")
      end
    end

    it "re-materialises both notes when a block is moved between them" do
      # Nothing in the API does this, which is why the trigger has to:
      # the guarantee is about the table, not about `Burl::Blocks`. A
      # first draft re-materialised only the destination and left the
      # source note holding a body that still contained the moved line.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        from = notes.create(nil, "From", body: "stays\nmoves")
        to = notes.create(nil, "To", body: "here")
        moving = notes.blocks.of(from.id).last

        db.db.exec "UPDATE blocks SET note_id = :to WHERE id = :id", to.id, moving.id
        notes.find(from.id).not_nil!.body.should eq("stays")
        notes.blocks.text_of(to.id).should eq(notes.find(to.id).not_nil!.body)
      end
    end

    it "materialises once, at the end, inside a deferral window" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Deferred", body: "a\nb")

        notes.blocks.deferring(note.id) do |conn|
          conn.exec "UPDATE blocks SET text = 'A' WHERE note_id = :id AND text = 'a'", note.id
          # Suspended, so the column has not caught up yet -- read on the
          # same connection, since the window and the write are one
          # transaction and nothing outside it can see either.
          conn.scalar("SELECT body FROM notes WHERE id = :id", note.id).should eq("a\nb")
        end

        notes.find(note.id).not_nil!.body.should eq("A\nb")
        # And the window is closed again: the table is empty at rest,
        # which is what makes "every block write materialises" the
        # default and a stock-sqlite3 edit still correct.
        db.db.scalar("SELECT COUNT(*) FROM blocks_deferred").as(Int64).should eq(0)
      end
    end

    it "closes the window even when the work inside it raises" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Aborted", body: "a")
        expect_raises(Exception, "deliberate") do
          notes.blocks.deferring(note.id) { raise "deliberate" }
        end
        db.db.scalar("SELECT COUNT(*) FROM blocks_deferred").as(Int64).should eq(0)
        notes.find(note.id).not_nil!.body.should eq("a")
      end
    end
  end

  describe "the API wave 3b drives" do
    it "reads a note's blocks in ordinal order" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Ordered", body: "one\ntwo\nthree")
        notes.blocks.of(note.id).map(&.text).should eq(["one", "two", "three"])
      end
    end

    it "sets one block's text without touching any other identity" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Edited", body: "one\ntwo\nthree")
        before = notes.blocks.of(note.id).map(&.stable_id)

        notes.blocks.set_text(before[1], "TWO")
        notes.blocks.of(note.id).map(&.stable_id).should eq(before)
        notes.blocks.of(note.id).map(&.text).should eq(["one", "TWO", "three"])
      end
    end

    it "inserts between two blocks and keeps both their identities" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Inserted", body: "one\nthree")
        first, last = notes.blocks.of(note.id)

        inserted = notes.blocks.insert(note.id, "two", after: first.ordinal, before: last.ordinal)
        notes.blocks.of(note.id).map(&.text).should eq(["one", "two", "three"])
        notes.blocks.of(note.id).map(&.stable_id)
          .should eq([first.stable_id, inserted.stable_id, last.stable_id])
        notes.find(note.id).not_nil!.body.should eq("one\ntwo\nthree")
      end
    end

    it "inserts before the first block" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Prepended", body: "second")
        first = notes.blocks.of(note.id).first
        notes.blocks.insert(note.id, "first", before: first.ordinal)
        notes.find(note.id).not_nil!.body.should eq("first\nsecond")
      end
    end

    it "reorders a block without changing its identity or its text" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Reordered", body: "one\ntwo\nthree")
        blocks = notes.blocks.of(note.id)

        notes.blocks.reorder(blocks[2].stable_id, before: blocks[0].ordinal)
        notes.find(note.id).not_nil!.body.should eq("three\none\ntwo")
        notes.blocks.find(blocks[2].stable_id).not_nil!.text.should eq("three")
      end
    end

    it "gives two devices different ordinals in the same gap, and one order" do
      # Ticket #44's convergence claim, one level down. Two `Blocks` over
      # one database stand in for two machines -- the only way to check
      # this without two machines, and the same trick `sort_key_spec.cr`
      # plays.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Two devices", body: "one\nthree")
        first, last = notes.blocks.of(note.id)

        left = Burl::Blocks.new(db.db, "device-a")
        right = Burl::Blocks.new(db.db, "device-b")
        a = left.insert(note.id, "from a", after: first.ordinal, before: last.ordinal)
        b = right.insert(note.id, "from b", after: first.ordinal, before: last.ordinal)

        a.ordinal.should_not eq(b.ordinal)
        [a.ordinal, b.ordinal].each do |ordinal|
          (ordinal > first.ordinal).should be_true
          (ordinal < last.ordinal).should be_true
        end
        # Both blocks kept, in the order both devices compute the same
        # way -- no exchange, nothing to resolve.
        notes.blocks.of(note.id).map(&.text).size.should eq(4)
      end
    end

    it "raises rather than silently doing nothing for a block that is not there" do
      with_test_db do |db|
        blocks = Burl::Blocks.new(db.db)
        expect_raises(Burl::Blocks::Error) { blocks.set_text("nope", "text") }
        expect_raises(Burl::Blocks::Error) { blocks.reorder("nope") }
      end
    end
  end

  describe "Notes#set_body over blocks" do
    it "keeps the identity of a line that did not change" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Typing", body: "unchanged\nbeing edited\nalso unchanged")
        before = notes.blocks.of(note.id).map(&.stable_id)

        notes.set_body(note.id, "unchanged\nbeing edited!\nalso unchanged")
        after = notes.blocks.of(note.id).map(&.stable_id)

        after[0].should eq(before[0])
        after[2].should eq(before[2])
        # And the edited one is a *new* block, deliberately: the rule is
        # exact index-and-text equality, and where it does not hold the
        # honest answer is a new identity rather than a guessed match.
        after[1].should_not eq(before[1])
      end
    end

    it "writes nothing at all when the body has not changed" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Idle", body: "line one\nline two")
        before = notes.blocks.of(note.id)
        db.db.exec "UPDATE notes SET updated_at = '1999-01-01T00:00:00.000Z' WHERE id = :id", note.id

        notes.set_body(note.id, "line one\nline two")

        notes.blocks.of(note.id).should eq(before)
        # The timestamp is the tell: an autosave that rewrote the blocks
        # would have fired `notes_set_updated_at` through the trigger, and
        # this runs on every flush while somebody is not typing.
        notes.find(note.id).not_nil!.updated_at.should eq("1999-01-01T00:00:00.000Z")
      end
    end

    it "grows and shrinks a note by whole blocks" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Growing", body: "one")
        first = notes.blocks.of(note.id).first.stable_id

        notes.set_body(note.id, "one\ntwo\nthree")
        notes.blocks.of(note.id).map(&.text).should eq(["one", "two", "three"])
        notes.blocks.of(note.id).first.stable_id.should eq(first)

        notes.set_body(note.id, "one")
        notes.blocks.of(note.id).map(&.text).should eq(["one"])
        notes.blocks.of(note.id).first.stable_id.should eq(first)
      end
    end

    it "re-mints every id below an inserted line, and says so" do
      # The cost of the rule, asserted rather than left to be discovered:
      # inserting a line shifts every index below it, so index equality
      # says every one of them is a different block. That is what ticket
      # #46's editor removes by carrying real ids through its own
      # `Array#insert`, and until then this is what `set_body` does.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Shifting", body: "a\nb\nc")
        before = notes.blocks.of(note.id).map(&.stable_id)

        notes.set_body(note.id, "NEW\na\nb\nc")
        after = notes.blocks.of(note.id).map(&.stable_id)
        (after & before).should be_empty
      end
    end

    it "keeps every ordinal a real SortKey, with none left over" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Keys", body: "a\nb\nc")
        notes.set_body(note.id, "c\nb\na\nd")

        ordinals = notes.blocks.of(note.id).map(&.ordinal)
        ordinals.should eq(ordinals.sort)
        ordinals.uniq.size.should eq(ordinals.size)
        # The transient `~<rowid>` keys `#replace_all` parks rows under
        # while it rekeys them are inside one transaction and must never
        # survive it -- a leftover would sort after every real key and
        # silently move a line to the end of the note.
        ordinals.each { |ordinal| ordinal.should_not start_with('~') }
      end
    end
  end

  # Ticket #46's half of the API: the caller knows which block each of its
  # lines is, so nothing has to be inferred from the text. Every claim
  # here is about *identity*, because the text was never the hard part --
  # `#replace_all` already gets the text right and gets the identity wrong
  # in exactly the case the editor makes common.
  describe "#reconcile" do
    private_lines = ->(notes : Burl::Notes, id : Int64) do
      notes.blocks.of(id).map { |block| {block.stable_id.as(String?), block.text} }
    end

    it "writes one row for one edited line, and moves no other identity" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Steady", body: "one\ntwo\nthree")
        before = notes.blocks.of(note.id)

        lines = private_lines.call(notes, note.id)
        lines[1] = {lines[1][0], "two, edited"}
        ids = notes.blocks.reconcile(note.id, lines)

        ids.should eq(before.map(&.stable_id))
        notes.find(note.id).not_nil!.body.should eq("one\ntwo, edited\nthree")
        # Not merely the same ids: the same *rows*, so nothing was deleted
        # and reinserted behind an identical name.
        notes.blocks.of(note.id).map(&.id).should eq(before.map(&.id))
        notes.blocks.of(note.id).map(&.ordinal).should eq(before.map(&.ordinal))
      end
    end

    it "inserts one block for a line split at the very top" do
      # The whole argument for the ticket in one example. Through
      # `Notes#set_body` this rewrites and re-mints every block below the
      # caret, because index equality is all it has to match on.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Split", body: "first\nsecond\nthird")
        before = notes.blocks.of(note.id)

        # Enter pressed at the end of line one: the upper half keeps the
        # id, the new lower half arrives with none.
        lines = private_lines.call(notes, note.id)
        lines.insert(1, {nil, "inserted"})
        ids = notes.blocks.reconcile(note.id, lines)

        ids[0].should eq(before[0].stable_id)
        ids[2].should eq(before[1].stable_id)
        ids[3].should eq(before[2].stable_id)
        ids[1].should_not be_nil
        before.map(&.stable_id).should_not contain(ids[1])
        notes.find(note.id).not_nil!.body.should eq("first\ninserted\nsecond\nthird")
        # And the note is still in ordinal order with the new key strictly
        # between its neighbours' -- the fractional index doing its job
        # rather than an ordinal rewrite of the rows below.
        ordinals = notes.blocks.of(note.id).map(&.ordinal)
        ordinals.should eq(ordinals.sort)
        notes.blocks.of(note.id).map(&.id)[0].should eq(before[0].id)
        notes.blocks.of(note.id).map(&.id)[3].should eq(before[2].id)
      end
    end

    it "deletes the blocks the buffer no longer names" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Join", body: "a\nb\nc")
        before = notes.blocks.of(note.id)

        # Backspace at the head of line two: the two lines become one and
        # the *upper* id is what survives, which is the editor's rule.
        ids = notes.blocks.reconcile(note.id, [
          {before[0].stable_id.as(String?), "ab"},
          {before[2].stable_id.as(String?), "c"},
        ])

        ids.should eq([before[0].stable_id, before[2].stable_id])
        notes.find(note.id).not_nil!.body.should eq("ab\nc")
        notes.blocks.find(before[1].stable_id).should be_nil
      end
    end

    it "brings a block back under its own id when an undo resurrects it" do
      # A line deleted, flushed, and then undone comes out of
      # `TextEditor`'s snapshot still carrying the id it had. Minting a
      # fresh one would make an undo a delete-plus-create to every peer,
      # for text that never went anywhere.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Undone", body: "keep\ngone")
        before = notes.blocks.of(note.id)
        gone = before[1]

        notes.blocks.reconcile(note.id, [{before[0].stable_id.as(String?), "keep"}])
        notes.blocks.find(gone.stable_id).should be_nil

        ids = notes.blocks.reconcile(note.id, [
          {before[0].stable_id.as(String?), "keep"},
          {gone.stable_id.as(String?), "gone"},
        ])
        ids.should eq([before[0].stable_id, gone.stable_id])
        notes.find(note.id).not_nil!.body.should eq("keep\ngone")
      end
    end

    it "mints a second id rather than raising when a buffer names one twice" do
      # An owner handing the same id to two lines has a bug, but a UNIQUE
      # violation in the middle of somebody's autosave is a worse answer
      # than treating the duplicate as what it visibly is: another line.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Doubled", body: "x")
        original = notes.blocks.of(note.id).first.stable_id

        ids = notes.blocks.reconcile(note.id, [
          {original.as(String?), "x"},
          {original.as(String?), "x"},
        ])
        ids[0].should eq(original)
        ids[1].should_not eq(original)
        ids.uniq.size.should eq(2)
        notes.find(note.id).not_nil!.body.should eq("x\nx")
      end
    end

    it "round-trips every awkward body through ids and back" do
      # The same table the `.split`/`.join` identity is asserted over,
      # because a per-line writer is a second chance to lose the empty
      # trailing line -- and it would lose it silently.
      AWKWARD_BODIES.each do |name, body|
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Round #{name}")
          ids = notes.blocks.reconcile(note.id,
            Burl::Blocks.split(body).map { |text| {nil.as(String?), text} })
          notes.find(note.id).not_nil!.body.should eq(body)
          ids.size.should eq(Burl::Blocks.split(body).size)
          notes.blocks.of(note.id).map(&.stable_id).should eq(ids)

          # And re-flushing the identical buffer is a no-op, ids included
          # -- an autosave on a note nobody changed must not churn.
          again = notes.blocks.reconcile(note.id,
            ids.zip(Burl::Blocks.split(body)).map { |(id, text)| {id.as(String?), text} })
          again.should eq(ids)
        end
      end
    end

    it "puts a buffer whose ids arrive out of order back into its own order" do
      # Nothing the editor can produce -- it never reorders lines -- but a
      # merge or a second writer could, and rows left in an order the body
      # no longer spells is the one failure `#desynchronised` cannot see
      # coming.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Reversed", body: "a\nb\nc")
        before = notes.blocks.of(note.id)

        ids = notes.blocks.reconcile(note.id, before.reverse.map { |b| {b.stable_id.as(String?), b.text} })
        ids.should eq(before.reverse.map(&.stable_id))
        notes.find(note.id).not_nil!.body.should eq("c\nb\na")
        ordinals = notes.blocks.of(note.id).map(&.ordinal)
        ordinals.should eq(ordinals.sort)
        notes.blocks.of(note.id).map(&.text).should eq(["c", "b", "a"])
      end
    end
  end

  describe "the hash deferral" do
    # `#deferring_hash` is the only thing in this class that can *stop* a
    # rehash, so the test that matters for it is not that it suppresses
    # but that it always stops suppressing. A stranded marker would leave
    # every later write unhashed, and nothing would look wrong until a
    # second device disagreed -- the same silence `blocks.cr`'s invariant
    # comment exists to prevent (ticket #68).
    # The assertion that decides the whole deferral, and it is about the
    # obligation rather than the bookkeeping: a window that unwinds must
    # still leave the note hashed.
    #
    # Deferring moves the rehash to the end of a composite write, so
    # every raise between the block write and the caller's `touch!` is a
    # raise the hash has to survive. `#replace_all` commits its rows and
    # only then touches -- its own comment says so -- and the rows are
    # therefore durable while the raise is in flight. Get this wrong and
    # #68 trades "a raise costs you the links" for "a raise costs you the
    # hash", which is worse and silent: `#consistent?` is what sees it,
    # and `dangling_object_refs` never would, since the bytes are all
    # present and only the recorded hash is stale.
    it "still hashes the note when the deferred write raises" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Note", body: "one\ntwo")
        blocks = notes.blocks

        # `#rewrite_texts` raising on a line-count change is the real
        # production raise inside a window, not a contrived one: it is
        # what `#restore` and `#rename` reach through
        # `#resync_referrers!` -> `#bind_link_ids!`.
        expect_raises(Burl::Blocks::Error, /not 1/) do
          blocks.deferring_hash(note.id) do
            blocks.replace_all(note.id, "one\ntwo\nthree")
            blocks.rewrite_texts(note.id, ["a single line where three are"])
          end
        end

        # The rows the first mutator committed are still there...
        notes.find(note.id).not_nil!.body.should eq("one\ntwo\nthree")
        # ...and so is their hash. This is the assertion that fails if the
        # `ensure` clears the key without discharging what it suppressed.
        unless notes.merkle.consistent?
          fail "a raise inside the window left notes #{notes.merkle.stale_notes} unhashed"
        end
        dangling_object_refs(db).should be_empty

        # And the window really did close: the next ordinary write
        # rehashes on its own, rather than the key having been stranded.
        blocks.set_text(blocks.of(note.id).first.stable_id, "changed afterwards")
        notes.merkle.consistent?.should be_true
      end
    end

    # The same raise, on the configuration the spec above cannot reach.
    # `with_test_db` builds a file-backed database with an ordinary pool;
    # `Database.in_memory` pins the pool to a **single connection**, which
    # is what burl runs on for a never-written file -- the state the app's
    # own footer calls `unsaved -- never written`.
    #
    # It matters here specifically because the recovery `touch!` on the
    # unwind path now fires while the caller's transaction may still be
    # settling, and `Merkle#touch!` opens a transaction of its own. On a
    # one-connection pool that adjacency is the shape that deadlocks
    # rather than misbehaving visibly -- the reason `#replace_all` runs
    # its own `touch!` *after* its transaction and says so. A user typing
    # into a brand-new unsaved note is in this configuration, so it is
    # covered rather than reasoned about.
    it "still hashes the note when the deferred write raises, on a one-connection pool" do
      db = Burl::Database.in_memory(File.tempname("burl-spec-inmem", ".burl"))
      begin
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Note", body: "one\ntwo")
        blocks = notes.blocks

        expect_raises(Burl::Blocks::Error, /not 1/) do
          blocks.deferring_hash(note.id) do
            blocks.replace_all(note.id, "one\ntwo\nthree")
            blocks.rewrite_texts(note.id, ["a single line where three are"])
          end
        end

        notes.find(note.id).not_nil!.body.should eq("one\ntwo\nthree")
        unless notes.merkle.consistent?
          fail "a raise inside the window left notes #{notes.merkle.stale_notes} unhashed"
        end
        dangling_object_refs(db).should be_empty
      ensure
        db.close
      end
    end

    # The same, one layer up, on the production path `res-68` identified:
    # a note others link to, deleted and restored, where the restore's own
    # `#resync_referrers!` is inside the window.
    it "hashes a restore whose referrer rewrite raises" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Target", body: "pointed at")
        notes.create(nil, "Linker", body: "see [[Target]]")

        captured = notes.find(target.id).not_nil!
        captured_blocks = notes.subtree_blocks(target.id)
        notes.delete(target.id)
        notes.restore(captured, blocks: captured_blocks)

        unless notes.merkle.consistent?
          fail "restore left notes #{notes.merkle.stale_notes} unhashed"
        end
        dangling_object_refs(db).should be_empty
      end
    end

    # The deferral is keyed by note, and this is what that buys. A single
    # instance-wide flag would pass every assertion in the spec above and
    # still swallow an unrelated note's hash for as long as it was held --
    # which two fibers sharing one `Blocks` could produce, since Crystal's
    # DB layer can yield on IO. Written as a spec rather than trusted as
    # a comment, because an unhashed note is silent until a second device
    # disagrees with it.
    it "suppresses only the deferred note's hash, never a bystander's" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        deferred = notes.create(nil, "Deferred", body: "first")
        bystander = notes.create(nil, "Bystander", body: "untouched by the deferral")
        blocks = notes.blocks
        bystander_before = notes.merkle.hash_of(bystander.id).not_nil!

        blocks.deferring_hash(deferred.id) do
          blocks.set_text(blocks.of(deferred.id).first.stable_id, "changed while deferred")
          # A different note, written inside somebody else's deferral.
          blocks.set_text(blocks.of(bystander.id).first.stable_id, "changed too")
        end

        # The bystander rehashed on the spot, as every mutator promises.
        notes.merkle.hash_of(bystander.id).should_not eq(bystander_before)
        # The deferred note did not, and its caller owes that hash.
        notes.merkle.consistent?.should be_false
        notes.merkle.stale_notes.should eq([deferred.id])

        notes.merkle.touch!(deferred.id)
        notes.merkle.consistent?.should be_true
        dangling_object_refs(db).should be_empty
      end
    end

    # A deferral window is not confined to one note. `Notes#restore`
    # defers around the restored note's blocks, and then
    # `#resync_referrers!` reaches `#bind_link_ids!`, which rewrites
    # *another* note's blocks through `Blocks#rewrite_texts` -- a
    # mutator, inside the window, for a note the trailing `touch!` never
    # names. `#rename` reaches the same path.
    #
    # Keyed by note, that mutator is not suppressed at all, which is the
    # reason the key exists rather than a single flag. Were the deferral
    # instance-wide, this would still pass -- but only by the coincidence
    # that `#bind_link_ids!` ends in a direct `Merkle#touch!` of its own
    # (`notes.cr`), which a `Blocks`-level flag cannot suppress. Coincidence
    # is not what a hash path should rest on, so the window is asserted
    # here on the write path that actually spans two notes.
    it "hashes the referring notes a restore rewrites, not only the restored one" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Target", body: "the note others point at")
        linker = notes.create(nil, "Linker", body: "a line\nand a link to [[Target]]\nand a third")
        notes.merkle.consistent?.should be_true

        captured = notes.find(target.id).not_nil!
        captured_blocks = notes.subtree_blocks(target.id)
        notes.delete(target.id)
        notes.merkle.consistent?.should be_true

        # The restore rewrites `linker`'s blocks inside the window opened
        # for `target`. `#consistent?` is the right instrument here, and
        # for once it is sufficient: a missed hash is exactly a
        # computed-vs-`note_hashes` disagreement, which is what it
        # compares.
        notes.restore(captured, blocks: captured_blocks)
        unless notes.merkle.consistent?
          fail "restore left notes #{notes.merkle.stale_notes} unhashed"
        end
        dangling_object_refs(db).should be_empty

        # And the same path through `#rename`, which is the other route
        # into `#resync_referrers!`.
        notes.rename(target.id, "Target renamed")
        unless notes.merkle.consistent?
          fail "rename left notes #{notes.merkle.stale_notes} unhashed"
        end
        dangling_object_refs(db).should be_empty
        notes.find(linker.id).not_nil!.body.should contain("third")
      end
    end

    # The composite paths, which is where the deferral is actually used:
    # each writes blocks through a mutator that would have hashed, and
    # each owes the hash itself afterwards. A deferral that leaked past
    # its caller -- or a caller that forgot the `touch!` the deferral
    # hands it -- shows up here as a tree that disagrees with its rows,
    # and as a store naming bytes it does not have.
    it "leaves every Notes write path hashed and its store whole" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        check = ->(what : String) do
          unless notes.merkle.consistent?
            fail "#{what} left the tree inconsistent: notes #{notes.merkle.stale_notes} disagree"
          end
          dangling = dangling_object_refs(db)
          fail "#{what} left the store naming missing bytes: #{dangling.first?}" unless dangling.empty?
        end

        root = notes.create(nil, "Root", body: "root one\nroot two")
        check.call("create")

        note = notes.create(root.id, "Child", body: "one\ntwo\nthree")
        check.call("create under a parent")

        notes.set_body(note.id, "one\nrewritten\nthree")
        check.call("set_body")

        lines = notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text} }
        lines[1] = {lines[1][0], "rewritten through the editor path"}
        notes.set_body_lines(note.id, lines)
        check.call("set_body_lines")

        notes.rename(note.id, "Renamed")
        check.call("rename")

        notes.move(note.id, nil, notes.next_sort_key(nil))
        check.call("move")

        notes.set_format(note.id, "richtext")
        check.call("set_format")

        # `#restore` defers around both of its arms, and the blocks-given
        # arm is the one an undo takes.
        captured = notes.find(note.id).not_nil!
        captured_blocks = notes.subtree_blocks(note.id)
        notes.delete(note.id)
        check.call("delete")
        notes.restore(captured, blocks: captured_blocks)
        check.call("restore")

        # `#rename` on a note others link to reaches `#bind_link_ids!`,
        # which rewrites *another* note's blocks and defers around that
        # too -- the write path #43 and #45 met on.
        linker = notes.create(nil, "Linker", body: "a link to [[Renamed]]")
        check.call("create with a link")
        notes.rename(note.id, "Renamed again")
        check.call("rename, which binds ids into another note's blocks")
        notes.find(linker.id).should_not be_nil
      end
    end
  end

  describe "every write path" do
    # The guard, and the reason this file exists. `#43` and `#45` each
    # passed alone and left every referring note holding a hash for a body
    # it no longer had, because a write path existed that neither spec
    # knew about. This changes where body text *comes from*, so the list
    # below is the inventory -- and the lesson from that batch is that a
    # spec over "every mutation" only covers the ones that existed when it
    # was written, so a new mutation belongs here on the day it lands.
    it "leaves body equal to its blocks, through every mutation Notes offers" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        check = ->(what : String) do
          stale = notes.blocks.desynchronised
          fail "#{what} left notes #{stale} with a body their blocks do not spell" unless stale.empty?
          # And the Merkle tree stays true at the same time, because the
          # two invariants are now separate and a change can break either.
          fail "#{what} left the tree inconsistent" unless notes.merkle.consistent?
        end

        check.call("a brand-new database")

        root = notes.create(nil, "Root", body: "root line one\nroot line two")
        check.call("create")

        child = notes.create(root.id, "Child", body: "hello [[Root]]\nand a second line")
        check.call("create with links")

        notes.set_body(child.id, "rewritten\nentirely\nnow")
        check.call("set_body")

        notes.set_body(child.id, "")
        check.call("set_body to empty")

        notes.set_body(child.id, "back again")
        check.call("set_body from empty")

        # `#rename` is the one that reaches into *other* notes' bodies,
        # through `#bind_referrers!` -> `#bind_link_ids!` -- the write
        # path the last batch's bug lived on.
        notes.rename(root.id, "Renamed root")
        check.call("rename, which binds ids into other notes' bodies")

        notes.blocks.set_text(notes.blocks.of(child.id).first.stable_id, "one line changed")
        check.call("Blocks#set_text")

        # Ticket #46's path, and it is here on the day it landed for the
        # reason stated above: an invariant asserted over "every mutation"
        # only ever covered the mutations that existed when it was
        # written, and this is the one the body editor now takes on every
        # keystroke flush. All four shapes of line it can produce, since
        # each writes a different statement.
        lines = notes.blocks.of(child.id).map { |b| {b.stable_id.as(String?), b.text} }
        deleted = lines.pop
        lines.insert(0, {nil.as(String?), "a line the buffer just made"})
        lines << {nil.as(String?), "and one on the end"}
        lines[1] = {lines[1][0], "an edit in place"}
        notes.set_body_lines(child.id, lines)
        check.call("Notes#set_body_lines")

        notes.set_body_lines(child.id, lines + [{deleted[0], deleted[1]}])
        check.call("Notes#set_body_lines resurrecting a deleted id")

        notes.set_body_lines(child.id, [{nil.as(String?), "[[Renamed root]] again"}])
        check.call("Notes#set_body_lines writing a link")

        notes.blocks.append(child.id, "appended")
        check.call("Blocks#append")

        # #315's pair: the atomic append, and the `Notes` method that
        # discharges all three obligations around it.
        notes.blocks.append_paragraph(child.id, "a paragraph")
        check.call("Blocks#append_paragraph")

        notes.append_body(child.id, "another [[Renamed root]] paragraph")
        check.call("Notes#append_body")

        notes.blocks.delete(notes.blocks.of(child.id).first.stable_id)
        check.call("Blocks#delete")

        notes.set_format(child.id, "todotxt")
        check.call("set_format")

        notes.move(child.id, nil, notes.next_sort_key(nil))
        check.call("move")

        captured = notes.find(child.id).not_nil!
        captured_blocks = notes.subtree_blocks(child.id)
        notes.delete(child.id)
        check.call("delete")

        notes.restore(captured, blocks: captured_blocks)
        check.call("restore")
      end
    end

    it "notices a body written behind the triggers' back" do
      # `#desynchronised` has to be able to fail, or the loop above proves
      # nothing. And this is exactly the write the Merkle tree stopped
      # being able to see when the hash moved to blocks, which is why
      # there are two invariants now instead of one.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Honest", body: "as written")
        notes.blocks.consistent?.should be_true

        db.db.exec "UPDATE notes SET body = 'written around the blocks' WHERE id = :id", note.id
        notes.blocks.desynchronised.should eq([note.id])
        notes.merkle.consistent?.should be_true

        notes.blocks.materialise!(note.id)
        notes.blocks.consistent?.should be_true
        notes.find(note.id).not_nil!.body.should eq("as written")
      end
    end

    it "binds a link id in place, without giving the line a new identity" do
      # Binding is invisible and convergent: every device performs it
      # independently and lands on identical bytes, which is what keeps it
      # out of a change set entirely (ADR-0016, ticket #39). Route it
      # through `#replace_all` and that stops being true -- the touched
      # line would come back with a *new* block id, a different one on
      # each device, and a rewrite designed to need no sync would become
      # the thing two devices disagree about.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Ideas")
        referrer = notes.create(nil, "Mentions", body: "see [[Ideas]]\nand a second line")
        before = notes.blocks.of(referrer.id).map(&.stable_id)

        # A rename is what binds: the answer is knowable now and is about
        # to stop being.
        notes.rename(target.id, "Ideas renamed")

        body = notes.find(referrer.id).not_nil!.body
        body.should contain("[[Ideas::#{target.stable_id}]]")
        notes.blocks.of(referrer.id).map(&.stable_id).should eq(before)
        notes.blocks.text_of(referrer.id).should eq(body)
      end
    end

    it "leaves a restored note hashing to exactly what it hashed before" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Undone", body: "first line\nsecond line")
        before = notes.merkle.root_hash

        captured = notes.find(note.id).not_nil!
        blocks = notes.subtree_blocks(note.id)
        notes.delete(note.id)
        notes.restore(captured, blocks: blocks)

        notes.merkle.root_hash.should eq(before)
        notes.blocks.of(note.id).map(&.stable_id).should eq(blocks.map(&.stable_id))
      end
    end

    it "restores from a body alone when there are no blocks to restore" do
      # The import case, and the honest cost of it: the text comes back
      # and the identities do not.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Imported", body: "first line\nsecond line")
        captured = notes.find(note.id).not_nil!
        before = notes.blocks.of(note.id).map(&.stable_id)
        notes.delete(note.id)

        notes.restore(captured)
        notes.find(note.id).not_nil!.body.should eq("first line\nsecond line")
        (notes.blocks.of(note.id).map(&.stable_id) & before).should be_empty
      end
    end
  end
end

# `Blocks#append_paragraph` -- the atomic append behind `burl_note_append`
# and `Notes#append_body` (ticket #315).
#
# Two claims, and the first is the boring one that has to be nailed down
# anyway: it does *exactly* what the string arithmetic it replaced did.
# That arithmetic was `body.empty? ? text : body.rstrip('\n') + "\n\n" +
# text`, and the awkward case is a body of nothing but newlines --
# `rstrip` leaves `""` there, which is one empty line and not none, so a
# block-level rule that dropped every trailing blank would quietly change
# what an append looks like on those notes.
#
# The second claim is why this exists at all: an append does not touch a
# single block above it. `#replace_all` re-mints the `stable_id` of every
# line whose text moved index, and a `stable_id` is what a block *is* to
# every peer and every hash -- so the old whole-body append was making
# work for a sync that had nothing to sync.
describe Burl::Blocks do
  describe "#append_paragraph" do
    it "spells the same body the string arithmetic it replaced did" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        AWKWARD_BODIES.each do |name, body|
          note = notes.create(nil, "Append #{name}", body: body)
          expected = body.empty? ? "added" : "#{body.rstrip('\n')}\n\nadded"

          notes.blocks.append_paragraph(note.id, "added")

          notes.find(note.id).not_nil!.body.should eq(expected)
          notes.blocks.text_of(note.id).should eq(expected)
        end
      end
    end

    it "adds a multi-line paragraph as one block per line" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Log", body: "first")
        notes.blocks.append_paragraph(note.id, "two\nlines")
        notes.blocks.of(note.id).map(&.text).should eq(["first", "", "two", "lines"])
      end
    end

    it "leaves every block above it untouched, identity included" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Log", body: "one\ntwo\nthree")
        before = notes.blocks.of(note.id).map { |b| {b.stable_id, b.ordinal, b.text} }

        notes.blocks.append_paragraph(note.id, "four")

        after = notes.blocks.of(note.id).map { |b| {b.stable_id, b.ordinal, b.text} }
        after[0, before.size].should eq(before)
        # And for contrast, the path this replaced: the same append
        # through `#replace_all` re-mints nothing here either, but it
        # *reads and rewrites* the whole note to find that out, which is
        # what made it raceable. The identity claim above is the one that
        # survives a concurrent writer.
        after.size.should eq(before.size + 2)
      end
    end

    it "keeps ordinals unique and in order across many appends" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Log")
        50.times { |i| notes.blocks.append_paragraph(note.id, "line #{i}") }

        ordinals = notes.blocks.of(note.id).map(&.ordinal)
        ordinals.uniq.size.should eq(ordinals.size)
        ordinals.should eq(ordinals.sort)
        notes.blocks.of(note.id).map(&.text).select(&.starts_with?("line ")).size.should eq(50)
      end
    end
  end
end
