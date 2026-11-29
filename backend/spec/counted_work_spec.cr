require "./spec_helper"
require "./support/counted"

# The gate ticket #306 asked for: what a write *does*, asserted as exact
# integers, instead of what it took, asserted against a clock.
#
# `spec/support/counted.cr` carries the argument for counting rather than
# timing and for the mechanism. This file is the claims themselves, and
# every number in it was measured against this tree before it was written
# down -- including the two that contradicted the tickets that prompted
# them, which are called out where they sit.
#
# ## What this deliberately does not gate
#
# Three things, each because a row count genuinely cannot see them, and
# each still measured by a benchmark that says so:
#
# - **`Blocks#deferring`'s factor.** Its saving is trigger bodies not
#   executed -- SQLite has no statement-level trigger, so N block rows
#   written is N whole-note `group_concat` materialisations unless the
#   deferral stops them. Nothing that runs inside a trigger writes a row
#   this can count; the rows written are identical either way. That one
#   stays `blocks_perf_bench.cr` section 2.
# - **`Merkle#touch!`'s one commit per ascent.** `#transactional` is worth
#   2 ms against 120 ms on a deep note and costs exactly zero rows, being
#   a statement about fsyncs. `merkle_perf_bench.cr` keeps it.
# - **SQL statements issued.** Counting them means a shim around
#   `DB::Database` in production code (see `support/counted.cr`), and the
#   claims this repo's comments actually make -- "two UPDATEs per line" --
#   are per-row claims that `BlockWrites` answers directly.
#
# There is no third route where a count would fit and was skipped. If one
# turns up, it belongs here rather than in a new check.
describe "counted work" do
  line_body = ->(lines : Int32) do
    Array.new(lines) { |i| "#{i}. a line of prose long enough to be worth indexing" }.join('\n')
  end

  # The whole-body route (`Blocks#replace_all`): the CLI, the MCP server,
  # an import -- every writer that has only text.
  set_body = ->(notes : Burl::Notes, id : Int64, edit : Array(String) -> Nil) do
    lines = Burl::Blocks.split(notes.find(id).not_nil!.body)
    edit.call(lines)
    notes.set_body(id, Burl::Blocks.join(lines))
  end

  # The editor's route (`Blocks#reconcile`): the buffer arrives as
  # `{block id, text}` per line, so nothing is guessed.
  set_body_lines = ->(notes : Burl::Notes, id : Int64, edit : Array({String?, String}) -> Nil) do
    buffer = notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text} }
    edit.call(buffer)
    notes.set_body_lines(id, buffer)
  end

  describe "block rows written" do
    # Ticket #295 measured this edit and recorded "deleting line 0 of a
    # six-line note kept 1 of 6 block identities through `replace_all`".
    # Measured here against this tree it keeps **none**: `#replace_all`
    # compares by index, every one of the five survivors now holds the
    # text of the line below it, and every one is therefore re-minted.
    # The ticket's shape of the claim was right and its number was not,
    # which is the argument for the claim living in a spec.
    it "re-mints every survivor when set_body deletes the first line" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Six", body: line_body.call(6))

        counted = Burl::Support::Counted.block_writes(notes.blocks, note.id) do
          set_body.call(notes, note.id, ->(lines : Array(String)) { lines.delete_at(0); nil })
        end

        counted.inserted.should eq 0
        counted.updated.should eq 5
        counted.deleted.should eq 1
        counted.kept.should eq 0
      end
    end

    it "keeps every survivor when set_body_lines deletes the first line" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Six", body: line_body.call(6))

        counted = Burl::Support::Counted.block_writes(notes.blocks, note.id) do
          set_body_lines.call(notes, note.id,
            ->(buffer : Array({String?, String})) { buffer.delete_at(0); nil })
        end

        counted.inserted.should eq 0
        counted.updated.should eq 0
        counted.deleted.should eq 1
        counted.kept.should eq 5
      end
    end

    # The edit `blocks.cr` calls "one keystroke that created one line",
    # and the reason ticket #46's editor exists. One hundred rows against
    # none, for the identical user action.
    it "rewrites every row below an insertion through set_body" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Hundred", body: line_body.call(100))

        counted = Burl::Support::Counted.block_writes(notes.blocks, note.id) do
          set_body.call(notes, note.id, ->(lines : Array(String)) { lines.unshift("fresh"); nil })
        end

        counted.inserted.should eq 1
        counted.updated.should eq 100
        counted.deleted.should eq 0
        counted.rows.should eq 101
        counted.kept.should eq 0
      end
    end

    it "writes one row for an insertion through set_body_lines" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Hundred", body: line_body.call(100))

        counted = Burl::Support::Counted.block_writes(notes.blocks, note.id) do
          set_body_lines.call(notes, note.id, ->(buffer : Array({String?, String})) {
            buffer.unshift({nil.as(String?), "fresh"}); nil
          })
        end

        counted.inserted.should eq 1
        counted.updated.should eq 0
        counted.deleted.should eq 0
        counted.rows.should eq 1
        counted.kept.should eq 100
      end
    end

    # The steady state, and the one case where the two routes agree on
    # rows: an in-place retype writes one row either way. They still
    # disagree on identity, because `#replace_all` re-mints the line it
    # rewrote and `#reconcile` does not -- which is what the object
    # counts below turn into permanent storage.
    it "writes one row for an in-place retype on either route" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        whole = notes.create(nil, "Whole", body: line_body.call(100))
        editor = notes.create(nil, "Editor", body: line_body.call(100))

        by_body = Burl::Support::Counted.block_writes(notes.blocks, whole.id) do
          set_body.call(notes, whole.id, ->(lines : Array(String)) { lines[50] = "retyped"; nil })
        end
        by_lines = Burl::Support::Counted.block_writes(notes.blocks, editor.id) do
          set_body_lines.call(notes, editor.id, ->(buffer : Array({String?, String})) {
            buffer[50] = {buffer[50][0], "retyped"}; nil
          })
        end

        by_body.rows.should eq 1
        by_lines.rows.should eq 1
        by_body.kept.should eq 99
        by_lines.kept.should eq 100
      end
    end

    it "writes nothing when the body is unchanged" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Six", body: line_body.call(6))
        unchanged = notes.find(note.id).not_nil!.body

        counted = Burl::Support::Counted.block_writes(notes.blocks, note.id) do
          notes.set_body(note.id, unchanged)
        end

        counted.rows.should eq 0
        counted.kept.should eq 6
      end
    end
  end

  describe "objects minted" do
    # The headline of #306 was that object cost scaled with note
    # **length**, not with edit size: one line retyped paid one
    # `object_edges` row per line of the note, which is why `burl.burl`
    # grew 10.6 MB to 18.8 MB in one session on a note that had reached
    # 268 blocks. Since ADR-0063 the version is stored as a delta of the
    # one it replaced, so the rows are the edit's, at every size.
    {10, 100, 268}.each do |size|
      it "mints three objects and 5 edge rows for one retyped line of a #{size}-line note" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "N", body: line_body.call(size))

          counted = Burl::Support::Counted.store_writes(db.db) do
            set_body.call(notes, note.id, ->(lines : Array(String)) {
              lines[size // 2] = "retyped once"; nil
            })
          end

          counted.blocks.should eq 1
          counted.notes.should eq 1
          counted.roots.should eq 1
          counted.objects.should eq 3
          # The note's delta: its base, a copy of the lines above, the
          # retyped line, a copy of the lines below. Then the one edge the
          # root needs to name this note, which a root stores in full.
          counted.edges.should eq 4 + 1
        end
      end
    end

    # Not one block changed. Before ADR-0063 every edge was written again
    # anyway; now the new version is one copy of the old list, so the
    # rename stores its base row and that copy, and the root its one edge.
    it "stores one copy of the list for a rename that touches no block" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Rename me", body: line_body.call(100))

        counted = Burl::Support::Counted.store_writes(db.db) { notes.rename(note.id, "Renamed") }

        counted.blocks.should eq 0
        counted.notes.should eq 1
        counted.roots.should eq 1
        counted.edges.should eq 2 + 1
      end
    end

    # The most expensive thing `#replace_all` does, and it is invisible in
    # the row counts above: re-minting a `stable_id` re-mints the *block
    # object*, because identity is inside the bytes that are hashed. One
    # keystroke at the top of a hundred-line note therefore adds a
    # hundred and one permanent objects through the whole-body route and
    # one through the editor's.
    it "mints one block object per re-minted identity" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        whole = notes.create(nil, "Whole", body: line_body.call(100))
        by_body = Burl::Support::Counted.store_writes(db.db) do
          set_body.call(notes, whole.id, ->(lines : Array(String)) { lines.unshift("fresh"); nil })
        end

        editor = notes.create(nil, "Editor", body: line_body.call(100))
        by_lines = Burl::Support::Counted.store_writes(db.db) do
          set_body_lines.call(notes, editor.id, ->(buffer : Array({String?, String})) {
            buffer.unshift({nil.as(String?), "fresh"}); nil
          })
        end

        by_body.blocks.should eq 101
        by_lines.blocks.should eq 1
      end
    end

    # The dedupe, and the one place it cannot help. Typing a line and
    # typing it back is a no-op to the content store *only* if identity
    # survived the first edit -- so the editor's route ends where it
    # started and mints nothing, while the whole-body route mints a
    # fourth object for text it has already stored twice.
    it "returns free to a previous state only through set_body_lines" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)

        whole = notes.create(nil, "Whole", body: line_body.call(20))
        original = notes.find(whole.id).not_nil!.body
        set_body.call(notes, whole.id, ->(lines : Array(String)) { lines[10] = "changed"; nil })
        by_body = Burl::Support::Counted.store_writes(db.db) { notes.set_body(whole.id, original) }

        editor = notes.create(nil, "Editor", body: line_body.call(20))
        was = notes.blocks.of(editor.id)[10].text
        set_body_lines.call(notes, editor.id, ->(buffer : Array({String?, String})) {
          buffer[10] = {buffer[10][0], "changed"}; nil
        })
        by_lines = Burl::Support::Counted.store_writes(db.db) do
          set_body_lines.call(notes, editor.id, ->(buffer : Array({String?, String})) {
            buffer[10] = {buffer[10][0], was}; nil
          })
        end

        by_body.blocks.should eq 1
        by_body.notes.should eq 1
        # A delta of the changed version (base, copy, the re-minted line,
        # copy) and the root's one edge (ADR-0063).
        by_body.edges.should eq 4 + 1

        by_lines.objects.should eq 0
        by_lines.edges.should eq 0
      end
    end

    it "mints nothing at all for a write that changes nothing" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "N", body: line_body.call(20))
        unchanged = notes.find(note.id).not_nil!.body

        counted = Burl::Support::Counted.store_writes(db.db) { notes.set_body(note.id, unchanged) }

        counted.objects.should eq 0
        counted.edges.should eq 0
      end
    end

    # **#542 inverted this example, and its going red is the finding
    # rather than churn.**
    #
    # It read "grows the note object by at least a hash per line", with
    # `(268 - 10) * 64` as the floor -- sixty-four hex characters plus a
    # length prefix per line. That was true for four serialisation
    # versions and it is the exact cost #542 removed: a note object no
    # longer carries its blocks' hashes at all, so **the floor became a
    # ceiling and the constant became a statement about a format that
    # is gone.**
    #
    # What a note object costs per line now is the *decimal width of a
    # count* -- `net(block_count)` -- so 258 extra lines buy single
    # digits, not sixteen kilobytes. The bytes moved to `object_edges`,
    # one row per block, which is the control below: the saving is a
    # change of *where*, not a claim that the tree stopped naming its
    # blocks.
    it "no longer grows the note object by a hash per line, and the edges carry it instead" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        small = notes.create(nil, "Small", body: line_body.call(10))
        large = notes.create(nil, "Large", body: line_body.call(268))

        small_size = Burl::Support::Counted.note_object_size(db.db, notes.merkle, small.id)
        large_size = Burl::Support::Counted.note_object_size(db.db, notes.merkle, large.id)

        # The old floor is now an impossibility: 258 lines used to add at
        # least 16,512 bytes to the object and now add fewer than ten.
        (large_size - small_size).should be < 10
        # Stated the other way too, because "under ten" would also be
        # satisfied by a note object that had stopped describing its
        # blocks at all: the body still says how many there are.
        notes.merkle.note_object(notes.merkle.hash_of(large.id).not_nil!)
          .blocks.size.should eq(268)

        # And the control -- the cost is in the edges, one per block,
        # which is the only copy since v5.
        edges = ->(id : Int64) do
          db.db.scalar("SELECT COUNT(*) FROM object_edges WHERE parent_hash = ?",
            hash_bin(notes.merkle.hash_of(id).not_nil!)).as(Int64)
        end
        (edges.call(large.id) - edges.call(small.id)).should eq(268 - 10)

        # The trade `blocks_perf_bench.cr` section 4 describes is the
        # half that reversed. A v1 object carried the text; v2 through v4
        # carried a hash per line, which was *longer* than most lines
        # people write; v5 carries neither, so a note object is now
        # comfortably smaller than the body it stands for.
        large_size.should be < notes.find(large.id).not_nil!.body.bytesize
      end
    end
  end

  describe "the ascent" do
    # `Merkle#touch!` rehashes O(depth) notes and publishes one root, and
    # the object counts say exactly that: one note object per level, one
    # root, and one block object for the line that changed. This is the
    # countable half of `merkle_perf_bench.cr`; the other half is the
    # single commit, which no row count can see.
    (1..4).each do |depth|
      it "mints #{depth} note object(s) for an edit at depth #{depth}" do
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          parent = nil.as(Int64?)
          leaf = uninitialized Burl::Note
          depth.times do |i|
            leaf = notes.create(parent, "D#{i}", body: line_body.call(10))
            parent = leaf.id
          end

          counted = Burl::Support::Counted.store_writes(db.db) do
            set_body.call(notes, leaf.id, ->(lines : Array(String)) { lines[5] = "retyped"; nil })
          end

          counted.blocks.should eq 1
          counted.notes.should eq depth
          counted.roots.should eq 1
          # The leaf's delta (base, copy, the retyped line, copy), then for
          # every ancestor a delta of its ten blocks and one child (base,
          # a copy of the blocks, the new child), then the root naming its
          # single top-level note, in full (ADR-0063).
          counted.edges.should eq 4 + 3 * (depth - 1) + 1
        end
      end
    end

    it "pays nothing for a sibling it did not touch" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        edited = notes.create(nil, "A", body: line_body.call(10))
        notes.create(nil, "B", body: line_body.call(100))

        counted = Burl::Support::Counted.store_writes(db.db) do
          set_body.call(notes, edited.id, ->(lines : Array(String)) { lines[5] = "retyped"; nil })
        end

        # A's delta, four rows, and two for the root's two children.
        # B's hundred lines are not in the sum, which is the property that
        # keeps a big note from taxing every other note's save.
        counted.edges.should eq 4 + 2
        counted.notes.should eq 1
      end
    end
  end
end
