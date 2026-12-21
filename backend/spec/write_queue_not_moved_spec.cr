require "./spec_helper"

# A waiting move the notebook cannot take when the lock frees is not
# made, and the landing says why (plan 2623, REVIEW 2768, Paul's answers):
# the note was archived, deleted or deleted for good meanwhile, or the
# note it was moved under was. The note stays where the notebook has it,
# and `Landed#not_moved` names it, the reason, and the titles the footer
# needs, a title of a note deleted for good being the one it had when the
# move was made.

# A file with "Welcome" and "Second root note" at the top, "A nested
# note" under "Examples", and the queue attached. Yields the path, the
# window's notes, the queue, and the notes by title.
private def wqn_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      notes.show_waiting!
      welcome = notes.create(nil, "Welcome", body: "hello")
      second = notes.create(nil, "Second root note", body: "two")
      examples = notes.create(nil, "Examples", body: "")
      nested = notes.create(examples.id, "A nested note", body: "deep")
      queue = Burl::WriteQueue.attach(db.db, path)
      by_title = {"Welcome" => welcome, "Second root note" => second, "Examples" => examples, "A nested note" => nested}
      yield path, notes, queue, by_title
    ensure
      Burl::WriteQueue.detach(db.db)
      db.close
      File.delete?(Burl::WriteQueue.path_for(path))
    end
  end
end

# Moves `id` under `parent` (nil for the top) while another process holds
# the lock, so the move waits in the queue.
private def wqn_move_held(path : String, notes : Burl::Notes, id : Int64, parent : Int64?) : Nil
  holding_the_write_lock(path) do
    Burl::WriteTransaction.with_busy_timeout(0) do
      expect_raises(Burl::Queued) { notes.move(id, parent, notes.next_sort_key(parent)) }
    end
  end
end

# Another program changes the notebook while the move waits.
private def wqn_elsewhere(path : String, & : Burl::Notes -> _) : Nil
  other = Burl::Database.open(path)
  begin
    yield Burl::Notes.new(other.db)
  ensure
    other.close
  end
end

private def wqn_parent(notes : Burl::Notes, id : Int64) : Int64?
  notes.session.query_one("SELECT parent_id FROM notes WHERE id = ?", id, as: Int64?)
end

private def wqn_why(landed : Burl::WriteQueue::Landed) : Array({String?, Burl::WriteQueue::NotMoved::Why, String?})
  landed.not_moved.map { |nm| {nm.title, nm.why, nm.parent_title} }
end

alias WqnWhy = Burl::WriteQueue::NotMoved::Why

