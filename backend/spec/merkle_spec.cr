require "./spec_helper"

# The content-addressed object store and the Merkle tree (ADR-0016 part 5
# and its 2026-08-15 addendum, ticket #45).
#
# Three groups of claim here, and they fail in very different ways:
#
#   - the **serialisation** is injective and excludes what it must
#     exclude. Get this wrong and two devices diverge over nothing, or
#     two different notes collide.
#   - the **write path** always hashes. This is the ADR-0015-class
#     invariant: with one device, dropping a `touch!` changes nothing
#     observable, and the damage only appears the first time two
#     databases are compared. `#consistent?` is what makes it visible,
#     and "every mutation" below is what makes it a spec.
#   - the **diff** descends only where hashes differ. An implementation
#     that walked everything would return the same answer, so the read
#     count is asserted, not the result alone.

# A note struct for `Notes#restore`, which is the only way to insert a row
# with a chosen rowid *and* a chosen stable id -- which is exactly what
# "the hash does not depend on a rowid" needs in order to be checkable.
private def planted(id : Int64, parent_id : Int64?, stable_id : String,
                    sort_key : String, title : String, body : String = "",
                    format : String = "markdown", rich_spans : String? = nil) : Burl::Note
  Burl::Note.new(
    id: id, parent_id: parent_id, sort_key: sort_key, title: title,
    body: body, icon: nil, created_at: "", updated_at: "",
    stable_id: stable_id, format: format, rich_spans: rich_spans)
end

private def sample_row(title : String = "Title",
                       stable_id : String = "a" * 32, sort_key : String = "V1a4kQ",
                       format : String = "markdown", extension : String? = nil,
                       icon : String? = nil,
                       rich_spans : String? = nil,
                       archived : Bool = false) : Burl::Merkle::Row
  Burl::Merkle::Row.new(
    id: 1_i64, parent_id: nil, stable_id: stable_id, sort_key: sort_key,
    title: title, format: format, extension: extension, icon: icon,
    rich_spans: rich_spans, archived: archived)
end

# A note object under `burl-note-v7` is two things -- the stored body,
# which names no object, and the edge list, which is every object hash it
# names. `Blob.of` is the only thing that composes the hash from them, so
# a spec that wants "the bytes of this note" asks for a blob and reads
# `.text` or `.hash` off it rather than composing either itself.
private def note_blob(row, parent_stable_id = nil, blocks = [] of String,
                      children = [] of String,
                      attached = Burl::Merkle::Attached.none)
  Burl::Merkle::Blob.of("note",
    Burl::Merkle.serialize_note(row, parent_stable_id, blocks.size, children.size, attached),
    blocks + children)
end

private def root_blob(children : Array(String), settings : String? = nil)
  Burl::Merkle::Blob.of("root",
    Burl::Merkle.serialize_root(children.size, !settings.nil?),
    settings ? [settings] + children : children)
end

# A note's text no longer reaches the serialisation as a `body` field
# (`burl-note-v2`, ticket #40): it arrives as block hashes, and this is
# what turns a string back into the list the note hashes. One block per
# line -- `Burl::Blocks.split`'s rule -- so a spec that writes "a\nb" is
# writing two blocks and saying so.
# The instant the cutoff examples count back from (#381, plan 281).
private CUTOFF_NOW = "2024-03-12T12:00:00.000Z"

