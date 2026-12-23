require "./spec_helper"
require "../src/burl/router"
require "../src/burl/cli"

# Plan 280 (Paul, 2026-11-22: "Only when serve stops or when the CLI backend
# says to so a system unit can control it"): a notebook a serve or the router
# holds open is compacted when the process stops, or when
# `burl-backend router compact` asks a running router to. Never on a timer
# inside the process.

private def with_dir(&)
  dir = File.tempname("burl-router-compact")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def noise(size : Int32) : Bytes
  bytes = Bytes.new(size)
  Random.new(7).random_bytes(bytes)
  bytes
end

# A closed notebook with nothing to give back.
private def clean_notebook(dir : String, file : String) : String
  path = File.join(dir, file)
  db = Burl::Database.create(path)
  begin
    Burl::Notes.new(db.db).create(nil, file, body: file)
    db.save
  ensure
    db.close
  end
  path
end

# A closed notebook that held an 8 MiB attachment and no longer does, so
# `needs_compaction?` says yes (database_spec's recipe).
private def garbage_notebook(dir : String, file : String) : String
  path = File.join(dir, file)
  db = Burl::Database.create(path)
  begin
    notes = Burl::Notes.new(db.db)
    attachments = Burl::Attachments.new(db.db)
    note = notes.create(nil, file, body: file)
    attachments.remove(attachments.add(note.id, "big.bin", noise(8 * 1024 * 1024)))
    db.save
  ensure
    db.close
  end
  path
end

private def hosts_in(dir : String) : Burl::Router::Hosts
  Burl::Router::Hosts.new(
    host_key: Burl::Serve::HostKey.generate,
    identity: Burl::Identity::Store.new(File.join(dir, "identity")),
    stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")),
    log: nil)
end

private def notebook(name : String, path : String) : Burl::Router::Notebook
  Burl::Router::Notebook.new(name, path)
end

describe Burl::Serve::Compaction do
  it "leaves a notebook with nothing to give back alone, and compacts one that has" do
    with_dir do |dir|
      clean = Burl::Database.open(clean_notebook(dir, "clean.burl"))
      garbage = Burl::Database.open(garbage_notebook(dir, "garbage.burl"))
      begin
        clean.needs_compaction?(walk: true).should be_false
        garbage.needs_compaction?(walk: true).should be_true

        Burl::Serve::Compaction.run(clean).state.should eq(Burl::Serve::Compaction::NOTHING)

        outcome = Burl::Serve::Compaction.run(garbage)
        outcome.compacted?.should be_true
        outcome.bytes_after.should be < outcome.bytes_before
        garbage.needs_compaction?(walk: true).should be_false
      ensure
        clean.close
        garbage.close
      end
    end
  end

  it "compacts a clean notebook when forced" do
    with_dir do |dir|
      db = Burl::Database.open(clean_notebook(dir, "clean.burl"))
      begin
        Burl::Serve::Compaction.run(db, force: true).compacted?.should be_true
      ensure
        db.close
      end
    end
  end

  it "spells its two answers as the router's Compacted does" do
    Burl::Serve::Compaction::COMPACTED.should eq(Burl::Router::Compacted::COMPACTED)
    Burl::Serve::Compaction::NOTHING.should eq(Burl::Router::Compacted::NOTHING)
  end
end

describe "the router's compact command" do
  it "compacts the notebook named, or every one served, only where one needs it" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      hosts = hosts_in(dir)
      settings.attach(garbage_notebook(dir, "garbage.burl"))
      settings.attach(clean_notebook(dir, "clean.burl"))
      service = Burl::Router::Service.new(settings, hosts, File.join(dir, "r.sock"), log: nil)
      service.start
      client = Burl::Router::Control::Client.new(File.join(dir, "r.sock"), 60.seconds)
      begin
        answer = Array(Burl::Router::Compacted).from_json(client.call("compact").to_json)
        answer.map(&.name).sort!.should eq(["clean", "garbage"])
        answer.find! { |one| one.name == "garbage" }.state.should eq(Burl::Router::Compacted::COMPACTED)
        answer.find! { |one| one.name == "clean" }.nothing?.should be_true

        # A second ask finds nothing left to give back, and `force` does it anyway.
        again = Array(Burl::Router::Compacted).from_json(client.call("compact", {"name" => "garbage"}).to_json)
        again.map(&.state).should eq([Burl::Router::Compacted::NOTHING])
        forced = Array(Burl::Router::Compacted).from_json(client.call("compact", {"name" => "garbage", "force" => "true"}).to_json)
        forced.map(&.state).should eq([Burl::Router::Compacted::COMPACTED])
      ensure
        service.close
        hosts.close
      end
    end
  end

  it "refuses a name that is not attached, and one that is attached but not served" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      hosts = hosts_in(dir)
      settings.attach(clean_notebook(dir, "idle.burl"))
      settings.pause!("idle", true)
      service = Burl::Router::Service.new(settings, hosts, File.join(dir, "r.sock"), log: nil)
      service.start
      client = Burl::Router::Control::Client.new(File.join(dir, "r.sock"), 5.seconds)
      begin
        expect_raises(Burl::Router::Refused, /no notebook is attached as "nope"/) { client.call("compact", {"name" => "nope"}) }
        expect_raises(Burl::Router::Refused, /idle is not being served/) { client.call("compact", {"name" => "idle"}) }
      ensure
        service.close
        hosts.close
      end
    end
  end
end

