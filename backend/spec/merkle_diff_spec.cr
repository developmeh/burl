require "./spec_helper"

# Comparing two trees (ADR-0016 part 5, ticket #45).
#
# Every example here builds two real `.burl` files and compares them in
# process. There is no networking in any of it, deliberately: the sync
# transport (#39) becomes a *consumer* of this, and the part that has to
# be right -- what changed, and how little was read to find out -- is
# provable without one.

# Two databases that start life identical, note for note and hash for
# hash, so anything a spec then does to one of them is the entire
# difference between them.
private def with_two_dbs(&)
  with_test_db do |base|
    with_test_db do |other|
      base_notes = Burl::Notes.new(base.db)
      other_notes = Burl::Notes.new(other.db)
      # The `Database` handles come last so the examples that only need
      # `Notes` can take two block arguments and ignore them.
      yield base_notes, other_notes, base, other
    end
  end
end

# The same note planted in both databases: same stable id, same sort key,
# same rowid is *not* required and is deliberately varied by the caller
# where it matters.
private def plant(notes : Burl::Notes, id : Int64, parent_id : Int64?,
                  stable_id : String, sort_key : String, title : String,
                  body : String = "") : Burl::Note
  notes.restore(Burl::Note.new(
    id: id, parent_id: parent_id, sort_key: sort_key, title: title,
    body: body, icon: nil, created_at: "", updated_at: "",
    stable_id: stable_id, format: "markdown", rich_spans: nil),
    blocks: planted_blocks(id, stable_id, body))
end

private def seed(notes : Burl::Notes) : Nil
  plant(notes, 1_i64, nil, "1" * 32, "V1a4kQ", "Root", "root body")
  plant(notes, 2_i64, 1_i64, "2" * 32, "V1a4kQ", "Alpha", "alpha body")
  plant(notes, 3_i64, 1_i64, "3" * 32, "W1a4kQ", "Beta", "beta body")
  plant(notes, 4_i64, 3_i64, "4" * 32, "V1a4kQ", "Beta child", "deep")
end

