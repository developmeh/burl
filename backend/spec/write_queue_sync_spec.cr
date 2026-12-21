require "./spec_helper"

# The queue file is synced to disk off the frame (ADR-0074, "Written
# append-only, and synced off the frame"). An append is one `write(2)`
# into the page cache, which a crash of burl alone does not lose; the
# `fsync` that a crash of the machine needs runs on another thread, on a
# duplicate of the file's descriptor that the queue hands out once per
# run of appends (`#take_sync`). Helpers are prefixed `wqs_`, since every
# backend spec shares one binary.

# A file with one note, "Welcome", and the queue attached. Yields the
# path, the notes, the queue and the note.
private def wqs_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      notes.show_waiting!
      welcome = notes.create(nil, "Welcome", body: "hello")
      queue = Burl::WriteQueue.attach(db.db, path)
      yield path, notes, queue, welcome
    ensure
      Burl::WriteQueue.detach(db.db)
      db.close
      File.delete?(Burl::WriteQueue.path_for(path))
    end
  end
end

# Renames `id` while another process holds the lock, so the rename waits
# in the queue: one append.
private def wqs_rename_held(path : String, notes : Burl::Notes, id : Int64, title : String) : Nil
  holding_the_write_lock(path) do
    Burl::WriteTransaction.with_busy_timeout(0) do
      expect_raises(Burl::Queued) { notes.rename(id, title) }
    end
  end
end

describe "Burl::WriteQueue's sync off the frame (ADR-0074)" do
  it "hands out nothing to sync before anything is appended" do
    wqs_file do |_path, _notes, queue, _welcome|
      queue.take_sync.should be_nil
    end
  end

  it "hands out a descriptor of the queue file once per run of appends" do
    wqs_file do |path, notes, queue, welcome|
      wqs_rename_held(path, notes, welcome.id, "Groceries")
      fd = queue.take_sync.should_not be_nil
      # The queue file itself, not a copy: the same inode.
      fd.info.same_file?(File.info(Burl::WriteQueue.path_for(path))).should be_true
      Burl::WriteQueue.fsync!(fd)
      fd.closed?.should be_true
      # Synced: nothing new to hand out until the next append.
      queue.take_sync.should be_nil
      wqs_rename_held(path, notes, welcome.id, "Errands")
      queue.take_sync.should_not be_nil
    end
  end

  it "hands one out when asked to, at close, even with nothing new" do
    wqs_file do |path, notes, queue, welcome|
      wqs_rename_held(path, notes, welcome.id, "Groceries")
      queue.take_sync.try { |fd| Burl::WriteQueue.fsync!(fd) }
      queue.take_sync(force: true).should_not be_nil
    end
  end

  it "keeps the descriptor it hands out usable after the queue lets go of its file" do
    wqs_file do |path, notes, queue, welcome|
      wqs_rename_held(path, notes, welcome.id, "Groceries")
      fd = queue.take_sync.not_nil!
      queue.release
      # The sync runs after the window let go of the file: it must not
      # reach a closed, or reused, descriptor.
      Burl::WriteQueue.fsync!(fd)
      fd.closed?.should be_true
    end
  end
end
