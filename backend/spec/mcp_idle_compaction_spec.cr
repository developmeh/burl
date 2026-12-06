require "./spec_helper"
require "../src/burl/mcp"

# The other process: this spec binary run again with
# `BURL_SPEC_COMPACTING` set to `<path>:<marker>`. It opens the notebook,
# takes its write lock, and also its compacting lock when `marker` is
# "marker", as `Database#compact!` holds both while it VACUUMs. It prints
# "holding", waits for a line on stdin, lets go and exits before the spec
# runner starts. Another process, because the writer these examples are
# about is another burl-mcp (burl-coordinator, 2026-11-27: "Spec it with
# two processes on one fixture").
private def hold_as_compactor(arg : String) : NoReturn
  path, marker = arg.split(':', 2)
  db = Burl::Database.open(path)
  hold = -> {
    holding_the_write_lock(path) do
      STDOUT.puts "holding"
      STDOUT.flush
      STDIN.gets
    end
  }
  marker == "marker" ? db.with_compacting_marker { hold.call } : hold.call
  db.close
  LibC._exit(0)
end

if held = ENV["BURL_SPEC_COMPACTING"]?
  hold_as_compactor(held)
end

# A notebook with more than a megabyte of garbage, over the gate's share
# rule: five versions of a 1,000-line note, then every root but the live
# one dropped, so the four old versions are reachable from nothing.
private def bloat!(db : Burl::Database) : Nil
  notes = Burl::Notes.new(db.db)
  note = notes.create(nil, "Big", body: "")
  5.times do |v|
    notes.set_body(note.id, (0...1000).map { |j| "version #{v} line #{j} #{"x" * 80}" }.join("\n"))
    db.save
  end
  db.db.exec("DELETE FROM merkle_roots WHERE kind IN ('checkpoint', 'history')")
  release_note_log!(db)
  db.save
end

# A clock a spec moves by hand.
private class Clock
  property now : Time::Instant = Time.instant

  def advance(span : Time::Span) : Nil
    @now += span
  end
end

private def compactor_for(db : Burl::Database, clock : Clock, log : IO = IO::Memory.new,
                          lock : Mutex = Mutex.new) : Burl::MCP::IdleCompactor
  Burl::MCP::IdleCompactor.new(db, lock, log: log, clock: -> { clock.now })
end

private def args(json : String) : JSON::Any
  JSON.parse(json)
end