describe Burl::Merkle::Diff do
  it "says nothing at all about two identical databases" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      base.merkle.root_hash.should eq(other.merkle.root_hash)
      Burl::Merkle::Diff.between(base.merkle, other.merkle).should be_empty
    end
  end

  it "reports an edited body as one Modified naming the field" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      other.set_body(4_i64, "deeper")

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      changes.size.should eq(1)
      change = changes.first
      change.kind.should eq(Burl::Merkle::Diff::Kind::Modified)
      change.stable_id.should eq("4" * 32)
      change.fields.should eq(["body"])
      # Read back through the block objects each side stored, which is
      # where a note's text lives since `burl-note-v2` (ticket #40) --
      # and note that each side is asked its *own* store, because a diff
      # between two databases is exactly the case where "the object is
      # here" is not something either side may assume of the other.
      base.merkle.body_of(change.base.not_nil!).should eq("deep")
      other.merkle.body_of(change.other.not_nil!).should eq("deeper")
    end
  end

  it "reports a rename without touching the notes that link to it" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      other.rename(2_i64, "Alpha renamed")

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      changes.map(&.stable_id).should eq(["2" * 32])
      changes.first.fields.should eq(["title"])
    end
  end

  # ADR-0023 §4, ticket #123. `MerkleDiff` has compared `icon` since the
  # field joined `burl-note-v2` (ticket #60), but there was no writer for
  # `notes.icon` anywhere, so this comparison had never once been
  # reachable from anything a user could do. `Notes#set_icon` is what
  # makes it reachable, and this is the shape the consequence takes on
  # the sync side: **an icon change is a change**, reported against the
  # note that wears it and against nothing else.
  #
  # Worth having as its own example rather than trusting the `title` one
  # above by symmetry: `icon` is the only nullable field in
  # `differing_fields`, so it is the only one whose "changed" case
  # crosses a NULL, which is exactly the comparison a `!=` on two
  # `String?`s is easiest to get wrong.
  it "reports an icon change as a Modified naming icon, and nothing else" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      other.set_icon(2_i64, "shader:diamond")

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      changes.map(&.stable_id).should eq(["2" * 32])
      change = changes.first
      change.kind.should eq(Burl::Merkle::Diff::Kind::Modified)
      # `icon` alone. The note's text, title and position are untouched,
      # and a diff that also claimed `body` would be telling a merge to
      # reconcile paragraphs nobody edited.
      change.fields.should eq(["icon"])
      change.base.not_nil!.icon.should be_nil
      change.other.not_nil!.icon.should eq("shader:diamond")
    end
  end

  it "reports removing an icon as a change in the other direction" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      # Both sides given the icon first, so the databases are identical
      # again -- which is itself the assertion that a *matching* icon
      # produces no diff, i.e. that this field cannot manufacture
      # spurious changes for two notebooks that agree.
      base.set_icon(2_i64, "marker:dot")
      other.set_icon(2_i64, "marker:dot")
      Burl::Merkle::Diff.between(base.merkle, other.merkle).should be_empty

      other.set_icon(2_i64, nil)

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      changes.size.should eq(1)
      changes.first.fields.should eq(["icon"])
      changes.first.other.not_nil!.icon.should be_nil
    end
  end

  it "reports two peers' disagreement about a note's language as one Modified" do
    # `extension` joined the hash with `burl-note-v3` (ticket #169), and
    # this is the half of that which is not in the serialisation. A field
    # inside the hash and outside `#differing_fields` produces the one
    # shape a diff must never take: the trees disagree, the walk descends
    # correctly, and `#record` then drops the change because its field
    # list came back empty. The note would be reported as *unchanged*
    # while the two peers held different languages for it -- silently,
    # and only on the side that already knew.
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      base.set_format(4_i64, "code")
      other.set_format(4_i64, "code")
      base.set_extension(4_i64, "cr")
      other.set_extension(4_i64, "sql")

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      changes.size.should eq(1)
      changes.first.kind.should eq(Burl::Merkle::Diff::Kind::Modified)
      changes.first.stable_id.should eq("4" * 32)
      changes.first.fields.should eq(["extension"])
    end
  end

  it "reports a new note and its descendants as Added" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      added = other.create(1_i64, "Gamma", body: "new")
      other.create(added.id, "Gamma child")

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      changes.map(&.kind).uniq.should eq([Burl::Merkle::Diff::Kind::Added])
      changes.size.should eq(2)
      changes.compact_map(&.other.try(&.title)).sort.should eq(["Gamma", "Gamma child"])
    end
  end

  it "reports a deleted subtree as Removed, with no tombstone anywhere" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      other.delete(3_i64)

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      changes.map(&.kind).uniq.should eq([Burl::Merkle::Diff::Kind::Removed])
      # Both the subtree root and the child under it, found by walking
      # the *base* tree -- nothing in `other` records that they ever
      # existed, which is the whole point of the fork-point model.
      changes.map(&.stable_id).sort.should eq([("3" * 32), ("4" * 32)].sort)
    end
  end

  it "reports a move as one Modified, not a delete and an unrelated create" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      # `Beta child` leaves `Beta` and becomes a child of `Alpha`.
      other.move(4_i64, 2_i64, other.next_sort_key(2_i64))

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      changes.size.should eq(1)
      change = changes.first
      change.stable_id.should eq("4" * 32)
      change.kind.should eq(Burl::Merkle::Diff::Kind::Modified)
      change.moved?.should be_true
      change.base.not_nil!.parent_stable_id.should eq("3" * 32)
      change.other.not_nil!.parent_stable_id.should eq("2" * 32)
    end
  end

  it "reports a reorder as a sort_key change on the note that moved" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      other.move(3_i64, 1_i64, other.sort_key_between(nil, "V1a4kQ", under: 1_i64))

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      changes.map(&.stable_id).should eq(["3" * 32])
      changes.first.reordered?.should be_true
      changes.first.moved?.should be_false
    end
  end

  it "is symmetric in shape: reversing the arguments swaps Added and Removed" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      other.delete(2_i64)

      forward = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      backward = Burl::Merkle::Diff.between(other.merkle, base.merkle)
      forward.map(&.kind).should eq([Burl::Merkle::Diff::Kind::Removed])
      backward.map(&.kind).should eq([Burl::Merkle::Diff::Kind::Added])
      forward.map(&.stable_id).should eq(backward.map(&.stable_id))
    end
  end

  it "descends only where the hashes differ" do
    # The claim the whole data structure exists for, and one an
    # implementation that walked everything would still pass the result
    # assertions of. So the number of objects *read* is what is asserted.
    with_two_dbs do |base, other, base_db, other_db|
      # A wide, deep tree: 8 top-level branches, 8 notes down each.
      branch_ids = [] of Int64
      id = 0_i64
      8.times do |b|
        id += 1
        branch = id
        branch_ids << branch
        plant(base, branch, nil, "b#{b}".ljust(32, '0'), "V#{b}a4kQ", "Branch #{b}")
        plant(other, branch, nil, "b#{b}".ljust(32, '0'), "V#{b}a4kQ", "Branch #{b}")
        8.times do |n|
          id += 1
          plant(base, id, branch, "n#{b}x#{n}".ljust(32, '0'), "V#{n}a4kQ", "Note #{b}.#{n}", "body")
          plant(other, id, branch, "n#{b}x#{n}".ljust(32, '0'), "V#{n}a4kQ", "Note #{b}.#{n}", "body")
        end
      end
      base.merkle.root_hash.should eq(other.merkle.root_hash)

      # One leaf, in one branch, changes.
      other.set_body(id, "the only edit in seventy-two notes")

      # Fresh handles, so the read counter starts at zero and counts only
      # what the comparison itself cost.
      left = Burl::Merkle.new(base_db.db)
      right = Burl::Merkle.new(other_db.db)
      changes = Burl::Merkle::Diff.between(left, right)
      changes.map(&.stable_id).should eq(["n7x7".ljust(32, '0')])

      # 72 notes exist on each side. Finding the one that moved must not
      # cost anything like reading them: the eight top-level branches are
      # compared by hash and seven of them prune whole, then eight
      # children of the surviving branch, one of which prunes. The two
      # root objects are read on top of that.
      (left.objects_read + right.objects_read).should be < 40
    end
  end

  it "finds a note that moved out of a subtree that was deleted" do
    # The awkward shape: the note's old parent no longer exists on the
    # other side at all, so it is unmatched at every level and only pairs
    # up once both sides have been expanded.
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      other.move(4_i64, 1_i64, other.next_sort_key(1_i64))
      other.delete(3_i64)

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      by_id = changes.to_h { |change| {change.stable_id, change} }
      by_id["3" * 32].kind.should eq(Burl::Merkle::Diff::Kind::Removed)
      by_id["4" * 32].kind.should eq(Burl::Merkle::Diff::Kind::Modified)
      by_id["4" * 32].moved?.should be_true
      changes.size.should eq(2)
    end
  end

  # The note is unmatched at its own level on both sides (top level in
  # base, under a new note in other), so it pairs up only after both sides
  # have been expanded -- and expanding base put its children among the
  # unmatched too. Plan 412, F2: a fork's base has the forked note at the
  # top, and home has it under its real parent, so every fork drains
  # through this shape.
  it "reports nothing about the children of a note found only by expanding" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      wrapper = other.create(nil, "Wrapper")
      other.move(1_i64, wrapper.id, other.next_sort_key(wrapper.id))

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      changes.map { |c| {c.kind, c.stable_id} }.sort_by(&.to_s)
        .should eq([{Burl::Merkle::Diff::Kind::Added, wrapper.stable_id},
                    {Burl::Merkle::Diff::Kind::Modified, "1" * 32}].sort_by(&.to_s))
    end
  end

  it "reports a child edited under a note found only by expanding once, as Modified" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      wrapper = other.create(nil, "Wrapper")
      other.move(1_i64, wrapper.id, other.next_sort_key(wrapper.id))
      other.set_body(4_i64, "deeper")

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      deep = changes.select { |c| c.stable_id == "4" * 32 }
      deep.map(&.kind).should eq([Burl::Merkle::Diff::Kind::Modified])
      changes.none?(&.kind.removed?).should be_true
    end
  end

  # The other direction: Beta leaves Root for the top level and Root is
  # deleted, so Beta pairs only after expanding, and expanding *other*
  # put Beta's child among the unmatched there, as Added. A drain shrugs
  # an Added off for a note home has (`Import::Pass#create` returns the
  # row it finds), so this is asserted on the diff.
  it "reports nothing about the children of a note moved out of a deleted parent" do
    with_two_dbs do |base, other|
      seed(base)
      seed(other)
      other.move(3_i64, nil, other.next_sort_key(nil))
      other.delete(1_i64)

      changes = Burl::Merkle::Diff.between(base.merkle, other.merkle)
      changes.none?(&.kind.added?).should be_true
      changes.map(&.stable_id).should_not contain("4" * 32)
    end
  end

  it "compares a fork point against the tree that grew out of it" do
    # The three-way merge base, without a second store to keep it in: the
    # pinned tree *is* the base, and diffing the live root against it is
    # "what have I done since we last agreed".
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root", body: "original")
      notes.merkle.pin!("fork-point")
      forked = notes.merkle.root_hash_named("fork-point").not_nil!

      notes.set_body(root.id, "diverged")
      notes.create(root.id, "New since the fork")

      # Both sides are the same database; only the root hash differs.
      # Nothing about `Diff` requires two files, which is what makes the
      # fork point free.
      base = Burl::Merkle.new(db.db)
      changes = Burl::Merkle::Diff.between_roots(base, forked, base, notes.merkle.root_hash)
      changes.map(&.kind).sort_by(&.to_s)
        .should eq([Burl::Merkle::Diff::Kind::Added, Burl::Merkle::Diff::Kind::Modified])
    end
  end
end
