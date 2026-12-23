require "./spec_helper"

# While a list is worked out off the window, this window's edits wait in the
# write queue though no other program holds the lock (note 2897 unit 4; Paul,
# note 2917: "queue writes while it runs").

WQH_PATH = "BURL_SPEC_QUEUE_HELD"

# The child of the kill example: holds the queue, types, says so and waits to
# be killed. Never returns.
# A save as the editor makes it: the note's one line, on the version read.
private def wqh_type(notes : Burl::Notes, id : Int64, text : String) : Nil
  base = notes.blocks.of(id)
  notes.merge_body_lines(id, [{base[0].stable_id.as(String?), text}], base, Burl::Blocks::Side::Mine)
end

private def wqh_child(path : String) : NoReturn
  db = Burl::Database.open(path)
  notes = Burl::Notes.new(db.db)
  queue = Burl::WriteQueue.attach(db.db, path)
  queue.hold!
  begin
    wqh_type(notes, notes.all.first.id, "typed during the run")
    LibC._exit(3)
  rescue Burl::Queued
    STDOUT.puts("queued")
    STDOUT.flush
  end
  sleep 60.seconds
  LibC._exit(4)
end

ENV[WQH_PATH]?.try { |child| wqh_child(child) }

private def wqh_body(notes : Burl::Notes, id : Int64) : String
  notes.session.query_one("SELECT body FROM notes WHERE id = ?", id, as: String)
end

# A file with note Alpha, and the queue attached to it.
private def wqh_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Alpha", body: "one")
      yield path, notes, note, Burl::WriteQueue.attach(db.db, path)
    ensure
      Burl::WriteQueue.detach(db.db)
      db.close
      File.delete?(Burl::WriteQueue.path_for(path))
    end
  end
end

describe "a held write queue (note 2897 unit 4)" do
  # Predicted: nothing holds the lock and nothing waits, and the write waits
  # all the same.
  it "takes a write that nothing else would stop" do
    wqh_file do |_, notes, note, queue|
      queue.hold!
      expect_raises(Burl::Queued) { wqh_type(notes, note.id, "two") }
      wqh_body(notes, note.id).should eq("one")
      queue.waiting?.should be_true
      queue.release!
      queue.land!(notes)
      wqh_body(notes, note.id).should eq("two")
    end
  end

  # Predicted: once released with nothing waiting, a write lands at once.
  it "takes nothing once released" do
    wqh_file do |_, notes, note, queue|
      queue.hold!
      queue.release!
      wqh_type(notes, note.id, "two")
      wqh_body(notes, note.id).should eq("two")
    end
  end

  # Predicted: each run holds for itself, so one that ends leaves the other's
  # hold.
  it "stays held until every holder has let go" do
    wqh_file do |_, notes, note, queue|
      queue.hold!
      queue.hold!
      queue.release!
      expect_raises(Burl::Queued) { wqh_type(notes, note.id, "two") }
      queue.release!
      queue.held?.should be_false
    end
  end

  # Predicted: burl killed while a list is worked out keeps what was typed,
  # and the next open lands it.
  it "keeps a waiting edit when the process is killed" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
      db.close
      child = Process.new(Process.executable_path.not_nil!, env: {WQH_PATH => path},
        output: :pipe, error: :inherit)
      said = child.output.gets
      child.signal(Signal::KILL)
      child.wait
      said.should eq("queued")

      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        wqh_body(notes, note.id).should eq("one")
        queue = Burl::WriteQueue.attach(db.db, path)
        queue.waiting?.should be_true
        queue.land!(notes)
        wqh_body(notes, note.id).should eq("typed during the run")
      ensure
        Burl::WriteQueue.detach(db.db)
        db.close
        File.delete?(Burl::WriteQueue.path_for(path))
      end
    end
  end
end
