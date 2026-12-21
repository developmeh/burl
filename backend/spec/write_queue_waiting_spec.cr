require "./spec_helper"

# A note made while another process holds the write lock shows at once
# (plan 2623 slice 2b): the queue keeps it, as its waiting entries leave
# it, and `Notes` lists it beside the notebook's own under an id below
# `WriteQueue::PROVISIONAL_BELOW`, until it lands.

# A file with note Alpha, and the queue attached to it, as
# `write_queue_spec.cr`'s `wq_file`.
private def wqw_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      notes.show_waiting!
      note = notes.create(nil, "Alpha", body: "one")
      queue = Burl::WriteQueue.attach(db.db, path)
      yield path, db, notes, note, queue
    ensure
      Burl::WriteQueue.detach(db.db)
      db.close
      File.delete?(Burl::WriteQueue.path_for(path))
    end
  end
end

# Runs the block with another process holding the lock, writes refused
# at once, and answers the `Queued` it raised.
private def wqw_queued(path : String, & : -> _) : Burl::Queued
  holding_the_write_lock(path) do
    Burl::WriteTransaction.with_busy_timeout(0) do
      expect_raises(Burl::Queued) { yield }
    end
  end
end

# The waiting note a `Queued` from a create names, by its waiting id.
private def wqw_made(queue : Burl::WriteQueue, queued : Burl::Queued) : Int64
  queue.provisional_id(queued.note).not_nil!
end

private def wqw_lines(path : String) : Array(Burl::WriteQueue::Line)
  Burl::WriteQueue.read(Burl::WriteQueue.path_for(path)).lines
end

private def wqw_body(notes : Burl::Notes, stable_id : String) : String
  notes.session.query_one("SELECT body FROM notes WHERE stable_id = ?", stable_id, as: String)
end

# A note's title as the notebook has it, not as the window shows it.
private def wqw_title(notes : Burl::Notes, id : Int64) : String
  notes.session.query_one("SELECT title FROM notes WHERE id = ?", id, as: String)
end

# A window's `Notes` whose landing the lock refuses from its `refuse_from`th
# window that lands anything, as another process taking the lock between
# two of a landing's write windows does. Counts those windows.
class WqwRefusingNotes < Burl::Notes
  getter windows = 0
  property refuse_from : Int32? = nil

  def land_queued!(entries : Array(Burl::WriteLog::Entry), key : String, through : Int64,
                   titles : Hash(String, String)? = nil,
                   unapplied : Array(Burl::WriteLog::Entry)? = nil,
                   made : Set(String)? = nil,
                   not_moved : Hash(String, Burl::WriteQueue::NotMoved)? = nil) : Int32
    unless entries.empty?
      @windows += 1
      if (from = @refuse_from) && @windows >= from
        begin
          session.exec "SELECT * FROM wqw_refusing_no_such_table"
        rescue ex : SQLite3::Exception
          raise Burl::WriteRefused.new(ex)
        end
      end
    end
    super
  end
end

