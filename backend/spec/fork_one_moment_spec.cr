require "./spec_helper"
require "../src/burl/phone_engine"

# A copy holds the notebook as it stood at one moment, saves made while it
# is built included. One save moves a line and a file from one note to
# another; the spec makes it from inside the build, at a chosen point, so
# the run is the same every time. Each `ONEMOMENT` line printed says what
# was seen. Helpers are prefixed `om_`.

private LINE = "carried line"

# Runs a block once, when the build has inserted its `nth` row into
# `table` of the new copy. The block runs inside SQLite's own call, so
# what it raises is kept and raised by `.raise_kept` after that call has
# returned, and it has a limit of its own.
private class OneMoment
  @@table = ""
  @@nth = 0
  @@seen = 0
  @@action : Proc(Nil)? = nil
  @@home = ""
  @@kept : Exception? = nil
  class_getter? fired : Bool = false

  def self.arm(table : String, nth : Int32, home : Burl::Database, &action : -> Nil) : Nil
    @@table, @@nth, @@seen, @@action, @@fired = table, nth, 0, action, false
    @@home, @@kept = home.path, nil
    Burl::Fork.on_create = ->(conn : DB::Connection) do
      hook = ->(_arg : Void*, operation : Int32, _db : UInt8*, name : UInt8*, _row : Int64) do
        OneMoment.row(String.new(name)) if operation == 18 # SQLITE_INSERT
      end
      LibSQLite3.update_hook(conn.as(SQLite3::Connection).to_unsafe, hook, Pointer(Void).null)
      nil
    end
  end

  def self.row(table : String) : Nil
    return if @@fired || table != @@table
    @@seen += 1
    return if @@seen < @@nth
    @@fired = true
    om_apart("the save inside the build", 60.seconds, @@home) { @@action.try(&.call) }
  rescue ex
    @@kept = ex
  end

  # Raises what the block raised, if it raised.
  def self.raise_kept : Nil
    @@kept.try { |ex| raise ex }
  end

  def self.disarm : Nil
    Burl::Fork.on_create = nil
    @@action = nil
  end
end

private def om_say(text : String) : Nil
  STDERR.puts "ONEMOMENT #{text}"
end

private def om_note(db : Burl::Database, title : String) : Burl::Note?
  Burl::Notes.new(db.db).all.find { |note| note.title == title }
end

private def om_lines(db : Burl::Database, title : String) : Array(String)
  note = om_note(db, title) || return ["(no note)"]
  note.body.split('\n').reject(&.empty?)
end

private def om_files(db : Burl::Database, title : String) : Array(String)
  note = om_note(db, title) || return ["(no note)"]
  Burl::Attachments.new(db.db).list(note.id).map(&.filename).sort!
end

# Where the line and the moved file are, as "First:line,file Second:".
private def om_where(db : Burl::Database, needle : String = LINE) : String
  {"First", "Second"}.map do |title|
    held = [] of String
    held << "line" if om_lines(db, title).any?(&.includes?(needle))
    held << "file" if om_files(db, title).includes?("moved.txt")
    "#{title}:#{held.join(',')}"
  end.join(' ')
end

private def om_set(db : Burl::Database, title : String, body : String) : Nil
  Burl::Notes.new(db.db).set_body(om_note(db, title).not_nil!.id, body)
end

# Top > First, Second, in that order; `from` holds the line and the file.
private def om_seed(home : Burl::Database, from : String, carried : String = LINE) : Burl::Note
  notes = Burl::Notes.new(home.db)
  top = notes.create(nil, "Top", body: "top")
  first = notes.create(top.id, "First", body: from == "First" ? "first\n\n#{carried}" : "first")
  second = notes.create(top.id, "Second", body: from == "Second" ? "second\n\n#{carried}" : "second")
  attachments = Burl::Attachments.new(home.db)
  attachments.add(first.id, "keep.txt", "kept bytes".to_slice)
  attachments.add((from == "First" ? first : second).id, "moved.txt", "moved bytes".to_slice)
  home.save
  top
end

# The one save: the line and the file go from `from` to the other note.
# Runs a block once, after the `nth` note has been read.
private def om_on_read(nth : Int32, &action : -> Nil) : Nil
  seen = 0
  Burl::Fork.on_read = ->(_note_id : Int64) do
    seen += 1
    action.call if seen == nth
    nil
  end
