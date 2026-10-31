require "./spec_helper"

# A drain or a conflict pick leaves the Archive consistent with the
# cascade (#564): every note it touched that ends inside the Archive is
# archived, with everything under it, and every one that ends outside is
# not (plan 280, CASCADEDRAIN D3, D6 and R).
#
# Paul, 2026-10-31: "The place wins" -- a note home moved out of a folder
# a copy archived stays where it was moved, editable. A drain or a pick
# that lands a live note inside an archived folder flags it rather than
# refusing (relayed by burl-coordinator, the same question).
#
# "Touched" is a note the drain created, or whose parent or archived flag
# the drain or the pick wrote. A file archived before #564 has live
# notes under archived folders, and a drain that touches none of them
# leaves them alone.

private def cd_by_sid(notes : Burl::Notes, stable_id : String) : Burl::Note
  notes.find(notes.resolve_stable_id(stable_id).not_nil!).not_nil!
end

# Home: Folder > Child, a loose root note, and two empty roots A and B
# for the parent picks, published as a copy.
private def cd_published(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      folder = notes.create(nil, "Folder", body: "f")
      child = notes.create(folder.id, "Child", body: "c")
      loose = notes.create(nil, "Loose", body: "l")
      notes.create(nil, "A")
      notes.create(nil, "B")
      home.save
      home.publish_copy_to(copy_path)
      yield home, notes, folder, child, loose, copy_path
    end
  end
end

private def cd_on_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield Burl::Notes.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

private def cd_archived?(notes : Burl::Notes, id : Int64) : Bool
  notes.find(id).not_nil!.archived?
end

describe "plan 280 CASCADEDRAIN: a drain settles the Archive on the notes it touched" do
  # D6: the copy's person archived the folder, and the cascade means
  # everything under it when the two files meet.
  it "flags a note home added under a folder the copy archived" do
    cd_published do |home, notes, folder, child, _, copy_path|
      cd_on_copy(copy_path) { |c| Burl::Archive.archive!(c, cd_by_sid(c, folder.stable_id).id) }
      added = notes.create(folder.id, "Added at home", body: "a")
      grand = notes.create(added.id, "Under it", body: "u")

      home.import_from!(copy_path).conflict_count.should eq(0)

      # Setup control: the drain did archive the folder and its child.
      cd_archived?(notes, folder.id).should be_true
      cd_archived?(notes, child.id).should be_true
      notes.find(added.id).not_nil!.parent_id.should eq(folder.id)
      cd_archived?(notes, added.id).should be_true
      cd_archived?(notes, grand.id).should be_true
    end
  end

  # D6 the other way round: home archived the folder, and the copy's new
  # note arrives under it.
  it "flags a note the copy added under a folder home archived" do
    cd_published do |home, notes, folder, _, _, copy_path|
      cd_on_copy(copy_path) { |c| c.create(cd_by_sid(c, folder.stable_id).id, "Added on the copy", body: "a") }
      Burl::Archive.archive!(notes, folder.id)

      home.import_from!(copy_path).conflict_count.should eq(0)

      added = notes.all.find! { |n| n.title == "Added on the copy" }
      added.parent_id.should eq(folder.id)
      added.archived?.should be_true
    end
  end

  # D6 by a move: the copy filed an existing live note under the folder,
  # and home archived the folder. Only its parent crosses.
  it "flags a note the copy moved under a folder home archived" do
    cd_published do |home, notes, folder, _, loose, copy_path|
      cd_on_copy(copy_path) do |c|
        cf = cd_by_sid(c, folder.stable_id)
        c.move(cd_by_sid(c, loose.stable_id).id, cf.id, c.next_sort_key(cf.id))
      end
      Burl::Archive.archive!(notes, folder.id)

      home.import_from!(copy_path).conflict_count.should eq(0)

      moved = notes.find(loose.id).not_nil!
      moved.parent_id.should eq(folder.id)
      moved.archived?.should be_true
    end
  end

  # Home added a note under one the copy deleted. In a file archived
  # before #564, Folder is archived and Child under it is live. A folder
  # one side deleted and the other added inside comes back whole (Paul,
  # 2026-10-31, "Whole folder comes back"; BUG RESURRECTSUBTREE), so
  # Child stays and nothing climbs. Neither note is touched, so settle
  # leaves both as they were: the legacy live child stays live, as
  # "leaves an untouched archived folder's live child alone" says.
  it "keeps a note home added under, with its parent, inside a folder archived before #564" do
    cd_published do |home, notes, folder, child, _, copy_path|
      section = notes.archive_section!
      raw = Burl::Notes.new(home.db, bypass: Burl::ReadOnly::Bypass::Drain)
      raw.move(folder.id, section.id, notes.next_sort_key(section.id))
      raw.set_archived(folder.id, true)
      home.save
      # The copy was published before; it still has Child live under a
      # live Folder, and deletes Child.
      cd_on_copy(copy_path) { |c| c.delete(cd_by_sid(c, child.stable_id).id) }
      survivor = raw.create(child.id, "Added under Child at home", body: "s")

      home.import_from!(copy_path)

      notes.find(child.id).not_nil!.parent_id.should eq(folder.id)
      notes.find(survivor.id).not_nil!.parent_id.should eq(child.id)
      notes.find(child.id).not_nil!.archived?.should be_false
    end
  end

  # A note still climbs out of a deleted parent with no change of its own
  # in one shape, a fork's: a linked note whose home parent is a carried
  # note the fork deletes. Its placement in the fork is fork-local, so
  # neither side has a change for it, and only `reparent_survivors`
  # moves it; settle reaches it through `survivors` (burl-support, on
  # RESURRECTSUBTREE). Home: Arch > A > B > C, A links to C, and A is
  # forked one level deep, so B is carried and C only comes in linked.
  it "flags a fork's linked note that climbs into an archived folder when the fork deletes its parent" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      arch = notes.create(nil, "Arch", body: "arch")
      a = notes.create(arch.id, "A", body: "see [[C]]")
      b = notes.create(a.id, "B", body: "b")
      c = notes.create(b.id, "C", body: "c")
      home.save
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, a.id, fork_path, Burl::Fork::Choices.new(depth: 1))
        section = notes.archive_section!
        raw = Burl::Notes.new(home.db, bypass: Burl::ReadOnly::Bypass::Drain)
        raw.move(arch.id, section.id, notes.next_sort_key(section.id))
        raw.set_archived(arch.id, true)
        home.save
        fork = Burl::Database.open(fork_path)
        begin
          fnotes = Burl::Notes.new(fork.db)
          fnotes.delete(fnotes.all.find { |n| n.stable_id == b.stable_id }.not_nil!.id)
          # Setup control: C came in linked, not as B's child, and survives
          # B's deletion in the fork.
          in_fork = fnotes.all.find { |n| n.stable_id == c.stable_id }.not_nil!
          fnotes.find(in_fork.parent_id.not_nil!).not_nil!.title.should eq(Burl::Fork::LINKED_FOLDER)
          fork.save
        ensure
          fork.close
        end

        home.import_from!(fork_path)

        notes.find(b.id).should be_nil
        climbed = notes.find(c.id).not_nil!
        climbed.parent_id.should eq(a.id)
        climbed.archived?.should be_true
      end
    end
  end

  # The same predicate as a person's move (`ReadOnly.check_enter!`): the
  # section, or an archived note, at or above the parent. Under an
  # archived note outside the section (#562's split, made here through a
  # drain's handle) a person's move is refused, so a drain's arrival is
  # flagged rather than left as a live note under a read-only one.
  it "flags a note the copy filed under an archived note outside the Archive, where a person's move is refused" do
    cd_published do |home, notes, folder, child, loose, copy_path|
      cd_on_copy(copy_path) do |c|
        cf = cd_by_sid(c, folder.stable_id)
        c.move(cd_by_sid(c, loose.stable_id).id, cf.id, c.next_sort_key(cf.id))
      end
      Burl::Notes.new(home.db, bypass: Burl::ReadOnly::Bypass::Drain).set_archived(folder.id, true)
      other = notes.create(nil, "Other")
      expect_raises(Burl::ReadOnly::Refused) do
        notes.move(other.id, folder.id, notes.next_sort_key(folder.id))
      end

      home.import_from!(copy_path).conflict_count.should eq(0)

      moved = notes.find(loose.id).not_nil!
      moved.parent_id.should eq(folder.id)
      # Setup control: the folder is still the flag-only split, and its
      # untouched child is left as it was.
      cd_archived?(notes, folder.id).should be_true
      notes.find(folder.id).not_nil!.parent_id.should be_nil
      cd_archived?(notes, child.id).should be_false
      moved.archived?.should be_true
    end
  end

  # D3, "The place wins": the note stays where home moved it, editable.
  it "clears the flag on a note home moved out of a folder the copy archived" do
    cd_published do |home, notes, folder, child, _, copy_path|
      cd_on_copy(copy_path) { |c| Burl::Archive.archive!(c, cd_by_sid(c, folder.stable_id).id) }
      under = notes.create(child.id, "Under child", body: "u")
      notes.move(child.id, nil, notes.next_sort_key(nil))

      home.import_from!(copy_path).conflict_count.should eq(0)

      # Setup control: the folder came home archived.
      cd_archived?(notes, folder.id).should be_true
      moved = notes.find(child.id).not_nil!
      moved.parent_id.should be_nil
      moved.archived?.should be_false
      cd_archived?(notes, under.id).should be_false
      # Live means writable, through a real writer.
      notes.set_body(child.id, "edited after the drain")
    end
  end

  # The no-standing case: a drain that touches nothing archived settles
  # nothing, and a pre-#564 folder's live child stays live.
  it "leaves an untouched archived folder's live child alone" do
    cd_published do |home, notes, folder, child, loose, copy_path|
      section = notes.archive_section!
      raw = Burl::Notes.new(home.db, bypass: Burl::ReadOnly::Bypass::Drain)
      raw.move(folder.id, section.id, notes.next_sort_key(section.id))
      raw.set_archived(folder.id, true)
      cd_on_copy(copy_path) { |c| c.set_body(cd_by_sid(c, loose.stable_id).id, "edited on the copy") }

      home.import_from!(copy_path).conflict_count.should eq(0)

      # Setup control: the drain did land something.
      notes.find(loose.id).not_nil!.body.should eq("edited on the copy")
      cd_archived?(notes, folder.id).should be_true
      cd_archived?(notes, child.id).should be_false
    end
  end
