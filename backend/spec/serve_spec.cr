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

# A destination plus whatever a half-finished fetch parked beside it.
# `with_scratch_path` removes the path it names and nothing else, and a
# resumable fetch deliberately leaves two siblings behind, so a spec that
# used it alone would leak a `.part` per example into the temporary
# directory.
private def with_fetch_path(&)
  with_scratch_path do |path|
    begin
      yield path
    ensure
      Burl::Serve::Client.discard_partial(path)
    end
  end
end

# A socket that says exactly what it is told to say, so the client's
# failure paths can be driven at all.
#
# `Burl::Serve::Host` is incapable of the answers below -- a body shorter
# than its `Content-Length`, a digest that does not match the bytes -- and
# that is the point: the two branches being tested are the ones that exist
# because *some other* host, or a network, can do those things. Driving
# them through the real server would mean adding a way to make it lie.
private def with_raw_host(head : String, body : Bytes, &)
  server = TCPServer.new("127.0.0.1", 0)
  spawn do
    while (socket = server.accept?)
      begin
        # Read the request off the socket before answering: a client that
        # is still writing its headers into a closed socket gets an
        # `EPIPE` rather than the response under test.
        while (line = socket.gets)
          break if line.strip.empty?
        end
        socket << head
        socket.write(body)
        socket.flush
      rescue
        # A client that hung up first is the case half of these examples
        # are deliberately creating.
      ensure
        socket.close rescue nil
      end
    end
  end
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{server.local_address.port}"
  ensure
    server.close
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

    it "publishes byte-identical snapshots, which is what makes If-Range sound" do
      # The assumption resumption rests on, asserted rather than trusted.
      # `If-Range` is only safe with a **strong** validator, ours is the
      # snapshot's SHA-256, and a snapshot is republished per request --
      # so if two publications of one database state differed, a resumed
      # transfer would splice two files into one that opens and is wrong.
      #
      # ADR-0017 made the polyglot tail a pure function of the notes and
      # ADR-0034's consequences state the result; this is the first thing
      # that depends on it being true.
      with_host do |_db, host, gate|
        headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
        first = HTTP::Client.get("#{host.base_url}/burl", headers: headers)
        second = HTTP::Client.get("#{host.base_url}/burl", headers: headers)

        first.headers["ETag"].should eq(second.headers["ETag"])
        first.headers["ETag"].should eq(%("#{first.headers[Burl::Serve::Host::DIGEST_HEADER]}"))
        first.body.should eq(second.body)
        first.headers["Accept-Ranges"].should eq("bytes")
      end
    end

    it "answers a byte range with 206 and the slice that was asked for" do
      with_host do |_db, host, gate|
        headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
        whole = HTTP::Client.get("#{host.base_url}/burl", headers: headers)
        size = whole.body.bytesize
        start = size // 3

        ranged = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{
            Burl::Serve::Host::CODE_HEADER => gate.code,
            "Range"                        => "bytes=#{start}-",
          })
        ranged.status_code.should eq(206)
        ranged.headers["Content-Range"].should eq("bytes #{start}-#{size - 1}/#{size}")
        ranged.body.bytesize.should eq(size - start)
        # Byte slices, not `String#[]`: a `.burl` is binary and string
        # indices are character indices, which agree with byte offsets
        # only until the first byte over 0x7f.
        ranged.body.to_slice.should eq(whole.body.to_slice[start, size - start])
        # The digest header stays the *whole* snapshot's, because that is
        # what the client will have to check once it has assembled one.
        ranged.headers[Burl::Serve::Host::DIGEST_HEADER]
          .should eq(whole.headers[Burl::Serve::Host::DIGEST_HEADER])
      end
    end

    it "answers a closed range and a suffix range" do
      with_host do |_db, host, gate|
        headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
        whole = HTTP::Client.get("#{host.base_url}/burl", headers: headers)
        size = whole.body.bytesize

        closed = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{
            Burl::Serve::Host::CODE_HEADER => gate.code, "Range" => "bytes=10-19",
          })
        closed.status_code.should eq(206)
        closed.headers["Content-Range"].should eq("bytes 10-19/#{size}")
        closed.body.bytesize.should eq(10)
        closed.body.to_slice.should eq(whole.body.to_slice[10, 10])

        suffix = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{
            Burl::Serve::Host::CODE_HEADER => gate.code, "Range" => "bytes=-64",
          })
        suffix.status_code.should eq(206)
        suffix.headers["Content-Range"].should eq("bytes #{size - 64}-#{size - 1}/#{size}")
        suffix.body.to_slice.should eq(whole.body.to_slice[size - 64, 64])
      end
    end

    it "refuses a range past the end with 416, and says how long the file is" do
      with_host do |_db, host, gate|
        headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
        size = HTTP::Client.get("#{host.base_url}/burl", headers: headers).body.bytesize

        response = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{
            Burl::Serve::Host::CODE_HEADER => gate.code, "Range" => "bytes=#{size + 1}-",
          })
        response.status_code.should eq(416)
        response.headers["Content-Range"].should eq("bytes */#{size}")
      end
    end

    it "sends the whole file when If-Range does not match" do
      # RFC 9110 §13.1.5, and the direction this design is allowed to
      # fail in: a validator that changed when it should not have costs a
      # restart, and a validator that stayed the same when the bytes
      # changed would splice. Only the first is reachable here.
      with_host do |_db, host, gate|
        headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
        whole = HTTP::Client.get("#{host.base_url}/burl", headers: headers)

        response = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{
            Burl::Serve::Host::CODE_HEADER => gate.code,
            "Range"                        => "bytes=100-",
            "If-Range"                     => %("#{"0" * 64}"),
          })
        response.status_code.should eq(200)
        response.body.bytesize.should eq(whole.body.bytesize)
      end
    end

    it "ignores a Range it does not understand rather than failing on it" do
      with_host do |_db, host, gate|
        headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
        size = HTTP::Client.get("#{host.base_url}/burl", headers: headers).body.bytesize

        {"pages=1-2", "bytes=0-1,4-5", "bytes=zero-", "bytes=-"}.each do |spec|
          response = HTTP::Client.get("#{host.base_url}/burl",
            headers: HTTP::Headers{
              Burl::Serve::Host::CODE_HEADER => gate.code, "Range" => spec,
            })
          response.status_code.should eq(200)
          response.body.bytesize.should eq(size)
        end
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
          done = Burl::Serve::Client.fetch(host.base_url, gate.code, path)
          done.path.should eq(path)
          done.resumed?.should be_false
          done.bytes.should eq(File.size(path))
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

    it "resumes an interrupted transfer rather than starting over" do
      with_host do |_db, host, gate|
        whole = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        bytes = whole.body.to_slice
        half = bytes.size // 2

        head = String.build do |io|
          io << "HTTP/1.1 200 OK\r\n"
          io << "Content-Length: #{bytes.size}\r\n"
          io << "ETag: #{whole.headers["ETag"]}\r\n"
          io << "Accept-Ranges: bytes\r\n"
          io << Burl::Serve::Host::DIGEST_HEADER << ": "
          io << whole.headers[Burl::Serve::Host::DIGEST_HEADER] << "\r\n\r\n"
        end

        with_fetch_path do |path|
          # Half a file, promised as a whole one, then the socket closes.
          with_raw_host(head, bytes[0, half]) do |url|
            expect_raises(Burl::Serve::Client::Incomplete, /#{half} of #{bytes.size} bytes/) do
              Burl::Serve::Client.fetch(url, gate.code, path)
            end
          end

          # Kept, and readable as a resume point without opening it.
          File.exists?(path).should be_false
          partial = Burl::Serve::Client.partial_path(path)
          File.size(partial).should eq(half)
          Burl::Serve::Client.parked(path)
            .should eq({have: half.to_i64, length: bytes.size.to_i64})

          # And the real host finishes it, over a range.
          done = Burl::Serve::Client.fetch(host.base_url, gate.code, path)
          done.resumed?.should be_true
          done.resumed_from.should eq(half)
          done.bytes.should eq(bytes.size)
          File.exists?(partial).should be_false
          File.exists?("#{partial}.meta").should be_false

          # The digest covers the assembled file, not the half that
          # arrived second -- which is the one thing a resume can get
          # subtly, silently wrong.
          File.open(path, "rb") { |f| f.gets_to_end.to_slice }.should eq(bytes)
          Burl::Database.open(path).tap(&.close)
        end
      end
    end

    it "starts over when the host's file moved under a resume" do
      # `If-Range` on a snapshot whose ETag no longer matches: the host
      # sends 200 with the whole representation and the client must throw
      # away what it had rather than append to it. Getting this wrong
      # produces a file that opens and is wrong, which is the failure
      # ADR-0034 §9 exists to prevent.
      with_host do |db, host, gate|
        whole = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        bytes = whole.body.to_slice
        half = bytes.size // 2

        head = String.build do |io|
          io << "HTTP/1.1 200 OK\r\nContent-Length: #{bytes.size}\r\n"
          io << "ETag: #{whole.headers["ETag"]}\r\n"
          io << Burl::Serve::Host::DIGEST_HEADER << ": "
          io << whole.headers[Burl::Serve::Host::DIGEST_HEADER] << "\r\n\r\n"
        end

        with_fetch_path do |path|
          with_raw_host(head, bytes[0, half]) do |url|
            expect_raises(Burl::Serve::Client::Incomplete) do
              Burl::Serve::Client.fetch(url, gate.code, path)
            end
          end

          # Now the served database moves, so the parked ETag is stale.
          Burl::Notes.new(db.db).create(title: "Later", body: "and more", parent_id: nil)
          db.save

          done = Burl::Serve::Client.fetch(host.base_url, gate.code, path)
          done.resumed?.should be_false
          File.size(path).should eq(done.bytes)
          opened = Burl::Database.open(path)
          begin
            opened.db.scalar("SELECT count(*) FROM notes").as(Int64).should eq(2)
          ensure
            opened.close
          end
        end
      end
    end

    it "discards a partial whose bytes cannot hash correctly" do
      # The opposite disposal to the one above, and the reason the two
      # errors are different classes. Bytes that are wrong can never be
      # resumed into a right answer, so keeping them would make every
      # later attempt fail identically while looking like a bad network.
      with_host do |_db, host, gate|
        whole = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        bytes = whole.body.to_slice
        head = String.build do |io|
          io << "HTTP/1.1 200 OK\r\nContent-Length: #{bytes.size}\r\n"
          io << "ETag: \"#{"0" * 64}\"\r\n"
          io << Burl::Serve::Host::DIGEST_HEADER << ": " << "0" * 64 << "\r\n\r\n"
        end

        with_fetch_path do |path|
          with_raw_host(head, bytes) do |url|
            expect_raises(Burl::Serve::Client::Corrupt, /does not match/) do
              Burl::Serve::Client.fetch(url, gate.code, path)
            end
          end
          File.exists?(Burl::Serve::Client.partial_path(path)).should be_false
          Burl::Serve::Client.parked(path).should be_nil
          File.exists?(path).should be_false
        end
      end
    end

    it "leaves an earlier partial alone when the host simply says no" do
      # A 401 is evidence about this attempt and none at all about bytes
      # a previous one already verified the length of.
      with_host do |_db, host, gate|
        with_fetch_path do |path|
          partial = Burl::Serve::Client.partial_path(path)
          File.write(partial, "half a database")
          File.write("#{partial}.meta", {"etag" => %("x"), "length" => 999}.to_json)

          expect_raises(Burl::Serve::Client::Refused, /401/) do
            Burl::Serve::Client.fetch(host.base_url, "000000", path)
          end
          File.read(partial).should eq("half a database")
        end
      end
    end

    it "refuses to write a partial another fetch is holding" do
      # A predictable partial name is what makes resuming possible and
      # what makes two concurrent fetches collide; the `flock` is the
      # same tool `Database` uses one directory over, and whoever is
      # second is refused rather than both being half right.
      with_host do |_db, host, gate|
        with_fetch_path do |path|
          partial = Burl::Serve::Client.partial_path(path)
          holder = File.open(partial, "a+")
          begin
            holder.flock_exclusive(blocking: false)
            expect_raises(Burl::Serve::Client::Refused, /already writing/) do
              Burl::Serve::Client.fetch(host.base_url, gate.code, path)
            end
          ensure
            holder.close
          end
          File.exists?(path).should be_false
        end
      end
    end

    it "starts over on request, discarding what was parked" do
      with_host do |_db, host, gate|
        with_fetch_path do |path|
          partial = Burl::Serve::Client.partial_path(path)
          File.write(partial, "not this file")
          File.write("#{partial}.meta", {"etag" => %("x"), "length" => 999}.to_json)

          Burl::Serve::Client.discard_partial(path).should be_true
          Burl::Serve::Client.parked(path).should be_nil

          done = Burl::Serve::Client.fetch(host.base_url, gate.code, path)
          done.resumed?.should be_false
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

    it "says it is resuming, and says it is starting over" do
      with_host do |_db, host, gate|
        with_fetch_path do |path|
          partial = Burl::Serve::Client.partial_path(path)
          File.write(partial, "not this file")
          File.write("#{partial}.meta", {"etag" => %("x"), "length" => 999}.to_json)

          stdout, stderr = IO::Memory.new, IO::Memory.new
          Burl::CLI.run(
            ["fetch", host.base_url, path, "--code=#{gate.code}", "--resume=false"],
            stdout, stderr).should eq(Burl::CLI::OK)
          stdout.to_s.should contain("discarded a partial fetch")
          stdout.to_s.should contain("sha256 verified")
          stderr.to_s.should be_empty
        end
      end
    end

    it "names --resume in its usage, because a parked partial is a file somebody finds" do
      stderr = IO::Memory.new
      Burl::CLI.run([] of String, IO::Memory.new, stderr).should eq(Burl::CLI::REFUSED)
      stderr.to_s.should contain("--resume=true|false")
      stderr.to_s.should contain(".part")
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