end

private def om_move(home : Burl::Database, from : String, carried : String = LINE, save : Bool = true) : Nil
  to = from == "First" ? "Second" : "First"
  om_set(home, to, "#{to.downcase}\n\n#{carried}")
  om_set(home, from, from.downcase)
  attachments = Burl::Attachments.new(home.db)
  moved = attachments.list(om_note(home, from).not_nil!.id).find! { |a| a.filename == "moved.txt" }
  bytes = attachments.open_bytes(moved)
  attachments.add(om_note(home, to).not_nil!.id, "moved.txt", bytes)
  attachments.remove(moved)
  home.save if save
end

# A computed answer reads home once. A save lands either inside that
# reading, between two notes, as a commit alone, or after it, whole.
private PHONE_POINTS = {
  "between two notes' reading" => false,
  "after the reading"          => true,
}

private class Moment
  class_getter? fired : Bool = false
  class_getter? computed : Bool = false

  def self.arm(after : Bool, &action : -> Nil) : Nil
    @@fired = @@computed = false
    once = -> do
      unless @@fired
        @@fired = true
        action.call
      end
    end
    Burl::Fork.on_answer_read = -> do
      @@computed = true
      once.call if after
      nil
    end
    om_on_read(2) { once.call } unless after
  end

  def self.disarm : Nil
    Burl::Fork.on_read = nil
    Burl::Fork.on_answer_read = nil
  end
end

# Between the two notes' lines, or between their files.
private POINTS = {
  "between the notes" => {"notes", 3},
  "between the files" => {"sqlar", 1},
}

# Which of a notebook's three file locks somebody holds, in the order a
# save takes them.
private def om_locks(path : String) : String
  realpath = File.join(Burl::Database.lock_dir, "#{Digest::SHA256.hexdigest(File.realpath(path))[0, 32]}.lock")
  locks = [{"realpath", realpath}, {"inode", Burl::Database.lock_path_for(path)}]
  Burl::Database.account_lock_path_for(path).try { |account| locks << {"account", account} }
  locks.map do |(name, file)|
    File.open(file, "a") do |lock|
      lock.flock_exclusive(blocking: false)
      lock.flock_unlock
      "#{name} lock free"
    rescue IO::Error
      "#{name} lock HELD (#{file})"
    end
  end.join(", ")
end

# Runs the block on a thread of its own while this one stands still, and
# raises here what it raised. For a block that runs inside SQLite's own call
# and opens files: Crystal may move a fiber to another thread while it opens
# one, and SQLite's mutex for the connection stays with the thread it left,
# so the connection's next call waits for ever. This thread does not yield
# while it waits, and ends the whole run after `limit` with words for what it
# waited on.
private def om_apart(what : String, limit : Time::Span, notebook : String, &block : ->)
  finished = Atomic(Bool).new(false)
  raised : Exception? = nil
  Fiber::ExecutionContext::Isolated.new("om-apart") do
    block.call
  rescue ex
    raised = ex
  ensure
    finished.set(true)
  end
  deadline = Time.instant + limit
  until finished.get
    if Time.instant > deadline
      STDERR.puts "\nfork_one_moment_spec: no answer within #{limit} while waiting for #{what}; ending the run"
      STDERR.puts "fork_one_moment_spec: #{om_locks(notebook)}"
      LibC._exit(1)
    end
    Thread.sleep(1.millisecond)
  end
  raised.try { |ex| raise ex }
end

# Runs the block, and ends the whole run with words for what it waited on
# if it has not come back within `limit`. A sync waits on the host with no
# limit of its own while the host says it is at work, and a blocked thread
# fires no timeout, so the watch is on a thread of its own.
private def om_within(what : String, limit : Time::Span = 3.minutes, &)
  finished = Atomic(Bool).new(false)
  Fiber::ExecutionContext::Isolated.new("om-limit") do
    deadline = Time.instant + limit
    until finished.get
      if Time.instant > deadline
        STDERR.puts "\nfork_one_moment_spec: no answer within #{limit} while waiting for #{what}; ending the run"
        LibC._exit(1)
      end
      sleep 100.milliseconds
    end
  end
  begin
    yield
  ensure
    finished.set(true)
  end
end

