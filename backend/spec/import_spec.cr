require "./spec_helper"

# Reintegration (#149, ADR-0026): publish a copy, diverge both sides,
# drain it back. Every fixture goes through the real verbs — `Notes`,
# `Blocks#set_text` (the editor-shaped edit that *keeps* a block's
# stable id; `set_body` deliberately re-mints identity on changed lines,
# which is a different scenario), `publish_copy_to`, `import_from!` —
# because the tiers are defined over block identity and a fixture that
# forged identities would prove nothing about the app.

private DEVICE = "import-spec-device"

# One published fork: home seeded, saved, published. The copy starts
# byte-identical, fork pin and `published_copies` rows in both files.
private def with_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "(A) task")
      parent = notes.create(nil, "Parent")
      notes.create(parent.id, "Child", body: "leaf")
      home.save
      copy_id = home.publish_copy_to(copy_path)
      yield home, copy_path, copy_id
    end
  end
end

# Open the copy, mutate it through the yielded handles, and leave it at
# rest (saved, closed, WAL folded in) the way a real second device
# would before handing the file back.
private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db), Burl::Blocks.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

# #375's other half, and #544's third member: drain a copy, revert the
# drain, and the copy must drain again. With `tie`, every row naming the
# copy's tree is set to `live`'s millisecond after the revert, and the
# tie is asserted, so the example does not depend on how fast the revert
# ran.
#
# Why the tie is the case to pin: `revert_to!` keeps the tree it is
# leaving -- the copy's -- as a history snapshot and then writes `live`,
# often within one millisecond. The next drain's base is the newest tree
# both files name, and a same-millisecond tie goes to the row named last
# (`Merkle#named_trees`). Until 4a7e44df9, `live` kept rowid 1 across
# every restamp and lost that tie, so the base became the copy's own tree
# and the drain found nothing to do. #544 measured that as 3 failures in
# 150; on the 2026-11-07 tree it was 24 to 43 in 300.
private def revert_releases_record(tie : Bool) : Nil
  with_fork do |home, _, _|
    with_scratch_path do |raw_path|
      home.save
      File.copy(home.path, raw_path)
      with_copy(raw_path) do |copy, notes, _|
        notes.delete(note_titled(copy, "Child").id)
      end
      result = home.import_from!(raw_path)
      result.nothing_to_do.should be_false
      import_id = result.import_id.not_nil!
      home.import_from!(raw_path).nothing_to_do.should be_true
      theirs = home.db.scalar("SELECT theirs_root FROM imports WHERE import_id = :id", import_id).as(Bytes)

      snapshot = home.merkle.roots("history").find { |r| r.reason == "import #{import_id}" }
      home.revert_to!(snapshot.not_nil!.name)

      if tie
        live_at = "(SELECT created_at FROM merkle_roots WHERE name = 'live')"
        home.db.exec("UPDATE merkle_roots SET created_at = #{live_at} WHERE hash = :t AND name <> 'live'", theirs)
        home.db.scalar("SELECT COUNT(*) FROM merkle_roots WHERE hash = :t AND name <> 'live' AND created_at = #{live_at}", theirs)
          .as(Int64).should be > 0 # the fixture fired: a row naming the copy's tree ties live
      end

      home.db.scalar("SELECT COUNT(*) FROM merkle_roots WHERE name LIKE :p",
        "import:#{import_id}:%").should eq(0)
      home.import_from!(raw_path).nothing_to_do.should be_false
      expect_coherent(home)
    end
  end
end

# Two generations of copy: home publishes the child, the child saves a
# copy of *itself*. `#save_copy_to` for the second step because that is
# the File menu's verb and the one an ordinary person reaches for; both
# copy-out verbs stamp identically since #195.
#
# The grandchild is where #218 lives. A copy is a `VACUUM INTO` of its
# source, so it inherits the child's whole `published_copies` table —
# the grandparent lineage's `is_copy = 1` row included — and then has
# its own row flipped on the way out. Two rows claiming to be the copy,
# and both claims true.
private def with_grandchild(&)
  with_fork do |home, child_path, child_id|
    with_scratch_path do |grand_path|
      grand_id = ""
      with_copy(child_path) do |child, _, _|
        grand_id = child.save_copy_to(grand_path)
      end
      yield home, child_path, child_id, grand_path, grand_id
    end
  end