# One checkpoint per time in `times`, written in order on a fresh note and
# then dated, with every other checkpoint removed first.
private def with_dated_checkpoints(times : Array(String), &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
    note = notes.create(nil, "Root", body: "v0")
    (times.size - 1).times { |i| notes.set_body(note.id, "v#{i + 1}") }
    names = db.db.query_all("SELECT name FROM merkle_roots WHERE kind = 'checkpoint' ORDER BY rowid", as: String)
    names.size.should eq(times.size)
    names.zip(times) { |name, at| db.db.exec("UPDATE merkle_roots SET created_at = ? WHERE name = ?", at, name) }
    yield db, notes
  end
end

private def checkpoint_dates(notes : Burl::Notes) : Array(String)
  notes.merkle.roots("checkpoint").map(&.created_at).sort
end

private def block_hashes(body : String) : Array(String)
  Burl::Blocks.split(body).map_with_index do |text, i|
    Burl::Merkle.digest(Burl::Merkle.serialize_block("block-#{i}", text, nil))
  end
end

describe Burl::Merkle do
  describe "the serialisation" do
    it "cannot be confused about where one field ends and the next begins" do
      # The classic collision an unframed `a || b` concatenation allows:
      # ("ab", "c") and ("a", "bc") are different notes with the same
      # bytes. Length-prefixing is what makes them different objects.
      left = note_blob(sample_row(title: "ab"), nil, block_hashes("c"))
      right = note_blob(sample_row(title: "a"), nil, block_hashes("bc"))
      left.text.should_not eq(right.text)
      left.hash.should_not eq(right.hash)
    end

    it "cannot be confused by a field that contains the framing characters" do
      # A note body is arbitrary user prose and may hold `:` and `,` and
      # digits in any arrangement, including one that looks exactly like
      # this encoding's own framing.
      hostile = "7:gotcha,+12:not a field,"
      left = note_blob(sample_row(title: hostile), nil, block_hashes(""))
      right = note_blob(sample_row(title: ""), nil, block_hashes(hostile))
      left.text.should_not eq(right.text)
    end

    it "tells NULL rich_spans from empty rich_spans" do
      absent = Burl::Merkle.serialize_note(sample_row(rich_spans: nil), nil, 0, 0)
      empty = Burl::Merkle.serialize_note(sample_row(rich_spans: ""), nil, 0, 0)
      absent.should_not eq(empty)
    end

    it "tells NULL icon from empty icon" do
      # `icon` joined the hashed fields with `burl-note-v2` (half of
      # ticket #60), and it is the same `opt` marker doing the work:
      # "never had an icon" and "has an icon that is the empty string"
      # are two states and a hash that could not tell them apart would
      # let one device silently adopt the other's.
      absent = Burl::Merkle.serialize_note(sample_row(icon: nil), nil, 0, 0)
      empty = Burl::Merkle.serialize_note(sample_row(icon: ""), nil, 0, 0)
      absent.should_not eq(empty)
    end

    it "tells two code notes apart by their extension alone (v3)" do
      # Ticket #169, stated as the bug it was: same title, same body, same
      # `format`, one Crystal and one SQL -- and until `burl-note-v3` the
      # tree said they were the same note. `format` was already hashed
      # because it is how the body is meant to be read; for a code note
      # `extension` is the rest of that same sentence.
      crystal = note_blob(sample_row(format: "code", extension: "cr"), nil, block_hashes("x = 1"))
      sql = note_blob(sample_row(format: "code", extension: "sql"), nil, block_hashes("x = 1"))
      crystal.text.should_not eq(sql.text)
      crystal.hash.should_not eq(sql.hash)
    end

    it "tells NULL extension from empty extension" do
      # The `opt` marker, for `icon`'s reason one example up. A code note
      # with no extension falls back to the language-less rules and a code
      # note whose extension is `""` is the same thing *chosen*, which is
      # a state `Notes#set_extension` can write and a hash that collapsed
      # the two would let one device silently adopt the other's.
      absent = Burl::Merkle.serialize_note(sample_row(extension: nil), nil, 0, 0)
      empty = Burl::Merkle.serialize_note(sample_row(extension: ""), nil, 0, 0)
      absent.should_not eq(empty)
    end

    it "cannot let an extension impersonate the field beside it" do
      # `extension` sits immediately after `format`, so the pair is where
      # a run-together encoding would be easiest to fool: ("code", "cr")
      # and ("codec", "r") are two different notes. Length prefixes are
      # what keep them two different objects, and this is the `format`
      # neighbourhood's version of the title/body example at the top.
      left = Burl::Merkle.serialize_note(sample_row(format: "code", extension: "cr"), nil, 0, 0)
      right = Burl::Merkle.serialize_note(sample_row(format: "codec", extension: "r"), nil, 0, 0)
      left.should_not eq(right)
    end

    it "distinguishes a root note from a note under a parent of the same name" do
      unparented = Burl::Merkle.serialize_note(sample_row, nil, 0, 0)
      parented = Burl::Merkle.serialize_note(sample_row, "b" * 32, 0, 0)
      unparented.should_not eq(parented)
    end

    it "never lets a note object and a tree object collide" do
      # Both encodings begin with their own tag, so no arrangement of
      # fields can make one read as the other.
      note = Burl::Merkle.serialize_note(sample_row, nil, 0, 0)
      root = Burl::Merkle.serialize_root(0, false)
      note.should_not eq(root)
      note.should start_with("12:burl-note-v7,")
      root.should start_with("12:burl-tree-v3,")
    end

    # **The byte-accounting gate, re-established (#525).**
    #
    # #542 deleted the example that carried it -- the `burl-note-v2`
    # read-forward fixture, whose comment said *"the next tag bump has
    # to state what it added instead of editing a constant until the
    # example goes green"* -- because rule 4 removed that fixture's
    # subject. The sentence was right and the population it lived in is
    # gone, so the gate is rebuilt here over the **current** serialiser,
    # where it needs no frozen copy of a dead format to maintain.
    #
    # **v7 is the first bump since that deletion and it had nothing to
    # answer to.** The guidance marker is one byte, and nothing in the
    # suite made this slice say so; the tag literals above went red and
    # the *cost* went unstated. Spelled as the field sequence rather
    # than as a length, so a bump that adds a field has to add a line
    # here and a bump that reorders two has to move one.
    it "spells a minimal note's body as exactly its fields, in order" do
      Burl::Merkle.serialize_note(sample_row, nil, 0, 0).should eq(
        "12:burl-note-v7," + # the tag
        "32:#{"a" * 32}," +  # stable_id
        "-" +                # no parent
        "6:V1a4kQ," +        # sort_key
        "5:Title," +         # title
        "8:markdown," +      # format
        "-" +                # no extension            (v3, #169)
        "-" +                # no icon
        "-" +                # no rich_spans
        "1:0," +             # not archived            (v6, #538)
        "-" +                # carries no guidance     (v7, #525)
        "1:0," +             # no tier-1 attachments   (v4, #60)
        "1:0," +             # no tier-2 attachments
        "1:0," +             # no tier-3 attachments
        "1:0," +             # block_count, not a list (v5, #542)
        "1:0,")              # child_count, not a list
    end

    # #542. The v5 form of the round trip, and the thing that changed is
    # *where the two lists come from*: they are the object's edges now,
    # and the body carries only their two counts. Everything else about
    # this example is what it was.
    it "round-trips every field, blocks and children included" do
      children = ["c" * 64, "d" * 64]
      blocks = block_hashes("line\nline\t,:")
      row = sample_row(title: "Ünïcode ✓", format: "code", extension: "cr",
        icon: "✓", rich_spans: "[]")
      blob = note_blob(row, "b" * 32, blocks, children)
      parsed = Burl::Merkle.parse_note(blob.hash, blob.text, blob.children)

      parsed.stable_id.should eq(row.stable_id)
      parsed.parent_stable_id.should eq("b" * 32)
      parsed.sort_key.should eq(row.sort_key)
      parsed.title.should eq(row.title)
      parsed.format.should eq(row.format)
      parsed.extension.should eq("cr")
      parsed.icon.should eq("✓")
      parsed.rich_spans.should eq("[]")
      # One flat edge list, and the two counts in the body are the only
      # thing separating the blocks from the children. A reader that
      # dropped one count would take the second list as more of the
      # first -- which is why the count check below is an error rather
      # than a shrug.
      parsed.blocks.should eq(blocks)
      parsed.children.should eq(children)
      blob.children.should eq(blocks + children)
      # The body itself names no object at all: that is the whole of
      # #542, asserted rather than described.
      blocks.each { |hash| blob.text.should_not contain(hash) }
      children.each { |hash| blob.text.should_not contain(hash) }
    end

    # The failure mode of getting the edges wrong, and it is the SAFE
    # one. A `parse_note` that took a short edge list and quietly
    # returned a note with fewer blocks would hand a merge a base that
    # silently spells different text, which is the exact damage #297's
    # all-or-nothing rule exists to prevent one layer up.
    it "refuses an edge list that does not match the body's counts" do
      blocks = block_hashes("one\ntwo")
      blob = note_blob(sample_row, nil, blocks, ["c" * 64])
      expect_raises(Burl::Merkle::Error, /but has 2 edge\(s\)/) do
        Burl::Merkle.parse_note(blob.hash, blob.text, blob.children[0, 2])
      end
      expect_raises(Burl::Merkle::Error, /but has 4 edge\(s\)/) do
        Burl::Merkle.parse_note(blob.hash, blob.text, blob.children + ["d" * 64])
      end
    end

    # The same guard on the other object kind that has edges. A root's
    # settings hash is its first edge and the `+`/`-` marker in the body
    # is what says whether it is there -- the oldest instance of "the
    # body is the schema for the edge list" (ADR-0040 §5).
    it "reads a root's settings out of its first edge, and refuses a bad count" do
      kids = ["c" * 64, "d" * 64]
      with_settings = root_blob(kids, "5" * 64)
      without = root_blob(kids)

      with_settings.text.should_not eq(without.text)
      with_settings.hash.should_not eq(without.hash)
      with_settings.children.should eq(["5" * 64] + kids)

      parsed = Burl::Merkle.parse_root_object(with_settings.text, with_settings.children)
      parsed.settings.should eq("5" * 64)
      parsed.children.should eq(kids)

      bare = Burl::Merkle.parse_root_object(without.text, without.children)
      bare.settings.should be_nil
      bare.children.should eq(kids)

      expect_raises(Burl::Merkle::Error, /has 2 edge\(s\)/) do
        Burl::Merkle.parse_root_object(with_settings.text, kids)
      end
    end

    it "tells a block's identity from its text" do
      # Why a block is hashed at all instead of its text being
      # concatenated into the note: two blocks reading the same are not
      # the same block, and one line moved is not one line retyped. A
      # merge acts on that difference.
      left = Burl::Merkle.serialize_block("a" * 32, "same words", nil)
      right = Burl::Merkle.serialize_block("b" * 32, "same words", nil)
      left.should_not eq(right)

      parsed = Burl::Merkle.parse_block(Burl::Merkle.digest(left), left)
      parsed.stable_id.should eq("a" * 32)
      parsed.text.should eq("same words")
      parsed.rich_spans.should be_nil
    end

    # A block object names no other object, so its preimage IS its body
    # and its hash is still `SHA-256` of its own bytes exactly as it
    # always was. Asserted rather than assumed, because "the hash is no
    # longer the digest of the body" is true of notes and roots and
    # false here, and a reader who over-generalises it would go looking
    # for an edge that does not exist.
    it "leaves a childless object's hash as the digest of its own bytes" do
      text = Burl::Merkle.serialize_block("a" * 32, "unchanged", nil)
      Burl::Merkle::Blob.of("block", text, [] of String).hash.should eq(Burl::Merkle.digest(text))
      Burl::Merkle.preimage(text, [] of String).should eq(text)
    end

    it "never lets a block object and a note object collide" do
      block = Burl::Merkle.serialize_block("a" * 32, "", nil)
      block.should start_with("13:burl-block-v1,")
      expect_raises(Burl::Merkle::Error) { Burl::Merkle.parse_note("x", block, [] of String) }
    end

    it "refuses bytes that are not exactly what it would have written" do
      text = Burl::Merkle.serialize_note(sample_row, nil, 0, 0)
      # Truncated, extended, and with a length that has a leading zero:
      # each is a different way for a corrupt store to hand back a
      # plausible wrong note, and each raises instead.
      expect_raises(Burl::Merkle::Error) { Burl::Merkle.parse_note("x", text[0, text.size - 3], [] of String) }
      expect_raises(Burl::Merkle::Error) { Burl::Merkle.parse_note("x", text + "junk", [] of String) }
      expect_raises(Burl::Merkle::Error) { Burl::Merkle.parse_note("x", "012:burl-note-v7,", [] of String) }
    end

    # #542 rule 4, and the disposition that replaced #387's read-forward
    # arms. Migration 21 cleared the object store and rebuilt the live
    # tree, #538's `burl-note-v6` rehashes it again off the tag, and
    # #525's `burl-note-v7` does so once more -- so a migrated file
    # holds no v2, v3, v4, v5 **or v6** object, and `.parse_note` reads
    # exactly one tag.
    #
    # `burl-note-v6` joined this list the day it stopped being current,
    # exactly as v5 had, and that is the whole convention rather than
    # bookkeeping: the example's own argument is that keeping the older
    # arms while dropping the newest is an inconsistency nobody could
    # explain later. v4 was the newest once, then v5, then v6. The
    # population of all six is the same population: zero.
    it "refuses every superseded note tag, v6 included" do
      %w(burl-note-v1 burl-note-v2 burl-note-v3 burl-note-v4 burl-note-v5
        burl-note-v6 burl-note-v30).each do |tag|
        text = Burl::Merkle.serialize_note(sample_row, nil, 0, 0)
          .sub("12:burl-note-v7,", "#{tag.bytesize}:#{tag},")
        expect_raises(Burl::Merkle::Error, /is not a burl-note-v7 object/) do
          Burl::Merkle.parse_note("x", text, [] of String)
        end
      end
    end

    it "refuses every superseded tree tag" do
      %w(burl-tree-v1 burl-tree-v2).each do |tag|
        text = Burl::Merkle.serialize_root(0, false)
          .sub("12:burl-tree-v3,", "#{tag.bytesize}:#{tag},")
        expect_raises(Burl::Merkle::Error, /not a burl-tree-v3 object/) do
          Burl::Merkle.parse_root_object(text, [] of String)
        end
      end
    end
  end

  describe "what the hash covers" do
    it "is the same on two databases whose rowids differ entirely" do
      # The whole reason ticket #48 came first. Two devices create the
      # same notes offline and get different rowids; if a rowid were in
      # the hash, identical content would hash differently on every
      # machine and the mechanism would report everything as changed,
      # always.
      roots = [] of String
      [{1_i64, 2_i64}, {70_i64, 90_i64}].each do |(parent_rowid, child_rowid)|
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          notes.restore(planted(parent_rowid, nil, "a" * 32, "V1a4kQ", "Parent", "top"),
            blocks: planted_blocks(parent_rowid, "a" * 32, "top"))
          notes.restore(planted(child_rowid, parent_rowid, "b" * 32, "V1a4kQ", "Child", "under"),
            blocks: planted_blocks(child_rowid, "b" * 32, "under"))
          roots << notes.merkle.root_hash
        end
      end
      roots[0].should eq(roots[1])
    end

    it "does not move when only the timestamps do" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Timely", body: "unchanged")
        before = notes.merkle.root_hash

        # `notes_set_updated_at` only fires on the columns it lists, so
        # this is the honest way to move a timestamp without moving
        # anything the hash is allowed to see.
        db.db.exec "UPDATE notes SET created_at = '1999-01-01T00:00:00.000Z', " \
                   "updated_at = '1999-01-01T00:00:00.000Z' WHERE id = :id", note.id
        notes.merkle.recompute!(note.id)
        notes.merkle.update_root!

        notes.merkle.root_hash.should eq(before)
      end
    end

    it "covers children in sort_key order, so a reorder moves the parent" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Parent")
        first = notes.create(parent.id, "First")
        second = notes.create(parent.id, "Second")
        before = notes.merkle.hash_of(parent.id).not_nil!

        # Swap the two children's places without touching either one's
        # text. The parent must notice.
        notes.move(second.id, parent.id, notes.sort_key_between(nil, first.sort_key, under: parent.id))

        notes.merkle.hash_of(parent.id).not_nil!.should_not eq(before)
      end
    end

    it "propagates a leaf edit all the way to the root" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "A")
        b = notes.create(a.id, "B")
        c = notes.create(b.id, "C")

        root_before = notes.merkle.root_hash
        a_before = notes.merkle.hash_of(a.id).not_nil!
        b_before = notes.merkle.hash_of(b.id).not_nil!

        notes.set_body(c.id, "one word changed")

        notes.merkle.hash_of(b.id).not_nil!.should_not eq(b_before)
        notes.merkle.hash_of(a.id).not_nil!.should_not eq(a_before)
        notes.merkle.root_hash.should_not eq(root_before)
      end
    end

    it "leaves an unrelated branch's hash exactly where it was" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        left = notes.create(nil, "Left")
        notes.create(left.id, "Left child", body: "untouched")
        right = notes.create(nil, "Right")

        left_before = notes.merkle.hash_of(left.id).not_nil!
        notes.set_body(right.id, "only this changed")
        notes.merkle.hash_of(left.id).not_nil!.should eq(left_before)
      end
    end
  end

  describe "the object store" do
    # **This example used to read "stores every object under the hash of
    # its own bytes", and #542 is what moved it.** It went red on the
    # change, which is the finding rather than a nuisance: it was the one
    # place the old invariant was written down as an assertion instead of
    # a comment, so the change could not be made quietly.
    #
    # The invariant now: **every object is stored under the hash of its
    # own PREIMAGE, and a note's preimage is its body followed by its
    # edges.** The hash still covers every block hash and every child
    # hash -- the arithmetic below is the proof, since dropping any edge
    # changes the preimage and therefore the hash.
    #
    # The childless case is asserted here too, and deliberately: for a
    # block or a settings object the preimage IS the body, so the old
    # sentence is still exactly true of them. A reader who
    # over-generalises "the hash is no longer the digest of the body"
    # would go hunting for an edge that does not exist.
    it "stores every object under the hash of its own preimage" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        root = notes.create(nil, "Root", body: "a")
        notes.create(root.id, "Child", body: "b")
        notes.set_body(root.id, "a again")

        rows = [] of {String, String}
        db.db.query("SELECT hash, body FROM objects") do |rs|
          rs.each { rows << {Burl::Merkle.hex(rs.read(Bytes)), rs.read(String)} }
        end
        rows.size.should be > 0

        with_edges = 0
        rows.each do |(hash, body)|
          edges = db.merkle.edges_of(hash)
          with_edges += 1 unless edges.empty?
          Burl::Merkle.digest(Burl::Merkle.preimage(body, edges)).should eq(hash)
          # The childless half of the same sentence.
          Burl::Merkle.digest(body).should eq(hash) if edges.empty?
        end
        # The population that makes the preimage do any work at all. A
        # tree of two notes and their blocks has notes and a root with
        # edges; if this were zero the loop above would be asserting the
        # old invariant under a new name and passing for it.
        with_edges.should be > 0
      end
    end

    # The other direction, and it is what stops the example above from
    # being satisfiable by an encoding that ignored its edges: change one
    # edge and the hash must move.
    it "covers every block and child hash in the hash it stores under" do
      body = Burl::Merkle.serialize_note(sample_row, nil, 2, 1)
      edges = ["a" * 64, "b" * 64, "c" * 64]
      base = Burl::Merkle::Blob.of("note", body, edges)

      # One block hash swapped.
      Burl::Merkle::Blob.of("note", body, ["z" * 64, "b" * 64, "c" * 64]).hash
        .should_not eq(base.hash)
      # The child note hash swapped.
      Burl::Merkle::Blob.of("note", body, ["a" * 64, "b" * 64, "z" * 64]).hash
        .should_not eq(base.hash)
      # Two blocks transposed -- same set, different order, different
      # note. This is the half a set-valued encoding would collapse.
      Burl::Merkle::Blob.of("note", body, ["b" * 64, "a" * 64, "c" * 64]).hash
        .should_not eq(base.hash)
      # And the body is genuinely free of all of them, which is the
      # storage saving this whole change is for.
      edges.each { |hash| base.text.should_not contain(hash) }
    end

    it "writes one row for two identical subtrees" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        # Same title, same body, same sort key, same (absent) children --
        # but different stable ids, so these are *not* identical objects.
        a = notes.create(nil, "Twin", body: "same text")
        b = notes.create(nil, "Twin", body: "same text")
        notes.merkle.hash_of(a.id).should_not eq(notes.merkle.hash_of(b.id))

        # Two notes that agree on everything the hash sees, planted with
        # the same stable id in two databases, are one object.
        elsewhere = [] of String
        2.times do
          with_test_db do |other|
            other_notes = Burl::Notes.new(other.db)
            other_notes.restore(planted(9_i64, nil, "f" * 32, "V1a4kQ", "Twin", "same text"),
              blocks: planted_blocks(9_i64, "f" * 32, "same text"))
            elsewhere << other_notes.merkle.hash_of(9_i64).not_nil!
          end
        end
        elsewhere[0].should eq(elsewhere[1])
      end
    end

    it "writes two rows for two peers' code notes that differ only in extension" do
      # Ticket #169's headline, end to end and through two databases
      # rather than through `serialize_note` alone: the same note, on two
      # devices, one holding it as Crystal and one as SQL. Before
      # `burl-note-v3` these were one object and the tree said the peers
      # agreed.
      #
      # The example above is the control -- same everything, one row --
      # so the two together say the store dedupes what is genuinely the
      # same and no longer dedupes this.
      hashes = ["cr", "sql"].map do |extension|
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          notes.restore(
            planted(9_i64, nil, "f" * 32, "V1a4kQ", "main", "puts 1", format: "code"),
            blocks: planted_blocks(9_i64, "f" * 32, "puts 1"))
          notes.set_extension(9_i64, extension)
          notes.merkle.hash_of(9_i64).not_nil!
        end
      end
      hashes[0].should_not eq(hashes[1])
    end
  end

  # ------------------------------------------------------------------
  # The guard. This is the file's reason to exist.
  # ------------------------------------------------------------------
  describe "the write path always hashes" do
    # Deleting a single `@merkle.touch!` from any method in
    # `Burl::Notes` changes nothing a user, a spec, or a second look at
    # the code would notice -- with one device the recorded hashes are
    # never compared against anything. The damage lands on the first
    # sync, as a note that silently refuses to travel.
    #
    # `Merkle#consistent?` is the answer: it rebuilds the whole tree from
    # the rows and compares, so a mutation that skipped its hash shows up
    # as a mismatch immediately. Every mutating method `Notes` offers is
    # exercised below; adding a ninth without hashing it fails here as
    # soon as this list grows to cover it.
    it "keeps the recorded tree equal to a from-scratch rehash, through every mutation" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        seen_roots = Set(String).new

        check = ->(what : String) do
          unless notes.merkle.consistent?
            fail "#{what} left the tree inconsistent: notes #{notes.merkle.stale_notes} disagree"
          end
          seen_roots << notes.merkle.root_hash
        end

        check.call("a brand-new database")

        root = notes.create(nil, "Root")
        check.call("create")

        child = notes.create(root.id, "Child", body: "hello [[Root]]")
        check.call("create under a parent")

        notes.rename(child.id, "Renamed")
        check.call("rename")

        notes.set_body(child.id, "a different body")
        check.call("set_body")

        notes.set_format(child.id, "richtext")
        check.call("set_format")

        notes.set_rich_spans(child.id, %([{"from":0,"to":1,"bold":true}]))
        check.call("set_rich_spans")

        # `#set_extension` has called `#touch!` since ticket #160, and
        # until #169 it recomputed a hash that could not have changed --
        # so it was in this list and invisible in it, indistinguishable
        # from a method with no `touch!` at all. Now it moves the root
        # like every other line here, and `seen_roots` below is what says
        # so: drop the `touch!` and the count is short by one.
        notes.set_extension(child.id, "cr")
        check.call("set_extension")

        sibling = notes.create(nil, "Sibling")
        notes.move(child.id, sibling.id, notes.next_sort_key(sibling.id))
        check.call("move")

        notes.move(child.id, nil, notes.next_sort_key(nil))
        check.call("move to root")
        before_delete = notes.merkle.root_hash

        captured = notes.find(child.id).not_nil!
        captured_blocks = notes.subtree_blocks(child.id)
        notes.delete(child.id)
        check.call("delete")

        notes.restore(captured, blocks: captured_blocks)
        check.call("restore")

        # Not a coincidence and worth asserting on its own: an undone
        # delete restores the note's own `stable_id` *and* its blocks'
        # (ticket #40), so the tree comes back to the *same hash* it had.
        # Every peer therefore sees nothing at all happened, which is the
        # correct answer -- and it is why `#delete` hands its blocks back
        # rather than letting the cascade swallow them: re-splitting the
        # body would give the same words a thousand new identities, and
        # every peer would read the undo as a thousand deletions and a
        # thousand creations.
        notes.merkle.root_hash.should eq(before_delete)

        notes.delete(root.id)
        check.call("delete a root note")

        # Thirteen checks, twelve distinct roots -- the restore above is
        # the only repeat, and every other step moved the tree. A method
        # that mutated without hashing would collapse two more.
        seen_roots.size.should eq(12)
      end
    end

    it "notices a row written behind Notes' back" do
      # The other half of the same claim: `#consistent?` has to actually
      # be able to fail, or the spec above proves nothing.
      #
      # A *block* written around the API, not a body, and the change is
      # the point rather than an adaptation. Since `burl-note-v2` the hash
      # covers blocks, so blocks are where a rogue write shows -- and a
      # rogue write to `notes.body` no longer moves the hash at all, which
      # is what `blocks_spec.cr`'s `Blocks#desynchronised` exists to
      # catch instead. Two invariants now, one each, rather than one
      # asked to cover both.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Honest", body: "as written")
        notes.merkle.consistent?.should be_true

        db.db.exec "UPDATE blocks SET text = 'written around the API' WHERE note_id = :id", note.id
        notes.merkle.consistent?.should be_false
        notes.merkle.stale_notes.should eq([note.id])

        notes.merkle.rebuild!
        notes.merkle.consistent?.should be_true
      end
    end

    it "adopts a subtree an outside writer inserted, on first contact" do
      # `ui/src/burl_ui/demo_seed.cr` inserts rows with raw SQL, and an
      # importer reasonably might too. A *missing* hash is recoverable
      # and gets recovered; a *stale* one is a bug and stays visible.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        root = notes.create(nil, "Root")
        db.db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, stable_id) " \
                   "VALUES (99, :parent, 'z1a4kQ', 'Smuggled', 'no API involved', :stable_id)",
          root.id, "e" * 32
        notes.merkle.consistent?.should be_false

        notes.set_body(root.id, "touching the parent")
        notes.merkle.consistent?.should be_true
        notes.merkle.hash_of(99_i64).should_not be_nil
      end
    end
  end

  # ADR-0026's proposed fourth kind (ticket #195): a `'checkpoint'` root
  # named on every save that moves the live tree, so a `cp`'d file that
  # only ever gets edited afterward still has something new for
  # `Import.discover_base` to find. `#publish_root!` is the one place the
  # live root is written, so these exercise it through `#touch!` (every
  # note edit) and `#update_root!` (its other caller) rather than
  # reaching for a private method.
  describe "checkpoints (#195)" do
    it "names a checkpoint for the same hash #touch! just published live" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        # Not empty: `Database.create` already published the empty
        # forest's root once (`#create`'s own comment says why -- a
        # brand-new database gets a hash from its first instant), and
        # since ADR-0026's proposed fourth kind that publish checkpoints
        # too. The baseline is read rather than assumed empty, so this
        # example is about the *next* checkpoint, not the first one ever.
        before = notes.merkle.roots("checkpoint").size

        note = notes.create(nil, "Root", body: "first")
        live = notes.merkle.stored_root_hash.not_nil!

        checkpoints = notes.merkle.roots("checkpoint")
        checkpoints.size.should eq(before + 1)
        checkpoints.first.hash.should eq(live)
      end
    end

    it "writes a new checkpoint for every save that actually changes the tree" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        before = notes.merkle.roots("checkpoint").size

        note = notes.create(nil, "Root", body: "first")
        notes.merkle.roots("checkpoint").size.should eq(before + 1)

        notes.set_body(note.id, "second")
        notes.merkle.roots("checkpoint").size.should eq(before + 2)

        notes.set_body(note.id, "third")
        notes.merkle.roots("checkpoint").size.should eq(before + 3)

        notes.merkle.roots("checkpoint").map(&.hash).uniq.size.should eq(before + 3)
      end
    end

    it "writes nothing for a run of no-op saves -- the whole reason it can be unconditional" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Root", body: "unchanged")
        after_create = notes.merkle.roots("checkpoint").size
        newest = notes.merkle.roots("checkpoint").first.name

        # `#update_root!` is `#publish_root!`'s other caller, and it is
        # exercised directly rather than through a no-op `Notes` mutation
        # (there is no API for "touch without changing anything") --
        # both call sites have to skip the duplicate, not just #touch!'s.
        3.times { notes.merkle.update_root! }

        checkpoints = notes.merkle.roots("checkpoint")
        checkpoints.size.should eq(after_create)
        checkpoints.first.name.should eq(newest)
      end
    end

    it "resumes writing once content actually changes again after a run of no-ops" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Root", body: "one")
        notes.merkle.update_root!
        notes.merkle.update_root!
        before = notes.merkle.roots("checkpoint").size

        notes.set_body(note.id, "two")
        notes.merkle.roots("checkpoint").size.should eq(before + 1)
      end
    end

    it "is discoverable by Import.discover_base's plain hash intersection, no kind filter needed" do
      # Not a change to `Import.discover_base` -- there is none -- but the
      # ADR's central claim asserted directly: the query it already runs
      # (`merkle_roots.hash` intersected against `theirs.merkle_roots.hash`,
      # no `WHERE kind = ...`) sees a checkpoint the moment it exists.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Root", body: "shared")
        checkpoint_hash = notes.merkle.roots("checkpoint").first.hash

        found = hash_hex?(db.db.query_one?(
          "SELECT hash FROM merkle_roots WHERE hash = :hash AND kind = 'checkpoint'",
          hash_bin(checkpoint_hash), as: Bytes?))
        found.should eq(checkpoint_hash)
      end
    end

    describe "#prune_checkpoints!" do
      # `created_at` is backdated directly through SQL after the row
      # exists, the same technique `history_spec.cr`'s age-bound examples
      # use: specs cannot wait 48 hours, let alone a year, for a tier
      # boundary to arrive on its own.
      it "collapses multiple same-day checkpoints past the dense window to one" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          # `Database.create` already published (and, since #195,
          # checkpointed) the empty forest -- cleared so this example's
          # counts are about the three rows it writes itself.
          db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
          note = notes.create(nil, "Root", body: "one")
          notes.set_body(note.id, "two")
          notes.set_body(note.id, "three")
          rows = [] of String
          db.db.query("SELECT name FROM merkle_roots WHERE kind = 'checkpoint' ORDER BY created_at") do |rs|
            rs.each { rows << rs.read(String) }
          end
          rows.size.should eq(3)

          # Three different times on one calendar day, past the dense
          # window (0 hours here, so every row is "past" it).
          {"09:00:00", "12:00:00", "18:00:00"}.each_with_index do |time, i|
            db.db.exec("UPDATE merkle_roots SET created_at = :ts WHERE name = :name",
              "2024-03-01T#{time}.000Z", rows[i])
          end
          newest_hash = db.db.scalar(
            "SELECT hash FROM merkle_roots WHERE name = :name", rows[2]).as(Bytes).hexstring

          dropped = notes.merkle.prune_checkpoints!(0, 365, 3650)

          dropped.should eq(2)
          checkpoints = notes.merkle.roots("checkpoint")
          checkpoints.size.should eq(1)
          checkpoints.first.hash.should eq(newest_hash)
        end
      end

      # The cutoffs are inclusive and count back from `now`: a checkpoint
      # written in the prune's own millisecond is past a 0-hour dense
      # window, and one from the next millisecond is not (Paul, #381,
      # plan 281).
      it "thins a checkpoint dated at the prune's instant and keeps it 1 ms earlier" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
          note = notes.create(nil, "Root", body: "one")
          notes.set_body(note.id, "two")
          db.db.exec("UPDATE merkle_roots SET created_at = '2024-03-01T12:00:00.000Z' WHERE kind = 'checkpoint'")
          notes.merkle.roots("checkpoint").size.should eq(2)

          notes.merkle.prune_checkpoints!(0, 365, 3650, now: "2024-03-01T11:59:59.999Z").should eq(0)
          notes.merkle.prune_checkpoints!(0, 365, 3650, now: "2024-03-01T12:00:00.000Z").should eq(1)
          notes.merkle.roots("checkpoint").size.should eq(1)
        end
      end

      # The same inclusive bound on the daily and monthly passes and on the
      # gate that decides whether the prune runs (#retirable_checkpoints),
      # each with a checkpoint exactly on its cutoff. Seven of the eight
      # cutoffs fail one of these when made strict again (burl-support,
      # plan 281). The eighth, the daily pass's own DELETE, cannot be seen
      # under the tier order: for it to matter, two checkpoints would have
      # to share the daily cutoff's instant, and the dense pass, whose
      # cutoff is never older, collapses a same-day pair first. They count
      # back from 2024-03-12 12:00.
      describe "a checkpoint exactly on a cutoff" do
        it "is thinned by the daily pass, which keeps the month's newest" do
          # Dense window 24 h (cutoff 03-11 12:00), daily 10 days (cutoff
          # 03-02 12:00, the second checkpoint, exactly): both are past
          # both, on different days of one month, and the daily pass keeps
          # the one on its cutoff.
          with_dated_checkpoints(["2024-03-01T12:00:00.000Z", "2024-03-02T12:00:00.000Z"]) do |_db, notes|
            notes.merkle.prune_checkpoints!(24, 10, 3650, now: CUTOFF_NOW).should eq(1)
            checkpoint_dates(notes).should eq(["2024-03-02T12:00:00.000Z"])
          end
        end

        it "is dropped by the monthly ceiling" do
          # Ceiling 30 days: 02-11 12:00, the checkpoint, exactly. It is its
          # day's and its month's newest, so only the ceiling drops it.
          with_dated_checkpoints(["2024-02-11T12:00:00.000Z"]) do |_db, notes|
            notes.merkle.prune_checkpoints!(24, 10, 30, now: CUTOFF_NOW).should eq(1)
            checkpoint_dates(notes).should be_empty
          end
        end

        # The gate counts what the prune would drop. Each fixture puts a
        # checkpoint on one of its three cutoffs, and the prune then drops
        # exactly that count.
        it "is counted by the gate's dense term, and the prune drops that many" do
          with_dated_checkpoints([CUTOFF_NOW, CUTOFF_NOW]) do |_db, notes|
            notes.merkle.retirable_checkpoints(0, 365, 3650, now: CUTOFF_NOW).should eq(1)
            notes.merkle.prune_checkpoints!(0, 365, 3650, now: CUTOFF_NOW).should eq(1)
          end
        end

        it "is counted by the gate's daily term, and the prune drops that many" do
          with_dated_checkpoints(["2024-03-01T12:00:00.000Z", "2024-03-02T12:00:00.000Z"]) do |_db, notes|
            notes.merkle.retirable_checkpoints(24, 10, 3650, now: CUTOFF_NOW).should eq(1)
            notes.merkle.prune_checkpoints!(24, 10, 3650, now: CUTOFF_NOW).should eq(1)
          end
        end

        it "is counted by the gate's ceiling term, and the prune drops that many" do
          with_dated_checkpoints(["2024-02-11T12:00:00.000Z"]) do |_db, notes|
            notes.merkle.retirable_checkpoints(24, 10, 30, now: CUTOFF_NOW).should eq(1)
            notes.merkle.prune_checkpoints!(24, 10, 30, now: CUTOFF_NOW).should eq(1)
          end
        end
      end

      it "collapses multiple same-month, different-day checkpoints past the daily window to one" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
          note = notes.create(nil, "Root", body: "one")
          notes.set_body(note.id, "two")
          notes.set_body(note.id, "three")
          rows = [] of String
          db.db.query("SELECT name FROM merkle_roots WHERE kind = 'checkpoint' ORDER BY created_at") do |rs|
            rs.each { rows << rs.read(String) }
          end
          rows.size.should eq(3)

          # Three different days, same calendar month, all past both the
          # dense and the daily cutoff.
          {"2024-03-01", "2024-03-15", "2024-03-30"}.each_with_index do |day, i|
            db.db.exec("UPDATE merkle_roots SET created_at = :ts WHERE name = :name",
              "#{day}T00:00:00.000Z", rows[i])
          end
          newest_hash = db.db.scalar(
            "SELECT hash FROM merkle_roots WHERE name = :name", rows[2]).as(Bytes).hexstring

          # dense_hours: 0 so every row is past the dense window, and the
          # first pass alone would leave three (one per distinct day).
          # daily_keep_days: 0 so every row is also past the daily
          # window, forcing the second pass to collapse by month.
          dropped = notes.merkle.prune_checkpoints!(0, 0, 3650)

          dropped.should eq(2)
          checkpoints = notes.merkle.roots("checkpoint")
          checkpoints.size.should eq(1)
          checkpoints.first.hash.should eq(newest_hash)
        end
      end

      it "drops anything past the monthly horizon outright" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
          notes.create(nil, "Root", body: "ancient")
          db.db.exec("UPDATE merkle_roots SET created_at = '2000-01-01T00:00:00.000Z' " \
                     "WHERE kind = 'checkpoint'")

          dropped = notes.merkle.prune_checkpoints!(48, 365, 3650)

          dropped.should eq(1)
          notes.merkle.roots("checkpoint").should be_empty
        end
      end

      it "leaves the dense window and the live root alone" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
          notes.create(nil, "Root", body: "fresh")

          dropped = notes.merkle.prune_checkpoints!(48, 365, 3650)

          dropped.should eq(0)
          notes.merkle.roots("checkpoint").size.should eq(1)
          notes.merkle.roots("live").size.should eq(1)
        end
      end

      it "never touches the live root or a sync pin, whatever their age" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          notes.create(nil, "Root", body: "text")
          notes.merkle.pin!("fork-point")
          db.db.exec("UPDATE merkle_roots SET created_at = '2000-01-01T00:00:00.000Z'")

          notes.merkle.prune_checkpoints!(0, 0, 0)

          names = notes.merkle.roots.map(&.name)
          names.includes?("live").should be_true
          names.includes?("fork-point").should be_true
        end
      end
    end

    # The ADR amendment's actual claim, exercised directly rather than
    # only through the unit pieces above: a `cp`'d file that only ever
    # gets edited afterward -- no deletes, no re-copy -- still names a
    # tree both sides agree on once their pre-fork checkpoints thin.
    it "keeps home and a 'cp'd copy naming an identical checkpoint hash after independent thinning" do
      with_scratch_path do |home_path|
        home = Burl::Database.create(home_path)
        begin
          home_notes = Burl::Notes.new(home.db)
          # `Database.create` already checkpointed the empty forest --
          # cleared so `pre_fork_names` below is exactly the three rows
          # this spec writes and backdates itself.
          home.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
          shared = home_notes.create(nil, "Shared", body: "pre-fork, v1")
          home_notes.set_body(shared.id, "pre-fork, v2")
          home_notes.set_body(shared.id, "pre-fork, v3")
          home.save

          pre_fork_names = [] of String
          home.db.query("SELECT name FROM merkle_roots WHERE kind = 'checkpoint' ORDER BY created_at") do |rs|
            rs.each { pre_fork_names << rs.read(String) }
          end
          pre_fork_names.size.should eq(3)

          with_scratch_path do |copy_path|
            # The fork: everything above is byte-identical rows on both
            # sides, `merkle_roots` included -- exactly what `cp`
            # produces, and the shape #195 exists for (a copy carrying
            # no `copy_id` `Import` would recognise).
            home.save_copy_to(copy_path)
            copy = Burl::Database.open(copy_path)
            begin
              # Sunk into the past, identically, on both sides -- the
              # way a real fork's pre-existing history would age past
              # the dense window before anyone drains it. Three
              # distinct times on one calendar day, so the "newest
              # survives" rule has one unambiguous answer rather than
              # depending on how SQLite breaks a tie.
              {"09:00:00", "12:00:00", "18:00:00"}.each_with_index do |time, i|
                [home, copy].each do |db|
                  db.db.exec("UPDATE merkle_roots SET created_at = :ts WHERE name = :name",
                    "2024-01-01T#{time}.000Z", pre_fork_names[i])
                end
              end
              newest_pre_fork_hash = home.db.scalar(
                "SELECT hash FROM merkle_roots WHERE name = :name", pre_fork_names[2]).as(Bytes).hexstring

              # Diverge: different notes, different edits, no
              # coordination -- disjoint content on purpose, so nothing
              # below should match except the pre-fork survivor this
              # spec is looking for.
              home_notes.create(nil, "Home-only", body: "only ever on home")
              copy_notes = Burl::Notes.new(copy.db)
              copy_notes.create(nil, "Copy-only", body: "only ever on the copy")
              copy_notes.create(nil, "Copy-only, second", body: "diverged further")

              # `dense_hours: 1` is what makes the pre-fork rows (sunk to
              # 2024-01-01, above) "past the dense window" while leaving
              # the post-fork rows this same test just wrote (created
              # moments ago) untouched by it.
              dropped_home = home.merkle.prune_checkpoints!(1, 3650, 36_500)
              dropped_copy = copy.merkle.prune_checkpoints!(1, 3650, 36_500)
              dropped_home.should eq(2)
              dropped_copy.should eq(2)

              # Restricted to `kind = 'checkpoint'`, deliberately: both
              # files also share a `kind = 'pin'` row from
              # `#save_copy_to`'s fork stamp, and that would make "some
              # hash is shared" true for a reason that has nothing to do
              # with this ADR amendment. The claim under test is
              # specifically that the checkpoint tier converges.
              home_hashes = Set(String).new
              home.db.query("SELECT hash FROM merkle_roots WHERE kind = 'checkpoint'") do |rs|
                rs.each { home_hashes << hash_hex(rs.read(Bytes)) }
              end
              copy_hashes = Set(String).new
              copy.db.query("SELECT hash FROM merkle_roots WHERE kind = 'checkpoint'") do |rs|
                rs.each { copy_hashes << hash_hex(rs.read(Bytes)) }
              end

              shared_hashes = home_hashes & copy_hashes
              shared_hashes.should eq(Set{newest_pre_fork_hash})
            ensure
              copy.close
            end
          end
        ensure
          home.close
        end
      end
    end
  end

  describe "garbage collection" do
    it "reclaims superseded objects and keeps the live tree intact" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        root = notes.create(nil, "Root")
        leaf = notes.create(root.id, "Leaf")
        30.times { |i| notes.set_body(leaf.id, "revision #{i}") }
        # Since ADR-0026's proposed fourth kind (ticket #195), every one
        # of those 31 saves also names a `'checkpoint'` -- unconditional
        # retention this spec is not about, so it is cleared the same way
        # `'history'` retention already has to be for a GC spec to see
        # what it is actually measuring.
        notes.merkle.prune_checkpoints!(0, 0, 0)

        notes.merkle.object_count.should be > 30
        notes.merkle.garbage_count.should be > 30
        notes.merkle.garbage_bytes.should be > 0

        collected = notes.merkle.gc!
        collected.should be > 30
        notes.merkle.garbage_count.should eq(0)
        notes.merkle.garbage_bytes.should eq(0)

        # Everything the live tree needs is still there, and the tree
        # still checks out.
        notes.merkle.consistent?.should be_true
        notes.find(leaf.id).not_nil!.body.should eq("revision 29")
      end
    end

    # #573: `#garbage_bytes` remembers its answer and brings it up to date
    # rather than walking the whole graph on every autosave. Each example
    # checks the remembered answer against a FRESH handle's full walk,
    # which is the definition, and counts which path answered.
    describe "the remembered answer (#573)" do
      it "follows edits without walking, and agrees with a full walk" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          leaf = notes.create(notes.create(nil, "Root").id, "Leaf")
          merkle = notes.merkle
          merkle.garbage_bytes.should eq(0)
          merkle.garbage_walks.should eq(1)
          10.times { |i| notes.set_body(leaf.id, "revision #{i}") }
          merkle.garbage_bytes.should eq(Burl::Merkle.new(db.db).garbage_bytes)
          merkle.garbage_walks.should eq(1)
        end
      end

      # The ordering trap `Database#needs_compaction?` names, with the
      # answer already remembered: history-only bloat appears by retiring
      # roots, and a retired root must force the walk, or the gate would
      # keep the "0" it remembered and never fire (#194's failure). The
      # walk is rate-limited (`GARBAGE_REWALK_WINDOW`), so the gate may
      # fire up to one window late -- and must fire once it has passed.
      it "still sees history-only bloat once a root is retired: late by at most one window, never lost" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Churn")
          body = "x" * 40_000
          60.times { |i| notes.set_body(note.id, "#{body}#{i}") }
          db.save
          t0 = Time.utc
          db.needs_compaction?(at: t0).should be_false
          walks = db.merkle.garbage_walks

          db.merkle.prune_checkpoints!(0, 0, 0)
          release_note_log!(db)
          inside = t0 + Burl::Merkle::GARBAGE_REWALK_WINDOW - 1.second
          db.needs_compaction?(at: inside).should be_false
          db.merkle.garbage_walks.should eq(walks)

          past = t0 + Burl::Merkle::GARBAGE_REWALK_WINDOW
          db.needs_compaction?(at: past).should be_true
          db.merkle.garbage_walks.should eq(walks + 1)
          db.garbage_bytes(at: past).should be > Burl::Database::COMPACT_MIN_BYTES
          db.garbage_bytes(at: past).should eq(Burl::Merkle.new(db.db).garbage_bytes)
        end
      end

      # A new root can reach remembered garbage again -- a pin of an old
      # version, or a revert to content a retired checkpoint held. The
      # walk descends into the remembered garbage, so it leaves it.
      it "takes remembered garbage back when a new root reaches it" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Churn")
          notes.set_body(note.id, "old")
          old_root = notes.merkle.root_hash
          notes.set_body(note.id, "new")
          merkle = notes.merkle
          merkle.prune_checkpoints!(0, 0, 0)
          before = merkle.garbage_bytes
          before.should be > 0
          walks = merkle.garbage_walks

          merkle.pin!("old-version", old_root)
          after = merkle.garbage_bytes
          after.should be < before
          after.should eq(Burl::Merkle.new(db.db).garbage_bytes)
          merkle.garbage_walks.should eq(walks)
        end
      end

      it "walks again after objects are deleted behind its back" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Churn")
          5.times { |i| notes.set_body(note.id, "revision #{i}") }
          notes.merkle.prune_checkpoints!(0, 0, 0)
          remembering = Burl::Merkle.new(db.db)
          remembering.garbage_bytes.should be > 0
          walks = remembering.garbage_walks

          # A different handle collects: the remembering one was not told.
          Burl::Merkle.new(db.db).gc!
          remembering.garbage_bytes.should eq(0)
          remembering.garbage_walks.should eq(walks + 1)
        end
      end

      # An object that arrives with no new root reaching it -- here an
      # orphan written by hand -- is either new garbage or hung under an
      # OLD object (a rehydrate), and only a full walk can tell which.
      it "walks again when an object arrives that no new root reaches" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          notes.create(nil, "Root")
          merkle = notes.merkle
          merkle.garbage_bytes.should eq(0)
          walks = merkle.garbage_walks

          db.db.exec("INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', 5, 'stray')",
            Bytes.new(32, 7_u8))
          merkle.garbage_bytes.should eq(5 + Burl::Merkle::OBJECT_ROW_OVERHEAD)
          merkle.garbage_walks.should eq(walks + 1)
        end
      end

      # The first-edit autosave stall: burl-ui's autosave asks this and
      # never `#garbage_bytes`, so it must never walk -- nil where only a
      # walk could answer, and the memo dropped rather than kept stale.
      it "known_garbage_bytes answers from the memo and never walks" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Churn")
          5.times { |i| notes.set_body(note.id, "revision #{i}") }
          merkle = Burl::Merkle.new(db.db)
          merkle.known_garbage_bytes.should be_nil
          merkle.garbage_walks.should eq(0)

          t0 = Time.utc
          merkle.garbage_bytes(at: t0)
          merkle.known_garbage_bytes(at: t0).should eq(merkle.garbage_bytes(at: t0))
          merkle.garbage_walks.should eq(1)

          notes.merkle.prune_checkpoints!(0, 0, 0).should be > 0
          merkle.known_garbage_bytes(at: t0 + Burl::Merkle::GARBAGE_REWALK_WINDOW).should be_nil
          merkle.garbage_walks.should eq(1)
          merkle.known_garbage_bytes(at: t0 + Burl::Merkle::GARBAGE_REWALK_WINDOW).should be_nil
        end
      end
    end

    it "counts the edge rows that cascade, not only the bodies" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Churn")
        # Many *small* blocks -- one per line -- so the edge rows a
        # version writes outweigh the bodies behind them. That is the
        # shape the v2 serialisation made ordinary (a note object carries
        # its blocks' hashes, so N blocks is N edges per version) and it
        # is the shape the body-only phrasing could not see: ticket #194.
        lines = Array.new(200) { |i| "line #{i}" }
        20.times { |v| notes.set_body(note.id, "#{lines.join('\n')}\nv#{v}") }

        merkle = notes.merkle
        # See the previous example for why: ticket #195's checkpoints
        # would otherwise keep every one of those 21 versions reachable.
        merkle.prune_checkpoints!(0, 0, 0)

        # What the old phrasing measured: unreachable *bodies* alone.
        body_only = db.db.scalar(<<-SQL).as(Int64)
          #{Burl::Merkle::REACHABLE_CTE}
          SELECT (SELECT COALESCE(SUM(size), 0) FROM objects)
               - (SELECT COALESCE(SUM(o.size), 0)
                  FROM reachable r JOIN objects o ON o.hash = r.hash)
          SQL
        body_only.should be > 0

        # ...and the cascade is the larger term, which is the whole of
        # #194. A gate reading `body_only` sees a fraction of what a
        # collection will actually hand back.
        merkle.garbage_bytes.should be > body_only

        # Nothing unreachable left means nothing to estimate, bodies and
        # rows alike -- the edge terms have to go to zero too, or the
        # gate would keep firing on a freshly collected store.
        merkle.gc!
        merkle.garbage_bytes.should eq(0)
        merkle.consistent?.should be_true
      end
    end

    it "under-promises rather than over-promises against a real compact!" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Churn")
        lines = Array.new(200) { |i| "line #{i}" }
        40.times { |v| notes.set_body(note.id, "#{lines.join('\n')}\nv#{v}") }
        # Ticket #195's checkpoints would otherwise keep all 41 versions
        # reachable through `#compact!`'s *default* dense window, and
        # `estimate` below has to be measured against the churn this test
        # is about, not against that policy's tuning.
        db.merkle.prune_checkpoints!(0, 0, 0)
        db.save

        # The direction matters more than the accuracy. `EDGE_ROW_BYTES`
        # and `OBJECT_ROW_OVERHEAD` are rounded down precisely so this
        # holds: a gate that fires slightly late costs nothing, where one
        # that fires early spends a whole-database rewrite to reclaim
        # less than it was promised.
        estimate = db.garbage_bytes + db.reclaimable_bytes
        before = File.size(db.path)
        db.compact!
        freed = before - File.size(db.path)

        estimate.should be > 0
        freed.should be >= estimate
        notes.find(note.id).not_nil!.body.should end_with("v39")
      end
    end

    it "keeps history exactly as long as something names it" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Root", body: "first")
        forked = notes.merkle.root_hash
        notes.merkle.pin!("fork-point")

        notes.set_body(note.id, "second")
        notes.merkle.gc!
        # The pinned tree survives a collection, and is still readable as
        # a tree -- that is what makes it usable as a three-way merge base
        # rather than merely a remembered string.
        notes.merkle.object(forked).should_not be_nil
        old = notes.merkle.note_object(notes.merkle.root_children(forked).first)
        # Through the *blocks*, since `burl-note-v2` (ticket #40): a note
        # object names its blocks and holds none of their text, so this
        # only answers if the pinned root kept the block objects alive
        # too. That is the whole reason block objects are stored rather
        # than merely hashed -- a merge base with no words in it is not a
        # merge base -- and this is where it is checked rather than
        # asserted.
        notes.merkle.body_of(old).should eq("first")

        notes.merkle.unpin!("fork-point")
        # `forked` is also named by a `'checkpoint'` row from the create
        # above (ticket #195) -- unpinning removes the sync pin this
        # example is about, but that checkpoint would otherwise keep
        # `forked` reachable regardless, which is a different retention
        # mechanism with a different (much longer) lifecycle. Cleared
        # here so the assertion below is actually about the pin.
        notes.merkle.prune_checkpoints!(0, 0, 0)
        notes.merkle.gc!
        notes.merkle.object(forked).should be_nil
      end
    end

    # Calibration for `dangling_object_refs`, and the control that makes
    # the spec below mean anything at all: an invariant only ever
    # observed passing is no better evidenced than `#consistent?` was
    # before this spec could show it green on a store with bytes missing.
    #
    # Corrupting the store means reaching past `Burl` and deleting an
    # object row directly -- there is deliberately no method that can do
    # it. A *block* object is the one deleted, and which one matters:
    # `note_hashes.hash` and `merkle_roots.hash` are
    # `REFERENCES objects(hash)` with `foreign_keys=1` on every
    # connection, so SQLite already refuses to strand those, while
    # `object_edges.child_hash` carries no constraint whatsoever. The
    # unenforced direction is the one holding a note object's blocks,
    # which is why this is the shape the store can actually end up in.
    #
    # The predicate keeps its `note_hashes` clause regardless: a `.sql`
    # import replays with `PRAGMA foreign_keys=OFF` (`sql_export.cr:75`),
    # so that half is unpoliced exactly when a store arrives from outside.
    it "names bytes the store refers to and does not have, where #consistent? cannot" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Note", body: "one\ntwo")
        orphaned = Burl::Merkle.block_blob(notes.subtree_blocks(note.id).first).hash

        dangling_object_refs(db).should be_empty

        db.db.exec("DELETE FROM objects WHERE hash = :hash", hash_bin(orphaned))

        dangling = dangling_object_refs(db)
        dangling.size.should eq(1)
        dangling.first.should contain("object_edges.child_hash")
        dangling.first.should contain(orphaned)

        # The control, and the reason this belongs in the file rather
        # than in a handoff paragraph: the tree is now missing bytes a
        # sync peer would be handed, and the invariant this suite has
        # trusted since #45 still reports everything fine. `#consistent?`
        # compares row-derived hashes against `note_hashes`, and both
        # sides are computed from rows nothing touched -- so it cannot
        # see this, and never could.
        notes.merkle.consistent?.should be_true

        # The damage is real and not merely nameable: the note no longer
        # reads back out of the store at all.
        expect_raises(Burl::Merkle::Error) do
          notes.merkle.body_of(notes.merkle.note_object(notes.merkle.hash_of(note.id).not_nil!))
        end
      end
    end

    # The undo path with a collection in the middle of it, which is where
    # a delete and its restore actually sit: `#gc!` runs off the autosave
    # tick (`app.cr:2675` -> `#save_or_compact!` -> `Database#compact!`,
    # gated on `#needs_compaction?`) and not only at shutdown, so a note
    # deleted and undone across that tick meets a store that really did
    # free its objects.
    #
    # The delete -> restore invariant in "the write path always hashes"
    # drives the same two calls and asserts the tree returns to the same
    # hash, but nothing collects in between, so the objects it restores
    # were never gone. Its instrument cannot tell the difference either:
    # `#consistent?` compares row-derived hashes against `note_hashes`
    # and never reads `objects`, so a restore that put the rows back and
    # left the store hollow passes it green.
    #
    # What keeps this honest today is that `#store_leaves` re-sends every
    # block unconditionally, so a restore re-creates whatever the
    # collector took. That is a real per-flush cost (ticket #68) and an
    # obvious thing to want to cache away -- and this is the spec that
    # refuses a cache that skipped a block whose object had been freed.
    it "puts the objects back when a collection lands between a delete and its undo" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        keeper = notes.create(nil, "Keeper", body: "a note nothing deletes")
        doomed = notes.create(nil, "Doomed", body: "first line\nsecond line\nthird line")

        captured = notes.find(doomed.id).not_nil!
        captured_blocks = notes.subtree_blocks(doomed.id)
        captured_blocks.size.should eq(3)
        block_hashes = captured_blocks.map { |block| Burl::Merkle.block_blob(block).hash }
        before = notes.merkle.hash_of(doomed.id).not_nil!
        # There to begin with, or the collection below proves nothing.
        block_hashes.each { |hash| notes.merkle.object(hash).should_not be_nil }

        notes.delete(doomed.id)
        # Since ADR-0026 a delete *retains* the tree it is about to
        # orphan, so the collector alone no longer frees these objects --
        # which is that ticket's whole point, and the reason this spec
        # now prunes first. The scenario stays real: it is a delete whose
        # retention has aged out of `Database#compact!`'s policy bounds
        # before the undo arrives, which is exactly when a restore meets
        # a store that genuinely freed its objects.
        notes.merkle.prune_history!(0, 0)
        # And the two creates plus the delete's own save each named a
        # `'checkpoint'` too (ticket #195), which retains on a much
        # longer clock than `'history'`'s policy bounds -- cleared here
        # for the same reason `#prune_history!` above is.
        notes.merkle.prune_checkpoints!(0, 0, 0)
        notes.merkle.gc!

        # The scenario is real rather than hypothetical: the collector
        # genuinely freed the note object and every block under it, so
        # nothing below can pass by their having survived.
        notes.merkle.object(before).should be_nil
        block_hashes.each { |hash| notes.merkle.object(hash).should be_nil }
        # And it freed them without stranding a reference to them, which
        # is the cascade on `object_edges.parent_hash` doing its job.
        dangling_object_refs(db).should be_empty

        notes.restore(captured, blocks: captured_blocks)

        # The rows are back and hash to what they hashed to before.
        notes.merkle.hash_of(doomed.id).should eq(before)
        notes.merkle.consistent?.should be_true

        # And so are the *bytes*, which is the assertion `#consistent?`
        # cannot make. `#body_of` resolves a note object's blocks out of
        # `objects`, so it answers only if the restore re-created them --
        # the same instrument the pinned-history spec above uses, for the
        # same reason.
        dangling_object_refs(db).should be_empty
        notes.merkle.body_of(notes.merkle.note_object(before))
          .should eq("first line\nsecond line\nthird line")

        # The note that was never deleted still reads through the store
        # too: a collection that took a live note's blocks with the dead
        # one's would fail here rather than silently.
        keeper_hash = notes.merkle.hash_of(keeper.id).not_nil!
        notes.merkle.body_of(notes.merkle.note_object(keeper_hash))
          .should eq("a note nothing deletes")
      end
    end

    it "refuses to let the live root be pinned over or unpinned" do
      with_test_db do |db|
        merkle = Burl::Notes.new(db.db).merkle
        expect_raises(Burl::Merkle::Error) { merkle.pin!("live") }
        expect_raises(Burl::Merkle::Error) { merkle.unpin!("live") }
      end
    end

    it "is what #compact! runs before the vacuum, not something beside it" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Churn")
        # A body big enough that the superseded objects are real bytes,
        # edited enough times to clear the 1 MiB floor on their own.
        body = "x" * 40_000
        60.times { |i| notes.set_body(note.id, "#{body}#{i}") }
        # See the two examples above: ticket #195's checkpoints retain
        # every one of those 61 versions on their own (much longer)
        # clock, and this spec is about the collector/vacuum composition,
        # not that policy's tuning.
        db.merkle.prune_checkpoints!(0, 0, 0)
        release_note_log!(db)
        db.save

        db.garbage_bytes.should be > Burl::Database::COMPACT_MIN_BYTES
        # The trap this composition exists to avoid: object churn is not
        # on the freelist, so a gate that only measured the freelist
        # would answer "no" forever and the collector would never run.
        db.reclaimable_bytes.should be < Burl::Database::COMPACT_MIN_BYTES
        db.needs_compaction?.should be_true

        db.compact!

        db.garbage_bytes.should eq(0)
        db.needs_compaction?.should be_false
        notes.find(note.id).not_nil!.body.should eq("#{body}59")
        notes.merkle.consistent?.should be_true

        # ...and the file is still a polyglot, which is the half a bare
        # collection would have left broken.
        bytes = File.read(db.path).to_slice
        String.new(bytes[-22, 22][0, 4]).should eq("PK\x05\x06")
      end
    end
  end

  describe "migration" do
    it "gives a v1 .burl its first tree without touching the notes" do
      with_scratch_path do |path|
        titles = nil.as(Array(String)?)
        db = Burl::Database.create(path)
        notes = Burl::Notes.new(db.db)
        root = notes.create(nil, "Root", body: "keep me")
        notes.create(root.id, "Child", body: "and me")
        titles = notes.all.map(&.title).sort

        # Wind the file back to exactly what version 1 shipped: the four
        # object-store tables did not exist, and neither did the header
        # version that says so.
        db.db.exec "DROP TABLE merkle_roots"
        db.db.exec "DROP TABLE note_hashes"
        db.db.exec "DROP TABLE object_edges"
        db.db.exec "DROP TABLE objects"
        db.db.exec "PRAGMA user_version = 1"
        db.save
        db.close

        reopened = Burl::Database.open(path)
        begin
          # `CURRENT_VERSION`, not a literal: the claim is that opening
          # brings the file current, and this step was renumbered 2 -> 3
          # when #43's link binding landed in the same batch and took 2.
          reopened.db.scalar("PRAGMA user_version").as(Int64)
            .should eq(Burl::Migrate::CURRENT_VERSION)
          again = Burl::Notes.new(reopened.db)
          again.all.map(&.title).sort.should eq(titles)
          again.merkle.consistent?.should be_true
          again.merkle.stored_root_hash.should_not be_nil
        ensure
          reopened.close
        end
      end
    end
  end

  # #479. `Checkout.revert!` refuses to commit a checkout whose rebuild
  # does not reproduce its target, and compared against the target's
  # *stored* hash -- an equality no serialisation bump can survive, since
  # `#rebuild!` always writes current tags. `#restated` asks the question
  # the verb means: not "are these the bytes we stored" but "is this the
  # tree we stored".
  describe "#restated" do
    # **The load-bearing claim, and the reason this is a correction
    # rather than a relaxation.** On a tree whose objects are already
    # current, restating them is the identity -- so the comparison
    # `revert!` now makes is byte-for-byte the comparison it has always
    # made, on every file that has never lived through a bump. If this
    # example ever fails, the fix has started excusing things it was
    # never meant to.
    it "is the identity on a tree already in the current serialisation" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Parent", body: "one\ntwo")
        notes.create(parent.id, "Child", body: "leaf")
        notes.create(nil, "Sibling", body: "other")

        root = db.merkle.root_hash
        db.merkle.restated(root).should eq(root)
      end
    end

    # The control on the control: an identity that is really a rubber
    # stamp -- returning its argument, or a constant -- would satisfy the
    # example above and prove nothing. Two different trees must restate
    # differently, and a tree whose objects are *not* current must
    # restate to something other than its stored hash, or there is no
    # content flowing through the walk at all.
    it "restates content rather than echoing the hash it was given" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Only", body: "first")
        before = db.merkle.root_hash
        notes.set_body(note.id, "second")
        after = db.merkle.root_hash

        after.should_not eq(before)
        db.merkle.restated(before).should_not eq(db.merkle.restated(after))
        db.merkle.restated(before).should eq(before)

        # **#479's case -- a tree carrying a superseded note object
        # restating to a different hash -- cannot be built any more, and
        # that is #542 rather than a gap here.** `.parse_note` reads one
        # tag, so an object this build cannot write is an object
        # `#restated` cannot read, and every root in a migrated file is
        # current by construction. The arm is ledgered in `#restated`'s
        # own header rather than asserted, because an example that can
        # only be written by planting bytes no reader accepts would be
        # asserting the refusal, which `merkle_spec`'s
        # "refuses every superseded note tag" already does directly.
      end
    end

    it "refuses a hash with no object, and restates a block to itself" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Only", body: "text")
        expect_raises(Burl::Merkle::Error, /no object/) do
          db.merkle.restated("f" * 64)
        end
        block = db.db.scalar("SELECT hash FROM objects WHERE kind = 'block' LIMIT 1").as(Bytes).hexstring
        db.merkle.restated(block).should eq(block)
      end
    end
  end

  # #387. `objects.kind` and the tag inside the body are two records of
  # one fact, and this repo's own `burl.burl` holds a note object where
  # they disagree -- `kind = 'note'` over a `burl-note-v2` body, which
  # `.parse_note` refuses. The invariant had been asserted in a comment
  # for months and never measured.
  describe "#tag_mismatches" do
    # The negative arm. Worth stating on its own because everything else
    # here rests on it: a file burl wrote has none, so a non-empty answer
    # anywhere means something.
    it "is empty for a database burl wrote itself" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Parent", body: "one\ntwo")
        notes.create(parent.id, "Child", body: "leaf")
        db.save
        db.merkle.tag_mismatches.should be_empty
        # Not vacuously: there are objects of all three kinds to disagree.
        db.db.scalar("SELECT count(DISTINCT kind) FROM objects").should eq(3)
      end
    end

    # **The positive control, and it is the point of the example rather
    # than a supplement to it.** A probe whose finding is an absence has
    # to be run against a case that produces a presence, or it is
    # measuring nothing -- and "returns an empty array" is exactly what a
    # probe that reads the wrong column, compares the wrong bytes, or
    # never runs at all also returns. So this plants each kind of
    # disagreement and asserts it is found and correctly described.
    #
    # Planted with raw SQL on purpose. There is no verb that produces
    # this state, which is the whole reason #387 went unnoticed: every
    # writer mints `kind` and the body together (`#block_blob`,
    # `#recompute_now!`), so a fixture built through the real verbs
    # cannot reach it. A test that could only build the state legally
    # would be a test of a state that cannot occur.
    it "finds a planted disagreement of every kind, and names the tag written" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        db.save

        # A v2 note body: #387's own shape, the tag one version back.
        db.db.exec(<<-SQL, hash_bin("a" * 64), "12:burl-note-v2,0:,", 18)
          INSERT INTO objects (hash, kind, body, size) VALUES (:h, 'note', :b, :n)
          SQL
        # A root carrying a note's tag: the mismatch pointing the other
        # way, which a check written only for #387's direction misses.
        db.db.exec(<<-SQL, hash_bin("b" * 64), "12:burl-note-v3,0:,", 18)
          INSERT INTO objects (hash, kind, body, size) VALUES (:h, 'root', :b, :n)
          SQL
        # No netstring at all -- the shape that has no tag to quote.
        db.db.exec(<<-SQL, hash_bin("c" * 64), "not a netstring", 15)
          INSERT INTO objects (hash, kind, body, size) VALUES (:h, 'block', :b, :n)
          SQL

        found = db.merkle.tag_mismatches.to_h { |row| {row.hash, row} }
        found.size.should eq(3)
        found["a" * 64].kind.should eq("note")
        found["a" * 64].tag.should eq("burl-note-v2")
        found["b" * 64].kind.should eq("root")
        found["b" * 64].tag.should eq("burl-note-v3")
        found["c" * 64].kind.should eq("block")
        found["c" * 64].tag.should eq("(no netstring)")
      end
    end

    # The `ELSE ''` arm, and it is a **behavioural** gate rather than a
    # reading of the SQL: without it a kind none of the four `WHEN`s
    # names yields NULL, `x <> NULL` is NULL rather than true, and the
    # object is invisible to this method however it is written. Found
    # by `burl-a1` while adding a fifth `objects.kind` on its own
    # branch; its mutation left all three examples above green, which
    # is why this one exists rather than a comment.
    #
    # **The `CHECK` has to be got round to plant the fixture**, and that
    # is the point rather than a hack: burl cannot write a fifth kind,
    # and the population this method exists for is *a file something
    # else wrote or repaired* -- the same route `Reason::Missing`
    # documents for a foreign key one describe up.
    # `ignore_check_constraints` is the shortest honest way to be that
    # something else, and it is turned back on immediately.
    #
    # The control is the second half: a row of a **known** kind planted
    # the same way is still reported, so a green first half cannot be
    # the fixture failing to land.
    it "reports an object whose kind no arm names, which NULL would hide" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        db.save
        db.merkle.tag_mismatches.should be_empty

        db.db.exec "PRAGMA ignore_check_constraints = ON"
        db.db.exec(<<-SQL, hash_bin("e" * 64), "12:burl-note-v4,0:,", 18)
          INSERT INTO objects (hash, kind, body, size) VALUES (:h, 'stranger', :b, :n)
          SQL
        db.db.exec(<<-SQL, hash_bin("f" * 64), "12:burl-note-v4,0:,", 18)
          INSERT INTO objects (hash, kind, body, size) VALUES (:h, 'note', :b, :n)
          SQL
        db.db.exec "PRAGMA ignore_check_constraints = OFF"

        found = db.merkle.tag_mismatches.to_h { |row| {row.hash, row} }
        # The control first: the known kind is reported, so the fixture
        # really did plant two rows this method can reach.
        found["f" * 64].kind.should eq("note")
        # And the member `ELSE ''` exists for.
        found["e" * 64].kind.should eq("stranger")
        found["e" * 64].tag.should eq("burl-note-v4")
        # `accepted_tags` answers nothing for a kind it does not know,
        # so an unknown kind is a defect rather than a rehash pending.
        found["e" * 64].status.should eq(Burl::Merkle::TagMismatch::Status::Unreadable)
      end
    end

    # **The other failure mode, and every test above is built around the
    # first one.** `ELSE ''` widens what this method reports; the
    # question those examples cannot ask is whether it now fires where
    # it has no standing. So: a corpus with no violation in it at all,
    # where the correct behaviour is silence -- and a fifth kind present
    # and **correctly tagged**, which is the case `ELSE ''` is most
    # likely to have broken, since its whole job is to make an unknown
    # kind compare unequal.
    #
    # It is a clean read rather than a finding, and it is written down
    # as one: a guard that only ever reports is indistinguishable from
    # a guard that finds something in everything.
    it "stays silent on a corpus it has no standing over" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Parent", body: "one\ntwo")
        notes.create(parent.id, "Child", body: "leaf")
        db.save
        db.merkle.tag_mismatches.should be_empty

        # A fifth kind whose body IS current for a note. Before `ELSE
        # ''` this was invisible; after it, it is reported -- and that is
        # correct, because no reader of kind `stranger` exists, so its
        # bytes are unreadable whatever they spell. The point of the
        # example is the LINE BELOW it: every object burl itself wrote
        # stays unreported beside it.
        db.db.exec "PRAGMA ignore_check_constraints = ON"
        db.db.exec(<<-SQL, hash_bin("1" * 64), Burl::Merkle.serialize_note(sample_row, nil, 0, 0))
          INSERT INTO objects (hash, kind, body, size) VALUES (:h, 'stranger', :b, length(:b))
          SQL
        db.db.exec "PRAGMA ignore_check_constraints = OFF"

        reported = db.merkle.tag_mismatches.map(&.hash)
        reported.should eq(["1" * 64])
        # The population that had to stay silent, stated as a number so
        # a fixture that planted nothing cannot pass this.
        db.db.scalar("SELECT COUNT(*) FROM objects").as(Int64).should be > 5
      end
    end
    # It measures and does not refuse, which is a property of the *file*
    # rather than of this method: a database holding one still opens,
    # still reads, and still saves. That is deliberate -- the one
    # database known to hold one is somebody's live notebook, and a
    # refusal on the open path would turn a latent defect into an outage
    # for the only person who has it.
    it "does not stop a database that holds one from opening, reading or saving" do
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        begin
          Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
          db.save
          db.db.exec(<<-SQL, hash_bin("d" * 64), "12:burl-note-v2,0:,", 18)
            INSERT INTO objects (hash, kind, body, size) VALUES (:h, 'note', :b, :n)
            SQL
          db.save
        ensure
          db.close
        end

        reopened = Burl::Database.open(path)
        begin
          # **Zero, and this read `eq(1)` until #563.** The object is
          # still planted and the open still succeeds; what changed is
          # that `Migrate` now *drops* a superseded object on the way in
          # (ADR-0016 rule 4, enforced at every bump) rather than
          # carrying it, so the mismatch does not survive its own reopen.
          #
          # The property this example is named for is untouched, and the
          # rest of the block is what asserts it: a database that held
          # one **opens, reads and saves**. The paragraph above rejected
          # a *refusal* on the open path for turning a latent defect into
          # an outage, and that argument still stands -- dropping is not
          # refusing, and the file below is fully usable.
          reopened.merkle.tag_mismatches.size.should eq(0)
          Burl::Notes.new(reopened.db).all.map(&.title).should eq(["Alpha"])
          Burl::Notes.new(reopened.db).create(nil, "Beta", body: "two")
          reopened.save
          reopened.merkle.consistent?.should be_true
        ensure
          reopened.close
        end
      end
    end

    # The mapping is one place (`Merkle.expected_tag`) because two
    # spellings of one fact is what this ticket is about. `schema.sql`'s
    # `CHECK (kind IN (...))` is the authority on the set, so this reads
    # it back rather than repeating it -- `formats_spec.cr`'s method,
    # for `Stats`' documented reason: an unguarded mirror rots silently.
    it "knows a tag for every kind the schema allows, and for nothing else" do
      # `SCHEMA_SQL` with comments stripped, `formats_spec.cr`'s idiom
      # and for its reason: the prose above this constraint quotes it,
      # and a regex over the raw text matches the sentence first.
      ddl = Burl::Database::SCHEMA_SQL.lines.map(&.sub(/--.*$/, "")).join("\n")
      matches = ddl.scan(/CHECK\s*\(\s*kind\s+IN\s*\(([^)]+)\)\s*\)/)
      # Exactly one, asserted rather than assumed. `merkle_roots.kind`
      # has a CHECK of its own with the same shape, so a regex that
      # matched either would compare object kinds against root kinds and
      # pass or fail for the wrong reason.
      matches.map { |m| m[1] }.select(&.includes?("'note'")).size.should eq(1)
      clause = matches.map { |m| m[1] }.find(&.includes?("'note'"))
      kinds = clause.not_nil!.scan(/'([a-z]+)'/).map(&.[1])
      kinds.sort.should eq(%w[annotation annotations block guidance note root settings])
      kinds.each { |kind| Burl::Merkle.expected_tag(kind).should_not be_nil }
      Burl::Merkle.expected_tag("dictionary").should be_nil
    end

    # **There is a THIRD list, and this example did not hold it** --
    # found by #525 adding a kind, and the reason this is a
    # separate example rather than three more lines above.
    #
    # The one above holds the schema's CHECK against `.expected_tag`.
    # `#tag_mismatches` carries its own `CASE kind WHEN ...` inside SQL,
    # and a kind that CASE does not name yields **NULL**: `x <> NULL` is
    # NULL, NULL is not true, so an object of that kind can never be
    # reported however it is written. The detector goes quiet for
    # exactly the kind nobody remembered.
    #
    # Asserted as behaviour rather than by reading the SQL: for every
    # kind the schema admits, store an object whose body carries the
    # wrong tag and require it to come back. A source-text check would
    # pass on a CASE whose arm existed and compared the wrong thing.
    it "reports a mis-tagged object of EVERY kind the schema allows" do
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        begin
          ddl = Burl::Database::SCHEMA_SQL.lines.map(&.sub(/--.*$/, "")).join("\n")
          clause = ddl.scan(/CHECK\s*\(\s*kind\s+IN\s*\(([^)]+)\)\s*\)/)
            .map { |m| m[1] }.find(&.includes?("'note'")).not_nil!
          kinds = clause.scan(/'([a-z]+)'/).map(&.[1])
          kinds.size.should be > 1

          kinds.each_with_index do |kind, i|
            # A body opening with a tag that is nobody's, so the row is
            # wrong for its kind whatever the kind is. Distinct per kind
            # so `hash` (the primary key) does not collide.
            #
            # **Binary, not hex**: `objects.hash` became a 32-byte BLOB
            # with #542, and a TEXT value in it raises rather than
            # widening -- which is how the rebase found this line.
            body = "10:not-a-tag,#{i}"
            db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (:h, :k, :s, :b)",
              hash_bin(i.to_s(16).rjust(64, '0')), kind, body.bytesize, body
          end

          reported = Burl::Merkle.new(db.db).tag_mismatches.map(&.kind).to_set
          # Every one of them, and the set equality is the point: a
          # missing arm shows up as a kind absent from this set.
          reported.should eq(kinds.to_set)
        ensure
          db.close
        end
      end
    end
  end

  describe "#body_mismatches" do
    # The negative arm, and it has to come with its own presence or it
    # is measuring nothing -- `#tag_mismatches`' rule one describe
    # block up, applied to the probe beside it.
    it "is empty for a database burl wrote itself" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Parent", body: "one\ntwo")
        notes.create(parent.id, "Child", body: "leaf")
        db.save
        db.merkle.body_mismatches.should be_empty
        # Not vacuously: there are notes with hashes to disagree.
        db.db.scalar("SELECT count(*) FROM note_hashes").should eq(2)
      end
    end

    it "reports a note whose rows moved and whose hash did not" do
      # The state #412 closed the window on, built the way the window
      # used to leave it: the rows change and `note_hashes` does not.
      # `blocks` is written directly here because every mutator burl
      # has now publishes both halves in one transaction -- which is
      # the fix, and is exactly why this cannot be produced through
      # one.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Drifted", body: "before")
        notes.create(nil, "Steady", body: "unchanged")
        db.save
        db.merkle.body_mismatches.should be_empty

        before_hash = db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring
        db.db.exec "UPDATE blocks SET text = 'after' WHERE note_id = ?", note.id
        # The trigger keeps `notes.body` with the rows, which is the
        # half that moved; the hash is the half that did not.
        db.db.scalar("SELECT body FROM notes WHERE id = ?", note.id).should eq("after")
        db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring.should eq(before_hash)

        found = db.merkle.body_mismatches
        found.size.should eq(1)
        found.first.note_id.should eq(note.id)
        found.first.hash.should eq(before_hash)
        found.first.reason.should eq(Burl::Merkle::BodyMismatch::Reason::Differs)
        found.first.differs?.should be_true
      end
    end

    it "reports a note nothing ever hashed rather than not checking it" do
      # The reason for the `LEFT JOIN`. An inner join would leave this
      # note uncompared and still answer "none", which makes "checked,
      # none" a claim about the notes that happened to have a row.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Unhashed", body: "text")
        db.save
        db.db.exec "DELETE FROM note_hashes WHERE note_id = ?", note.id

        found = db.merkle.body_mismatches
        found.map(&.note_id).should eq([note.id])
        found.first.hash.should be_nil
        found.first.unhashed?.should be_true
        found.first.differs?.should be_false
      end
    end

    it "separates a hash that names nothing from a body that merely moved" do
      # Three reasons rather than one count, because they are three
      # different questions: nothing hashed it, the hash names nothing,
      # or the two disagree about the text.
      #
      # **`note_hashes.hash REFERENCES objects(hash)`, so burl itself
      # cannot produce this** -- every connection it opens sets
      # `foreign_keys=1`. It is still reachable, and by exactly the
      # route this whole instrument exists for: a file written or
      # repaired by something that did not enforce them. So the fixture
      # turns enforcement off rather than the reason being deleted as
      # unreachable, which it is not.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Orphaned", body: "text")
        db.save
        hash = db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring
        db.db.exec "PRAGMA foreign_keys = OFF"
        db.db.exec "DELETE FROM object_edges WHERE parent_hash = ?", hash_bin(hash)
        db.db.exec "DELETE FROM objects WHERE hash = ?", hash_bin(hash)
        db.db.exec "PRAGMA foreign_keys = ON"

        found = db.merkle.body_mismatches
        found.map(&.reason).should eq([Burl::Merkle::BodyMismatch::Reason::Missing])
        found.first.hash.should eq(hash)
      end
    end

    it "separates a note object whose blocks are gone from one that is missing itself" do
      # The fourth reason, and the last untested branch of the four. The
      # note object is intact and readable; a block object it names is
      # not, so the body cannot be reconstructed at all -- which is a
      # different answer from "reconstructed, and it disagrees", and
      # reporting them as one number would make the count unreadable.
      #
      # Reachable by the same route as `Missing` and built the same way:
      # `object_edges.child_hash` references `objects(hash)` too.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Gapped", body: "one\ntwo")
        db.save
        hash = db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", note.id).as(Bytes).hexstring
        block_hash = db.db.scalar(
          "SELECT child_hash FROM object_edges WHERE parent_hash = ? ORDER BY seq LIMIT 1", hash_bin(hash)).as(Bytes).hexstring
        # **The edge STAYS and only the object goes (#542).** Before v5
        # the note object carried its block hashes inline, so deleting
        # the edge as well left the note readable and the block absent.
        # Now the edges ARE the block list, so removing one changes what
        # the note names -- the body's count stops matching and
        # `.parse_note` raises, which is `Missing`-shaped corruption
        # rather than `Incomplete`-shaped. Deleting the object alone is
        # the fixture that still builds the state this example is
        # about: a note object that reads perfectly and names a block
        # whose bytes are gone.
        db.db.exec "PRAGMA foreign_keys = OFF"
        db.db.exec "DELETE FROM objects WHERE hash = ?", hash_bin(block_hash)
        db.db.exec "PRAGMA foreign_keys = ON"

        found = db.merkle.body_mismatches
        found.map(&.reason).should eq([Burl::Merkle::BodyMismatch::Reason::Incomplete])
        # The note object itself is still readable, which is what makes
        # this a different fact from `Missing`.
        db.merkle.note_object?(hash).should_not be_nil
      end
    end
  end