private def om_phone(from : String, carried : String = LINE, &)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
  previous = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    with_test_db do |home|
      top = om_seed(home, from, carried)
      with_scratch_path(".spool") do |spool|
        Dir.mkdir_p(spool)
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, host_key: Burl::Serve::HostKey.generate,
          receive_enabled: true, forks_enabled: true)
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          Burl::PhoneEngine.home!(app)
          path = File.join(app, "phone.burl")
          om_within("the phone's first pull") { Burl::PhoneEngine.pull_first(host.base_url, gate.code, top.stable_id, path) }
          engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
          begin
            # Something for home to have changed, so the next sync pulls.
            om_set(home, "Top", "top\n\nchanged at home")
            home.save
            sync = -> { om_within("the phone's sync") { engine.sync(host.base_url, gate.code, top.stable_id) } }
            yield home, engine, sync, app
          ensure
            engine.close
          end
        ensure
          Moment.disarm
          OneMoment.disarm
          host.close
          saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
          Burl::Attribution.process = previous
        end
      end
    end
  end
end

private def om_fork(from : String, point : {String, Int32}, &)
  with_test_db do |home|
    top = om_seed(home, from)
    with_scratch_path do |path|
      OneMoment.arm(*point, home) { om_move(home, from) }
      begin
        om_within("the copy written with a save inside") { Burl::Fork.write!(home, top.id, path) }
      ensure
        OneMoment.disarm
      end
      OneMoment.raise_kept
      OneMoment.fired?.should be_true
      fork = Burl::Database.open(path)
      begin
        yield home, fork, path
      ensure
        fork.close
      end
    end
  end
end

private def om_merge(home : Burl::Database, fork : Burl::Database, path : String, label : String) : Nil
  fork.save
  home.save
  report = home.import_report(path)
  om_say "#{label}: merge asks #{report.conflict_count}"
  home.import_from!(path)
end

