require "./spec_helper"

# The footer's count is of changes a person made, not of queue entries
# (plan 2623 slice 3, frame q2-2): a note's typing counts once however
# many saves it took, a gesture's entries (one group) count once, and
# every other entry counts once. A cancel is bookkeeping, never a change.

# A file with notes Alpha and Beta, and the queue attached to it.
private def wqc_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      alpha = notes.create(nil, "Alpha", body: "one")
      beta = notes.create(nil, "Beta", body: "two")
      queue = Burl::WriteQueue.attach(db.db, path)
      yield path, db, notes, alpha, beta, queue
    ensure
      Burl::WriteQueue.detach(db.db)
      db.close
      File.delete?(Burl::WriteQueue.path_for(path))
    end
  end
end

private def wqc_save(queue : Burl::WriteQueue, note : Burl::Note, text : String) : Int64
  queue.append!("save", note.stable_id, Burl::WriteLog::UNKNOWN_BASE, [{nil.as(String?), text}].to_json)
end

describe "Burl::WriteQueue#changes_waiting" do
  it "counts a note's typing once, however many saves it took, and each rename once" do
    wqc_file do |_path, _db, _notes, alpha, beta, queue|
      queue.changes_waiting.should eq(0)
      wqc_save(queue, alpha, "one t")
      wqc_save(queue, alpha, "one ty")
      first = wqc_save(queue, alpha, "one typed")
      queue.changes_waiting.should eq(1)
      queue.append!("rename", beta.stable_id, %("Beta"), %("Groceries"))
      queue.changes_waiting.should eq(2)
      # A newer flush cancels an older one: bookkeeping, not a change.
      queue.append!("cancel", alpha.stable_id, nil, "{}", cancel: first)
      queue.changes_waiting.should eq(2)
      # The control for "typing counts once": each rename is its own.
      queue.append!("rename", beta.stable_id, %("Groceries"), %("Shopping"))
      queue.changes_waiting.should eq(3)
    end
  end

  it "counts a gesture's entries, one group, once" do
    wqc_file do |_path, _db, _notes, alpha, beta, queue|
      queue.append!("move", alpha.stable_id, nil, %({"parent":null,"sort_key":"a1"}), group: "g1")
      queue.append!("move", beta.stable_id, nil, %({"parent":null,"sort_key":"a2"}), group: "g1")
      queue.changes_waiting.should eq(1)
      queue.append!("move", beta.stable_id, nil, %({"parent":null,"sort_key":"a3"}), group: "g2")
      queue.changes_waiting.should eq(2)
    end
  end

  it "counts the same again after a reopen, read from the queue file" do
    wqc_file do |path, db, _notes, alpha, beta, queue|
      wqc_save(queue, alpha, "one typed")
      wqc_save(queue, alpha, "one typed more")
      queue.append!("rename", beta.stable_id, %("Beta"), %("Groceries"))
      Burl::WriteQueue.detach(db.db)
      reopened = Burl::WriteQueue.attach(db.db, path)
      reopened.changes_waiting.should eq(2)
    end
  end

  it "counts what is left when landing pauses, and nothing once every change has landed" do
    wqc_file do |_path, _db, notes, alpha, beta, queue|
      queue.append!("rename", alpha.stable_id, %("Alpha"), %("First"))
      queue.append!("rename", beta.stable_id, %("Beta"), %("Second"))
      queue.land!(notes, deadline: Time.instant).emptied.should be_false
      queue.changes_waiting.should eq(1)
      queue.land!(notes).emptied.should be_true
      queue.changes_waiting.should eq(0)
    end
  end
end