end

# #563: `Migrate` has to tell "older than me, rehash it forward" from
# "newer than me, do not touch it", and `#live_tree_current?` answers
# false to both.
describe "Burl::Merkle.tag_from_the_future?" do
  it "says no to the tags this build writes" do
    Burl::Merkle::ALL_TAGS.each do |tag|
      Burl::Merkle.tag_from_the_future?(tag).should be_false
    end
  end

  it "says no to an OLDER tag, which is residue and not a newer file" do
    # The half that must not refuse: every one of these is a tag some
    # release of burl really wrote, and a file holding them is a file
    # this build cleans up rather than one it should back away from.
    Burl::Merkle.tag_from_the_future?("burl-note-v5").should be_false
    Burl::Merkle.tag_from_the_future?("burl-note-v6").should be_false
    Burl::Merkle.tag_from_the_future?("burl-tree-v1").should be_false
  end

  it "says yes to a later version of a tag it knows" do
    # v11: since ADR-0052 v8 and since ADR-0056 v9 and v10 are CURRENT
    # note tags, so the first note version from the future is the one
    # after them.
    Burl::Merkle.tag_from_the_future?("burl-note-v99").should be_true
    {"burl-note-v8", "burl-note-v9", "burl-note-v10"}.each { |t| Burl::Merkle.tag_from_the_future?(t).should be_false }
    Burl::Merkle.tag_from_the_future?("burl-block-v2").should be_true
  end

  it "fails CLOSED on anything it cannot read" do
    # Deliberately asymmetric, and the header says why: a false yes is a
    # refusal somebody can read, a false no is a notebook rewritten
    # backwards.
    Burl::Merkle.tag_from_the_future?("burl-parsnip-v1").should be_true
    Burl::Merkle.tag_from_the_future?("burl-note").should be_true
    Burl::Merkle.tag_from_the_future?("burl-note-vX").should be_true
    Burl::Merkle.tag_from_the_future?("").should be_true
  end

  it "compares numerically, not as text" do
    # `"15" < "9"` as strings. v14 is current since ADR-0066, so the
    # example is the first version after it.
    Burl::Merkle.split_tag("burl-note-v15").should eq({"burl-note", 15})
    Burl::Merkle.tag_from_the_future?("burl-note-v15").should be_true
  end
end