describe Burl::MCP::IdleCompactor do
  it "looks every 30 s and waits for 120 s without a request" do
    Burl::MCP::IdleCompactor::TICK.should eq(30.seconds)
    Burl::MCP::IdleCompactor::IDLE.should eq(120.seconds)
  end

  # MCPTERM-SPANS: once the server is on its way out, no compaction
  # begins, however idle and bloated the file (`Server#run`).
  it "asks nothing once stopped, though the file is idle and needs compacting" do
    with_test_db do |db|
      clock = Clock.new
      compactor = compactor_for(db, clock)
      bloat!(db)
      db.needs_compaction?.should be_true
      compactor.stop
      clock.advance(121.seconds)
      compactor.tick.should be_nil
      db.needs_compaction?.should be_true
    end
  end

  it "compacts once the server has written and been idle for 120 s, and the file shrinks" do
    with_test_db do |db|
      clock = Clock.new
      log = IO::Memory.new
      compactor = compactor_for(db, clock, log)
      bloat!(db)
      db.needs_compaction?.should be_true # the fixture fired
      counted = db.garbage_bytes + db.reclaimable_bytes
      before = File.size(db.path)

      clock.advance(119.seconds)
      compactor.tick.should be_nil
      clock.advance(2.seconds)
      outcome = compactor.tick.not_nil!

      outcome.state.should eq(Burl::Serve::Compaction::COMPACTED)
      db.needs_compaction?.should be_false
      File.size(db.path).should eq(outcome.bytes_after)
      (before - outcome.bytes_after).should be >= counted
      log.to_s.should contain("compacted")
    end
  end

  it "asks again only after another save" do
    with_test_db do |db|
      clock = Clock.new
      compactor = compactor_for(db, clock)
      bloat!(db)
      clock.advance(121.seconds)
      compactor.tick.not_nil!.state.should eq(Burl::Serve::Compaction::COMPACTED)
      clock.advance(121.seconds)
      compactor.tick.should be_nil

      db.save
      clock.advance(121.seconds)
      compactor.tick.not_nil!.state.should eq(Burl::Serve::Compaction::NOTHING)
    end
  end

  it "waits 120 s from the latest request, not the first" do
    with_test_db do |db|
      clock = Clock.new
      compactor = compactor_for(db, clock)
      bloat!(db)
      clock.advance(100.seconds)
      compactor.touch
      clock.advance(30.seconds)
      compactor.tick.should be_nil
      clock.advance(91.seconds)
      compactor.tick.not_nil!.state.should eq(Burl::Serve::Compaction::COMPACTED)
    end
  end

  it "defers while burl-ui has the notebook open, says so once, and compacts once it closes" do
    with_test_db do |db|
      clock = Clock.new
      log = IO::Memory.new
      compactor = compactor_for(db, clock, log)
      bloat!(db)
      before = File.size(db.path)
      window = Burl::Database.open(db.path)
      begin
        window.hold_interactive!
        clock.advance(121.seconds)
        compactor.tick.not_nil!.state.should eq(Burl::Serve::Compaction::WINDOW_OPEN)
        compactor.tick.not_nil!.state.should eq(Burl::Serve::Compaction::WINDOW_OPEN)
        File.size(db.path).should eq(before)
        log.to_s.lines.count(&.includes?("burl has it open")).should eq(1)
      ensure
        window.close
      end
      compactor.tick.not_nil!.state.should eq(Burl::Serve::Compaction::COMPACTED)
    end
  end

  it "defers while another connection holds the write lock" do
    with_test_db do |db|
      clock = Clock.new
      compactor = compactor_for(db, clock)
      bloat!(db)
      before = File.size(db.path)
      clock.advance(121.seconds)
      Burl::Database.forget_last_busy_probe!
      holding_the_write_lock(db.path) do
        compactor.tick.not_nil!.state.should eq(Burl::Serve::Compaction::WRITING)
      end
      # The probe answered, at once: without it the compaction would start,
      # wait out busy_timeout with the server frozen, and only then defer.
      Burl::Database.last_busy_probe.should eq({Fiber.current, 0})
      File.size(db.path).should eq(before)
      compactor.tick.not_nil!.state.should eq(Burl::Serve::Compaction::COMPACTED)
    end
  end

  # A writer that takes the lock after the probe is met inside the run.
  # `force` skips the probes' gate, which puts this spec there directly.
  it "answers a write lock met inside a compaction as a deferral, not an error" do
    with_test_db do |db|
      bloat!(db)
      before = File.size(db.path)
      # busy_timeout 0 so the spec does not spend the real 5 s wait.
      outcome = holding_the_write_lock(db.path) do
        Burl::WriteTransaction.with_busy_timeout(0) { Burl::Serve::Compaction.run(db, force: true) }
      end
      outcome.state.should eq(Burl::Serve::Compaction::WRITING)
      File.size(db.path).should eq(before)
      Burl::Serve::Compaction.run(db).state.should eq(Burl::Serve::Compaction::COMPACTED)
    end
  end

  # The lock is what makes a request wait rather than run inside a
  # compaction: the compactor holds it for the whole gate and run.
  it "holds the server's request lock while it compacts" do
    with_test_db do |db|
      clock = Clock.new
      lock = Mutex.new
      compactor = compactor_for(db, clock, lock: lock)
      bloat!(db)
      clock.advance(121.seconds)
      before = File.size(db.path)
      lock.lock
      done = Channel(Burl::Serve::Compaction::Outcome?).new
      spawn { done.send(compactor.tick) }
      select
      when outcome = done.receive
        fail "compacted while the request lock was held: #{outcome.inspect}"
      when timeout(100.milliseconds)
      end
      File.size(db.path).should eq(before) # nothing ran
      lock.unlock
      done.receive.not_nil!.state.should eq(Burl::Serve::Compaction::COMPACTED)
    end
  end
