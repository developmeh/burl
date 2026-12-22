require "./spec_helper"

# An action waits behind the edits before it (plan 2623 slice 5a, ADR-0074
# section 4): an export clicked while changes wait is an `action` entry. A
# landing stops before it and hands it back, the window runs it as its
# click would, and its mark is committed when it starts, so it runs at
# most once. The next open's landing does not run actions a close left: it
# names them, for "not run after closing:" (section 5, REVIEW 2685).

# A file with note Alpha, and the queue attached to it.
private def wqa_file(&)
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

private def wqa_queued(path : String, & : -> _) : Burl::Queued
  holding_the_write_lock(path) do
    Burl::WriteTransaction.with_busy_timeout(0) do
      expect_raises(Burl::Queued) { yield }
    end
  end
end

private def wqa_action(queue : Burl::WriteQueue, verb : String) : Int64
  queue.append!("action", "", nil, {action: verb, path: "/tmp/#{verb}"}.to_json)
end

private def wqa_title(notes : Burl::Notes, id : Int64) : String
  notes.session.query_one("SELECT title FROM notes WHERE id = ?", id, as: String)
end

describe "Burl::WriteQueue's actions (plan 2623 slice 5a)" do
  it "stops a landing before an action and hands it back, with the edits before it landed and none after" do
    wqa_file do |path, _db, notes, note, queue|
      wqa_queued(path) { notes.rename(note.id, "Groceries") }
      seq = wqa_action(queue, "export-markdown")
      wqa_queued(path) { notes.rename(note.id, "Shopping") }
      landed = queue.land!(notes)
      landed.emptied.should be_false
      landed.action.not_nil!.seq.should eq(seq)
      wqa_title(notes, note.id).should eq("Groceries")
      queue.waiting?.should be_true
      # Not started, so it is handed back again.
      queue.land!(notes).action.not_nil!.seq.should eq(seq)
    end
  end

  it "runs an action at most once: its start commits the mark through it, and the landing goes on after it" do
    wqa_file do |path, _db, notes, note, queue|
      seq = wqa_action(queue, "export-markdown")
      wqa_queued(path) { notes.rename(note.id, "Shopping") }
      action = queue.land!(notes).action.not_nil!
      queue.start_action!(notes, action)
      queue.mark.should eq(seq)
      landed = queue.land!(notes)
      landed.action.should be_nil
      landed.emptied.should be_true
      wqa_title(notes, note.id).should eq("Shopping")
    end
  end

  it "skips the actions a close left at the next open's landing, names them in order, and lands the edits" do
    wqa_file do |path, _db, notes, note, queue|
      first = wqa_action(queue, "export-markdown")
      wqa_queued(path) { notes.rename(note.id, "Groceries") }
      second = wqa_action(queue, "export-html")
      landed = queue.land!(notes, skip_through: second)
      landed.emptied.should be_true
      landed.action.should be_nil
      landed.skipped_actions.map(&.seq).should eq([first, second])
      wqa_title(notes, note.id).should eq("Groceries")
    end
  end

  # Predicted: one clicked since the open stops the landing as any does,
  # and the one before it is still named.
  it "skips only the actions up to the one the close left last" do
    wqa_file do |path, _db, notes, note, queue|
      left = wqa_action(queue, "export-markdown")
      wqa_queued(path) { notes.rename(note.id, "Groceries") }
      clicked = wqa_action(queue, "export-html")
      landed = queue.land!(notes, skip_through: left)
      landed.skipped_actions.map(&.seq).should eq([left])
      landed.action.not_nil!.seq.should eq(clicked)
      wqa_title(notes, note.id).should eq("Groceries")
    end
  end

  # Predicted: the refused try leaves it to the next, which names it once.
  it "names a skipped action once when the lock refused the first try" do
    wqa_file do |path, _db, notes, _note, queue|
      left = wqa_action(queue, "export-markdown")
      holding_the_write_lock(path) do
        Burl::WriteTransaction.with_busy_timeout(0) do
          expect_raises(Burl::WriteRefused) { queue.land!(notes, skip_through: left) }
        end
      end
      queue.land!(notes, skip_through: left).skipped_actions.map(&.seq).should eq([left])
    end
  end

  it "does not count an action among the edits waiting" do
    wqa_file do |path, _db, notes, note, queue|
      wqa_queued(path) { notes.rename(note.id, "Groceries") }
      wqa_action(queue, "export-markdown")
      {queue.changes_waiting, queue.edits_waiting}.should eq({2, 1})
    end
  end

  it "counts an action as one change waiting" do
    wqa_file do |path, _db, notes, note, queue|
      wqa_queued(path) { notes.rename(note.id, "Groceries") }
      wqa_action(queue, "export-markdown")
      queue.changes_waiting.should eq(2)
    end
  end
end

describe "Burl::WriteQueue#acting (plan 2623 slice 5b)" do
  # Predicted: the action's write lands while a later rename waits, which
  # refuses any other write, and its reads leave that rename out.
  it "lets a started action write ahead of the entries after it, and read without them" do
    wqa_file do |path, _db, notes, note, queue|
      seq = wqa_action(queue, "recipe-run")
      wqa_queued(path) { notes.rename(note.id, "Shopping") }
      queue.start_action!(notes, queue.land!(notes).action.not_nil!)
      seq.should eq(queue.mark)
      notes.find(note.id).not_nil!.title.should eq("Shopping")
      queue.acting do
        notes.find(note.id).not_nil!.title.should eq("Alpha")
        notes.create(nil, "Made")
        queue.acting(on: false) { notes.find(note.id).not_nil!.title.should eq("Shopping") }
      end
      notes.session.query_one("SELECT COUNT(*) FROM notes WHERE title = 'Made'", as: Int64).should eq(1)
      queue.waiting_entries.should eq(1)
      queue.land!(notes)
      wqa_title(notes, note.id).should eq("Shopping")
    end
  end

  # Predicted: refused, and no entry of its own.
  it "refuses an action's write under a held lock rather than keep it" do
    wqa_file do |path, _db, notes, _note, queue|
      holding_the_write_lock(path) do
        Burl::WriteTransaction.with_busy_timeout(0) do
          queue.acting { expect_raises(Burl::WriteRefused) { notes.create(nil, "Made") } }
        end
      end
      queue.waiting?.should be_false
    end
  end

  it "is the fiber's that started the action" do
    wqa_file do |_path, _db, _notes, _note, queue|
      seen = Channel(Bool).new(1)
      queue.acting do
        spawn { seen.send(queue.acting?) }
        seen.receive.should be_false
        queue.acting?.should be_true
      end
      queue.acting?.should be_false
    end
  end
end