describe "Burl::WriteQueue's waiting notes" do
  it "shows a note made under the lock at once, under a waiting id, by id, place, stable id and title" do
    wqw_file do |path, _db, notes, _note, queue|
      queued = wqw_queued(path) { notes.create(nil, "Plumber") }
      id = wqw_made(queue, queued)
      Burl::WriteQueue.provisional?(id).should be_true
      made = notes.find(id).not_nil!
      {made.title, made.parent_id, made.stable_id, made.deleted?}.should eq({"Plumber", nil, queued.note, false})
      notes.all.map(&.title).should eq(["Alpha", "Plumber"])
      notes.children(nil).map(&.id).last.should eq(id)
      notes.resolve_stable_id(queued.note).should eq(id)
      notes.resolve_title("plumber").should eq(id)
      notes.ancestors(id).map(&.id).should eq([id])
      # Not in the notebook until it lands.
      notes.session.query_one?("SELECT id FROM notes WHERE stable_id = ?", queued.note, as: Int64).should be_nil
    end
  end

  # -1 is `BurlRecipe`'s "no note" (`burl-recipe/src/burl-recipe/vocabulary.cr`),
  # and -1001 to -1003 are the recipe language's own verbs (plan RL8 4b1,
  # to be named in `BurlRecipe::Stdlib`; this spec takes the literals
  # until that range lands, and should name it then).
  it "never gives a waiting note -1 or an id in the recipe verbs' band" do
    wqw_file do |path, _db, notes, _note, queue|
      ids = (1..3).map { |i| wqw_made(queue, wqw_queued(path) { notes.create(nil, "Note #{i}") }) }
      ids.uniq.size.should eq(3)
      ids.includes?(Burl::WriteQueue::WAITING_SECTION_ID).should be_false
      Burl::WriteQueue.provisional?(Burl::WriteQueue::WAITING_SECTION_ID).should be_true
      ids.each do |id|
        (id < Burl::WriteQueue::PROVISIONAL_BELOW).should be_true
        id.should_not eq(-1_i64)
        (-1003_i64..-1001_i64).includes?(id).should be_false
      end
      Burl::WriteQueue.provisional?(-1_i64).should be_false
      (-1003_i64..-1001_i64).none? { |id| Burl::WriteQueue.provisional?(id) }.should be_true
      Burl::WriteQueue.provisional?(1_i64).should be_false
      (Burl::WriteQueue::PROVISIONAL_BELOW < -1003_i64).should be_true
    end
  end

  it "gives a waiting note a child, which lands under it" do
    wqw_file do |path, _db, notes, _note, queue|
      parent_queued = wqw_queued(path) { notes.create(nil, "Plumber") }
      parent = wqw_made(queue, parent_queued)
      child_queued = wqw_queued(path) { notes.create(parent, "Call at 9") }
      child = wqw_made(queue, child_queued)
      notes.find(child).not_nil!.parent_id.should eq(parent)
      notes.children(parent).map(&.id).should eq([child])
      notes.subtree(parent, 5).map(&.id).should eq([child])
      notes.ancestors(child).map(&.id).should eq([parent, child])
      Burl::WriteLog::Created.from_json(wqw_lines(path).last.change).parent.should eq(parent_queued.note)
      queue.land!(notes)
      landed_parent = notes.resolve_stable_id(parent_queued.note).not_nil!
      notes.find(notes.resolve_stable_id(child_queued.note).not_nil!).not_nil!.parent_id.should eq(landed_parent)
    end
  end

  it "follows a waiting rename, move and delete of a waiting note at once" do
    wqw_file do |path, _db, notes, note, queue|
      section = notes.deleted_section!
      id = wqw_made(queue, wqw_queued(path) { notes.create(nil, "Plumber") })
      wqw_queued(path) { notes.rename(id, "Call the plumber") }
      notes.find(id).not_nil!.title.should eq("Call the plumber")
      wqw_queued(path) { notes.move(id, note.id, notes.next_sort_key(note.id)) }
      notes.find(id).not_nil!.parent_id.should eq(note.id)
      notes.children(note.id).map(&.id).should eq([id])
      wqw_queued(path) { Burl::Deleted.trash!(notes, id) }
      gone = notes.find(id).not_nil!
      {gone.parent_id, gone.deleted?}.should eq({section.id, true})
      notes.children(note.id).should be_empty
    end
  end

  it "shows a Deleted section for a waiting delete in a notebook that has none yet, until the delete lands" do
    wqw_file do |path, _db, notes, _note, queue|
      id = wqw_made(queue, wqw_queued(path) { notes.create(nil, "Plumber") })
      wqw_queued(path) { Burl::Deleted.trash!(notes, id) }
      section = notes.find(id).not_nil!.parent_id.not_nil!
      section.should eq(Burl::WriteQueue::WAITING_SECTION_ID)
      shown = notes.find(section).not_nil!
      {shown.title, shown.stable_id, shown.deleted?, shown.parent_id}.should eq({"Deleted", Burl::Deleted::SECTION_STABLE_ID, true, nil})
      notes.children(section).map(&.id).should eq([id])
      notes.children(nil).map(&.title).should eq(["Alpha", "Deleted"])
      queue.land!(notes).emptied.should be_true
      landed = notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!
      Burl::WriteQueue.provisional?(landed).should be_false
      notes.children(landed).map(&.title).should eq(["Plumber"])
    end
  end

  it "keeps only a waiting note's newest text, and lands it whole" do
    wqw_file do |path, _db, notes, _note, queue|
      queued = wqw_queued(path) { notes.create(nil, "Plumber", body: "at 9\nbring the key") }
      id = wqw_made(queue, queued)
      none = [] of Burl::Blocks::Block
      typed = [{nil.as(String?), "at 10"}, {nil.as(String?), "bring the key"}]
      wqw_queued(path) { notes.merge_body_lines(id, typed, none, Burl::Blocks::Side::Mine) }
      wqw_queued(path) { notes.merge_body_lines(id, typed[0, 1], none, Burl::Blocks::Side::Mine) }
      notes.find(id).not_nil!.body.should eq("at 10")
      lines = wqw_lines(path)
      lines.map(&.kind).should eq(%w[create save save cancel])
      lines[1].base.should eq(Burl::WriteLog::UNKNOWN_BASE)
      lines[3].cancel.should eq(lines[1].seq)
      queue.land!(notes).emptied.should be_true
      wqw_body(notes, queued.note).should eq("at 10")
      notes.session.query_all("SELECT theirs_text FROM write_conflicts", as: String).should be_empty
    end
  end

  # s28's full render (queue-held-new-note-landed, 1257 px): on a loaded
  # machine the frame's budget ran out between Plumber's create and its
  # text, so the note arrived empty and the window showed it so. Predicted:
  # past the deadline, landing goes on through the waiting note's last
  # entry and pauses only before the next note's.
  it "does not pause between a waiting note's create and its text, and pauses after them" do
    wqw_file do |path, _db, notes, note, queue|
      queued = wqw_queued(path) { notes.create(nil, "Plumber") }
      id = wqw_made(queue, queued)
      typed = [{nil.as(String?), "Call about the leak"}]
      none = [] of Burl::Blocks::Block
      wqw_queued(path) { notes.merge_body_lines(id, typed, none, Burl::Blocks::Side::Mine) }
      wqw_queued(path) { notes.rename(note.id, "Beta") }
      first = queue.land!(notes, deadline: Time.instant)
      {first.landed, first.emptied}.should eq({2, false})
      wqw_body(notes, queued.note).should eq("Call about the leak")
      queue.take_settled!.arrived.should eq({id => queued.note})
      queue.land!(notes).emptied.should be_true
      notes.find(note.id).not_nil!.title.should eq("Beta")
    end
  end

  # Plan 2623 slice 4's named item: a waiting note's create and its text
  # landed in two write windows, so another process taking the lock
  # between them left the note in the notebook with no text, which an edit
  # typed meanwhile merged against. Predicted: the create, Gamma's rename
  # typed between, and the text land in one window; the lock refuses the
  # next, Alpha's rename, which waits.
  it "lands a waiting note's create through its text in one write window, so a refusal after it leaves the note whole" do
    wqw_file do |path, db, notes, note, queue|
      gamma = notes.create(nil, "Gamma").id
      queued = wqw_queued(path) { notes.create(nil, "Plumber") }
      id = wqw_made(queue, queued)
      wqw_queued(path) { notes.rename(gamma, "Delta") }
      typed = [{nil.as(String?), "Call about the leak"}]
      none = [] of Burl::Blocks::Block
      wqw_queued(path) { notes.merge_body_lines(id, typed, none, Burl::Blocks::Side::Mine) }
      wqw_queued(path) { notes.rename(note.id, "Beta") }
      refusing = WqwRefusingNotes.new(db.db)
      refusing.refuse_from = 2
      expect_raises(Burl::WriteRefused) { queue.land!(refusing) }
      refusing.windows.should eq(2)
      wqw_body(notes, queued.note).should eq("Call about the leak")
      wqw_title(notes, gamma).should eq("Delta")
      wqw_title(notes, note.id).should eq("Alpha")
      queue.land!(notes).emptied.should be_true
      wqw_title(notes, note.id).should eq("Beta")
    end
  end

  # The same window, refused by the notebook rather than the lock: it
  # lands batch by batch instead, so what is set aside is the waiting
  # note's own entries, and Gamma's rename typed between them lands.
  it "sets aside only a refused waiting note's own entries from its window, and lands the rest" do
    wqw_file do |path, _db, notes, note, queue|
      gamma = notes.create(nil, "Gamma").id
      queued = wqw_queued(path) { notes.create(note.id, "Plumber") }
      wqw_queued(path) { notes.rename(gamma, "Delta") }
      wqw_queued(path) { notes.rename(wqw_made(queue, queued), "Call the plumber") }
      other = Burl::Database.open(path)
      begin
        Burl::Archive.archive!(Burl::Notes.new(other.db), note.id)
      ensure
        other.close
      end
      result = queue.land!(notes, ->(_lines : Array(Burl::WriteQueue::Line)) { true })
      result.emptied.should be_true
      result.set_aside.map(&.kind).should eq(["create", "rename"])
      result.set_aside.map(&.note).uniq.should eq([queued.note])
      wqw_title(notes, gamma).should eq("Delta")
    end
  end

  it "names a waiting note that landed by its stable id, once, and lists it no longer" do
    wqw_file do |path, _db, notes, _note, queue|
      queued = wqw_queued(path) { notes.create(nil, "Plumber") }
      id = wqw_made(queue, queued)
      queue.take_settled!.arrived.should be_empty
      queue.land!(notes).emptied.should be_true
      settled = queue.take_settled!
      settled.arrived.should eq({id => queued.note})
      settled.dropped.should be_empty
      queue.take_settled!.arrived.should be_empty
      notes.find(id).should be_nil
      landed = notes.resolve_stable_id(queued.note).not_nil!
      Burl::WriteQueue.provisional?(landed).should be_false
      notes.all.map(&.title).should eq(["Alpha", "Plumber"])
    end
  end

  it "drops a waiting note whose create is set aside" do
    wqw_file do |path, _db, notes, note, queue|
      queued = wqw_queued(path) { notes.create(note.id, "Plumber") }
      id = wqw_made(queue, queued)
      # Another program archives the parent meanwhile, and the create is
      # refused when it lands.
      other = Burl::Database.open(path)
      begin
        Burl::Archive.archive!(Burl::Notes.new(other.db), note.id)
      ensure
        other.close
      end
      result = queue.land!(notes, ->(_lines : Array(Burl::WriteQueue::Line)) { true })
      result.set_aside.map(&.kind).should eq(["create"])
      queue.take_settled!.dropped.should eq([id])
      notes.find(id).should be_nil
    end
  end

  it "shows the waiting notes again after a reopen, read from the queue file" do
    wqw_file do |path, db, notes, _note, queue|
      queued = wqw_queued(path) { notes.create(nil, "Plumber") }
      wqw_queued(path) { notes.rename(wqw_made(queue, queued), "Call the plumber") }
      Burl::WriteQueue.detach(db.db)
      reopened = Burl::WriteQueue.attach(db.db, path)
      id = reopened.provisional_id(queued.note).not_nil!
      notes.find(id).not_nil!.title.should eq("Call the plumber")
      reopened.land!(notes).emptied.should be_true
      notes.find(notes.resolve_stable_id(queued.note).not_nil!).not_nil!.title.should eq("Call the plumber")
    end
  end

  it "shows a waiting rename of a note of the notebook's in every read, until it lands" do
    wqw_file do |path, _db, notes, note, queue|
      wqw_queued(path) { notes.rename(note.id, "Groceries") }
      notes.find(note.id).not_nil!.title.should eq("Groceries")
      notes.children(nil).map(&.title).should eq(["Groceries"])
      notes.ancestors(note.id).map(&.title).should eq(["Groceries"])
      queue.land!(notes).emptied.should be_true
      queue.changing?.should be_false
      notes.find(note.id).not_nil!.title.should eq("Groceries")
    end
  end

  # What keeps a waiting id out of everything that keeps or sends what it
  # reads: an export, the phone's views, a recipe and a sync each read
  # through a handle of their own.
  it "lists no waiting note or rename on any other handle of the same file" do
    wqw_file do |path, db, notes, note, queue|
      queued = wqw_queued(path) { notes.create(nil, "Plumber") }
      wqw_queued(path) { notes.rename(note.id, "Groceries") }
      other = Burl::Notes.new(db.db)
      other.all.map(&.title).should eq(["Alpha"])
      other.children(nil).map(&.title).should eq(["Alpha"])
      other.resolve_stable_id(queued.note).should be_nil
      other.resolve_title("Plumber").should be_nil
      other.find(wqw_made(queue, queued)).should be_nil
    end
  end

  it "shows a waiting move and delete of a note of the notebook's at once, until they land" do
    wqw_file do |path, _db, notes, note, queue|
      other = notes.create(nil, "Beta").id
      wqw_queued(path) { notes.move(other, note.id, notes.next_sort_key(note.id)) }
      notes.find(other).not_nil!.parent_id.should eq(note.id)
      notes.children(nil).map(&.title).should eq(["Alpha"])
      notes.children(note.id).map(&.title).should eq(["Beta"])
      notes.ancestors(other).map(&.title).should eq(["Alpha", "Beta"])
      wqw_queued(path) { Burl::Deleted.trash!(notes, other) }
      gone = notes.find(other).not_nil!
      {gone.parent_id, gone.deleted?}.should eq({Burl::WriteQueue::WAITING_SECTION_ID, true})
      notes.children(note.id).should be_empty
      notes.children(Burl::WriteQueue::WAITING_SECTION_ID).map(&.id).should eq([other])
      queue.land!(notes).emptied.should be_true
      queue.changing?.should be_false
      section = notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!
      notes.find(other).not_nil!.parent_id.should eq(section)
    end
  end

  # The coordinator, 2026-12-20: a waiting move the notebook does not take
  # leaves no stale row.
  it "drops a waiting move the notebook does not take when it lands, and shows the note where the notebook has it" do
    wqw_file do |path, _db, notes, note, queue|
      other = notes.create(nil, "Beta").id
      wqw_queued(path) { notes.move(other, note.id, notes.next_sort_key(note.id)) }
      notes.children(note.id).map(&.id).should eq([other])
      # Another program archives Beta meanwhile: the move lands as done and
      # changes nothing, the later change winning (WLOG-7 Q1).
      elsewhere = Burl::Database.open(path)
      begin
        Burl::Archive.archive!(Burl::Notes.new(elsewhere.db), other)
      ensure
        elsewhere.close
      end
      queue.land!(notes).emptied.should be_true
      queue.changing?.should be_false
      stored = notes.session.query_one("SELECT parent_id FROM notes WHERE id = ?", other, as: Int64?)
      stored.should_not eq(note.id)
      notes.find(other).not_nil!.parent_id.should eq(stored)
      notes.children(note.id).should be_empty
    end
  end
end