describe "stopping the router" do
  it "compacts the notebooks that need it, and only when asked to" do
    with_dir do |dir|
      path = garbage_notebook(dir, "garbage.burl")
      hosts = hosts_in(dir)
      hosts.serve(notebook("garbage", path))
      before = File.size(path)
      hosts.close(compact: false).should be_empty
      File.size(path).should eq(before)

      hosts = hosts_in(dir)
      hosts.serve(notebook("garbage", path))
      done = hosts.close(compact: true)
      done.map(&.state).should eq([Burl::Router::Compacted::COMPACTED])
      File.size(path).should be < before
    end
  end

  it "says nothing about a notebook with nothing to give back" do
    with_dir do |dir|
      hosts = hosts_in(dir)
      hosts.serve(notebook("clean", clean_notebook(dir, "clean.burl")))
      hosts.close(compact: true).map(&.nothing?).should eq([true])
    end
  end

  # The journal of a stop names the notebooks that gave space back. One
  # with nothing to give back gets no line: a router serving many would
  # otherwise log one "nothing worth compacting" per notebook every stop.
  it "logs a line for each notebook it compacted on the way down, and none for one with nothing to give back" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      settings.attach(garbage_notebook(dir, "garbage.burl"))
      settings.attach(clean_notebook(dir, "clean.burl"))
      hosts = hosts_in(dir)
      service = Burl::Router::Service.new(settings, hosts, File.join(dir, "r.sock"), log: nil)
      running = Burl::Router::Run.start("127.0.0.1", 0, IO::Memory.new, hosts, service)
      journal = IO::Memory.new
      running.close(compact: true, log: journal)
      journal.to_s.should match(/\Aburl-router: garbage: compacted, \d+ -> \d+ bytes, [\d.]+ s\n\z/)
    end
  end
end

# The freeze, stated as what a sync sees: serve and the router are one
# thread, so a compaction holds every request, and a request that arrives
# meanwhile is answered after it, not dropped.
private class SlowHosting < Burl::Router::Hosting
  def serve(notebook : Burl::Router::Notebook) : Nil
  end

  def unserve(name : String) : Nil
  end

  def state(name : String) : String?
    nil
  end

  # Holds the thread for 300 ms, as a VACUUM does.
  def compact(name : String?, force : Bool) : Array(Burl::Router::Compacted)
    spin = Time.instant
    while Time.instant - spin < 300.milliseconds
    end
    [] of Burl::Router::Compacted
  end
end

describe "the router while it compacts" do
  # What one thread can show: while the compaction runs no other fiber
  # does (the ticker's worst gap is the compaction's length), so the
  # router answers nothing else until it returns. A request arriving from
  # another process meanwhile waits in the socket's queue and is answered
  # after; this spec cannot send one from outside the frozen thread, so it
  # shows the freeze and that the router answers normally right after.
  it "stands still for the whole compaction, then answers again" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      socket = File.join(dir, "r.sock")
      service = Burl::Router::Service.new(settings, SlowHosting.new, socket, log: nil)
      service.start
      client = Burl::Router::Control::Client.new(socket, 5.seconds)
      gaps = [] of Time::Span
      running = true
      spawn do
        last = Time.instant
        while running
          sleep 5.milliseconds
          now = Time.instant
          gaps << now - last
          last = now
        end
      end
      Fiber.yield
      begin
        client.call("compact").as_a.should be_empty
        running = false
        gaps.max.should be >= 250.milliseconds
        client.call("list").as_a.should be_empty
      ensure
        running = false
        service.close
      end
    end
  end
end

# A plain `burl-backend serve` has no control socket, so a timer reaches it
# with SIGUSR1 (`systemctl --user kill -s USR1 <unit>`).
describe "burl-backend serve and SIGUSR1" do
  it "compacts the notebook it serves, and says how long it took" do
    with_dir do |dir|
      path = garbage_notebook(dir, "garbage.burl")
      before = File.size(path)
      stdout = IO::Memory.new
      spawn { Burl::CLI.run(["serve", path, "--port=0"], stdout, IO::Memory.new) }
      waited = Time.instant
      until stdout.to_s.includes?(Burl::Serve::CodeLines::SERVE_OFF_TERMINAL)
        sleep 20.milliseconds
        raise "serve did not start" if Time.instant - waited > 20.seconds
      end
      stdout.to_s.should_not contain("compacted")

      Process.signal(Signal::USR1, Process.pid)
      until stdout.to_s.includes?("compacted")
        sleep 20.milliseconds
        raise "serve did not compact on SIGUSR1: #{stdout}" if Time.instant - waited > 40.seconds
      end
      stdout.to_s.should match(/#{Regex.escape(path)}: compacted, #{before} -> \d+ bytes, [\d.]+ s/)
      File.size(path).should be < before
    end
  end
end

describe "what a stopping serve does" do
  it "compacts a notebook that needs it and says so, and prints nothing for one that does not" do
    with_dir do |dir|
      garbage = Burl::Database.open(garbage_notebook(dir, "garbage.burl"))
      clean = Burl::Database.open(clean_notebook(dir, "clean.burl"))
      begin
        said = IO::Memory.new
        Burl::Serve::Compaction.on_stop(garbage, said, "garbage.burl").compacted?.should be_true
        said.to_s.should match(/\Agarbage\.burl: compacted, \d+ -> \d+ bytes, [\d.]+ s\n\z/)

        quiet = IO::Memory.new
        Burl::Serve::Compaction.on_stop(clean, quiet, "clean.burl").state.should eq(Burl::Serve::Compaction::NOTHING)
        quiet.to_s.should be_empty
      ensure
        garbage.close
        clean.close
      end
    end
  end
end