end

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def block_sid(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(note_titled(db, title).id)[index].stable_id
end

# Every `import:<id>:consumed` record home currently holds (#392). The
# name is the fact -- there is no `kind` of its own, for
# `Merkle.merge_base_pin?`'s reason -- so this is a `LIKE`, and it is a
# helper rather than an inline query because three examples ask it and
# the ticket is entirely about how many rows come back.
private def consumed_records(db : Burl::Database) : Array(String)
  rows = [] of String
  db.db.query("SELECT name FROM merkle_roots WHERE name LIKE 'import:%:consumed' " \
              "ORDER BY created_at, name") do |rs|
    rs.each { rows << rs.read(String) }
  end
  rows
end

# One round of "the copy moved on, drain it" against a discovered
# source, with home moving on too.
#
# **Home's own edit is load-bearing rather than colour.** With home
# passive the merge result *is* theirs' tree, so home ends up naming
# theirs' root as its own live root and its own checkpoint -- and the
# reclaim example would then be asserting that a reachable object had
# been collected, which is not its claim and would fail for the right
# reason at the wrong time. Diverging keeps every `theirs_root` a tree
# that only the consumed record names.
private def drain_round(home : Burl::Database, raw_path : String,
                        sid : String, round : Int32) : Burl::Import::Result
  with_copy(raw_path) do |_, _, blocks|
    blocks.set_text(sid, "on the train, round #{round}")
  end
  Burl::Blocks.new(home.db).set_text(
    block_sid(home, "Beta", 0), "(A) task, at the desk #{round}")
  home.save
  result = home.import_from!(raw_path)
  result.nothing_to_do.should be_false
  result
end

# Move a note's block from one position to another, through the real
# verb. `Blocks#reorder` is *handed* the ordinals it mints between, so
# they are read fresh here and taken from the note minus the block being
# moved -- the neighbours are the ones it will actually land between.
private def move_block(db : Burl::Database, title : String,
                       from : Int32, to : Int32) : Nil
  blocks = Burl::Blocks.new(db.db)
  rows = blocks.of(note_titled(db, title).id)
  moving = rows[from]
  rest = rows.reject { |row| row.stable_id == moving.stable_id }
  blocks.reorder(moving.stable_id,
    after: to.zero? ? nil : rest[to - 1].ordinal,
    before: rest[to]?.try(&.ordinal))
end

private def ordinals(db : Burl::Database, title : String) : Array(String)
  Burl::Blocks.new(db.db).of(note_titled(db, title).id).map(&.ordinal)
end

# The engine's own honesty checks, asked after every apply: the hashes
# describe the rows, the bodies describe the blocks, and nothing in the
# store names bytes that are not there.
private def expect_coherent(db : Burl::Database)
  db.merkle.consistent?.should be_true
  Burl::Blocks.new(db.db).consistent?.should be_true
  dangling_object_refs(db).should be_empty
end

describe Burl::Import do
  describe "the publish stamp" do
    it "records the lineage in both files, the copy marked as the copy" do
      with_fork do |home, copy_path, copy_id|
        fork_root = home.merkle.root_hash
        home.db.scalar("SELECT is_copy FROM published_copies WHERE copy_id = :id", copy_id)
          .should eq(0)
        home.merkle.root_hash_named("fork:#{copy_id}").should eq(fork_root)

        with_copy(copy_path) do |copy, _, _|
          copy.db.scalar("SELECT is_copy FROM published_copies WHERE copy_id = :id", copy_id)
            .should eq(1)
          copy.merkle.root_hash_named("fork:#{copy_id}").should eq(fork_root)
        end
      end
    end
  end

  describe ".apply!" do
    it "tier 1: theirs-only changes apply untouched, mine-only stay" do
      with_fork do |home, copy_path, copy_id|
        with_copy(copy_path) do |copy, notes, blocks|
          notes.create(nil, "Written on the road", body: "only the copy has this")
          blocks.set_text(block_sid(copy, "Child", 0), "leaf, watered")
        end
        home_notes = Burl::Notes.new(home.db)
        home_notes.set_body(note_titled(home, "Alpha").id, "one\ntwo\nthree\nfour")

        result = home.import_from!(copy_path)
        result.nothing_to_do.should be_false
        result.conflict_count.should eq(0)
        result.merged_root.should eq(home.merkle.root_hash)

        note_titled(home, "Written on the road").body.should eq("only the copy has this")
        note_titled(home, "Child").body.should eq("leaf, watered")
        note_titled(home, "Alpha").body.should eq("one\ntwo\nthree\nfour")
        home.db.scalar("SELECT COUNT(*) FROM merge_conflicts").should eq(0)
        home.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id", copy_id)
          .should_not be_nil
        expect_coherent(home)
      end
    end

    it "tier 2: non-overlapping regions of one block merge by diff3 — the todo.txt case" do
      with_fork do |home, copy_path, _|
        sid = block_sid(home, "Beta", 0)
        Burl::Blocks.new(home.db).set_text(sid, "(B) task")
        with_copy(copy_path) do |_, _, blocks|
          blocks.set_text(sid, "(A) task +tag")
        end

        result = home.import_from!(copy_path)
        result.conflict_count.should eq(0)
        note_titled(home, "Beta").body.should eq("(B) task +tag")
        expect_coherent(home)
      end
    end

    it "tier 3: overlapping edits queue with mine kept, all three hashes resolvable" do
      with_fork do |home, copy_path, _|
        sid = block_sid(home, "Alpha", 1)
        Burl::Blocks.new(home.db).set_text(sid, "TWO at home")
        with_copy(copy_path) do |_, _, blocks|
          blocks.set_text(sid, "two, on the train")
        end

        result = home.import_from!(copy_path)
        result.conflict_count.should eq(1)
        note_titled(home, "Alpha").body.should eq("one\nTWO at home\nthree")

        alpha_sid = note_titled(home, "Alpha").stable_id
        home.db.query_one?(<<-SQL, result.import_id) do |rs|
          SELECT note_stable_id, block_stable_id, base_hash, mine_hash, theirs_hash
          FROM merge_conflicts WHERE import_id = :id
          SQL
          rs.read(String).should eq(alpha_sid)
          rs.read(String).should eq(sid)
          {rs.read(Bytes?), rs.read(Bytes?), rs.read(Bytes?)}.each do |hash|
            hash.should_not be_nil
            home.db.scalar("SELECT COUNT(*) FROM objects WHERE hash = :hash", hash.not_nil!)
              .should eq(1)
          end
          true # the block's value is the return; `each` alone is Nil
        end.should_not be_nil
        expect_coherent(home)
      end
    end

    it "carve-out: rich spans on either side queue without attempting diff3" do
      with_fork do |home, copy_path, _|
        sid = block_sid(home, "Alpha", 2)
        # Disjoint as *text* edits — diff3 would merge these — but
        # theirs carries spans, so the merge must not be attempted.
        Burl::Blocks.new(home.db).set_text(sid, "three, edited at home")
        with_copy(copy_path) do |_, _, blocks|
          blocks.set_rich_spans(sid, %([{"start":0,"len":5,"kind":"bold"}]))
        end

        result = home.import_from!(copy_path)
        result.conflict_count.should eq(1)
        note_titled(home, "Alpha").body.should eq("one\ntwo\nthree, edited at home")
        expect_coherent(home)
      end
    end

    it "tree delete-vs-edit: theirs edited what mine deleted, so it comes back" do
      with_fork do |home, copy_path, _|
        child_sid = block_sid(home, "Child", 0)
        Burl::Notes.new(home.db).delete(note_titled(home, "Child").id)
        with_copy(copy_path) do |_, _, blocks|
          blocks.set_text(child_sid, "leaf, kept alive on the road")
        end

        home.import_from!(copy_path).conflict_count.should eq(0)
        revived = note_titled(home, "Child")
        revived.body.should eq("leaf, kept alive on the road")
        revived.parent_id.should eq(note_titled(home, "Parent").id)
        expect_coherent(home)
      end
    end

    it "tree delete-vs-edit: mine edited what theirs deleted, so it survives" do
      with_fork do |home, copy_path, _|
        Burl::Blocks.new(home.db).set_text(block_sid(home, "Child", 0), "leaf, home cares")
        with_copy(copy_path) do |copy, notes, _|
          notes.delete(note_titled(copy, "Child").id)
        end

        home.import_from!(copy_path).conflict_count.should eq(0)
        note_titled(home, "Child").body.should eq("leaf, home cares")
        expect_coherent(home)
      end
    end

    it "block delete-vs-edit, both directions" do
      with_fork do |home, copy_path, _|
        deleted_here = block_sid(home, "Alpha", 1)  # "two"
        deleted_there = block_sid(home, "Alpha", 2) # "three"
        Burl::Blocks.new(home.db).delete(deleted_here)
        Burl::Blocks.new(home.db).set_text(deleted_there, "three, edited at home")
        with_copy(copy_path) do |_, _, blocks|
          blocks.set_text(deleted_here, "two, edited on the road")
          blocks.delete(deleted_there)
        end

        home.import_from!(copy_path).conflict_count.should eq(0)
        # Both edits win over both deletions, each block back in its slot.
        note_titled(home, "Alpha").body
          .should eq("one\ntwo, edited on the road\nthree, edited at home")
        expect_coherent(home)
      end
    end

    it "move-vs-body: different hashed fields auto-merge with no conflict" do
      with_fork do |home, copy_path, _|
        Burl::Blocks.new(home.db).set_text(block_sid(home, "Beta", 0), "(A) task, refined")
        with_copy(copy_path) do |copy, notes, _|
          notes.move(note_titled(copy, "Beta").id, note_titled(copy, "Parent").id,
            Burl::SortKey.key_between(nil, nil, DEVICE))
        end

        home.import_from!(copy_path).conflict_count.should eq(0)
        beta = note_titled(home, "Beta")
        beta.body.should eq("(A) task, refined")
        beta.parent_id.should eq(note_titled(home, "Parent").id)
        expect_coherent(home)
      end
    end

    # MR-HOLD (note 1065) inverted this on purpose: a second drain of the
    # same copy while its first proposal is open supersedes that proposal
    # rather than queueing beside it. The block's one waiting row is the
    # second drain's, with the second trip's text; the first proposal is
    # marked superseded. Two copies still queue side by side
    # (mr_hold_spec's overlap example).
    it "supersedes the first drain's open proposal with a second drain of the same copy" do
      with_fork do |home, copy_path, _|
        sid = block_sid(home, "Alpha", 1)
        Burl::Blocks.new(home.db).set_text(sid, "TWO at home")
        with_copy(copy_path) do |_, _, blocks|
          blocks.set_text(sid, "two, first trip")
        end
        first = home.import_from!(copy_path)
        first.conflict_count.should eq(1)

        with_copy(copy_path) do |_, _, blocks|
          blocks.set_text(sid, "two, second trip")
        end
        second = home.import_from!(copy_path)
        second.conflict_count.should eq(1)
        second.import_id.should_not eq(first.import_id)

        owners = [] of String
        home.db.query("SELECT import_id, IFNULL(resolution, 'waiting') FROM merge_conflicts WHERE block_stable_id = :sid ORDER BY id", sid) do |rs|
          rs.each { owners << "#{rs.read(String)} #{rs.read(String)}" }
        end
        # The first proposal keeps its row, closed (MR-PANE part 2; Paul,
        # REVIEW 2332 Q1); the one that waits is the second drain's.
        owners.should eq(["#{first.import_id} superseded", "#{second.import_id} waiting"])
        Burl::Drains.state_of(home.db, first.import_id.not_nil!).should eq("superseded")
        Burl::Conflicts.pending(home).map(&.theirs_text).should eq(["two, second trip"])
        note_titled(home, "Alpha").body.should eq("one\nTWO at home\nthree")
        expect_coherent(home)
      end
    end

    it "reports nothing to do for a copy consumed at this exact root" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, blocks|
          blocks.set_text(block_sid(copy, "Child", 0), "leaf, once")
        end
        first = home.import_from!(copy_path)
        first.nothing_to_do.should be_false

        again = home.import_from!(copy_path)
        again.nothing_to_do.should be_true
        again.detail.should eq("import successful, no changes")
        again.import_id.should be_nil
      end
    end

    it "drains again from the consumed root when the copy kept living" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, blocks|
          blocks.set_text(block_sid(copy, "Child", 0), "leaf, first drain")
        end
        home.import_from!(copy_path).conflict_count.should eq(0)

        with_copy(copy_path) do |copy, notes, _|
          notes.create(nil, "Second wave", body: "written after the first drain")
        end
        result = home.import_from!(copy_path)
        result.nothing_to_do.should be_false
        result.conflict_count.should eq(0)
        note_titled(home, "Second wave").body.should eq("written after the first drain")
        note_titled(home, "Child").body.should eq("leaf, first drain")
        expect_coherent(home)
      end
    end
    # #192. `Merkle::Diff.differing_fields` gained `"extension"` with
    # `burl-note-v3` (#169) and `SCALAR_FIELDS` did not follow, though the
    # comment above that constant says the two vocabularies must track
    # each other. Two bugs came out of the gap, and they fail in opposite
    # directions — which is why there are two examples.
    #
    # Loud: only theirs changed, so the tree pass takes `#take_theirs`,
    # which walks `change.fields` and asks `field_of` for each. With no
    # `"extension"` branch that raised, the transaction rolled back, and
    # the *whole drain* failed over one note's syntax highlighting.
    it "drains a note whose extension changed only on the copy" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |_, notes, _|
          notes.set_extension(notes.all.find { |n| n.title == "Alpha" }.not_nil!.id, "cr")
        end
        home.import_from!(copy_path).conflict_count.should eq(0)
        Burl::Notes.new(home.db).all.find { |n| n.title == "Alpha" }
          .not_nil!.extension.should eq("cr")
        expect_coherent(home)
      end
    end

    # Silent, and the worse of the two: both sides changed the note, so
    # planning goes through `#plan_both_modified`, which iterates
    # `SCALAR_FIELDS` rather than the diff's own field list. An extension
    # missing from that constant was therefore neither merged nor queued
    # — theirs' value was dropped on the floor with nothing recording
    # that a decision had been skipped.
    it "queues an extension both sides changed differently" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |_, notes, _|
          notes.set_extension(notes.all.find { |n| n.title == "Alpha" }.not_nil!.id, "cr")
        end
        home_notes = Burl::Notes.new(home.db)
        home_notes.set_extension(note_titled(home, "Alpha").id, "py")
        home.save

        home.import_from!(copy_path).conflict_count.should eq(1)
        # Mine stands, theirs is parked — the scalar rule, not a
        # last-writer-wins.
        home_notes.all.find { |n| n.title == "Alpha" }.not_nil!.extension.should eq("py")
        row = home.pending_conflicts.first
        row.scalar?.should be_true
        row.theirs_text.should contain("extension: cr")
        expect_coherent(home)
      end
    end

    # #359, a third bug from the same gap #192 only half-closed:
    # `SCALAR_FIELDS` and `field_of` both learned `"extension"`, but
    # theirs-side note *creation* never reads through either of those --
    # it takes a `TheirNote`, built straight off `read_file`'s own
    # `SELECT` over `theirs.notes` and a record type it fills in by hand,
    # neither of which ever named the column. A note theirs created from
    # nothing therefore lands with every other scalar field carried
    # (title, format, icon, sort_key, parent) and `extension` silently
    # nil, no error and no conflict -- the create just never had the
    # value to write.
    it "carries the extension of a note created only on the copy" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |_, notes, _|
          notes.create(nil, "New code", body: "puts 1", format: "code", extension: "cr")
        end
        home.import_from!(copy_path).conflict_count.should eq(0)
        created = note_titled(home, "New code")
        created.format.should eq("code")
        created.extension.should eq("cr")
        expect_coherent(home)
      end
    end

    # The question the fix above raises on its own: is `extension` the
    # *only* member of `SCALAR_FIELDS` a peer-added note can lose, or did
    # this repo just find the one somebody happened to test? A one-line
    # diff answers that by inspection today and says nothing about
    # tomorrow, so this walks `Import::SCALAR_FIELDS` itself over one
    # note that gives every field a value distinct from its default --
    # the vocabulary growing a field nobody teaches `Pass#create` to
    # carry fails this example the day it lands, the way `extension`
    # should have failed something before #359 was filed.
    #
    # `parent` and `sort_key` are asserted differently from the rest,
    # deliberately: `parent` is not copied verbatim at all -- it arrives
    # as `TheirNote#parent_stable_id` and is resolved through
    # `resolve_parent` to a home rowid -- so the honest check is "the
    # created note is filed under the right home note", not a stable id
    # nothing outside the engine reads. `sort_key` *is* a plain column,
    # so it is checked the same verbatim way as `title`/`format`/etc.
    it "creates a peer-added note with every SCALAR_FIELDS value intact" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, notes, _|
          parent_id = note_titled(copy, "Parent").id
          made = notes.create(parent_id, "Every field", body: "x",
            format: "code", extension: "cr", icon: "flag", sort_key: "zzzzzz")
          notes.set_rich_spans(made.id, %([{"start":0,"end":1,"kind":"bold"}]))
          # Archived WITHOUT the reparent `Archive.archive!` also does,
          # deliberately: this example is about whether a field survives
          # the crossing, and moving the note under an Archive section
          # would change what the `parent` arm above asserts as a side
          # effect. The transition is somebody else's fixture.
          notes.set_archived(made.id, true)
        end
        home.import_from!(copy_path).conflict_count.should eq(0)
        created = note_titled(home, "Every field")

        Burl::Import::SCALAR_FIELDS.each do |field|
          case field
          when "parent"
            created.parent_id.should eq(note_titled(home, "Parent").id)
          when "sort_key"
            created.sort_key.should eq("zzzzzz")
          when "title"
            created.title.should eq("Every field")
          when "format"
            created.format.should eq("code")
          when "extension"
            created.extension.should eq("cr")
          when "icon"
            created.icon.should eq("flag")
          when "rich_spans"
            created.rich_spans.should eq(%([{"start":0,"end":1,"kind":"bold"}]))
          when "archived"
            # Not carried verbatim any more: a drain gives every note it
            # creates the flag its place says (plan 280, CASCADEDRAIN;
            # Paul: "The place wins"), and this note arrives outside the
            # Archive, so it comes home live whatever the copy's flag
            # said. Its place is the `parent` arm above.
            created.archived?.should be_false
          when "deleted"
            # Carried as the copy holds it (ADR-0066). This note is not in
            # Deleted there, so it arrives live; a trash carried home is
            # `deleted_spec`'s "carries a trash home".
            created.deleted?.should be_false
          else
            raise "SCALAR_FIELDS grew #{field.inspect} -- teach this spec how a peer-created note should carry it"
          end
        end
        expect_coherent(home)
      end
    end

    # #358. Neither side edited a word: mine moved Beta under Alpha while
    # theirs moved Alpha under Beta, and no tree holds both. Mine's move
    # stands and theirs queues -- the engine has always got that right.
    #
    # What it got wrong is the *shape* of the row. A note-scalar row is
    # one whose two stable ids are equal, and `Conflicts` reads all three
    # of its hashes as note objects; this path had no note object in hand
    # inside the apply and parked theirs' whole tree root in `theirs_hash`
    # instead. The row queued fine and `#pending_conflicts` -- the very
    # next thing the app calls after a conflicted drain -- raised
    # `is not a burl-note-v3 object (tag "burl-tree-v1")`.
    #
    # So the assertion is on the hashes rather than on the count: a count
    # of one was already true while the row was unreadable.
    it "tree cycle: queues a note-scalar row whose three hashes are note objects" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |_, notes, _|
          alpha = notes.all.find { |n| n.title == "Alpha" }.not_nil!
          beta = notes.all.find { |n| n.title == "Beta" }.not_nil!
          notes.move(alpha.id, beta.id, alpha.sort_key)
        end
        home_notes = Burl::Notes.new(home.db)
        alpha = note_titled(home, "Alpha")
        beta = note_titled(home, "Beta")
        home_notes.move(beta.id, alpha.id, beta.sort_key)
        home.save

        result = home.import_from!(copy_path)
        result.conflict_count.should eq(1)
        # Mine's arrangement is what the tree keeps.
        note_titled(home, "Beta").parent_id.should eq(alpha.id)
        note_titled(home, "Alpha").parent_id.should be_nil

        note_sid, key_sid, base_bin, mine_bin, theirs_bin =
          home.db.query_one(<<-SQL, result.import_id, as: {String, String, Bytes?, Bytes?, Bytes})
            SELECT note_stable_id, block_stable_id, base_hash, mine_hash, theirs_hash
            FROM merge_conflicts WHERE import_id = :id
            SQL
        base_h, mine_h, theirs_h =
          hash_hex?(base_bin), hash_hex?(mine_bin), hash_hex(theirs_bin)
        # The note-scalar shape: the note's own id in both columns.
        note_sid.should eq(alpha.stable_id)
        key_sid.should eq(alpha.stable_id)

        # Theirs is Alpha's note object as theirs has it -- filed under
        # Beta -- and emphatically not theirs' root.
        theirs = home.merkle.note_object(theirs_h)
        theirs.stable_id.should eq(alpha.stable_id)
        theirs.parent_stable_id.should eq(beta.stable_id)
        theirs_h.should_not eq(home.db.scalar(
          "SELECT theirs_root FROM imports WHERE import_id = :id", result.import_id).as(Bytes).hexstring)

        # Base and mine both name Alpha at the root, from the two sides
        # the row is a disagreement between.
        home.merkle.note_object(base_h.not_nil!).parent_stable_id.should be_nil
        mine = home.merkle.note_object(mine_h.not_nil!)
        mine.stable_id.should eq(alpha.stable_id)
        mine.parent_stable_id.should be_nil

        # The whole point: the row reads back.
        row = home.pending_conflicts.first
        row.scalar?.should be_true
        row.note_title.should eq("Alpha")
        row.theirs_text.should eq("parent: #{beta.stable_id}")
        row.mine_text.should eq("parent: (unset)")
        expect_coherent(home)
      end
    end

    # #542, and **the tag-arm deletion in `Merkle.parse_note` is
    # conditional on this example.** With migration 21, `.parse_note`
    # reads exactly one tag: a v2, v3, v4 or v5 body raises. The one route
    # by which this build can still meet such bytes is a published copy
    # made before somebody upgraded, handed back afterwards -- so the
    # question the deletion rests on is *which refusal fires first*.
    #
    # **It is refused before any object is parsed**, and the evidence is
    # the sentence rather than an absence: the two outcomes are mutually
    # exclusive and one of them names the parser. A drain that reached
    # `.parse_note` would say "is not a burl-note-v7 object"; this one
    # says the base is not here.
    #
    # The positive control is the second half and it is what makes the
    # first half mean anything: **the same bytes, handed to
    # `.parse_note` directly, do raise the tag error.** Without it,
    # "no tag error" is satisfied by a build whose parser accepts
    # everything, which is the opposite of what is being asserted.
    it "refuses a copy published before migration 21, before parsing any object (#542)" do
      with_fork do |home, copy_path, copy_id|
        with_copy(copy_path) do |_, notes, _|
          notes.create(nil, "Written on the copy", body: "after the fork")
        end

        # The migration boundary, done exactly as `Migrate.to_v21` does
        # it: every root but the rebuild's own goes, the store is
        # emptied, and the live tree is rebuilt from `notes`/`blocks`.
        #
        # **Home is edited first, and that is the fixture being faithful
        # rather than convenient.** A real migration changes every hash
        # in the file, because the tag moved -- which a spec whose home
        # is already v5 cannot reproduce by clearing the store, since
        # the rebuild puts the identical objects back under the
        # identical hashes. Moving home's live tree first is what makes
        # the fork root a *past* state, which is the half migration 21
        # actually destroys: every non-live root, and with it every
        # object only those roots reached.
        fork_root = home.merkle.root_hash_named("fork:#{copy_id}").not_nil!
        Burl::Notes.new(home.db).create(nil, "Written at home", body: "home moved on")
        home.save
        home.merkle.root_hash.should_not eq(fork_root)
        home.db.exec "PRAGMA foreign_keys = OFF"
        home.db.exec "DELETE FROM merkle_roots"
        home.db.exec "DELETE FROM note_hashes"
        home.db.exec "DELETE FROM object_edges"
        home.db.exec "DELETE FROM objects"
        home.db.exec "PRAGMA foreign_keys = ON"
        home.merkle.rebuild!
        home.db.scalar("SELECT count(*) FROM objects WHERE hash = ?",
          hash_bin(fork_root)).as(Int64).should eq(0)

        refusal = expect_raises(Burl::Import::Refused) { home.import_from!(copy_path) }
        # Named, not matched loosely: the whole point is *which* refusal.
        refusal.message.not_nil!.should_not match(/burl-note-v7 object/)
        refusal.message.should eq(Burl::Import::COPY_GONE)

        # The control. These are the bytes a pre-migration copy's store
        # holds, and `.parse_note` does refuse them -- so the absence of
        # that message above is a fact about the ordering rather than a
        # fact about the parser.
        sid = "a" * 32
        stale = "12:burl-note-v4,#{sid.bytesize}:#{sid},"
        expect_raises(Burl::Merkle::Error, /is not a burl-note-v7 object/) do
          Burl::Merkle.parse_note("x", stale, [] of String)
        end

        # **The copy's objects DID land, and that is stated rather than
        # asserted away.** `Import.read_file` adopts theirs' store
        # before `.prepare` reaches the fork pin, so a same-lineage copy
        # refused here has already been copied in -- unlike the foreign
        # lineage two examples down, which is refused before adoption
        # and whose example asserts the object count did not move.
        #
        # The property that matters is not that nothing was written but
        # that nothing is *reachable*: no root names any of it, so it is
        # garbage by definition and `compact!` takes it. Asserted both
        # ways, because "it landed" and "it is collectable" are two
        # facts and only the second is a guarantee.
        adopted = home.db.scalar(
          "SELECT count(*) FROM objects WHERE body LIKE '%after the fork%'").as(Int64)
        adopted.should eq(1)
        home.compact!(history_keep: 0, history_max_age_days: 0)
        home.db.scalar(
          "SELECT count(*) FROM objects WHERE body LIKE '%after the fork%'")
          .as(Int64).should eq(0)
      end
    end

    # Two assertions, and the second is the one with teeth: the refusal
    # has to happen *before* anything is written.
    #
    # A foreign published copy clears the cheap `is_copy` gate -- it
    # really is a published copy, just of somebody else's database -- so
    # for a while it got all the way to `#read_source`'s adoption step
    # and had every one of its objects copied into this store before
    # being refused for having no common root. Nothing rooted them, so
    # `#gc!` would free them and that made it hygiene rather than a leak;
    # but collectable is not gone. Until somebody compacted, another
    # database's note text sat in this file and would travel with the
    # next `publish_copy_to` or export.
    #
    # The refusal on its own cannot catch that regression -- it passed
    # throughout -- which is why this example counts objects. And it
    # matches on the *text* rather than only a count delta: a delta says
    # something was written, the text says whose.
    it "refuses a file that was never published from this database, without writing" do
      with_test_db do |other|
        Burl::Notes.new(other.db).create(nil, "Stranger", body: "a different lineage's secret")
        other.save
        with_scratch_path do |foreign_path|
          other.publish_copy_to(foreign_path)
          with_fork do |home, _, _|
            before = home.db.scalar("SELECT count(*) FROM objects").as(Int64)
            # #195 dropped the stamp from the refusal's *reasoning* — a
            # `copy_id` this database never issued now falls through to
            # discovery rather than refusing on the id alone — so the
            # sentence changed and the property did not: two databases
            # that share no named tree still share no base, and the
            # refusal still lands before a byte is adopted.
            expect_raises(Burl::Import::Refused, /no common root/) do
              home.import_from!(foreign_path)
            end
            home.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(before)
            home.db.scalar(
              "SELECT count(*) FROM objects WHERE body LIKE '%different lineage''s secret%'")
              .as(Int64).should eq(0)
          end
        end
      end
    end

    # The same property for the dry run, which reaches `.read_file`
    # through a different door (a `VACUUM INTO` mirror of home).
    #
    # It has an extra reason to care. `burl_merge_report` hands this verb
    # a path chosen by an MCP client, and ADR-0015 leaves out
    # `burl_attachment_read` precisely so burl's tools cannot compose
    # into an arbitrary-file read. This refusal is the only thing keeping
    # `burl_merge_report` from being an arbitrary-`.burl` read, so it has
    # to land before any of the source's content is in hand.
    it "refuses a foreign copy from the dry run too, without writing" do
      with_test_db do |other|
        Burl::Notes.new(other.db).create(nil, "Stranger", body: "a different lineage's secret")
        other.save
        with_scratch_path do |foreign_path|
          other.publish_copy_to(foreign_path)
          with_fork do |home, _, _|
            before = home.db.scalar("SELECT count(*) FROM objects").as(Int64)
            expect_raises(Burl::Import::Refused, /no common root/) do
              home.import_report(foreign_path)
            end
            home.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(before)
          end
        end
      end
    end

    # #195. This spec used to assert the opposite -- that a
    # `#save_copy_to` file is "a copy of the bytes but not a published
    # copy", and so refused. That was true, and it was the bug: the File
    # menu's *Save a copy...* is the only copy an ordinary person makes,
    # and it wrote the one kind of `.burl` reintegration would never
    # take. Both verbs stamp a fork point now, so both drain.
    it "drains a copy made by save_copy_to, which is what the File menu writes" do
      with_fork do |home, _, _|
        with_scratch_path do |copy_path|
          home.save_copy_to(copy_path)
          with_copy(copy_path) do |copy, _, blocks|
            blocks.set_text(block_sid(copy, "Alpha", 0), "reworked on the copy")
          end
          result = home.import_from!(copy_path)
          result.nothing_to_do.should be_false
          note_titled(home, "Alpha").body.lines.first.should eq("reworked on the copy")
        end
      end
    end

    # #218's premise, asserted rather than assumed. It is a fact about
    # `VACUUM INTO` plus `Database.mark_as_copy`, stated in no code that
    # `Import` runs — and if the copy verbs ever stopped inheriting the
    # table, every spec below this one would pass vacuously while
    # testing nothing.
    it "a copy of a copy claims both lineages, and both claims are true" do
      with_grandchild do |_, child_path, child_id, grand_path, grand_id|
        with_copy(grand_path) do |grand, _, _|
          grand.db.scalar("SELECT count(*) FROM published_copies WHERE is_copy = 1")
            .should eq(2)
          grand.db.scalar("SELECT is_copy FROM published_copies WHERE copy_id = :id", child_id)
            .should eq(1)
          grand.db.scalar("SELECT is_copy FROM published_copies WHERE copy_id = :id", grand_id)
            .should eq(1)
        end
        # The child holds one of each, which is the whole of the fix:
        # it is the copy in its parent's lineage and the publisher in
        # its own, and only the second is its to drain against.
        with_copy(child_path) do |child, _, _|
          child.db.scalar("SELECT is_copy FROM published_copies WHERE copy_id = :id", child_id)
            .should eq(1)
          child.db.scalar("SELECT is_copy FROM published_copies WHERE copy_id = :id", grand_id)
            .should eq(0)
        end
      end
    end

    # #218's reported symptom, measured P -> C -> G:
    #
    #     C -> G (parent into child)      ok
    #     G -> C (child back into parent) REFUSED, ambiguous source
    #
    # This is the refusing direction. The assertion with teeth is not
    # that it drains but the third drain at the end: after taking the
    # grandchild, the child must still be drainable into the database
    # that published *it*. That is what says the drain resolved the
    # lineage the child published and left the lineage the child is the
    # copy in untouched.
    it "drains a copy of a copy back into the copy that published it" do
      with_grandchild do |home, child_path, child_id, grand_path, grand_id|
        with_copy(grand_path) do |grand, notes, blocks|
          blocks.set_text(block_sid(grand, "Child", 0), "leaf, two generations out")
          notes.create(nil, "Grandchild note", body: "written on the second copy")
        end

        with_copy(child_path) do |child, _, _|
          pin_before = child.merkle.root_hash_named("fork:#{child_id}")
          child.import_from!(grand_path).nothing_to_do.should be_false
          note_titled(child, "Child").body.should eq("leaf, two generations out")
          note_titled(child, "Grandchild note").body.should eq("written on the second copy")

          # The lineage the child published took the bookkeeping...
          child.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id", grand_id)
            .should_not be_nil
          # ...and the lineage the child *is* the copy in kept its own.
          child.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id", child_id)
            .should be_nil
          child.merkle.root_hash_named("fork:#{child_id}").should eq(pin_before)
          expect_coherent(child)
        end

        home.import_from!(child_path).nothing_to_do.should be_false
        note_titled(home, "Child").body.should eq("leaf, two generations out")
        note_titled(home, "Grandchild note").body.should eq("written on the second copy")
        expect_coherent(home)
      end
    end

    # The other direction of #218, which "worked" before and worked by
    # accident: the grandchild resolved its *grandparent's* lineage,
    # because the lookup asked whether a row existed and not which side
    # of the lineage it described. It is a discovery now — the
    # grandchild published nothing, so neither claim it carries is one
    # it may stamp — and the base is the tree both files name, which is
    # the fork point itself.
    it "drains the parent copy forward into the copy of the copy" do
      with_grandchild do |_, child_path, child_id, grand_path, _|
        with_copy(child_path) do |child, _, blocks|
          blocks.set_text(block_sid(child, "Alpha", 0), "edited one generation up")
        end
        with_copy(grand_path) do |grand, _, _|
          pin_before = grand.merkle.root_hash_named("fork:#{child_id}")
          grand.import_from!(child_path).nothing_to_do.should be_false
          note_titled(grand, "Alpha").body.lines.first.should eq("edited one generation up")

          grand.db.scalar("SELECT count(*) FROM published_copies WHERE consumed_root IS NOT NULL")
            .should eq(0)
          grand.merkle.root_hash_named("fork:#{child_id}").should eq(pin_before)
          expect_coherent(grand)
        end
      end
    end

    # #219, and it is the nastier of the pair: #218 refuses loudly,
    # this one succeeds and breaks something else weeks later.
    #
    # A `.burl` copied outside burl inherits its source's whole
    # `published_copies` table, `is_copy = 1` row included — so a raw
    # copy of a published copy is a *sibling*, claiming the very lineage
    # its source is the copy in. Home is that source, and home's row for
    # the lineage is its own `is_copy = 1` row. Keying on `copy_id`
    # alone resolved it, and the drain then stamped `consumed_root` on
    # home's copy-side row and advanced the `fork:<copy_id>` pin that is
    # home's only link back to the database that published it. Measured:
    #
    #     G -> C   ok      -- but C's own fork:<id> pin advances to G's root
    #     C -> P   REFUSED -- fork pins disagree, no common root
    #
    # Both halves are asserted, in that order: the hijacked pin because
    # it is the defect and fails where the damage is done, and the
    # refused drain into P at the end because it is the damage — the one
    # a person meets, weeks later, with no way back to what caused it.
    it "does not hijack a copy's own fork pin when draining its sibling" do
      with_fork do |home, child_path, child_id|
        with_scratch_path do |sibling_path|
          # No `#save` before the copy, unlike the `cp` of *home*
          # further down: `#publish_copy_to` writes a complete file and
          # closes it, so a published copy is at rest with no WAL beside
          # it the moment it exists.
          File.copy(child_path, sibling_path)
          with_copy(sibling_path) do |_, notes, _|
            notes.create(nil, "Sibling note", body: "written on the loose copy")
          end

          with_copy(child_path) do |child, _, _|
            pin_before = child.merkle.root_hash_named("fork:#{child_id}")
            child.import_from!(sibling_path).nothing_to_do.should be_false
            note_titled(child, "Sibling note").body.should eq("written on the loose copy")

            child.merkle.root_hash_named("fork:#{child_id}").should eq(pin_before)
            child.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id", child_id)
              .should be_nil
            child.db.scalar("SELECT consumed_at FROM published_copies WHERE copy_id = :id", child_id)
              .should be_nil
            expect_coherent(child)
          end

          home.import_from!(child_path).nothing_to_do.should be_false
          note_titled(home, "Sibling note").body.should eq("written on the loose copy")
          expect_coherent(home)
        end
      end
    end

    # The other direction of #219. The sibling is not home's to stamp
    # either — it published nothing — so the drain is a discovery in
    # both directions, and the sibling stays exactly as drainable into
    # the database that published its source as it was before.
    it "drains a copy into its loose sibling without hijacking either pin" do
      with_fork do |home, child_path, child_id|
        with_scratch_path do |sibling_path|
          File.copy(child_path, sibling_path)
          with_copy(child_path) do |_, notes, _|
            notes.create(nil, "Child note", body: "written on the published copy")
          end

          with_copy(sibling_path) do |sibling, _, _|
            pin_before = sibling.merkle.root_hash_named("fork:#{child_id}")
            sibling.import_from!(child_path).nothing_to_do.should be_false
            note_titled(sibling, "Child note").body.should eq("written on the published copy")

            sibling.merkle.root_hash_named("fork:#{child_id}").should eq(pin_before)
            sibling.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id", child_id)
              .should be_nil
            expect_coherent(sibling)
          end

          home.import_from!(sibling_path).nothing_to_do.should be_false
          note_titled(home, "Child note").body.should eq("written on the published copy")
          expect_coherent(home)
        end
      end
    end

    # ------------------------------------------------------------------
    # #224: a file that inherited the lineage's row is not necessarily
    # the copy home published. Both shapes below were measured losing
    # somebody's writing with no conflict and no refusal, and the two
    # gates that stop them are different gates -- so each spec asserts
    # which one fired as well as that nothing was lost. A spec that only
    # checked the note text would go on passing if the fix decayed into
    # "always discover", which would work and would throw away the fast
    # path the stamp exists to be.
    # ------------------------------------------------------------------

    # Gate one, the provable half. The grandchild claims to *be* the
    # copy in its own lineage, and home holds no row for that lineage at
    # all -- only a copy-out downstream of home could have minted it, so
    # this file is a descendant of the child rather than the child. It
    # drains (that part was never wrong, and `gen2-skip` covers it), but
    # as a discovery: home's record of where lineage `child_id` stands
    # is left alone, so the child's own drain afterwards is still the
    # cheap stamped one and still diffs from the fork point.
    it "224: a grandchild drains as a discovery, and the child's own drain is unharmed" do
      with_grandchild do |home, child_path, child_id, grand_path, _|
        fork_pin = home.merkle.root_hash_named("fork:#{child_id}")
        with_copy(grand_path) do |grand, notes, blocks|
          blocks.set_text(block_sid(grand, "Alpha", 0), "GRANDCHILD rewrote this")
          notes.create(nil, "From the grandchild", body: "only the second copy has this")
        end
        home.import_from!(grand_path).nothing_to_do.should be_false

        # The bookkeeping half: home has not recorded lineage `child_id`
        # as standing anywhere the child has never stood.
        home.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id", child_id)
          .should be_nil
        home.merkle.root_hash_named("fork:#{child_id}").should eq(fork_pin)
        home.db.scalar("SELECT count(*) FROM imports WHERE copy_id IS NULL").should eq(1)

        with_copy(child_path) do |child, _, blocks|
          blocks.set_text(block_sid(child, "Beta", 0), "(A) the child's own task")
        end
        home.import_from!(child_path).nothing_to_do.should be_false

        # Measured before the fix: `Alpha` came back as "one" and
        # `From the grandchild` was deleted outright, silently.
        note_titled(home, "Alpha").body.lines.first.should eq("GRANDCHILD rewrote this")
        note_titled(home, "From the grandchild").body.should eq("only the second copy has this")
        note_titled(home, "Beta").body.should eq("(A) the child's own task")
        # ...and the child *was* stamped, because it really is the copy.
        home.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id", child_id)
          .should_not be_nil
        expect_coherent(home)
      end
    end

    # Gate two, the half that has to carry the cases gate one cannot
    # see. A `cp` mints nothing and inherits everything, so the sibling
    # and the copy are indistinguishable *as files* -- home cannot tell
    # which of them it published, and the sibling's drain is therefore
    # allowed to take the stamped path and advance the record. What must
    # not happen is the copy's next drain reading that record: it names
    # a tree the copy has never held, and diffing from it reverts
    # everything the sibling contributed. Theirs has to *name* the
    # recorded base or there is no stamped answer to use.
    it "224: a cp sibling advances the record, and the copy's next drain does not read it" do
      with_fork do |home, child_path, child_id|
        with_scratch_path do |sibling_path|
          File.copy(child_path, sibling_path)
          with_copy(sibling_path) do |_, notes, _|
            notes.create(nil, "From the sibling", body: "only the cp has this")
          end
          home.import_from!(sibling_path).nothing_to_do.should be_false
          consumed = home.db.scalar(
            "SELECT consumed_root FROM published_copies WHERE copy_id = :id", child_id).as(Bytes?)
          consumed.should_not be_nil

          with_copy(child_path) do |child, _, blocks|
            blocks.set_text(block_sid(child, "Beta", 0), "(A) the copy's own task")
            # The copy never held the tree the sibling drained from, and
            # that -- not any stamp -- is what home can see.
            child.db.scalar(
              "SELECT count(*) FROM merkle_roots WHERE hash = :hash", consumed).should eq(0)
          end
          home.import_from!(child_path).nothing_to_do.should be_false

          # Measured before the fix: gone, with no conflict queued.
          note_titled(home, "From the sibling").body.should eq("only the cp has this")
          note_titled(home, "Beta").body.should eq("(A) the copy's own task")
          # The drain that could not use the record did not rewrite it
          # either: a discovery keys its re-drain on the tree it pinned.
          home.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id", child_id)
            .should eq(consumed)
          home.import_from!(child_path).nothing_to_do.should be_true
          expect_coherent(home)
        end
      end
    end

    # #220, end to end, and the whole reported symptom in one spec:
    # *"I opened my main burl, saved it as, and it didn't wanna absorb
    # the child."*
    #
    # The setup is the ordinary life of a `.burl` nobody thinks twice
    # about. `burl` launched with no argument opens the in-memory
    # empty-state session (`Database.in_memory`, `App.untitled_path`);
    # the first *Save as…* gives it a file; that file is from then on
    # "my main burl", and everything is saved out of it.
    #
    # Before the fix, that first *Save as…* stamped a fork into a home
    # that `App#open_database!` closed moments later, so `main` was born
    # carrying `is_copy = 1` for a lineage with no other end. `VACUUM
    # INTO` then copied that row into `child`, `Database.mark_as_copy`
    # added a second, and `Import.read_source` refused the drain with
    # `ambiguous source: 2 rows claim to be the copy` — while
    # child-imports-main still worked through `.discover_base`, which is
    # exactly the asymmetry that was reported.
    #
    # The regression this guards is therefore *both* halves: one row in
    # the child, and a drain that actually lands.
    it "drains a copy of a database that was itself a never-saved session" do
      with_scratch_path do |main_path|
        session = Burl::Database.in_memory(main_path)
        begin
          Burl::Notes.new(session.db).create(nil, "Alpha", body: "one\ntwo\nthree")
          session.save_copy_to(main_path) # File > Save as...
        ensure
          session.close # ...and App#open_database! throws the session away
        end

        main = Burl::Database.open(main_path)
        begin
          with_scratch_path do |child_path|
            main.save_copy_to(child_path) # File > Save as..., again

            with_copy(child_path) do |child, _, blocks|
              blocks.set_text(block_sid(child, "Alpha", 0), "reworked on the child")
            end

            # The symptom first: this is the call that came back
            # `ambiguous source: 2 rows claim to be the copy`.
            result = main.import_from!(child_path)
            result.nothing_to_do.should be_false
            note_titled(main, "Alpha").body.lines.first.should eq("reworked on the child")
            expect_coherent(main)

            # ...and the cause, so a future regression names itself
            # rather than only failing above.
            Burl::Database.open(child_path).tap do |child|
              child.db.scalar("SELECT COUNT(*) FROM published_copies WHERE is_copy = 1")
                .should eq(1)
              child.close
            end
          end
        ensure
          main.close
        end
      end
    end

    # #195's other half, and this spec used to assert its opposite: that
    # bytes copied outside burl are refused for carrying no fork point.
    # They are not refused any more. How a file was copied is not
    # something the file records and is not what makes a base knowable —
    # the two stores' root hashes are, and intersecting them finds one
    # without a `copy_id`, a pin, or any cooperation from whoever made
    # the copy.
    #
    # Pure edits and a create on the copy, deliberately: retention (#153)
    # fires on destructive writes, so this divergence retains nothing and
    # names nothing new. What both files still name is the `fork:` pin
    # `with_fork`'s publish left in home, which the raw byte copy
    # inherited — an *older* tree than the one they parted at, which
    # costs a larger diff and nothing else. Everything both sides did
    # since is still here afterwards.
    it "drains bytes copied outside burl, by discovering a root both files name" do
      with_fork do |home, _, _|
        with_scratch_path do |raw_path|
          # `#save` first, and not for tidiness: `wal_autocheckpoint=0`
          # (`Database.connect`) means the publish's own rows -- the pin
          # this drain is about to find -- are sitting in home's WAL, and
          # `cp` copies the main file. Copying an unsaved `.burl` gets
          # you the state of its last checkpoint, which is a real trap
          # and not one this spec is here to exercise.
          home.save
          File.copy(home.path, raw_path)
          with_copy(raw_path) do |copy, notes, blocks|
            blocks.set_text(block_sid(copy, "Alpha", 0), "typed on the other machine")
            notes.create(nil, "Delta", body: "made on the copy")
          end
          Burl::Blocks.new(home.db).set_text(block_sid(home, "Beta", 0), "typed at home")
          home.save

          result = home.import_from!(raw_path)
          result.nothing_to_do.should be_false
          result.conflict_count.should eq(0)
          note_titled(home, "Alpha").body.lines.first.should eq("typed on the other machine")
          note_titled(home, "Beta").body.lines.first.should eq("typed at home")
          note_titled(home, "Delta").body.should contain("made on the copy")
          expect_coherent(home)
        end
      end
    end

    # The re-drain question a discovered source raises and a stamped one
    # does not: `published_copies.consumed_root` keys on a `copy_id`, and
    # there isn't one. The tree is the key instead — the apply pins
    # theirs' drained root, which makes it a root *both* files name, so
    # the next discovery over the same bytes finds it and stops.
    #
    # Draining the same `cp` twice must not re-apply, and this is what
    # says so.
    it "does not re-apply a discovered source drained once already" do
      with_fork do |home, _, _|
        with_scratch_path do |raw_path|
          home.save
          File.copy(home.path, raw_path)
          with_copy(raw_path) do |copy, notes, _|
            notes.delete(note_titled(copy, "Child").id)
          end
          home.import_from!(raw_path).nothing_to_do.should be_false

          again = home.import_from!(raw_path)
          again.nothing_to_do.should be_true
          again.detail.should eq("import successful, no changes")
          expect_coherent(home)
        end
      end
    end

    # #375. The example above with one thing added -- the drain queues a
    # conflict -- which is enough to lose the record it just proved.
    #
    # A discovered source's consumed record is a *named root*, because
    # `discover_base` reads names and the `imports` row it eventually
    # reports is only consulted once `theirs_root == base`. That record
    # used to be written under `import:<id>:theirs`, sharing a name with
    # the pin a conflicted import writes for `Checkout.unwind_imports` --
    # and `Conflicts.retire_pins_if_drained` drops that name the instant
    # the last row of the import resolves. Resolve the conflict and the
    # discovery record went with it: the next drain of the same bytes
    # falls back to the fork point, replays the merge, and asks the same
    # question a second time.
    #
    # Answering the conflict is the trigger, so the assertion has to run
    # *after* the resolution rather than after the drain -- which is why
    # the example above could pass throughout.
    it "375: resolving the conflicts does not spend a discovered source's record" do
      with_fork do |home, _, _|
        with_scratch_path do |raw_path|
          home.save
          File.copy(home.path, raw_path)
          sid = block_sid(home, "Alpha", 1)
          with_copy(raw_path) do |_, _, blocks|
            blocks.set_text(sid, "two, on the train")
          end
          Burl::Blocks.new(home.db).set_text(sid, "TWO at home")
          home.save

          first = home.import_from!(raw_path)
          first.nothing_to_do.should be_false
          first.conflict_count.should eq(1)
          import_id = first.import_id.not_nil!

          rows = home.pending_conflicts
          rows.size.should eq(1)
          home.resolve_conflict!(rows.first.id, Burl::Conflicts::Resolution::Mine)

          # The bug, stated before any bookkeeping is inspected: the
          # same bytes drained a second time must still be a non-event,
          # and must not re-ask a question that has been answered.
          again = home.import_from!(raw_path)
          again.nothing_to_do.should be_true
          again.detail.should eq("import successful, no changes")
          again.conflict_count.should eq(0)
          home.pending_conflicts.size.should eq(0)

          # And the bookkeeping that makes it so: the two
          # conflict-lifetime pins retired, the discovery record not one
          # of them.
          home.db.scalar("SELECT COUNT(*) FROM merkle_roots WHERE name IN (:b, :t)",
            "import:#{import_id}:base", "import:#{import_id}:theirs").should eq(0)
          home.merkle.root_hash_named("import:#{import_id}:consumed")
            .should eq(home.db.scalar("SELECT theirs_root FROM imports WHERE import_id = :id",
              import_id).as(Bytes).hexstring)
          expect_coherent(home)
        end
      end
    end

    # #375's other half: a revert has to make a discovered source
    # re-drainable, and it did before only because the record shared a
    # name `Checkout.unwind_imports` already deleted. Under its own name
    # it has to be deleted deliberately, and this is what says so.
    # `revert_releases_record` (top of this file) says why the second
    # example ties the revert's snapshot with `live` by hand.
    it "375: reverting an import releases the discovered source's record" do
      revert_releases_record(tie: false)
    end

    it "375: reverting an import releases the record, with the revert's snapshot in live's millisecond (#544)" do
      revert_releases_record(tie: true)
    end

    # #392. `import:<id>:consumed` is a pin, a pinned root is a GC root
    # (#361), and the id is per *drain* -- so a `cp` workflow draining
    # the same file daily did not accrete a row a day, it accreted a
    # whole retained tree a day, permanently, and `Database#compact!`
    # quietly stopped being able to reclaim anything they reached.
    #
    # The fix cannot be to retire the pin at the moment of consumption:
    # that is #375 exactly, and the two examples above are what it
    # breaks. What makes an advance available instead is that a
    # discovered source is not identityless after all -- it is
    # identified by the tree it was last drained at, which is precisely
    # what `.discover_base` resolved this drain's `base` to. A base that
    # *is* a consumed record is this source's previous one, and the
    # record written now states the same fact about a later tree. So
    # nothing is retired; one record is superseded by its successor, the
    # way `fork:<copy_id>` advances for a stamped lineage.
    #
    # Paul's decision, 2026-09-08 (note 79, Q6): advance where the
    # source is identifiable, age out where it is not. The age half is
    # `Merkle#prune_consumed_records!` and lives in `database_spec.cr`,
    # because it is a retention bound rather than a drain rule.
    describe "392: a discovered source's consumed record advances" do
      it "keeps one record across repeated drains, and one per source across two" do
        with_fork do |home, _, _|
          with_scratch_path do |raw_path|
            with_scratch_path do |other_path|
              home.save
              File.copy(home.path, raw_path)
              File.copy(home.path, other_path)
              sid = block_sid(home, "Alpha", 1)

              3.times do |round|
                result = drain_round(home, raw_path, sid, round)
                theirs = home.db.scalar("SELECT theirs_root FROM imports WHERE import_id = :id",
                  result.import_id.not_nil!).as(Bytes).hexstring

                # The whole ticket in one assertion: the count does not
                # depend on the round.
                names = consumed_records(home)
                names.size.should eq(1)
                home.merkle.root_hash_named(names.first).should eq(theirs)
              end

              # ...and the counting is not vacuous. A *second* source,
              # forked from home before any of that and so standing at a
              # tree the first source's record does not name, gets a
              # record of its own -- the presence this absence is only
              # meaningful against.
              with_copy(other_path) do |_, _, blocks|
                blocks.set_text(sid, "a second source entirely")
              end
              home.import_from!(other_path).nothing_to_do.should be_false
              consumed_records(home).size.should eq(2)
              expect_coherent(home)
            end
          end
        end
      end

      it "lets compact! reclaim the tree a superseded record was holding" do
        with_fork do |home, _, _|
          with_scratch_path do |raw_path|
            home.save
            File.copy(home.path, raw_path)
            sid = block_sid(home, "Alpha", 1)

            first = drain_round(home, raw_path, sid, 0)
            first_root = home.db.scalar("SELECT theirs_root FROM imports WHERE import_id = :id",
              first.import_id.not_nil!).as(Bytes).hexstring
            second = drain_round(home, raw_path, sid, 1)
            second_root = home.db.scalar("SELECT theirs_root FROM imports WHERE import_id = :id",
              second.import_id.not_nil!).as(Bytes).hexstring
            first_root.should_not eq(second_root)

            # Superseded: no row names it any more, and the object is
            # still there because dropping a name frees nothing on its
            # own. Both halves stated, because the second is what makes
            # the compact below the thing under test.
            home.db.scalar("SELECT COUNT(*) FROM merkle_roots WHERE hash = :h AND name NOT LIKE 'arrival-pin:%'",
              hash_bin(first_root)).should eq(0)
            home.db.scalar("SELECT COUNT(*) FROM objects WHERE hash = :h",
              hash_bin(first_root)).should eq(1)

            home.compact!(history_keep: 0, history_max_age_days: 0)

            home.db.scalar("SELECT COUNT(*) FROM objects WHERE hash = :h",
              hash_bin(first_root)).should eq(0)
            # The control that makes that absence mean something: the
            # record that was *not* superseded came through the same
            # compaction holding its tree, so what was collected was the
            # supersession and not the collector's appetite.
            home.db.scalar("SELECT COUNT(*) FROM objects WHERE hash = :h",
              hash_bin(second_root)).should eq(1)
            home.merkle.root_hash_named("import:#{second.import_id}:consumed")
              .should eq(second_root)
            expect_coherent(home)
          end
        end
      end

      # The revert half. Deleting the record was right while every drain
      # left one of its own -- this import's went, the previous drain's
      # stood. Once a source keeps a single advancing record, a deletion
      # would take the previous drain's fact with it and send the next
      # drain back past work it had already done, which is #375 arriving
      # through the revert door. So it rewinds, exactly as the fork pin
      # does for a stamped copy.
      it "reverting a drain rewinds the record to the previous drain" do
        with_fork do |home, _, _|
          with_scratch_path do |raw_path|
            home.save
            File.copy(home.path, raw_path)
            sid = block_sid(home, "Alpha", 1)

            first = drain_round(home, raw_path, sid, 0)
            first_root = home.db.scalar("SELECT theirs_root FROM imports WHERE import_id = :id",
              first.import_id.not_nil!).as(Bytes).hexstring
            second = drain_round(home, raw_path, sid, 1)
            second_id = second.import_id.not_nil!

            snapshot = home.merkle.roots("history").find { |r| r.reason == "import #{second_id}" }
            home.revert_to!(snapshot.not_nil!.name)

            names = consumed_records(home)
            names.size.should eq(1)
            home.merkle.root_hash_named(names.first).should eq(first_root)
            expect_coherent(home)
          end
        end
      end
    end

    # #430. `discover_base` orders home's `merkle_roots` rows by
    # `created_at DESC`, and `Merkle#pin!` restamps that column on every
    # write. A conflicted drain pins `import:<id>:base` over the tree it
    # merged *from* -- an older tree carrying the import's clock -- so
    # that row sorts above the newer tree the two files genuinely still
    # share, and the next discovered drain merges from the older one.
    #
    # `discover_base`'s own comment called that a quality choice: "an
    # older one costs a bigger diff and more conflicts, never a wrong
    # merge". This is the counterexample, and it is silent at both ends.
    # Deletion-loses-to-edit is decided against the base. With T1 the
    # note theirs deleted is untouched since the two files parted, so
    # the deletion applies; with T0 the edit home made between T0 and T1
    # reads as "mine modified it since base", theirs' deletion drops on
    # the floor, and nothing is queued to say so.
    #
    # The sequence is the one #430 traced, built out of the real verbs:
    # publish A at T0, edit home to T1, `cp` B there, drain A back with
    # a conflict (which writes the pin), delete on B a note home changed
    # between T0 and T1, drain B.
    it "430: a restamped import pin does not outrank the newer shared root" do
      with_fork do |home, copy_path, _|
        with_scratch_path do |raw_path|
          # T0 is what `with_fork` published. Diverge home to T1,
          # touching the note B will delete and the block A will fight
          # over, then take the raw copy there.
          blocks = Burl::Blocks.new(home.db)
          blocks.set_text(block_sid(home, "Child", 0), "edited at home before B")
          blocks.set_text(block_sid(home, "Alpha", 1), "TWO at home")
          home.save
          t1 = home.merkle.root_hash
          File.copy(home.path, raw_path)

          # A drains back with one conflict, which is what writes
          # `import:<id>:base` over T0 with this moment's clock. Its
          # create lands cleanly so home's live root moves past T1 --
          # otherwise `live`'s own restamp would name T1 at the same
          # instant and hide the ordering being tested.
          with_copy(copy_path) do |copy, notes, copy_blocks|
            copy_blocks.set_text(block_sid(copy, "Alpha", 1), "two, on the train")
            notes.create(nil, "Delta", body: "made on the copy")
          end
          first = home.import_from!(copy_path)
          first.conflict_count.should eq(1)
          home.merkle.root_hash.should_not eq(t1)
          # The pin this whole example is about, and the coupling
          # `Merkle.merge_base_pin?` rests on: it matches names, and
          # this is the drain that really writes one.
          home.merkle.roots.map(&.name).select { |n| Burl::Merkle.merge_base_pin?(n) }
            .should eq(["import:#{first.import_id}:base"])

          # B deletes the note home edited between T0 and T1 -- the one
          # note whose fate the choice of base decides.
          with_copy(raw_path) do |copy, notes, _|
            notes.delete(note_titled(copy, "Child").id)
          end

          # The base, named before anything is applied: the newest tree
          # both files still hold is T1, not the tree the pin restamped.
          # And the report says which row named it -- the half that makes
          # the choice arguable at all, and the half that was missing
          # while this was going wrong. A `checkpoint` is a tree home
          # saved; the row that used to win here was a `pin`.
          preview = home.import_report(raw_path)
          preview.base_root.should eq(t1)
          preview.base_created_at.should_not be_nil
          # Which row named it. Not asserted as a particular kind --
          # several of home's rows name T1 and which one is newest is
          # incidental -- but it must be a row home really holds for
          # that tree, and it must not be the restamped pin, which is
          # the whole of #430.
          name = preview.base_name.not_nil!
          Burl::Merkle.merge_base_pin?(name).should be_false
          hash_hex(home.db.scalar("SELECT hash FROM merkle_roots WHERE name = :n", name).as(Bytes))
            .should eq(t1)
          preview.base_kind.should eq(
            home.db.scalar("SELECT kind FROM merkle_roots WHERE name = :n", name))

          result = home.import_from!(raw_path)
          result.conflict_count.should eq(0)
          Burl::Notes.new(home.db).all.map(&.title).should_not contain("Child")
          expect_coherent(home)
        end
      end
    end

    # The one tree two unrelated databases can name by coincidence: the
    # empty forest. Every `.burl` starts there, its hash is the same in
    # all of them, and a copy-out *pins* it — so two strangers each
    # copied while empty name it for good, and a discovery that took the
    # newest shared root at its word would union their files without a
    # word about it.
    #
    # Measured, not supposed: both stores really do hold
    # `eaf2756442d3e863…`. So it is skipped, the refusal says which
    # coincidence it is refusing, and — the half with teeth — nothing is
    # written, because the discovery reads root hashes before a byte is
    # adopted.
    it "refuses two strangers that share only the empty tree, without writing" do
      with_test_db do |home|
        with_test_db do |other|
          with_scratch_path do |home_copy|
            with_scratch_path do |other_copy|
              # The pin each copy-out leaves on the tree it forked at —
              # here, the empty one, in both files.
              home.save_copy_to(home_copy)
              other.save_copy_to(other_copy)
            end
          end
          Burl::Notes.new(home.db).create(nil, "Mine", body: "only mine")
          Burl::Notes.new(other.db).create(nil, "Theirs", body: "a stranger's secret")
          home.save
          other.save

          before = home.db.scalar("SELECT count(*) FROM objects").as(Int64)
          expect_raises(Burl::Import::Refused, /only tree in common is the empty one/) do
            home.import_from!(other.path)
          end
          home.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(before)
          home.db.scalar(
            "SELECT count(*) FROM objects WHERE body LIKE '%stranger''s secret%'")
            .as(Int64).should eq(0)
          Burl::Notes.new(home.db).all.map(&.title).should eq(["Mine"])
        end
      end
    end

    # #388, both directions. The old guard read `PRAGMA user_version`
    # and got each of these wrong, in opposite ways.
    it "drains a source stamped ahead whose schema is current (#388)" do
      # ADR-0025's own context: `~/Documents/untitled.burl` and this
      # repo's `burl.burl` were stamped 7 by the shader branch months
      # before it merged, and the same thing happens the next time a
      # branch allocates off master's line. `Migrate.run`'s probes bring
      # such a file fully current whatever number it carries, so its
      # schema is byte-for-byte a fresh database's -- and the old guard
      # refused a copy published from it with "upgrade burl instead",
      # which is advice that cannot help.
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, notes, _|
          notes.create(nil, "Theirs", body: "from the stamped copy")
          copy.db.exec "PRAGMA user_version = 99"
        end
        result = home.import_from!(copy_path)
        result.conflict_count.should eq(0)
        Burl::Notes.new(home.db).all.map(&.title).should contain("Theirs")
      end
    end

    it "refuses a source whose schema holds structure this build does not know (#388)" do
      # The half the number was standing in for, asked the way #108's
      # guard asks it: not "is the integer bigger" but "does the schema
      # hold an object this build's own `schema.sql` does not declare".
      # A file can carry a number above `CURRENT_VERSION` for either
      # reason and the integer is identical in both.
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, _|
          copy.db.exec "CREATE TABLE zz_from_a_later_build (id INTEGER PRIMARY KEY)"
        end
        before = home.db.scalar("SELECT count(*) FROM objects").as(Int64)
        expect_raises(Burl::Import::Refused, /zz_from_a_later_build/) do
          home.import_from!(copy_path)
        end
        # Refused before adoption, so nothing of theirs is in the store.
        home.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(before)
      end
    end

    it "migrates a source whose number is right and whose schema is not (#388)" do
      # The other direction of the same integer, and the silent one.
      # A copy stamped *above* `CURRENT_VERSION` while genuinely missing
      # steps -- the shader branch's 7 against a master that had since
      # taken 7 through 12 -- passed the old `version <` test, never got
      # opened, and was adopted with whatever schema it had. #160/#162's
      # silent skip, one module over.
      #
      # Stamped at exactly `CURRENT_VERSION` while genuinely missing a
      # table the current schema declares. That is the silent skip
      # isolated: the old guard refused anything above and migrated
      # anything below, so a file whose number is exactly right and
      # whose schema is not was the one case it opened for nothing and
      # adopted as-is.
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, _|
          copy.db.exec "DROP TABLE IF EXISTS blocks"
          copy.db.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION}"
        end
        raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(copy_path))}")
        begin
          raw.scalar("SELECT count(*) FROM sqlite_master WHERE type='table' AND name='blocks'")
            .as(Int64).should eq(0)
        ensure
          raw.close
        end

        home.import_from!(copy_path).conflict_count.should eq(0)
      end
    end

    # #198. Every one of these is drawn in `burl-ui`'s file browser hint
    # line, and that line has raylib's 95 default glyphs and nothing
    # else -- so an em dash in a refusal is a box on screen, in the one
    # sentence whose whole job is telling somebody what to do instead.
    # Six of them carried one until this spec existed. Asserted over the
    # message rather than promised in a comment, because the next
    # refusal will be written by somebody who has not read the comment.
    it "says every refusal in glyphs the UI can draw" do
      messages = [] of String
      collect = ->(attempt : Proc(Nil)) do
        begin
          attempt.call
        rescue ex : Burl::Import::Refused
          messages << ex.message.to_s
        end
      end

      with_fork do |home, copy_path, _|
        collect.call(-> { home.import_from!(home.path); nil })
        with_scratch_path do |raw_path|
          File.copy(home.path, raw_path)
          collect.call(-> { home.import_from!(raw_path); nil })
        end
        with_scratch_path { |gone| collect.call(-> { home.import_from!(gone); nil }) }
        # #388: the schema refusal, which is what replaced the
        # `user_version` one this list used to reach for.
        with_copy(copy_path) do |copy, _, _|
          copy.db.exec "CREATE TABLE zz_from_a_later_build (id INTEGER PRIMARY KEY)"
        end
        collect.call(-> { home.import_from!(copy_path); nil })
      end

      # Three, not four: the raw `cp` in the middle is no longer a
      # refusal at all now that discovery finds the tree both files name
      # (#195). It stays in the list because it is the case most likely
      # to start refusing again, and a vacuous version of this spec --
      # nothing raised, nothing checked -- would pass silently.
      messages.size.should be >= 3
      messages.each do |message|
        offenders = message.chars.select { |c| c.ord > 127 }
        offenders.should eq([] of Char), "#{message.inspect} cannot be drawn: #{offenders}"
      end
    end

    it "still consumes on the home side when the source is read-only" do
      with_fork do |home, copy_path, copy_id|
        with_copy(copy_path) do |copy, _, blocks|
          blocks.set_text(block_sid(copy, "Child", 0), "leaf, from read-only media")
        end
        File.chmod(copy_path, 0o444)
        begin
          home.import_from!(copy_path).conflict_count.should eq(0)
        ensure
          File.chmod(copy_path, 0o644)
        end

        note_titled(home, "Child").body.should eq("leaf, from read-only media")
        home.db.scalar("SELECT consumed_at FROM published_copies WHERE copy_id = :id", copy_id)
          .should_not be_nil
        # The copy-side record is best-effort and was skipped silently.
        with_copy(copy_path) do |copy, _, _|
          copy.db.scalar("SELECT consumed_at FROM published_copies WHERE copy_id = :id", copy_id)
            .should be_nil
        end
        expect_coherent(home)
      end
    end

    it "reverting to the pre-import root unwinds the queue, the pins and the consumed record" do
      with_fork do |home, copy_path, copy_id|
        fork_root = home.merkle.root_hash_named("fork:#{copy_id}").not_nil!
        sid = block_sid(home, "Alpha", 1)
        Burl::Blocks.new(home.db).set_text(sid, "TWO at home")
        with_copy(copy_path) do |_, _, blocks|
          blocks.set_text(sid, "two, on the train")
        end
        result = home.import_from!(copy_path)
        result.conflict_count.should eq(1)
        import_id = result.import_id.not_nil!

        snapshot = home.merkle.roots("history").find { |root| root.reason == "import #{import_id}" }
        snapshot.should_not be_nil
        home.revert_to!(snapshot.not_nil!.name)

        home.db.scalar("SELECT COUNT(*) FROM merge_conflicts WHERE import_id = :id", import_id)
          .should eq(0)
        home.db.scalar("SELECT COUNT(*) FROM merkle_roots WHERE name LIKE :p", "import:#{import_id}:%")
          .should eq(0)
        home.merkle.root_hash_named("fork:#{copy_id}").should eq(fork_root)
        home.db.scalar("SELECT consumed_at FROM published_copies WHERE copy_id = :id", copy_id)
          .should be_nil
        # The imports row survives as provenance of something that happened.
        home.db.scalar("SELECT COUNT(*) FROM imports WHERE import_id = :id", import_id)
          .should eq(1)
        note_titled(home, "Alpha").body.should eq("one\nTWO at home\nthree")
        expect_coherent(home)
      end
    end
  end

  # Ticket #357. A block's *ordinal* is the one thing `#merge_blocks`
  # used to decide without ever asking the base: mine's ordinal was kept
  # unconditionally for any block both sides still hold, so a reorder on
  # the copy racing a text edit at home reported `conflicts=0` and threw
  # the reorder away. `conflicts=0` has to mean "nothing needed a
  # decision", never "a change was dropped and nobody was told".
  #
  # The base's *ordinals* are not recoverable -- a block object carries
  # text and spans and no key -- but the base's **order** is: a note
  # object's block hash list is the sequence. Every case below is decided
  # against that list.
  describe "block ordering" do
    it "357: theirs reordered while mine only edited text, so theirs' order lands" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, _|
          move_block(copy, "Alpha", 2, 0) # one two three -> three one two
        end
        Burl::Blocks.new(home.db)
          .set_text(block_sid(home, "Alpha", 0), "original edited at home")

        result = home.import_from!(copy_path)
        result.conflict_count.should eq(0)
        result.reorders_declined.should eq(0)
        note_titled(home, "Alpha").body
          .should eq("three\noriginal edited at home\ntwo")
        expect_coherent(home)
      end
    end

    it "357: the dry run says the same thing before anything is written" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, _|
          move_block(copy, "Alpha", 2, 0)
        end
        Burl::Blocks.new(home.db)
          .set_text(block_sid(home, "Alpha", 0), "original edited at home")

        report = home.import_report(copy_path)
        report.empty?.should be_false
        report.conflict_count.should eq(0)
        report.blocks.count { |block| block.kind == "moved" }.should eq(1)
        report.blocks.count { |block| block.kind == "declined" }.should eq(0)
        # A preview writes to neither file.
        note_titled(home, "Alpha").body
          .should eq("original edited at home\ntwo\nthree")
      end
    end

    it "357: mine reordered while theirs only edited text, so mine's order stands" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, blocks|
          blocks.set_text(block_sid(copy, "Alpha", 0), "one, edited on the road")
        end
        move_block(home, "Alpha", 2, 0) # one two three -> three one two

        result = home.import_from!(copy_path)
        result.conflict_count.should eq(0)
        result.reorders_declined.should eq(0)
        note_titled(home, "Alpha").body
          .should eq("three\none, edited on the road\ntwo")
        expect_coherent(home)
      end
    end

    # MR-PANE (note 1068; Paul, REVIEW 2332 item 2) inverted this on
    # purpose: lines both sides reordered differently now wait as one
    # `order` row, the card the pane draws, rather than being declined.
    # Mine's order stands until it is answered.
    it "357: both sides reordered, so mine's order stands and the order waits as one question" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, _|
          move_block(copy, "Alpha", 2, 0) # three one two
        end
        move_block(home, "Alpha", 1, 0) # two one three

        report = home.import_report(copy_path)
        report.empty?.should be_false
        report.conflict_count.should eq(1)
        report.blocks.count { |block| block.kind == "declined" }.should eq(0)

        result = home.import_from!(copy_path)
        result.conflict_count.should eq(1)
        result.reorders_declined.should eq(0)
        home.pending_conflicts.map(&.kind).should eq([Burl::Conflicts::ORDER_KIND])
        note_titled(home, "Alpha").body.should eq("two\none\nthree")
        expect_coherent(home)
      end
    end

    it "357: both sides reordered to the same order, and nothing is declined" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, _|
          move_block(copy, "Alpha", 2, 0)
        end
        move_block(home, "Alpha", 2, 0)

        result = home.import_from!(copy_path)
        result.conflict_count.should eq(0)
        # Both sides agree about the sequence; there is nothing to
        # decline, and a report that said otherwise would be crying wolf.
        result.reorders_declined.should eq(0)
        note_titled(home, "Alpha").body.should eq("three\none\ntwo")
        expect_coherent(home)
      end
    end

    it "357: theirs' reorder and theirs' new line both land" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, blocks|
          move_block(copy, "Alpha", 2, 0) # three one two
          blocks.append(note_titled(copy, "Alpha").id, "four")
        end
        Burl::Blocks.new(home.db)
          .set_text(block_sid(home, "Alpha", 0), "one, edited at home")

        home.import_from!(copy_path).conflict_count.should eq(0)
        note_titled(home, "Alpha").body
          .should eq("three\none, edited at home\ntwo\nfour")
        expect_coherent(home)
      end
    end

    it "357: theirs' reorder and theirs' deletion both land" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, blocks|
          move_block(copy, "Alpha", 2, 0)            # three one two
          blocks.delete(block_sid(copy, "Alpha", 2)) # "two"
        end
        Burl::Blocks.new(home.db)
          .set_text(block_sid(home, "Alpha", 0), "one, edited at home")

        home.import_from!(copy_path).conflict_count.should eq(0)
        note_titled(home, "Alpha").body.should eq("three\none, edited at home")
        expect_coherent(home)
      end
    end

    it "357: mine's own new line survives theirs' reorder, and no ordinal collides" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, _|
          move_block(copy, "Alpha", 2, 0) # three one two
        end
        blocks = Burl::Blocks.new(home.db)
        blocks.append(note_titled(home, "Alpha").id, "four, at home")
        blocks.set_text(block_sid(home, "Alpha", 0), "one, edited at home")

        home.import_from!(copy_path).conflict_count.should eq(0)
        body = note_titled(home, "Alpha").body
        body.lines.sort
          .should eq(["four, at home", "one, edited at home", "three", "two"])
        body.lines.first.should eq("three")
        keys = ordinals(home, "Alpha")
        keys.uniq.size.should eq(keys.size)
        expect_coherent(home)
      end
    end

    it "357: a block deleted at home and reordered on the copy still stays deleted" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, _|
          move_block(copy, "Alpha", 2, 0) # three one two
        end
        blocks = Burl::Blocks.new(home.db)
        blocks.delete(block_sid(home, "Alpha", 1)) # "two"
        blocks.set_text(block_sid(home, "Alpha", 0), "one, edited at home")

        home.import_from!(copy_path).conflict_count.should eq(0)
        note_titled(home, "Alpha").body.should eq("three\none, edited at home")
        expect_coherent(home)
      end
    end

    # The other structural axis, and the answer to the ticket's open
    # question: a *note* move is `parent` plus `sort_key`, both of them
    # scalar fields, and `#plan_both_modified` has always three-way
    # tested those against the base. The gap was only ever the block
    # ordinal, which was the one structural field decided without a base
    # comparison. (`Blocks#reorder` is intra-note; nothing in burl moves
    # a block between notes.)
    it "357: a note reordered among its siblings on theirs survives mine's body edit" do
      with_fork do |home, copy_path, _|
        # Beta is seeded second, so this puts it first among its siblings
        # -- a reorder that is genuinely a change.
        moved = Burl::SortKey.key_between(nil, note_titled(home, "Alpha").sort_key, DEVICE)
        with_copy(copy_path) do |copy, notes, _|
          beta = note_titled(copy, "Beta")
          notes.move(beta.id, beta.parent_id, moved)
        end
        Burl::Blocks.new(home.db).set_text(block_sid(home, "Beta", 0), "(A) task, refined")

        home.import_from!(copy_path).conflict_count.should eq(0)
        beta = note_titled(home, "Beta")
        beta.sort_key.should eq(moved)
        beta.sort_key.should be < note_titled(home, "Alpha").sort_key
        beta.body.should eq("(A) task, refined")
        expect_coherent(home)
      end
    end
  end
end