end

describe "Burl::MCP::Server and the idle compactor" do
  it "answers a request that arrives during a compaction once the compaction ends, and loses nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Log", body: "one")
      tools = Burl::MCP::Tools.new(notes, db)
      lock = Mutex.new
      reader, writer = IO.pipe
      output = IO::Memory.new
      server = Burl::MCP::Server.new(Burl::MCP::Protocol.new(tools), reader, output, lock: lock)
      finished = Channel(Nil).new
      spawn { server.run; finished.send(nil) }

      lock.lock # as the compactor holds it
      writer.puts %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}})
      writer.puts %({"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"burl_note_append","arguments":{"id":#{note.id},"text":"two"}}})
      sleep 100.milliseconds
      output.to_s.should eq("") # waiting, not answered and not dropped
      notes.find(note.id).not_nil!.body.should eq("one")

      lock.unlock
      writer.close
      finished.receive
      output.to_s.lines.size.should eq(2)
      JSON.parse(output.to_s.lines[1])["result"]["isError"]?.should_not eq(true)
      notes.find(note.id).not_nil!.body.should eq("one\n\ntwo")
    end
  end
end

describe "a write refused by a compaction in another process" do
  it "tells the client the notebook is compacting and to try again, and writes nothing" do
    refused_while_held(marker: true).should eq(Burl::MCP::Tools::COMPACTING_ADVICE)
  end

  # The control: the same lock held by a writer that is not compacting
  # keeps today's advice, so the new one is told by the compacting lock.
  it "keeps the ordinary advice when the writer holding the lock is not compacting" do
    refused_while_held(marker: false).should eq(Burl::MCP::Tools::RETRY_ADVICE)
  end

  it "is marked for the whole of Database#compact!" do
    with_test_db do |db|
      bloat!(db)
      other = Burl::Database.open(db.path)
      begin
        other.compacting_elsewhere?.should be_false
        # Hold the save lock, so the compaction waits inside its marker.
        File.open(Burl::Database.lock_path_for(db.path), "a") do |holder|
          holder.flock_exclusive
          done = Channel(Nil).new
          spawn { db.compact!; done.send(nil) }
          seen = false
          20.times do
            break if (seen = other.compacting_elsewhere?)
            sleep 20.milliseconds
          end
          seen.should be_true
          holder.flock_unlock
          done.receive
        end
        other.compacting_elsewhere?.should be_false
      ensure
        other.close
      end
    end
  end
end

# Runs the other process holding the write lock (and the compacting lock
# when `marker`), makes a write through the MCP tools meanwhile, and
# answers the refusal's text, having checked nothing was written.
private def refused_while_held(marker : Bool) : String
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Log", body: "one")
    db.save
    tools = Burl::MCP::Tools.new(notes, db)
    child = Process.new(Process.executable_path.not_nil!,
      env: {"BURL_SPEC_COMPACTING" => "#{db.path}:#{marker ? "marker" : "none"}"},
      input: Process::Redirect::Pipe, output: Process::Redirect::Pipe, error: Process::Redirect::Inherit)
    begin
      child.output.gets.should eq("holding")
      failure = nil.as(Exception?)
      # The client's wait is busy_timeout; 0 here so the spec does not
      # spend it. What is under test is what the refusal says.
      Burl::WriteTransaction.with_busy_timeout(0) do
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"two"})))
      rescue ex
        failure = ex
      end
      child.input.puts "done"
      child.input.flush
      child.wait.success?.should be_true
      notes.find(note.id).not_nil!.body.should eq("one")
      failure.should be_a(Burl::MCP::Tools::ToolFailure)
      return failure.not_nil!.message.not_nil!
    ensure
      child.terminate unless child.terminated?
    end
  end
  raise "unreachable"
end
