require "./spec_helper"

# Undo and redo never wait (plan 2623 slice 6). The queue's half: a
# cancel appended while the window runs takes its entry out of what the
# window shows at once, not only at the next attach; `#cancel!` and
# `#append_again!` are undo's and redo's of a waiting gesture; `#group`
# stamps one gesture's entries so they land in one window; and
# `WriteTransaction.starting_at_once` refuses a write path's first window
# at once and lets the rest finish.

# A file with note Alpha, and the queue attached to it, as
# `write_queue_waiting_spec.cr`'s `wqw_file`.
private def wqu_file(&)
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
private def wqu_queued(path : String, & : -> _) : Burl::Queued
  holding_the_write_lock(path) do
    Burl::WriteTransaction.with_busy_timeout(0) do
      expect_raises(Burl::Queued) { yield }
    end
  end
end

private def wqu_title(notes : Burl::Notes, id : Int64) : String
  notes.session.query_one("SELECT title FROM notes WHERE id = ?", id, as: String)
end

private def wqu_lines(path : String) : Array(Burl::WriteQueue::Line)
  Burl::WriteQueue.read(Burl::WriteQueue.path_for(path)).lines
end

# A window's `Notes` that counts the write windows a landing lands
# anything in, and refuses them from the `refuse_from`th on, as another
# process taking the lock between two of a landing's windows does.
class WquCountingNotes < Burl::Notes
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
          session.exec "SELECT * FROM wqu_counting_no_such_table"
        rescue ex : SQLite3::Exception
          raise Burl::WriteRefused.new(ex)
        end
      end
    end
    super
  end
end

describe "Burl::WriteQueue's undo of a waiting change (plan 2623 slice 6)" do
  it "shows a cancelled waiting rename's old title at once, and counts it no longer" do
    wqu_file do |path, _db, notes, note, queue|
      queued = wqu_queued(path) { notes.rename(note.id, "Groceries") }
      notes.find(note.id).not_nil!.title.should eq("Groceries")
      queue.changes_waiting.should eq(1)
      queue.cancel!([queued.seq])
      queue.renamed_title(note.stable_id).should be_nil
      notes.find(note.id).not_nil!.title.should eq("Alpha")
      notes.children(nil).map(&.title).should eq(["Alpha"])
      queue.changes_waiting.should eq(0)
      queue.changing?.should be_false
    end
  end

  it "shows an earlier waiting rename again when the later one is cancelled" do
    wqu_file do |path, _db, notes, note, queue|
      wqu_queued(path) { notes.rename(note.id, "Groceries") }
      later = wqu_queued(path) { notes.rename(note.id, "Shopping") }
      queue.cancel!([later.seq])
      notes.find(note.id).not_nil!.title.should eq("Groceries")
      queue.changes_waiting.should eq(1)
    end
  end

  it "puts a note back where the notebook has it when its waiting move or delete is cancelled" do
    wqu_file do |path, _db, notes, note, queue|
      other = notes.create(nil, "Beta").id
      moved = wqu_queued(path) { notes.move(other, note.id, notes.next_sort_key(note.id)) }
      notes.children(note.id).map(&.id).should eq([other])
      queue.cancel!([moved.seq])
      queue.placement(notes.find(other).not_nil!.stable_id).should be_nil
      notes.children(note.id).should be_empty
      notes.children(nil).map(&.title).should eq(["Alpha", "Beta"])
      trashed = wqu_queued(path) { Burl::Deleted.trash!(notes, other) }
      notes.find(other).not_nil!.deleted?.should be_true
      queue.cancel!([trashed.seq])
      found = notes.find(other).not_nil!
      {found.parent_id, found.deleted?}.should eq({nil, false})
      queue.changing?.should be_false
    end
  end

  it "takes a waiting note out of every read when its entries are cancelled, and its id stays its own when they come back" do
    wqu_file do |path, _db, notes, _note, queue|
      made = wqu_queued(path) { notes.create(nil, "Plumber") }
      id = queue.provisional_id(made.note).not_nil!
      wqu_queued(path) { notes.set_body(id, "Call about the leak") }
      kept = queue.entries_of(made.note)
      kept.map(&.kind).should eq(["create", "save"])
      queue.cancel!(kept.map(&.seq))
      queue.waiting_note(made.note).should be_nil
      notes.find(id).should be_nil
      notes.all.map(&.title).should eq(["Alpha"])
      queue.changes_waiting.should eq(0)
      queue.append_again!(kept)
      queue.provisional_id(made.note).should eq(id)
      notes.find(id).not_nil!.title.should eq("Plumber")
      queue.waiting_note(made.note).not_nil!.lines.should eq(["Call about the leak"])
    end
  end

  it "lands nothing for a cancelled waiting rename, and the queue file goes" do
    wqu_file do |path, _db, notes, note, queue|
      queued = wqu_queued(path) { notes.rename(note.id, "Groceries") }
      queue.cancel!([queued.seq])
      queue.land!(notes).emptied.should be_true
      wqu_title(notes, note.id).should eq("Alpha")
      notes.session.query_one("SELECT count(*) FROM note_log WHERE kind = 'rename'", as: Int64).should eq(0)
      File.exists?(Burl::WriteQueue.path_for(path)).should be_false
    end
  end

  it "lands a cancelled rename appended again, under a new seq" do
    wqu_file do |path, _db, notes, note, queue|
      queued = wqu_queued(path) { notes.rename(note.id, "Groceries") }
      kept = queue.entries_of(note.stable_id)
      queue.cancel!([queued.seq])
      again = queue.append_again!(kept)
      again.size.should eq(1)
      again.first.should be > queued.seq
      notes.find(note.id).not_nil!.title.should eq("Groceries")
      queue.land!(notes).emptied.should be_true
      wqu_title(notes, note.id).should eq("Groceries")
    end
  end

  it "gives the entries appended in one group the same group, and lands them in one window" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        notes = WquCountingNotes.new(db.db)
        notes.show_waiting!
        alpha = notes.create(nil, "Alpha").id
        beta = notes.create(nil, "Beta").id
        queue = Burl::WriteQueue.attach(db.db, path)
        holding_the_write_lock(path) do
          Burl::WriteTransaction.with_busy_timeout(0) do
            queue.group do
              expect_raises(Burl::Queued) { notes.rename(alpha, "Groceries") }
              expect_raises(Burl::Queued) { notes.rename(beta, "Shopping") }
            end
            expect_raises(Burl::Queued) { notes.rename(alpha, "Errands") }
          end
        end
        lines = wqu_lines(path)
        group = lines[0].group.not_nil!
        lines[1].group.should eq(group)
        lines[2].group.should be_nil
        queue.changes_waiting.should eq(2)
        queue.land!(notes).emptied.should be_true
        notes.windows.should eq(2)
        {wqu_title(notes, alpha), wqu_title(notes, beta)}.should eq({"Errands", "Shopping"})
      ensure
        Burl::WriteQueue.detach(db.db)
        db.close
        File.delete?(Burl::WriteQueue.path_for(path))
      end
    end
  end

  it "lands none of a group a refusal stops, and all of it on the next try" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        notes = WquCountingNotes.new(db.db)
        notes.show_waiting!
        alpha = notes.create(nil, "Alpha").id
        beta = notes.create(nil, "Beta").id
        queue = Burl::WriteQueue.attach(db.db, path)
        holding_the_write_lock(path) do
          Burl::WriteTransaction.with_busy_timeout(0) do
            queue.group do
              expect_raises(Burl::Queued) { notes.rename(alpha, "Groceries") }
              expect_raises(Burl::Queued) { notes.rename(beta, "Shopping") }
            end
          end
        end
        notes.refuse_from = 1
        expect_raises(Burl::WriteRefused) { queue.land!(notes) }
        {wqu_title(notes, alpha), wqu_title(notes, beta)}.should eq({"Alpha", "Beta"})
        notes.refuse_from = nil
        queue.land!(notes).emptied.should be_true
        {wqu_title(notes, alpha), wqu_title(notes, beta)}.should eq({"Groceries", "Shopping"})
      ensure
        Burl::WriteQueue.detach(db.db)
        db.close
        File.delete?(Burl::WriteQueue.path_for(path))
      end
    end
  end
