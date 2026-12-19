require "./spec_helper"

# The window's write queue (ADR-0074, plan 2623 slice 1): a note write
# refused by another process's lock, or made while earlier changes still
# wait, goes to a file beside the notebook, and lands once, in order,
# through the write log's replay writers, with a mark in the notebook
# committed in the same window as each batch.

# A file with note Alpha ("one\ntwo"), and the queue attached to it. The
# queue file is removed afterwards, since the scratch path's cleanup
# knows only the notebook.
private def wq_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Alpha", body: "one\ntwo")
      queue = Burl::WriteQueue.attach(db.db, path)
      yield path, db, notes, note, queue
    ensure
      Burl::WriteQueue.detach(db.db)
      db.close
      File.delete?(Burl::WriteQueue.path_for(path))
    end
  end
end

# The block's writes refuse at once on a held lock, as burl-ui's frame
# makes them, rather than waiting out the connection's busy timeout.
private def wq_now(&)
  Burl::WriteTransaction.with_busy_timeout(0) { yield }
end

private def wq_lines(path : String) : Array(Burl::WriteQueue::Line)
  Burl::WriteQueue.read(Burl::WriteQueue.path_for(path)).lines
end

private def wq_keys(db : Burl::Database) : Array(String)
  db.db.query_all("SELECT key FROM file_settings WHERE key LIKE 'queue_applied.%'", as: String)
end

