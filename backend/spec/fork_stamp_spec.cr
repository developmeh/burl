require "./spec_helper"
require "../src/burl/cli"
require "../src/burl/serve"

# Plan 1507, BUG syncfreeze: a fork asked for at `POST /fork` was built on
# burl-ui's frame thread and held one frame for 17.3 s (measured
# 2026-11-22). The build now runs in a child, `burl-backend fork
# --stamp=false`, which records nothing at home, and home adopts the file
# itself in small transactions with a yield between (`Fork.adopt!`).

private record Run, status : Int32, stdout : String, stderr : String

private def cli(*argv : String) : Run
  stdout, stderr = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv.to_a, stdout, stderr)
  Run.new(status, stdout.to_s, stderr.to_s)
end

# A home at rest in a file, with enough notes to carry several objects.
private def with_home_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    plan = notes.create(nil, "Plan", body: "see [[Roadmap]]")
    5.times { |i| notes.create(plan.id, "Child #{i}", body: "body #{i}") }
    notes.create(nil, "Roadmap")
    sid = plan.stable_id
    db.save
    db.close
    yield path, sid
  end
end

private def reading(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

private def count(db : Burl::Database, table : String) : Int64
  db.db.scalar("SELECT count(*) FROM #{table}").as(Int64)
end

describe "burl-backend fork --stamp=false" do
  it "builds the fork, reports its root, and writes nothing at home" do
    with_home_file do |path, sid|
      with_scratch_path do |destination|
        before = File.read(path)
        run = cli("fork", path, sid, destination, "--stamp=false")
        run.stderr.should eq("")
        run.status.should eq(Burl::CLI::OK)
        reported = JSON.parse(run.stdout)
        reported["root"].as_s.should match(/\A[0-9a-f]{64}\z/)
        File.exists?(destination).should be_true

        File.read(path).should eq(before)
        reading(path) do |home|
          count(home, "published_copies").should eq(0)
          home.merkle.root_hash_named("fork:#{reported["copy_id"].as_s}").should be_nil
        end
        reading(destination) do |fork|
          fork.merkle.root_hash_named("fork:#{reported["copy_id"].as_s}").should eq(reported["root"].as_s)
          fork.db.scalar("SELECT is_copy FROM published_copies WHERE copy_id = ?", reported["copy_id"].as_s).should eq(1)
        end
      end
    end
  end

  it "still records the fork at home without the flag, and with --stamp=true" do
    {nil, "--stamp=true"}.each do |flag|
      with_home_file do |path, sid|
        with_scratch_path do |destination|
          run = flag ? cli("fork", path, sid, destination, flag) : cli("fork", path, sid, destination)
          run.status.should eq(Burl::CLI::OK)
          reading(path) { |home| count(home, "published_copies").should eq(1) }
        end
      end
    end
  end
end

describe "Burl::Fork.adopt!" do
  it "records what write! records: the row, the pin and the tree's objects" do
    with_home_file do |path, sid|
      with_scratch_path do |twin|
        FileUtils.cp(path, twin)
        stamped_in_place = with_scratch_path do |dest_a|
          reading(path) do |home|
            id = Burl::Notes.new(home.db).resolve_stable_id(sid).not_nil!
            result = Burl::Fork.write!(home, id, dest_a, reason: Burl::Fork::SERVED_REASON)
            home.save
            {home.db.scalar("SELECT count(*) FROM objects").as(Int64),
             home.db.scalar("SELECT count(*) FROM object_edges").as(Int64), result.root}
          end
        end
        with_scratch_path do |dest_b|
          reading(twin) do |home|
            id = Burl::Notes.new(home.db).resolve_stable_id(sid).not_nil!
            built = Burl::Fork.build_only!(home, id, dest_b)
            count(home, "published_copies").should eq(0)
            root = Burl::Fork.adopt!(home, built.copy_id, dest_b, reason: Burl::Fork::SERVED_REASON)
            home.save
            root.should eq(built.root)
            home.merkle.root_hash_named("fork:#{built.copy_id}").should eq(built.root)
            home.db.scalar("SELECT count(*) FROM published_copies WHERE copy_id = ? AND is_copy = 0", built.copy_id).should eq(1)
            home.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(stamped_in_place[0])
            home.db.scalar("SELECT count(*) FROM object_edges").as(Int64).should eq(stamped_in_place[1])
          end
        end
      end
    end
  end

  it "yields to other fibers between its transactions" do
    with_home_file do |path, sid|
      with_scratch_path do |dest|
        reading(path) do |home|
          id = Burl::Notes.new(home.db).resolve_stable_id(sid).not_nil!
          built = Burl::Fork.build_only!(home, id, dest)
          ticks = 0
          running = true
          spawn do
            while running
              ticks += 1
              Fiber.yield
            end
          end
          Burl::Fork.adopt!(home, built.copy_id, dest, chunk: 3)
          running = false
          # The objects and edges of the tree are many more than 3, and each
          # chunk of 3 ends in a yield.
          ticks.should be > 5
        end
      end
    end
  end

  it "refuses a file that records no such copy, writing nothing" do
    with_home_file do |path, sid|
      with_scratch_path do |dest|
        reading(path) do |home|
          id = Burl::Notes.new(home.db).resolve_stable_id(sid).not_nil!
          objects_before = count(home, "objects")
          Burl::Fork.build_only!(home, id, dest)
          expect_raises(Burl::Fork::Error, /records no copy/) { Burl::Fork.adopt!(home, "0" * 32, dest) }
          count(home, "published_copies").should eq(0)
          count(home, "objects").should eq(objects_before)
        end
      end
    end
  end
end

describe "Burl::Fork::Child" do
  it "reads what the child printed, and the child's own sentence when it refuses" do
    with_scratch_path(".sh") do |ok|
      File.write(ok, %(#!/bin/sh\necho '{"fork":"'"$4"'","copy_id":"abc","root":"#{"a" * 64}","notes":3,"bytes":10}'\n))
      File.chmod(ok, 0o755)
      built = Burl::Fork::Child.build(ok, "/home.burl", "sid", "/dest.burl")
      built.copy_id.should eq("abc")
      built.root.should eq("a" * 64)
      built.note_count.should eq(3)
      built.path.should eq("/dest.burl")
    end
    with_scratch_path(".sh") do |refuses|
      File.write(refuses, "#!/bin/sh\necho 'burl-backend: tracing working -- 1 span(s) sent, 0 dropped' >&2\n" \
                          "echo 'burl-backend: this machine has not accepted \"Work\"s guidance' >&2\nexit 2\n")
      File.chmod(refuses, 0o755)
      expect_raises(Burl::Fork::Error, "this machine has not accepted \"Work\"s guidance") do
        Burl::Fork::Child.build(refuses, "/home.burl", "sid", "/dest.burl")
      end
    end
  end

  # Tracing prints as the child exits, so its line comes after the reason.
  it "gives the reason when tracing fails after it, whatever tracing prints" do
    Burl::Trace::Said.each do |said|
      with_scratch_path(".sh") do |refuses|
        File.write(refuses, "#!/bin/sh\necho 'burl-backend: the guidance is not accepted' >&2\n" \
                            "echo '#{Burl::Trace.line("burl-backend", said, "TlsVerifyFailed")}' >&2\nexit 2\n")
        File.chmod(refuses, 0o755)
        error = expect_raises(Burl::Fork::Error) { Burl::Fork::Child.build(refuses, "/home.burl", "sid", "/dest.burl") }
        error.message.should eq("the guidance is not accepted")
      end
    end
  end

  it "says the fork could not be written when tracing printed the only line" do
    with_scratch_path(".sh") do |refuses|
      File.write(refuses, "#!/bin/sh\necho 'burl-backend: tracing failing -- TlsVerifyFailed: x' >&2\nexit 2\n")
      File.chmod(refuses, 0o755)
      error = expect_raises(Burl::Fork::Error) { Burl::Fork::Child.build(refuses, "/home.burl", "sid", "/dest.burl") }
      error.message.should eq("the fork could not be written")
    end
  end

  it "says unavailable for a burl-backend too old to know --stamp" do
    with_scratch_path(".sh") do |old|
      File.write(old, "#!/bin/sh\necho 'burl-backend: unknown option \"--stamp=false\"; this command takes --children' >&2\nexit 2\n")
      File.chmod(old, 0o755)
      expect_raises(Burl::Fork::Child::Unavailable, /--stamp/) do
        Burl::Fork::Child.build(old, "/home.burl", "sid", "/dest.burl")
      end
    end
  end

  it "says unavailable for an executable that is not there" do
    expect_raises(Burl::Fork::Child::Unavailable) do
      Burl::Fork::Child.build("/nonexistent/burl-backend", "/home.burl", "sid", "/dest.burl")
    end
  end
end

# A fake child that waits, then hands over a fork built beforehand, so the
# host's route is exercised end to end without a built `burl-backend`.
private def with_fake_child_host(seconds : Float64, &)
  with_home_file do |path, sid|
    reading(path) do |home|
      id = Burl::Notes.new(home.db).resolve_stable_id(sid).not_nil!
      with_scratch_path do |prebuilt|
        built = Burl::Fork.build_only!(home, id, prebuilt)
        with_scratch_path(".sh") do |exe|
          reply = %({"copy_id":"#{built.copy_id}","root":"#{built.root}","notes":#{built.note_count},"bytes":#{built.bytes}})
          File.write(exe, "#!/bin/sh\nsleep #{seconds}\ncp '#{prebuilt}' \"$4\"\n" \
                          "echo '{\"fork\":\"'\"$4\"'\",#{reply[1..]}'\n")
          File.chmod(exe, 0o755)
          with_scratch_path(".spool") do |spool|
            Dir.mkdir_p(spool)
            gate = Burl::Serve::Gate.new
            host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, forks_enabled: true, fork_exe: exe)
            host.bind("127.0.0.1", 0)
            spawn { host.listen }
            Fiber.yield
            begin
              yield home, host, gate, sid, built
            ensure
              host.close
            end
          end
        end
      end
    end
  end
end

# The property is that the scheduler ran while the child built, not that
# any tick met a wall-clock budget: coverage instrumentation on a loaded
# box stretched the worst gap to 370 ms against a fixed 150 ms (burl-coverage,
# 2026-11-22). A host that built in this process holds the scheduler for
# the child's whole run, so its one gap is about the whole run; a host that
# does not has many short gaps. The verdict is therefore relative to how
# long the request took.
private def scheduler_kept_running?(gaps : Array(Time::Span), elapsed : Time::Span) : Bool
  gaps.size > 20 && gaps.max < elapsed / 2
end

describe "scheduler_kept_running?" do
  it "says a scheduler held for the whole run was not kept running" do
    gaps = [] of Time::Span
    spawn do
      last = Time.instant
      30.times do
        sleep 5.milliseconds
        now = Time.instant
        gaps << now - last
        last = now
      end
    end
    Fiber.yield
    started = Time.instant
    # Control: a fiber that spins for 600 ms is what building in this
    # process does to every other fiber.
    spin = Time.instant
    while Time.instant - spin < 600.milliseconds
    end
    until gaps.size >= 30
      sleep 5.milliseconds
    end
    elapsed = Time.instant - started
    gaps.max.should be > 300.milliseconds
    scheduler_kept_running?(gaps, elapsed).should be_false
  end

  it "says a scheduler that ticked throughout was kept running" do
    gaps = Array.new(200) { 5.milliseconds }
    gaps[10] = 370.milliseconds
    scheduler_kept_running?(gaps, 1200.milliseconds).should be_true
  end
end

# A phone names the copy its next pull replaces (`retire=`). Home forgets it
# only once the new fork is made: forgotten before a fork that was then
# refused, a copy the phone still held had no base here any more (plan 1507,
# BUG FORKREASON).
describe "retire= on a fork that is refused" do
  {Burl::Serve::Host::FORK_ROUTE, Burl::Serve::Host::SYNC_ROUTE}.each do |route|
    it "keeps the old copy's record until a new fork is made, on #{route}" do
      with_home_file do |path, sid|
        reading(path) do |home|
          id = Burl::Notes.new(home.db).resolve_stable_id(sid).not_nil!
          with_scratch_path do |old|
            held = Burl::Fork.write!(home, id, old, reason: Burl::Fork::SERVED_REASON, holder: Burl::Fork::CODE_HOLDER)
            with_scratch_path(".sh") do |exe|
              with_scratch_path(".spool") do |spool|
                Dir.mkdir_p(spool)
                File.write(exe, "#!/bin/sh\necho 'burl-backend: not today' >&2\nexit 2\n")
                File.chmod(exe, 0o755)
                gate = Burl::Serve::Gate.new
                host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, forks_enabled: true, fork_exe: exe)
                host.bind("127.0.0.1", 0)
                spawn { host.listen }
                Fiber.yield
                begin
                  ask = -> do
                    HTTP::Client.post("#{host.base_url}#{route}?note=#{sid}&retire=#{held.copy_id}&root=#{held.root}",
                      headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
                  end
                  refused = ask.call
                  refused.status_code.should eq(409)
                  refused.body.should contain("not today")
                  home.merkle.root_hash_named("fork:#{held.copy_id}").should eq(held.root)
                  Burl::Copies.published?(home.db, held.copy_id).should be_true

                  # The same request once the fork can be made: this one retires.
                  File.delete(exe)
                  made = ask.call
                  made.status_code.should eq(200)
                  made.headers[Burl::Serve::Host::RETIRED_HEADER].should eq("#{held.copy_id} forgotten")
                  Burl::Copies.published?(home.db, held.copy_id).should be_false
                ensure
                  host.close
                end
              end
            end
          end
        end
      end
    end
  end
end

describe "POST /fork with a child process" do
  it "keeps the scheduler running while the child builds, and records the fork" do
    with_fake_child_host(1.2) do |home, host, gate, sid, built|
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
      query = URI::Params.build { |p| p.add "note", sid }
      started = Time.instant
      response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::FORK_ROUTE}?#{query}",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
      elapsed = Time.instant - started
      running = false
      response.status_code.should eq(200)
      response.headers[Burl::Serve::Host::COPY_HEADER].should eq(built.copy_id)
      home.merkle.root_hash_named("fork:#{built.copy_id}").should eq(built.root)
      # The child slept 1.2 s. A host that built in this process would have
      # held the scheduler for that long; this one let 5 ms ticks run.
      scheduler_kept_running?(gaps, elapsed).should be_true, "gaps: #{gaps.size} ticks, max #{gaps.max.total_milliseconds} ms over #{elapsed.total_milliseconds} ms"
    end
  end

  it "builds in this process when the child cannot be started" do
    with_home_file do |path, sid|
      reading(path) do |home|
        gate = Burl::Serve::Gate.new
        with_scratch_path(".spool") do |spool|
          Dir.mkdir_p(spool)
          host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, forks_enabled: true,
            fork_exe: "/nonexistent/burl-backend")
          host.bind("127.0.0.1", 0)
          spawn { host.listen }
          Fiber.yield
          begin
            query = URI::Params.build { |p| p.add "note", sid }
            response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::FORK_ROUTE}?#{query}",
              headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
            response.status_code.should eq(200)
            count(home, "published_copies").should eq(1)
          ensure
            host.close
          end
        end
      end
    end
  end
end