describe "a save made while a copy is being built" do
  {"First", "Second"}.each do |from|
    PHONE_POINTS.each do |where, after_reading|
      label = "moved from #{from}, #{where}"

      it "phone, #{label}: the copy is the notebook at one moment" do
        om_phone(from) do |home, engine, sync, _app|
          before = om_where(home)
          Moment.arm(after_reading) { om_move(home, from, save: after_reading) }
          sync.call
          Moment.disarm
          Moment.computed?.should be_true
          Moment.fired?.should be_true
          om_where(home).should_not eq(before)
          got = om_where(engine.db)
          om_say "phone #{label}: before=[#{before}] home=[#{om_where(home)}] phone=[#{got}]"
          got.should eq(before)
        end
      end

      it "phone, #{label}: the next sync leaves both sides as home is" do
        om_phone(from) do |home, engine, sync, _app|
          Moment.arm(after_reading) { om_move(home, from, save: after_reading) }
          sync.call
          Moment.disarm
          Moment.fired?.should be_true
          home.save
          after = om_where(home)
          again = sync.call
          om_say "phone #{label}: next sync pulled=#{!again.forked.nil?} home=[#{om_where(home)}] phone=[#{om_where(engine.db)}]"
          om_where(home).should eq(after)
          om_where(engine.db).should eq(after)
          home.db.scalar("SELECT count(*) FROM write_conflicts").should eq(0)
        end
      end
    end
  end

  # A copy made on a computer is edited and merged back.
  it "fork: after an edit of the copy's Second note, the merge leaves the line in Second" do
    om_fork("First", {"notes", 3}) do |home, fork, path|
      om_say "fork doubled line: fork=[#{om_where(fork)}]"
      om_set(fork, "Second", "second")
      om_merge(home, fork, path, "fork doubled line")
      om_say "fork doubled line: home after merge=[#{om_where(home)}]"
      om_lines(home, "Second").should contain(LINE)
    end
  end

  it "fork: after the copy's Second note is asked to drop the file, the merge leaves it in Second" do
    om_fork("First", {"sqlar", 2}) do |home, fork, path|
      om_say "fork doubled file: fork=[#{om_where(fork)}]"
      attachments = Burl::Attachments.new(fork.db)
      second = om_note(fork, "Second").not_nil!
      attachments.list(second.id).find { |a| a.filename == "moved.txt" }.try { |a| attachments.remove(a) }
      om_merge(home, fork, path, "fork doubled file")
      om_say "fork doubled file: home after merge=[#{om_where(home)}]"
      om_files(home, "Second").should contain("moved.txt")
    end
  end

  POINTS.each do |where, point|
    {"First", "Second"}.each do |from|
      it "fork, moved from #{from}, #{where}: merged back with one other edit, the line and file stay where home has them" do
        om_fork(from, point) do |home, fork, path|
          after = om_where(home)
          om_say "fork #{from} #{where}: fork=[#{om_where(fork)}] home=[#{after}]"
          om_set(fork, "Top", "top\n\nfrom the fork")
          om_merge(home, fork, path, "fork #{from} #{where}")
          om_say "fork #{from} #{where}: home after merge=[#{om_where(home)}]"
          om_where(home).should eq(after)
        end
      end
    end
  end

  it "phone: a computed answer that stops is built as a copy file, and the next sync leaves both sides as home is" do
    om_phone("First") do |home, engine, sync, _app|
      stopped = false
      Moment.arm(true) do
        om_move(home, "First")
        stopped = true
        raise "stopped here"
      end
      sync.call
      Moment.disarm
      stopped.should be_true
      after = om_where(home)
      sync.call
      om_say "after a stop: home=[#{om_where(home)}] phone=[#{om_where(engine.db)}]"
      om_where(home).should eq(after)
      om_where(engine.db).should eq(after)
      home.db.scalar("SELECT count(*) FROM write_conflicts").should eq(0)
    end
  end

  # The saves below land while home is being read. A commit alone, since a
  # save from inside the reading would wait for the reading to end.
  {"First", "Second"}.each do |from|
    it "fork, moved from #{from} between two notes' reading: the copy is the notebook as it was first read" do
      with_test_db do |home|
        top = om_seed(home, from)
        before = om_where(home)
        with_scratch_path do |path|
          om_on_read(2) { om_move(home, from, save: false) }
          begin
            Burl::Fork.write!(home, top.id, path)
          ensure
            Burl::Fork.on_read = nil
          end
          om_where(home).should_not eq(before)
          fork = Burl::Database.open(path)
          begin
            om_where(fork).should eq(before)
          ensure
            fork.close
          end
        end
      end
    end
  end

  it "a save that will not wait is turned away during the reading, and lands after it" do
    with_test_db do |home|
      top = om_seed(home, "First")
      with_scratch_path do |path|
        turned = false
        om_on_read(2) do
          om_move(home, "First", save: false)
          begin
            Burl::WriteTransaction.with_busy_timeout(0) { home.save }
          rescue Burl::Database::CheckpointBusy
            turned = true
          end
          om_say "wal during the reading: #{File.size("#{home.path}-wal")} bytes"
        end
        begin
          Burl::Fork.write!(home, top.id, path)
        ensure
          Burl::Fork.on_read = nil
        end
        turned.should be_true
        home.save
        home.unflushed?.should be_false
      end
    end
  end

  it "a save while the copy is being written does not wait for the build" do
    with_test_db do |home|
      top = om_seed(home, "First")
      with_scratch_path do |path|
        # Read in the hook: `write!` records the copy in home afterwards.
        landed = false
        OneMoment.arm("notes", 2, home) do
          om_move(home, "First", save: false)
          Burl::WriteTransaction.with_busy_timeout(0) { home.save }
          landed = !home.unflushed?
        end
        begin
          om_within("the copy written with a save inside") { Burl::Fork.write!(home, top.id, path) }
        ensure
          OneMoment.disarm
        end
        OneMoment.raise_kept
        OneMoment.fired?.should be_true
        landed.should be_true
      end
    end
  end

  # A save on another thread, started during the reading, with the ordinary
  # wait.
  it "a save that waits lands once the reading ends" do
    with_test_db do |home|
      top = om_seed(home, "First")
      before = om_where(home)
      done = Channel({Time::Span, String?}).new(1)
      with_scratch_path do |path|
        om_on_read(2) do
          Fiber::ExecutionContext::Isolated.new("om-saver") do
            started = Time.instant
            failed = nil
            begin
              other = Burl::Database.open(home.path)
              begin
                om_move(other, "First")
              ensure
                other.close
              end
            rescue ex
              failed = "#{ex.class}: #{ex.message}"
            end
            done.send({Time.instant - started, failed})
          end
          sleep 500.milliseconds
        end
        begin
          Burl::Fork.write!(home, top.id, path)
        ensure
          Burl::Fork.on_read = nil
        end
        took, failed = done.receive
        om_say "a waiting save: #{took.total_milliseconds.round} ms, #{failed || "landed"}"
        failed.should be_nil
        took.should be >= 300.milliseconds
        om_where(home).should_not eq(before)
        fork = Burl::Database.open(path)
        begin
          om_where(fork).should eq(before)
        ensure
          fork.close
        end
      end
    end
  end

  # Not in WAL, a writer's commit waits for the reading to end.
  it "a notebook not in WAL: a commit during the reading waits, and the copy holds one moment" do
    with_test_db do |home|
      top = om_seed(home, "First")
      home.save
      with_scratch_path do |source|
        home.publish_snapshot_to(source)
        DB.open("sqlite3:#{source}") { |raw| raw.scalar("PRAGMA journal_mode=DELETE").should eq("delete") }
        reader = Burl::Database.open_reader(source, query_only: false, checkpoint_on_close: false, read_only: true)
        done = Channel(String?).new(1)
        with_scratch_path do |path|
          om_on_read(2) do
            Fiber::ExecutionContext::Isolated.new("om-writer") do
              failed = nil
              begin
                DB.open("sqlite3:#{source}?busy_timeout=5000") do |raw|
                  raw.exec "UPDATE blocks SET text = 'changed' WHERE text = ?", LINE
                end
              rescue ex
                failed = "#{ex.class}: #{ex.message}"
              end
              done.send(failed)
            end
            sleep 300.milliseconds
          end
          begin
            Burl::Fork.build_only!(reader, top.id, path)
          ensure
            Burl::Fork.on_read = nil
            reader.close
          end
          done.receive.should be_nil
          fork = Burl::Database.open(path)
          begin
            om_lines(fork, "First").should contain(LINE)
          ensure
            fork.close
          end
        end
      end
    end
  end

  it "a build that stops during the reading leaves no reading open and no file" do
    with_test_db do |home|
      top = om_seed(home, "First")
      with_scratch_path do |path|
        om_on_read(2) { raise "stopped here" }
        begin
          expect_raises(Exception, "stopped here") { Burl::Fork.write!(home, top.id, path) }
        ensure
          Burl::Fork.on_read = nil
        end
        File.exists?(path).should be_false
        om_set(home, "Top", "top\n\nafter")
        Burl::WriteTransaction.with_busy_timeout(0) { home.save }
        home.unflushed?.should be_false
      end
    end
  end

  # A file's bytes are read after the reading ends. `on_create` runs
  # between the two.
  it "a file taken off a note after it was read: the build starts over" do
    with_test_db do |home|
      top = om_seed(home, "First")
      with_scratch_path do |path|
        builds = 0
        Burl::Fork.on_create = ->(_conn : DB::Connection) do
          builds += 1
          if builds == 1
            attachments = Burl::Attachments.new(home.db)
            kept = attachments.list(om_note(home, "First").not_nil!.id).find! { |a| a.filename == "keep.txt" }
            attachments.remove(kept)
          end
          nil
        end
        begin
          Burl::Fork.write!(home, top.id, path)
        ensure
          Burl::Fork.on_create = nil
        end
        builds.should eq(2)
        fork = Burl::Database.open(path)
        begin
          om_files(fork, "First").should eq(["moved.txt"])
        ensure
          fork.close
        end
      end
    end
  end

  it "a file replaced during every build: the build fails after three, and nothing is written" do
    with_test_db do |home|
      top = om_seed(home, "First")
      with_scratch_path do |path|
        builds = 0
        Burl::Fork.on_create = ->(_conn : DB::Connection) do
          builds += 1
          attachments = Burl::Attachments.new(home.db)
          first = om_note(home, "First").not_nil!.id
          attachments.list(first).select { |a| a.filename == "moved.txt" }.each { |a| attachments.remove(a) }
          attachments.add(first, "moved.txt", "bytes #{builds}".to_slice)
          nil
        end
        begin
          expect_raises(Burl::Fork::Error, "files changed") { Burl::Fork.write!(home, top.id, path) }
        ensure
          Burl::Fork.on_create = nil
        end
        builds.should eq(3)
        File.exists?(path).should be_false
        Dir.glob("#{path}.forking-*").should be_empty
        home.published_copies.should be_empty
      end
    end
  end
end