describe "Burl::WriteQueue, a waiting move the notebook does not take (REVIEW 2768)" do
  # Frame w1-archived.
  it "does not move a note archived meanwhile, and says it was archived" do
    wqn_file do |path, notes, queue, by|
      second = by["Second root note"].id
      wqn_move_held(path, notes, second, by["Welcome"].id)
      wqn_elsewhere(path) { |other| Burl::Archive.archive!(other, second) }
      landed = queue.land!(notes)
      landed.emptied.should be_true
      landed.set_aside.should be_empty
      wqn_why(landed).should eq([{"Second root note", WqnWhy::Archived, nil}])
      Burl::ReadOnly.inside_archive?(notes.session, second).should be_true
    end
  end

  # Frame w2-deleted.
  it "does not move a note deleted meanwhile, and says it was deleted" do
    wqn_file do |path, notes, queue, by|
      second = by["Second root note"].id
      wqn_move_held(path, notes, second, by["Welcome"].id)
      wqn_elsewhere(path) { |other| Burl::Deleted.trash!(other, second) }
      landed = queue.land!(notes)
      wqn_why(landed).should eq([{"Second root note", WqnWhy::Deleted, nil}])
      Burl::Deleted.deleted?(notes, second).should be_true
      wqn_parent(notes, second).should_not eq(by["Welcome"].id)
    end
  end

  it "does not move a note deleted for good meanwhile, and names it by the title it had" do
    wqn_file do |path, notes, queue, by|
      second = by["Second root note"].id
      wqn_move_held(path, notes, second, by["Welcome"].id)
      wqn_elsewhere(path) do |other|
        Burl::Deleted.trash!(other, second)
        Burl::Deleted.purge!(other, second)
      end
      landed = queue.land!(notes)
      landed.emptied.should be_true
      wqn_why(landed).should eq([{"Second root note", WqnWhy::Gone, nil}])
    end
  end

  # Frame w4-parent-archived: today's empty set-aside goes.
  it "does not move a note under a parent archived meanwhile, sets nothing aside, and names the parent" do
    wqn_file do |path, notes, queue, by|
      second = by["Second root note"].id
      wqn_move_held(path, notes, second, by["Welcome"].id)
      wqn_elsewhere(path) { |other| Burl::Archive.archive!(other, by["Welcome"].id) }
      landed = queue.land!(notes)
      landed.emptied.should be_true
      landed.set_aside.should be_empty
      wqn_why(landed).should eq([{"Second root note", WqnWhy::ParentArchived, "Welcome"}])
      wqn_parent(notes, second).should be_nil
    end
  end

  # Item 2, frame w3b-parent-deleted-not-moved: not to the top of the
  # tree, as before, but where the notebook has it.
  it "does not move a note under a parent deleted meanwhile: it stays where it was, and the parent is named" do
    wqn_file do |path, notes, queue, by|
      nested = by["A nested note"].id
      wqn_move_held(path, notes, nested, by["Second root note"].id)
      wqn_elsewhere(path) { |other| Burl::Deleted.trash!(other, by["Second root note"].id) }
      landed = queue.land!(notes)
      landed.emptied.should be_true
      wqn_why(landed).should eq([{"A nested note", WqnWhy::ParentDeleted, "Second root note"}])
      wqn_parent(notes, nested).should eq(by["Examples"].id)
    end
  end

  # Item 2: "A parent deleted for good reads '...: Second root note is gone'".
  it "does not move a note under a parent deleted for good meanwhile, and names the parent by the title it had" do
    wqn_file do |path, notes, queue, by|
      nested = by["A nested note"].id
      wqn_move_held(path, notes, nested, by["Second root note"].id)
      wqn_elsewhere(path) do |other|
        Burl::Deleted.trash!(other, by["Second root note"].id)
        Burl::Deleted.purge!(other, by["Second root note"].id)
      end
      landed = queue.land!(notes)
      wqn_why(landed).should eq([{"A nested note", WqnWhy::ParentGone, "Second root note"}])
      wqn_parent(notes, nested).should eq(by["Examples"].id)
    end
  end

  # Item 1: several in one landing make one counted line, so each is listed.
  it "lists every note whose move did not land, once each, and none whose later move did" do
    wqn_file do |path, notes, queue, by|
      second = by["Second root note"].id
      nested = by["A nested note"].id
      examples = by["Examples"].id
      wqn_move_held(path, notes, second, by["Welcome"].id)
      wqn_move_held(path, notes, nested, by["Welcome"].id)
      # Moved twice: the first, under a note archived meanwhile, fails, and
      # the second lands.
      wqn_move_held(path, notes, examples, second)
      wqn_move_held(path, notes, examples, nil)
      wqn_elsewhere(path) do |other|
        Burl::Archive.archive!(other, second)
        Burl::Deleted.trash!(other, nested)
      end
      landed = queue.land!(notes)
      landed.emptied.should be_true
      wqn_why(landed).should eq([{"Second root note", WqnWhy::Archived, nil}, {"A nested note", WqnWhy::Deleted, nil}])
      wqn_parent(notes, examples).should be_nil
    end
  end

  # Coordinator, 2026-12-20: a person may move an archived note out of the
  # Archive, and such a move waiting for the lock is not "archived
  # meanwhile". Before REVIEW 2768 it was dropped without a word.
  it "moves an archived note out of the Archive when the move was made with it there" do
    wqn_file do |path, notes, queue, by|
      second = by["Second root note"].id
      Burl::Archive.archive!(notes, second)
      wqn_move_held(path, notes, second, nil)
      landed = queue.land!(notes)
      landed.emptied.should be_true
      landed.not_moved.should be_empty
      landed.set_aside.should be_empty
      wqn_parent(notes, second).should be_nil
    end
  end

  # Coordinator, 2026-12-20: a move under a note the other program has
  # since put under the moved one would be a cycle, which raised out of
  # the landing. It is not made, and the line says why.
  it "does not move a note under one since put under it, and names that note" do
    wqn_file do |path, notes, queue, by|
      examples = by["Examples"].id
      welcome = by["Welcome"].id
      wqn_move_held(path, notes, examples, welcome)
      wqn_elsewhere(path) { |other| other.move(welcome, examples, other.next_sort_key(examples)) }
      landed = queue.land!(notes)
      landed.emptied.should be_true
      wqn_why(landed).should eq([{"Examples", WqnWhy::ParentUnder, "Welcome"}])
      wqn_parent(notes, examples).should be_nil
      wqn_parent(notes, welcome).should eq(examples)
    end
  end

  it "moves a note whose move the notebook can take, and lists nothing" do
    wqn_file do |path, notes, queue, by|
      second = by["Second root note"].id
      wqn_move_held(path, notes, second, by["Welcome"].id)
      landed = queue.land!(notes)
      landed.not_moved.should be_empty
      wqn_parent(notes, second).should eq(by["Welcome"].id)
    end
  end
end