end

describe "Burl::Archive.misplaced" do
  # Asked directly, because a drain cannot show it: every note under a
  # section the drain made is touched too, and settled again after it.
  it "never answers for the section, so nothing under it is cleared" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder = notes.create(nil, "Folder")
      Burl::Archive.archive!(notes, folder.id)
      section = notes.archive_section!
      # Setup control: the folder is inside and flagged.
      cd_archived?(notes, folder.id).should be_true

      Burl::Archive.misplaced(db.db, section.id).should be_empty
      # Absence control: the same call on a misplaced note answers.
      Burl::Notes.new(db.db, bypass: Burl::ReadOnly::Bypass::Drain).set_archived(folder.id, false)
      Burl::Archive.misplaced(db.db, folder.id).should eq([{folder.id, true}])
    end
  end
end

describe "plan 280 CASCADEDRAIN R: a parent pick settles the note it moved" do
  # Both sides moved Loose: home under A, the copy under B. Home then
  # archives B, and the person takes theirs.
  it "flags a note a Theirs pick puts under a folder home archived since" do
    cd_published do |home, notes, _, _, loose, copy_path|
      a = notes.all.find! { |n| n.title == "A" }
      b = notes.all.find! { |n| n.title == "B" }
      cd_on_copy(copy_path) do |c|
        cb = cd_by_sid(c, b.stable_id)
        c.move(cd_by_sid(c, loose.stable_id).id, cb.id, c.next_sort_key(cb.id))
      end
      notes.move(loose.id, a.id, notes.next_sort_key(a.id))
      home.import_from!(copy_path).conflict_count.should eq(1)
      Burl::Archive.archive!(notes, b.id)
      cd_archived?(notes, loose.id).should be_false

      row = home.pending_conflicts.first
      Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)

      moved = notes.find(loose.id).not_nil!
      moved.parent_id.should eq(b.id)
      moved.archived?.should be_true
    end
  end

  # The other direction: home archived Loose, the copy moved it under B,
  # and the person takes theirs' place. The place wins.
  it "clears the flag on a note a Theirs pick takes out of the Archive" do
    cd_published do |home, notes, _, _, loose, copy_path|
      b = notes.all.find! { |n| n.title == "B" }
      cd_on_copy(copy_path) do |c|
        cb = cd_by_sid(c, b.stable_id)
        c.move(cd_by_sid(c, loose.stable_id).id, cb.id, c.next_sort_key(cb.id))
      end
      Burl::Archive.archive!(notes, loose.id)
      home.import_from!(copy_path).conflict_count.should eq(1)
      cd_archived?(notes, loose.id).should be_true

      row = home.pending_conflicts.first
      Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)

      moved = notes.find(loose.id).not_nil!
      moved.parent_id.should eq(b.id)
      moved.archived?.should be_false
    end
  end
end