end

describe "Burl::WriteTransaction.starting_at_once (plan 2623 slice 6)" do
  it "refuses the first window at once on a held lock, so nothing of the path is written" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        notes = Burl::Notes.new(db.db)
        id = notes.create(nil, "Alpha").id
        Burl::WriteTransaction.forget_last_scoped_begin!
        holding_the_write_lock(path) do
          expect_raises(Burl::WriteRefused) do
            Burl::WriteTransaction.starting_at_once { notes.rename(id, "Groceries") }
          end
        end
        Burl::WriteTransaction.last_scoped_begin.should eq({Fiber.current, 0})
        wqu_title(notes, id).should eq("Alpha")
      ensure
        db.close
      end
    end
  end

  it "lets the windows after the first wait as usual, so a path that started finishes" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        notes = Burl::Notes.new(db.db)
        id = notes.create(nil, "Alpha").id
        seen = [] of {Fiber, Int32}?
        title = ->(text : String) do
          Burl::WriteTransaction.open(db.db) { |conn| conn.exec "UPDATE notes SET title = ? WHERE id = ?", text, id }
          seen << Burl::WriteTransaction.last_scoped_begin
        end
        Burl::WriteTransaction.with_busy_timeout(0) do
          Burl::WriteTransaction.starting_at_once do
            title.call("Groceries")
            title.call("Shopping")
          end
          # The scope's own ends with it: the frame's refuse-at-once is back.
          title.call("Errands")
        end
        seen.should eq([{Fiber.current, 0}, {Fiber.current, Burl::Database::BUSY_TIMEOUT_MS}, {Fiber.current, 0}])
        wqu_title(notes, id).should eq("Errands")
      ensure
        db.close
      end
    end
  end
end
