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

  it "rolls a refused batch and its mark back, and leaves it waiting, when the window cannot keep it" do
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

  # REVIEW 2694 item 1, option B: a change a writer refuses is set aside,
  # with what depended on it, and the rest land.

  it "sets a refused change aside where the window keeps it, and lands the changes after it" do
    wq_file do |path, db, notes, note, queue|
      queue.append!("rename", note.stable_id, %("Alpha"), %("Beta"))
      queue.append!("save", note.stable_id, Burl::WriteLog::UNKNOWN_BASE, "not json")
      queue.append!("rename", note.stable_id, %("Beta"), %("Gamma"))
      kept = [] of Int64
      result = queue.land!(notes, ->(lines : Array(Burl::WriteQueue::Line)) { kept.concat(lines.map(&.seq)); true })
      {result.landed, result.emptied, result.stuck}.should eq({2, true, nil})
      result.set_aside.map(&.seq).should eq([2_i64])
      kept.should eq([2_i64])
      wq_title(notes, note.id).should eq("Gamma")
      File.exists?(Burl::WriteQueue.path_for(path)).should be_false
      wq_keys(db).should be_empty
    end
  end

  it "sets a rename, move or delete aside with the create it needed, and brings the note's text back under its own id" do
    wq_file do |_path, _db, notes, note, queue|
      orphan = Burl::Notes.new_stable_id
      queue.append!("create", orphan, nil, "not json")
      queue.append!("rename", orphan, %("Plumber"), %("Call the plumber"))
      queue.append!("move", orphan, nil, Burl::WriteLog::Placed.new(note.stable_id, "a").to_json)
      queue.append!("delete", orphan, nil, "{}")
      queue.append!("save", orphan, Burl::WriteLog::UNKNOWN_BASE, [{nil.as(String?), "Plumber"}, {nil.as(String?), "at 9"}].to_json)
      queue.append!("save", orphan, Burl::WriteLog::UNKNOWN_BASE, [{nil.as(String?), "Plumber"}, {nil.as(String?), "at 10"}].to_json)
      kept = [] of String
      result = queue.land!(notes, ->(lines : Array(Burl::WriteQueue::Line)) { kept.concat(lines.map(&.kind)); true })
      kept.should eq(%w[create rename move delete])
      result.set_aside.map(&.seq).should eq([1_i64, 2_i64, 3_i64, 4_i64])
      back = notes.find(notes.resolve_stable_id(orphan).not_nil!).not_nil!
      {back.title, back.parent_id}.should eq({"Plumber", nil})
      # The second save lands in the same note. Its base is unknown, so, as
      # a write-log save with no base, it never applies clean: its changed
      # line is asked about (ADR-0070 section 1, WLOG-2).
      notes.session.query_one("SELECT body FROM notes WHERE id = ?", back.id, as: String).should eq("Plumber\nat 9")
      notes.session.query_all("SELECT theirs_text FROM write_conflicts WHERE note_stable_id = ?", orphan, as: String).should eq(["at 10"])
    end
  end

  it "titles a note a later save brings back by the queue's rename of it" do
    wq_file do |_path, _db, notes, _note, queue|
      gone = Burl::Notes.new_stable_id
      queue.append!("rename", gone, %("Draft"), %("Renamed"))
      queue.append!("save", gone, Burl::WriteLog::UNKNOWN_BASE, [{nil.as(String?), "first line"}, {nil.as(String?), "more"}].to_json)
      result = queue.land!(notes, ->(_lines : Array(Burl::WriteQueue::Line)) { true })
      result.set_aside.should be_empty
      notes.find(notes.resolve_stable_id(gone).not_nil!).not_nil!.title.should eq("Renamed")
    end
  end

  it "sets aside a rename of a missing note that no later save takes" do
    wq_file do |_path, _db, notes, _note, queue|
      gone = Burl::Notes.new_stable_id
      queue.append!("rename", gone, %("Draft"), %("Renamed"))
      kept = [] of Int64
      result = queue.land!(notes, ->(lines : Array(Burl::WriteQueue::Line)) { kept.concat(lines.map(&.seq)); true })
      {kept, result.set_aside.map(&.seq), result.emptied}.should eq({[1_i64], [1_i64], true})
    end
  end

  it "pauses after the batch it is on once the frame's deadline has passed, and goes on from the mark" do
    wq_file do |_path, _db, notes, note, queue|
      queue.append!("rename", note.stable_id, %("Alpha"), %("Beta"))
      queue.append!("rename", note.stable_id, %("Beta"), %("Gamma"))
      first = queue.land!(notes, deadline: Time.instant)
      {first.landed, first.emptied}.should eq({1, false})
      queue.waiting?.should be_true
      wq_title(notes, note.id).should eq("Beta")
      second = queue.land!(notes)
      {second.landed, second.emptied}.should eq({1, true})
      wq_title(notes, note.id).should eq("Gamma")
    end
  end

  # 2a's note-link regression: the window attaches a queue to every
  # notebook it opens, and an id minted at attach came out of the stream
  # `BURL_STABLE_ID_SEED` pins, so every note made after an open got
  # another id and a render scenario's `burl://note/<id>` link named no
  # note (inapp-note-link-held, inapp-note-link-held-behind).
  it "mints no id when a queue is attached and has no file" do
    previous = ENV["BURL_STABLE_ID_SEED"]?
    ENV["BURL_STABLE_ID_SEED"] = "wq-attach"
    begin
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        begin
          Burl::Notes.reset_stable_id_stream!
          expected = Burl::Notes.new_stable_id
          Burl::Notes.reset_stable_id_stream!
          Burl::WriteQueue.attach(db.db, path).mark.should eq(0)
          Burl::WriteQueue.detach(db.db)
          File.exists?(Burl::WriteQueue.path_for(path)).should be_false
          Burl::Notes.new_stable_id.should eq(expected)
        ensure
          db.close
        end
      end
    ensure
      previous ? (ENV["BURL_STABLE_ID_SEED"] = previous) : ENV.delete("BURL_STABLE_ID_SEED")
      Burl::Notes.reset_stable_id_stream!
    end
  end
end
