require "./spec_helper"
# Not reachable from `spec_helper`'s `require "../src/burl"`, which is the
# property `#the library ui links` below asserts rather than assumes.
require "../src/burl/serve"
require "../src/burl/cli"

# burl's first network surface, driven end to end over a real socket.
#
# **A listener on `127.0.0.1` with an ephemeral port, because the check
# sandbox has no other kind.** Measured on this host, 2026-09-04: a `nix`
# build sandbox has only `lo` -- TCP loopback binds, connects and
# transfers, while `IP_ADD_MEMBERSHIP` on `224.0.0.251` fails `ENODEV`
# and a datagram to the group fails `ENETUNREACH`. That is the whole
# reason ADR-0034 §8 reserves mDNS rather than building it, and the whole
# reason everything else here *is* tested: this suite needs no network to
# be present, only a kernel.
#
# Port `0` throughout. A spec that names a port is a spec that fails when
# somebody else on the machine is running one, and several worktrees run
# `nix flake check` here at once by design.
private def with_host(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(title: "Served", body: "one line", parent_id: nil)
    db.save

    gate = Burl::Serve::Gate.new
    # No log: a spec that printed a line per request would bury the
    # example names it is there to report.
    host = Burl::Serve::Host.new(db, gate, log: nil)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    # Let the listener's fiber reach `accept` before the first request.
    Fiber.yield

    begin
      yield db, host, gate
    ensure
      host.close
    end
  end
end

describe Burl::Serve do
  describe "the library ui/ links" do
    it "does not require the serve tree" do
      # ADR-0034 §6: "nothing listens by default" is established by the
      # server being absent from `packages.burl-ui`, not by a switch
      # inside it. `src/burl.cr` is what `ui/` pulls in as a `path:`
      # shard dependency, so this file is the boundary -- and a `require`
      # added here would move the socket into the desktop binary
      # silently, with every spec still green.
      #
      # Read off the source rather than off the type system, because a
      # spec suite requires everything and so can never observe what a
      # different binary left out.
      source = File.read(File.join(__DIR__, "..", "src", "burl.cr"))
      source.should_not match(/require ".\/serve/)
      source.should_not match(/require ".\/totp/)
    end

    it "reaches the serve tree only through the CLI" do
      cli = File.read(File.join(__DIR__, "..", "src", "burl", "cli.cr"))
      cli.should match(/require ".\/serve"/)
    end
  end

  describe Burl::Serve::Host do
    it "answers only the routes it names" do
      # The shape `mcp_spec.cr` uses for #149, one transport over. Both
      # answers to a conflict discard something somebody wrote, so a
      # route that drained or resolved would have to be somebody's
      # decision here rather than a drift -- and phase 2 is this endpoint
      # pointed the other way, not a second one.
      Burl::Serve::Host::ROUTES.should eq(["/roots", "/burl"])
      Burl::Serve::Host::ROUTES.each do |route|
        route.should_not match(/resolve|import|drain|upload|merge|conflict/i)
      end
    end

    it "binds loopback by default, so the typed verb still does not reach the LAN" do
      Burl::Serve::Host::DEFAULT_BIND.should eq("127.0.0.1")
      Socket::IPAddress.new(Burl::Serve::Host::DEFAULT_BIND, 0).loopback?.should be_true
    end

    it "refuses a request with no code" do
      with_host do |_db, host, _gate|
        response = HTTP::Client.get("#{host.base_url}/burl")
        response.status_code.should eq(401)
      end
    end

    it "refuses a wrong code" do
      with_host do |_db, host, gate|
        wrong = gate.code == "000000" ? "111111" : "000000"
        response = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => wrong})
        response.status_code.should eq(401)
      end
    end

    it "refuses a route it does not have, even with the right code" do
      with_host do |_db, host, gate|
        response = HTTP::Client.get("#{host.base_url}/",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        response.status_code.should eq(404)
      end
    end

    it "refuses anything that is not a GET, before it looks at the code" do
      with_host do |_db, host, gate|
        response = HTTP::Client.post("#{host.base_url}/burl", body: "hello",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        response.status_code.should eq(405)
      end
    end

    it "serves the root set without moving the database" do
      with_host do |db, host, gate|
        before = File.size(db.path)
        response = HTTP::Client.get("#{host.base_url}/roots",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        response.status_code.should eq(200)

        parsed = JSON.parse(response.body)
        parsed["live"].as_s.should eq(db.merkle.root_hash)
        parsed["roots"].as_a.size.should eq(db.merkle.roots.size)
        parsed["roots"].as_a.map(&.["hash"].as_s).should contain(db.merkle.root_hash)

        File.size(db.path).should eq(before)
      end
    end

    it "serves a complete .burl that opens as a database" do
      with_host do |db, host, gate|
        response = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        response.status_code.should eq(200)
        response.headers[Burl::Serve::Host::DIGEST_HEADER]?.should_not be_nil
        response.headers[Burl::Serve::Host::ROOT_HEADER]?.should eq(db.merkle.root_hash)

        body = response.body
        Digest::SHA256.hexdigest(body).should eq(response.headers[Burl::Serve::Host::DIGEST_HEADER])

        with_scratch_path do |path|
          File.write(path, body)
          fetched = Burl::Database.open(path)
          begin
            fetched.db.scalar("SELECT count(*) FROM notes").as(Int64).should eq(1)
            # ADR-0034 §2: the relationship is the intersection, and it is
            # non-empty by construction the moment the snapshot is taken.
            mine = db.merkle.roots.map(&.hash).to_set
            theirs = fetched.merkle.roots.map(&.hash)
            theirs.any? { |hash| mine.includes?(hash) }.should be_true
          ensure
            fetched.close
          end
        end
      end
    end

    it "writes nothing to the served database -- no lineage, no pin" do
      # The consequence of ADR-0034 §2 that makes phase 1 safe to run:
      # `#publish_copy_to` would mint a `published_copies` row and a
      # `fork:<id>` GC pin per request, so an authenticated fetch would
      # be a durable write with unbounded retention on somebody else's
      # file. `#publish_snapshot_to` mints neither.
      with_host do |db, host, gate|
        copies_before = db.published_copies.size
        roots_before = db.merkle.roots.size

        3.times do
          response = HTTP::Client.get("#{host.base_url}/burl",
            headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
          response.status_code.should eq(200)
        end

        db.published_copies.size.should eq(copies_before)
        db.merkle.roots.size.should eq(roots_before)
        db.merkle.roots.map(&.name).any?(&.starts_with?("fork:")).should be_false
      end
    end

    it "leaves no snapshot behind in the spool" do
      # Unlinked while open, so a crash mid-transfer cannot leave a
      # second copy of somebody's database in a temporary directory.
      with_test_db do |db|
        spool = File.tempname("burl-spec-spool", "")
        Dir.mkdir_p(spool)
        begin
          gate = Burl::Serve::Gate.new
          host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil)
          host.bind("127.0.0.1", 0)
          spawn { host.listen }
          Fiber.yield
          begin
            HTTP::Client.get("#{host.base_url}/burl",
              headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
            Dir.children(spool).should be_empty
          ensure
            host.close
          end
        ensure
          FileUtils.rm_rf(spool)
        end
      end
    end
  end

  describe Burl::Serve::Gate do
    it "admits the code it is showing" do
      gate = Burl::Serve::Gate.new
      gate.admit(gate.code).should eq(Burl::Serve::Gate::Verdict::Admitted)
    end

    it "denies a wrong code and counts it" do
      gate = Burl::Serve::Gate.new
      wrong = gate.code == "000000" ? "111111" : "000000"
      gate.admit(wrong).should eq(Burl::Serve::Gate::Verdict::Denied)
      gate.failures.should eq(1)
    end

    it "denies a missing code without raising" do
      gate = Burl::Serve::Gate.new
      gate.admit(nil).should eq(Burl::Serve::Gate::Verdict::Denied)
    end

    it "burns the step after MAX_ATTEMPTS failures, right code included" do
      # The load-bearing assertion of this file. Six digits is a 10^6
      # space and the window is three steps wide, so without a limit a
      # LAN guesser walks it in minutes -- and with one honest client,
      # deleting the limit changes nothing anybody can observe, which is
      # exactly the shape of ADR-0015's `wal_autocheckpoint=0`.
      gate = Burl::Serve::Gate.new
      at = Time.utc
      wrong = gate.code(at) == "000000" ? "111111" : "000000"

      Burl::Serve::Gate::MAX_ATTEMPTS.times do
        gate.admit(wrong, at).should eq(Burl::Serve::Gate::Verdict::Denied)
      end
      gate.admit(wrong, at).should eq(Burl::Serve::Gate::Verdict::Throttled)
      gate.admit(gate.code(at), at).should eq(Burl::Serve::Gate::Verdict::Throttled)
    end

    it "forgives the next step, because the counter is keyed on the code" do
      gate = Burl::Serve::Gate.new
      at = Time.utc
      later = at + (Burl::Totp::STEP_SECONDS + 1).seconds
      wrong = gate.code(at) == "000000" ? "111111" : "000000"

      Burl::Serve::Gate::MAX_ATTEMPTS.times { gate.admit(wrong, at) }
      gate.admit(wrong, at).should eq(Burl::Serve::Gate::Verdict::Throttled)
      gate.admit(gate.code(later), later).should eq(Burl::Serve::Gate::Verdict::Admitted)
    end

    it "throttles the server's own route, not only the gate" do
      with_host do |_db, host, gate|
        wrong = gate.code == "000000" ? "111111" : "000000"
        headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => wrong}
        Burl::Serve::Gate::MAX_ATTEMPTS.times do
          HTTP::Client.get("#{host.base_url}/roots", headers: headers).status_code.should eq(401)
        end
        HTTP::Client.get("#{host.base_url}/roots", headers: headers).status_code.should eq(429)
      end
    end

    it "keeps a secret nobody else generated" do
      Burl::Serve::Gate.new.secret.should_not eq(Burl::Serve::Gate.new.secret)
    end
  end

  describe Burl::Serve::Client do
    it "fetches, verifies and renames into place" do
      with_host do |db, host, gate|
        with_scratch_path do |path|
          Burl::Serve::Client.fetch(host.base_url, gate.code, path).should eq(path)
          File.exists?(path).should be_true
          # No leftovers: the download goes to a dot-prefixed sibling and
          # is renamed, so a caller watching the directory sees a whole
          # `.burl` or nothing.
          Dir.children(File.dirname(path)).select(&.starts_with?(".#{File.basename(path)}"))
            .should be_empty

          fetched = Burl::Database.open(path)
          begin
            fetched.db.scalar("SELECT count(*) FROM notes").as(Int64)
              .should eq(db.db.scalar("SELECT count(*) FROM notes").as(Int64))
          ensure
            fetched.close
          end
        end
      end
    end

    it "refuses to overwrite an existing destination" do
      with_host do |_db, host, gate|
        with_scratch_path do |path|
          File.write(path, "somebody's work")
          expect_raises(Burl::Serve::Client::Refused, /already exists/) do
            Burl::Serve::Client.fetch(host.base_url, gate.code, path)
          end
          File.read(path).should eq("somebody's work")
        end
      end
    end

    it "carries the host's own sentence out of a refusal" do
      with_host do |_db, host, _gate|
        with_scratch_path do |path|
          expect_raises(Burl::Serve::Client::Refused, /401/) do
            Burl::Serve::Client.fetch(host.base_url, "000000", path)
          end
          File.exists?(path).should be_false
        end
      end
    end

    it "reads the root set and intersects it locally" do
      # The caller intersects, not the host -- which is what makes the
      # rule derived rather than asserted: neither end has to be trusted
      # to answer a question about the other.
      with_host do |db, host, gate|
        answer = Burl::Serve::Client.roots(host.base_url, gate.code)
        answer.live.should eq(db.merkle.root_hash)

        shared = answer.shared_with(db.merkle.roots.map(&.hash))
        shared.map(&.hash).should contain(db.merkle.root_hash)

        answer.shared_with(["0" * 64]).should be_empty
      end
    end
  end

  # `Burl::CLI.run` is a function of an `argv` and two `IO`s, so none of
  # this spawns a process -- the same property `cli_spec.cr` relies on.
  # `serve` itself is not run here: it blocks until interrupted by
  # design, and everything it does before blocking is `Host`'s, which the
  # examples above drive directly.
  describe Burl::CLI do
    it "names the network verbs in its usage" do
      stderr = IO::Memory.new
      Burl::CLI.run([] of String, IO::Memory.new, stderr).should eq(Burl::CLI::REFUSED)
      stderr.to_s.should contain("burl-backend serve PATH")
      stderr.to_s.should contain("burl-backend fetch URL DESTINATION")
      stderr.to_s.should contain("burl-backend roots URL")
    end

    it "refuses fetch without a code, and writes nothing to stdout" do
      stdout, stderr = IO::Memory.new, IO::Memory.new
      with_scratch_path do |path|
        Burl::CLI.run(["fetch", "http://127.0.0.1:1", path], stdout, stderr)
          .should eq(Burl::CLI::REFUSED)
        stderr.to_s.should contain("--code")
        stdout.to_s.should be_empty
        File.exists?(path).should be_false
      end
    end

    it "turns a port it cannot take into one line, not a backtrace" do
      # The most likely way `serve` fails, and nothing to do with burl:
      # a port already taken, or one under 1024 without the privilege.
      # `Socket::BindError` joins the rescue for `CheckpointBusy`'s
      # reason -- it is a fact about the world, and its own message
      # already says what happened.
      taken = TCPServer.new("127.0.0.1", 0)
      begin
        with_test_db do |db|
          stdout, stderr = IO::Memory.new, IO::Memory.new
          Burl::CLI.run(
            ["serve", db.path, "--port=#{taken.local_address.port}"], stdout, stderr)
            .should eq(Burl::CLI::REFUSED)
          stderr.to_s.lines.size.should eq(1)
        end
      ensure
        taken.close
      end
    end

    it "refuses a flag nobody defined rather than ignoring it" do
      stdout, stderr = IO::Memory.new, IO::Memory.new
      Burl::CLI.run(["serve", "x.burl", "--listen=0.0.0.0"], stdout, stderr)
        .should eq(Burl::CLI::REFUSED)
      stderr.to_s.should contain("unknown option")
    end

    it "fetches a snapshot and says what it verified" do
      with_host do |_db, host, gate|
        with_scratch_path do |path|
          stdout, stderr = IO::Memory.new, IO::Memory.new
          Burl::CLI.run(["fetch", host.base_url, path, "--code=#{gate.code}"], stdout, stderr)
            .should eq(Burl::CLI::OK)
          stdout.to_s.should contain("sha256 verified")
          stderr.to_s.should be_empty
          File.exists?(path).should be_true
        end
      end
    end

    it "turns a host's refusal into one line on stderr" do
      with_host do |_db, host, _gate|
        with_scratch_path do |path|
          stdout, stderr = IO::Memory.new, IO::Memory.new
          Burl::CLI.run(["fetch", host.base_url, path, "--code=000000"], stdout, stderr)
            .should eq(Burl::CLI::REFUSED)
          stderr.to_s.lines.size.should eq(1)
          stderr.to_s.should contain("401")
          stdout.to_s.should be_empty
        end
      end
    end

    it "lists a host's roots" do
      with_host do |db, host, gate|
        stdout, stderr = IO::Memory.new, IO::Memory.new
        Burl::CLI.run(["roots", host.base_url, "--code=#{gate.code}"], stdout, stderr)
          .should eq(Burl::CLI::OK)
        stdout.to_s.should contain(db.merkle.root_hash[0, 12])
        stdout.to_s.should contain("root(s)")
      end
    end
  end
end
