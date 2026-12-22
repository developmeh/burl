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

describe "an action set aside (plan 2623 slice 5b)" do
  # Predicted: nothing waits on it, so another kind of write is not refused,
  # and the edits after it land with it still in the file.
  it "holds nothing up, and waits again when it is taken up" do
    wqa_file do |path, _db, notes, note, queue|
      wqa_action(queue, "import-copy")
      wqa_action(queue, "export-markdown")
      2.times { queue.set_aside_action!(queue.land!(notes).action.not_nil!) }
      {queue.aside?, queue.waiting?, queue.changes_waiting}.should eq({true, false, 0})
      notes.create(nil, "Made")
      queue.waiting?.should be_false
      wqa_queued(path) { notes.rename(note.id, "Groceries") }
      queue.changes_waiting.should eq(1)
      queue.land!(notes).emptied.should be_true
      wqa_title(notes, note.id).should eq("Groceries")
      queue.aside?.should be_true
      queue.resume_aside!
      {queue.aside?, queue.waiting?, queue.changes_waiting}.should eq({false, true, 2})
      ran = Array.new(2) do
        action = queue.land!(notes).action.not_nil!
        queue.start_action!(notes, action)
        JSON.parse(action.change)["action"].as_s
      end
      ran.should eq(["import-copy", "export-markdown"])
      queue.actions_left.should be_empty
    end
  end

  # Predicted: named once, in the order they were clicked, though the first
  # was set aside after the second was clicked; then the file is gone.
  it "is named by the next open, in the order clicked, and once" do
    wqa_file do |path, db, notes, _note, queue|
      wqa_action(queue, "import-copy")
      wqa_action(queue, "export-markdown")
      queue.set_aside_action!(queue.land!(notes).action.not_nil!)
      Burl::WriteQueue.detach(db.db)
      left = Burl::WriteQueue.attach(db.db, path)
      left.waiting?.should be_true
      landed = left.land!(notes, skip_through: left.last_seq)
      landed.skipped_actions.map { |line| JSON.parse(line.change)["action"].as_s }.should eq(["import-copy", "export-markdown"])
      {left.waiting?, left.aside?}.should eq({false, false})
      File.exists?(Burl::WriteQueue.path_for(path)).should be_false
    end
  end

  # Predicted: named in the order they were clicked, though the first, taken
  # up again, stands behind the second in the file.
  it "is named in the order clicked when it was taken up again before the close" do
    wqa_file do |path, db, notes, _note, queue|
      wqa_action(queue, "import-copy")
      queue.set_aside_action!(queue.land!(notes).action.not_nil!)
      wqa_action(queue, "export-markdown")
      queue.resume_aside!
      {queue.aside?, queue.changes_waiting}.should eq({false, 2})
      Burl::WriteQueue.detach(db.db)
      left = Burl::WriteQueue.attach(db.db, path)
      landed = left.land!(notes, skip_through: left.last_seq)
      landed.skipped_actions.map { |line| JSON.parse(line.change)["action"].as_s }.should eq(["import-copy", "export-markdown"])
      left.waiting?.should be_false
    end
  end

  # Predicted: the only thing left, it still makes the next open's landing.
  it "is named when nothing else was left" do
    wqa_file do |path, db, notes, note, queue|
      wqa_action(queue, "import-copy")
      queue.set_aside_action!(queue.land!(notes).action.not_nil!)
      wqa_queued(path) { notes.rename(note.id, "Groceries") }
      queue.land!(notes)
      Burl::WriteQueue.detach(db.db)
      left = Burl::WriteQueue.attach(db.db, path)
      left.waiting?.should be_true
      left.land!(notes, skip_through: left.last_seq).skipped_actions.size.should eq(1)
      left.waiting?.should be_false
    end
  end
end

# What a burl does with a kind of entry it does not know, as an older one
# does with this one's (burl-coordinator, 2026-12-21).
describe "a queue file with an entry of a kind this burl does not know" do
  # Predicted: the typed text in it stays, byte for byte, through a write
  # here, and each open says a newer burl wrote it. The second open said
  # nothing: the first kept the file's lock.
  it "is left as it is, and says a newer burl wrote it at every open" do
    wqa_file do |path, db, notes, note, _queue|
      wqa_queued(path) { notes.rename(note.id, "Groceries") }
      Burl::WriteQueue.detach(db.db)
      file = Burl::WriteQueue.path_for(path)
      last = File.read_lines(file).last
      File.write(file, last.sub(%("kind":"rename"), %("kind":"later")) + "\n", mode: "a")
      before = File.read(file)
      before.should contain(%("kind":"later"))
      2.times do
        unusable = expect_raises(Burl::WriteQueue::Unusable) { Burl::WriteQueue.attach(db.db, path) }
        unusable.why.should eq(Burl::WriteQueue::Unusable::Why::Newer)
      end
      notes.create(nil, "Made")
      File.read(file).should eq(before)
    end
  end
end