private def wq_title(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.title
end

describe Burl::WriteQueue do
  it "keeps a rename refused by another process's lock as one entry in the write log's own JSON" do
    wq_file do |path, db, notes, note, queue|
      queued = holding_the_write_lock(path) do
        wq_now { expect_raises(Burl::Queued) { notes.rename(note.id, "Beta") } }
      end
      queued.note.should eq(note.stable_id)
      wq_title(notes, note.id).should eq("Alpha")
      contents = Burl::WriteQueue.read(Burl::WriteQueue.path_for(path))
      contents.header.burl_queue.should eq(1)
      contents.header.queue.should eq(queue.queue_id)
      contents.header.notebook.should eq(Burl::Identity::Link.notebook_of(db.db) || "")
      contents.lines.size.should eq(1)
      line = contents.lines.first
      {line.seq, line.kind, line.note, line.base, line.change}.should eq({1_i64, "rename", note.stable_id, %("Alpha"), %("Beta")})
      queue.waiting?.should be_true
    end
  end

  it "puts a write made while entries wait behind them, even with the lock free" do
    wq_file do |path, _db, notes, note, _queue|
      holding_the_write_lock(path) do
        wq_now { expect_raises(Burl::Queued) { notes.rename(note.id, "Beta") } }
      end
      expect_raises(Burl::Queued) { notes.rename(note.id, "Gamma") }
      wq_lines(path).map { |line| {line.seq, line.change} }.should eq([{1_i64, %("Beta")}, {2_i64, %("Gamma")}])
      wq_title(notes, note.id).should eq("Alpha")
    end
  end

  it "lands every entry in order, marks history 'queue', then deletes the file and then the key" do
    wq_file do |path, db, notes, note, queue|
      holding_the_write_lock(path) do
        wq_now { expect_raises(Burl::Queued) { notes.rename(note.id, "Beta") } }
      end
      expect_raises(Burl::Queued) { notes.rename(note.id, "Gamma") }
      at = wq_lines(path).first.at
      result = queue.land!(notes)
      {result.landed, result.emptied, result.stuck}.should eq({2, true, nil})
      wq_title(notes, note.id).should eq("Gamma")
      rows = db.db.query_all("SELECT via, at FROM note_log WHERE note = ? AND kind = 'rename' ORDER BY seq",
        note.stable_id, as: {String?, String})
      rows.map(&.[0]).should eq(["queue", "queue"])
      rows.first[1].should eq(at)
      File.exists?(Burl::WriteQueue.path_for(path)).should be_false
      wq_keys(db).should be_empty
      queue.waiting?.should be_false
      notes.rename(note.id, "Delta")
      wq_title(notes, note.id).should eq("Delta")
    end
  end

  it "lands nothing twice after a crash between a batch's commit and the file's deletion" do
    wq_file do |path, db, notes, note, queue|
      holding_the_write_lock(path) do
        wq_now { expect_raises(Burl::Queued) { notes.rename(note.id, "Beta") } }
      end
      entries = wq_lines(path)
      # The state a kill leaves between `#land_queued!`'s commit and
      # `#land!`'s deletion of the file: the batch landed with its mark,
      # and the file is still there.
      Burl::WriteQueue.detach(db.db)
      notes.land_queued!(entries.map(&.entry), queue.key, entries.last.seq).should eq(1)
      File.exists?(Burl::WriteQueue.path_for(path)).should be_true
      wq_keys(db).should eq([queue.key])
      # Another process renames the note before burl opens it again. A
      # rename that landed twice would put "Beta" back.
      notes.rename(note.id, "Gamma")
      reopened = Burl::WriteQueue.attach(db.db, path)
      reopened.waiting?.should be_false
      result = reopened.land!(notes)
      {result.landed, result.emptied}.should eq({0, true})
      wq_title(notes, note.id).should eq("Gamma")
      File.exists?(Burl::WriteQueue.path_for(path)).should be_false
      wq_keys(db).should be_empty
    end
  end

  it "commits a batch and its mark in one write window, the mark at the batch's last seq" do
    wq_file do |path, db, notes, note, queue|
      holding_the_write_lock(path) do
        wq_now { expect_raises(Burl::Queued) { notes.rename(note.id, "Beta") } }
      end
      entries = wq_lines(path)
      # Detached, as the queue is not landing it: `#land!` would itself
      # open the window that deletes the key.
      Burl::WriteQueue.detach(db.db)
      before = Burl::WriteTransaction.windows_begun
      notes.land_queued!(entries.map(&.entry), queue.key, entries.last.seq)
      (Burl::WriteTransaction.windows_begun - before).should eq(1)
      Burl::FileSettings.value_on(db.db, queue.key).should eq("1")
    end
  end

  it "rolls a batch's mark back with its writes when a writer refuses, and leaves the entry waiting" do
    wq_file do |path, db, notes, note, queue|
      holding_the_write_lock(path) do
        wq_now { expect_raises(Burl::Queued) { notes.rename(note.id, "Beta") } }
      end
      # A save whose change is not JSON: its writer raises inside the
      # batch's window.
      File.open(Burl::WriteQueue.path_for(path), "a") do |file|
        bad = Burl::WriteQueue::Line.new(2_i64, "2026-12-19T15:00:00.000Z", note.stable_id, "save",
          Burl::WriteLog::UNKNOWN_BASE, "not json", nil, nil, nil, "spec")
        file.print(bad.to_json, '\n')
      end
      result = queue.land!(notes)
      {result.landed, result.emptied, result.stuck.try(&.seq)}.should eq({1, false, 2_i64})
      Burl::FileSettings.value_on(db.db, queue.key).should eq("1")
      wq_title(notes, note.id).should eq("Beta")
      File.exists?(Burl::WriteQueue.path_for(path)).should be_true
      queue.waiting?.should be_true
    end
  end

  it "sends a queued save's line that another process changed meanwhile to the conflict list" do
    wq_file do |path, db, notes, note, queue|
      read = Burl::Blocks.new(db.db).of(note.id)
      holding_the_write_lock(path) do
        wq_now { expect_raises(Burl::Queued) { notes.merge_body(note.id, "one\nTWO", read) } }
      end
      # The other process's write, made with the queue detached so it
      # lands directly, as another process's would.
      Burl::WriteQueue.detach(db.db)
      notes.merge_body(note.id, "one\nzwei", read)
      queue = Burl::WriteQueue.attach(db.db, path)
      queue.land!(notes).emptied.should be_true
      db.db.query_one("SELECT body FROM notes WHERE id = ?", note.id, as: String).should eq("one\nzwei")
      db.db.query_all("SELECT theirs_text, origin FROM write_conflicts WHERE note_stable_id = ?",
        note.stable_id, as: {String, String}).should eq([{"TWO", "submitted"}])
    end
  end

  it "drops a torn last line" do
    wq_file do |path, _db, notes, note, _queue|
      holding_the_write_lock(path) do
        wq_now { expect_raises(Burl::Queued) { notes.rename(note.id, "Beta") } }
      end
      File.open(Burl::WriteQueue.path_for(path), "a") { |file| file.print(%({"seq":2,"at":"2026-12)) }
      wq_lines(path).map(&.seq).should eq([1_i64])
    end
  end

  it "leaves a queue file made for another notebook in place" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      queue_path = Burl::WriteQueue.path_for(path)
      begin
        header = Burl::WriteQueue::Header.new(1, "q", "another-notebook", "2026-12-19T15:00:00.000Z", "burl spec")
        File.write(queue_path, header.to_json + "\n")
        expect_raises(Burl::WriteQueue::Unusable) { Burl::WriteQueue.attach(db.db, path) }
        File.exists?(queue_path).should be_true
      ensure
        db.close
        File.delete?(queue_path)
      end
    end
  end

  it "refuses as before when no queue is attached" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha")
        holding_the_write_lock(path) do
          wq_now { expect_raises(Burl::WriteRefused) { notes.rename(note.id, "Beta") } }
        end
        File.exists?(Burl::WriteQueue.path_for(path)).should be_false
      ensure
        db.close
      end
    end
  end
end
