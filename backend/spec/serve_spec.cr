require "./spec_helper"
# Not reachable from `spec_helper`'s `require "../src/burl"`, which is the
# property `#the library ui links` below asserts rather than assumes.
require "../src/burl/serve"
require "../src/burl/cli"
require "./support/raw_host"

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
private def with_host(gate : Burl::Serve::Gate = Burl::Serve::Gate.new, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(title: "Served", body: "one line", parent_id: nil)
    db.save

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

# A gate that answers every request as if it arrived at `at`. The host
# asks the gate with the time each request lands, and the gate counts
# failures per TOTP step, so an example whose requests cross a step
# boundary has its count start again in the new step: a slow run then got
# 401 where it expected 429, and could meet a code the new step accepts
# (plan 281, the throttle example). Pinned, the example stays in one step
# however long its requests take.
private class PinnedGate < Burl::Serve::Gate
  def initialize(@at : Time)
    super()
  end

  def admit(code : String?, at : Time = Time.utc, use_up : Bool = false) : Burl::Serve::Gate::Verdict
    super(code, @at, use_up)
  end
end

# A code the gate refuses whenever the request lands. `Totp.valid?`
# accepts the codes of the step either side of the one current at the
# request (`SKEW_STEPS`), and a step boundary can fall between reading
# `at` here and the request arriving, so steps -2..+2 around `at` are all
# excluded: ruling out only the current code (this spec's construction
# until 2026-10-14) let `000000` collide with a neighbour's code, about 2
# in 10^6 runs (plan 281's serve flake; the collision is pinned below).
private def wrong_code(gate : Burl::Serve::Gate, at : Time = Time.utc) : String
  step = Burl::Totp.counter_at(at)
  window = (-2..2).map { |d| Burl::Totp.at_counter(gate.secret, step + d) }
  (0..999_999).each do |n|
    candidate = n.to_s.rjust(Burl::Totp::DIGITS, '0')
    return candidate unless window.includes?(candidate)
  end
  raise "every six-digit code is in a five-step window"
end

# The headers a browser holds after signing in: a code traded for the
# session cookie at `POST /session`.
private def signed_in_cookie(host, gate) : HTTP::Headers
  exchange = HTTP::Client.post("#{host.base_url}/session", form: {"code" => gate.code})
  token = exchange.cookies[Burl::Serve::Host::SESSION_COOKIE].value
  HTTP::Headers{"Cookie" => "#{Burl::Serve::Host::SESSION_COOKIE}=#{token}"}
end

# One import token, minted the way the page mints it -- by following the
# link -- and read back out of the 302. It keeps the `?key=` that follows
# the token, as a burl on 1.84.0 does.
private def minted_token(host, gate) : String
  location = HTTP::Client.get("#{host.base_url}/import-link", headers: signed_in_cookie(host, gate)).headers["Location"]
  location.split('/').last
end

# A config directory that is not the person's own.
#
# **This is not tidiness, it is a bug that already happened.** `HostKey`
# and `KnownHosts` live beside `device_id` under
# `${XDG_CONFIG_HOME:-~/.config}/burl`, and the first run of these specs
# without this helper wrote a real `serve_host_key` and a real
# `known_hosts` into the author's home directory -- the `serve` example
# below reaches `HostKey.load` before it ever reaches the bind it is
# testing, and every CLI network verb pins what it connected to. Any
# example that runs a CLI network verb, or `Client.authenticate`, has to
# be inside one of these.
private def with_config(&)
  base = File.tempname("burl-spec-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield base
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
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

# Two related databases with one machine serving the second: home, a
# snapshot of home that then grew a note of its own, and a socket in front
# of it.
#
# `publish_snapshot_to` rather than `publish_copy_to`, deliberately. A
# published *copy* is stamped -- a `published_copies` row and a `fork:`
# pin -- and `Import` would then take its stamped fast path, which is
# exactly the path a network handoff does not take (ADR-0034 §3). A
# snapshot is unstamped, so everything below goes through
# `Import.discover_base` the way a real pull does.
private def with_pair(&)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(title: "Shared", body: "before the fork", parent_id: nil)
    home.save

    with_scratch_path do |theirs_path|
      home.publish_snapshot_to(theirs_path)
      theirs = Burl::Database.open(theirs_path)
      begin
        Burl::Notes.new(theirs.db).create(
          title: "Only theirs", body: "written after the fork", parent_id: nil)
        theirs.save

        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(theirs, gate, log: nil)
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          yield home, theirs, host, gate
        ensure
          host.close
        end
      ensure
        theirs.close
      end
    end
  end
end

# A host with receiving switched on, and `home` -- its owner's live
# database -- already holding a note nobody else has, so a spec can
# tell a drain actually ran rather than merely returned 200.
private def with_receiving_host(max_receive_bytes : Int64 = Burl::Serve::Host::MAX_RECEIVE_BYTES, &)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(title: "Home note", body: "before anything arrives", parent_id: nil)
    home.save

    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(home, gate, log: nil,
      receive_enabled: true, max_receive_bytes: max_receive_bytes)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield home, host, gate
    ensure
      host.close
    end
  end
end

# A snapshot of `home` that has since grown a note of its own -- the
# bytes a real sending device would hold. `home.publish_snapshot_to`
# rather than `publish_copy_to`, on `with_pair`'s own reasoning above:
# an unstamped snapshot forces the drain through `discover_base` rather
# than a stamped fast path, which is the path a real network handoff
# takes. Read back with `gets_to_end` on a binary open, the same idiom
# "records nothing about the host, and mints no lineage" (below) already
# uses to treat a whole `.burl` as bytes rather than text.
private def related_upload(home : Burl::Database) : Bytes
  with_scratch_path do |theirs_path|
    home.publish_snapshot_to(theirs_path)
    theirs = Burl::Database.open(theirs_path)
    begin
      Burl::Notes.new(theirs.db).create(title: "Sent back", body: "from the other device", parent_id: nil)
      theirs.save
    ensure
      theirs.close
    end
    File.open(theirs_path, "rb") { |file| file.gets_to_end }.to_slice
  end
end

describe Burl::Serve do
  describe "the library ui/ links" do
    it "does not require the serve tree through burl.cr" do
      # ADR-0034 §6, amended 2026-09-06 for #394: `src/burl.cr` -- what
      # `ui/`'s shard depends on -- staying free of `./serve`/`./totp` is
      # no longer "nothing listens by default is established by
      # construction" on its own (that stopped being true the day
      # `ui/src/ui.cr` gained its own require, below), but it is still
      # load-bearing in a narrower way: it is what keeps the socket from
      # entering the desktop binary *by accident*, as a side effect of
      # some unrelated file requiring more of `burl.cr` than it meant to.
      # A `require` added here would still be a silent widening, just not
      # the only door any more.
      #
      # Read off the source rather than off the type system, because a
      # spec suite requires everything and so can never observe what a
      # different binary left out.
      source = File.read(File.join(__DIR__, "..", "src", "burl.cr"))
      source.should_not match(/require ".\/serve/)
      source.should_not match(/require ".\/totp/)
    end

    it "reaches the serve tree through the CLI and the UI, and nowhere else named here" do
      # This example used to be titled "...only through the CLI", and
      # that title went false the moment #394 gave `burl-ui` its own
      # door -- ADR-0025's own lesson, applied to this file: a guarantee
      # that changed and left its spec's name asserting the old one is
      # worse than not having the spec, because the green checkmark keeps
      # claiming a property the binary no longer has by itself. This is
      # the two-file version of ADR-0034 §6's 2026-09-06 amendment: not
      # "no second door", but "exactly these two, and a spec that fails
      # the day a third one opens without anybody deciding to."
      cli = File.read(File.join(__DIR__, "..", "src", "burl", "cli.cr"))
      cli.should match(/require ".\/serve"/)
      # The UI half of "exactly these two doors" is asserted in
      # `ui/spec/serve_require_spec.cr`, not here, and the reason is the
      # derivation rather than taste: `checks.burl-backend-spec`'s source
      # is narrowed to `backend/`, so a `File.read` reaching into `ui/`
      # passes outside nix and fails in the sandbox with
      # `File::NotFoundError` -- which is exactly what it did. A spec that
      # only runs where somebody happens to have the whole tree is a spec
      # the gate cannot enforce.
    end

    it "constructs a Serve::Host only in the files ADR-0034 §6 names" do
      # The router (plan 1629) is a third thing that builds a `Host`, one
      # per attached notebook, started by the CLI's `router` verb in
      # `cli.cr` and building them in `router/hosts.cr`. The requires
      # above cannot see that: a file that is already inside the serve
      # tree can call `Host.new` without a new door. So this counts the
      # call sites themselves. A file that gains one fails here, and the
      # fix is to amend §6, not to add the file to the list.
      constructors = Dir.glob(File.join(__DIR__, "..", "src", "**", "*.cr")).sort.select do |path|
        File.read(path).each_line.any? do |line|
          !line.lstrip.starts_with?('#') && line.matches?(/\bHost\.new\(/)
        end
      end
      constructors.map { |path| File.basename(path) }.should eq(["cli.cr", "hosts.cr"])
    end
  end

  describe Burl::Serve::Host do
    it "answers only the routes it names" do
      # The shape `mcp_spec.cr` uses for #149, one transport over. Both
      # answers to a conflict discard something somebody wrote, so a
      # route that drained or resolved would have to be somebody's
      # decision here rather than a drift -- and phase 2 is this endpoint
      # pointed the other way, not a second one, was true until #448
      # asked for the other direction on purpose (see ADR-0034's own
      # 2026-09-07 §3/§5/§11 amendment). What #149 still guards is
      # narrower and unmoved: a drain **queues**, and nothing here
      # resolves what it queues.
      #
      # `/file/:hash` was that decision, made once (#337, ADR-0038): a
      # by-hash fetch is a read, it moves bytes in the same direction the
      # other three do, and it discloses strictly less than `/burl`
      # already does behind the same gate.
      #
      # `/` grew the table (#437, ADR-0034's 2026-09-07 amendment) --
      # `GET`, gated, and a read: a code-entry form to anyone, and, once
      # admitted, a download link and an upload form (`Web.home_page`,
      # #448's own same-day correction of what this page answers -- see
      # ADR-0034 §12).
      #
      # `POST /session` and `POST /receive` (#448) are both in this
      # table now, and the name filter below is a second, weaker layer
      # rather than the guard -- #448's own scoping found that a route
      # named around the filter's words would have sailed past it
      # unnoticed, which is why "answers only the routes it names" is
      # asserted twice below: this table, and then that dispatch cannot
      # answer a `POST` outside `NON_GET_ROUTES` (next example).
      #
      # `/import-link` (#520) trips the filter below on purpose and is
      # excused BY NAME rather than renamed around it, which is the
      # dodge the paragraph above warns about. It imports nothing: it
      # mints a token and redirects, and the drain it leads to happens
      # on ANOTHER device, in that person's burl, behind a prompt --
      # Paul's ruling that the link prompts and never imports (#149).
      # What it may do here is `GET` and write no row, and the specs
      # under "the import link" hold it to that.
      #
      # `/fresh` (plan 1507, F5-B, note 1652) was decided the same way: a
      # GET that compares two digests and writes nothing, so a phone keeps
      # a copy home says is current instead of pulling a fork it does not
      # need. It drains, resolves and merges nothing.
      #
      # `/sync/up` (plan 247 slice B, design note 1930, "Up by diff") drains,
      # as `/receive` does: a sender's live tree as objects, merged by the
      # same drain. Named here in full for `/receive`'s reason, with
      # `/sync/up/file`, which stores the bytes that upload names.
      Burl::Serve::Host::ROUTES.should eq(
        ["/", "/host", "/roots", "/burl", "/file/:hash", "/session", "/receive", "/import-link", "/fork", "/titles", "/fresh", "/sync", "/sync/ack", "/sync/tree", "/sync/up", "/sync/up/file", "/nonce", "/pair", "/pair/:id"])
      (Burl::Serve::Host::ROUTES - ["/import-link"]).each do |route|
        route.should_not match(/resolve|import|drain|upload|merge|conflict/i)
      end
    end

    it "dispatches exactly NON_GET_ROUTES for anything not GET" do
      # #448's own finding: the old assertion here was titled "exactly
      # one non-GET route" and proved neither the count nor the
      # membership -- it checked that `/session` was absent from
      # `ROUTES`'s pattern filter, which a route named `/push` would
      # have passed just as easily, unnoticed by any guard. This is the
      # replacement -- a value read, and a real request sent to prove
      # the value is what `#handle` actually dispatches, not merely what
      # a comment claims it does.
      Burl::Serve::Web::SESSION_ROUTE.should eq("/session")
      Burl::Serve::Host::RECEIVE_ROUTE.should eq("/receive")
      Burl::Serve::Host::FORK_ROUTE.should eq("/fork")
      Burl::Serve::Host::NON_GET_ROUTES.should eq(["/session", "/receive", "/fork", "/pair", "/pair/:id", "/sync", "/sync/ack", "/sync/tree", "/sync/up", "/sync/up/file"])
      Burl::Serve::Host::NON_GET_ROUTES.each do |route|
        Burl::Serve::Host::ROUTES.should contain(route)
      end

      with_host do |_db, host, _gate|
        # Every named non-GET route answers *something other than* the
        # 404 that names `ROUTES` -- proving each one is actually wired
        # into dispatch, not merely listed. `/session` with no body
        # reaches `Gate#admit`'s own "wrong code" refusal (401, via the
        # sign-in page); `/receive` with receiving disabled (`with_host`'s
        # own default) reaches the opt-in refusal (403). Neither is a
        # 404, which is the one status this example rules out for both.
        Burl::Serve::Host::NON_GET_ROUTES.each do |route|
          response = HTTP::Client.post("#{host.base_url}#{route}")
          response.status_code.should_not eq(404)
        end

        # And a POST to a path that names neither route, nor a name the
        # old filter would have caught, is the 404 both of the above are
        # not -- the negative case the positive case above needs to mean
        # anything.
        response = HTTP::Client.post("#{host.base_url}/push")
        response.status_code.should eq(404)
        # Before admission the route list is not printed (security pass 1,
        # N1): a caller with no code learns nothing about what is served.
        response.body.should eq("no such route\n")
      end
    end

    it "does not print the route list to a caller outside the mount, before admission" do
      with_test_db do |db|
        host = Burl::Serve::Host.new(db, log: nil, mount: "/n/recipes")
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          [HTTP::Client.get("#{host.base_url}/elsewhere"), HTTP::Client.post("#{host.base_url}/elsewhere")].each do |response|
            response.status_code.should eq(404)
            response.body.should eq("no such route\n")
          end
        ensure
          host.close
        end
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
        wrong = wrong_code(gate)
        response = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => wrong})
        response.status_code.should eq(401)
      end
    end

    it "refuses a route it does not have, even with the right code" do
      with_host do |_db, host, gate|
        response = HTTP::Client.get("#{host.base_url}/no-such-route",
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

    # Security pass 1, S3: a sign is not a digit. A suffix like `--64` was
    # computed as a negative length and answered 500 with 206 headers set;
    # RFC 9110 lets a `Range` we do not accept be ignored.
    it "ignores a Range whose positions carry a sign, answering 200 with the whole file" do
      with_host do |_db, host, gate|
        headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
        whole = HTTP::Client.get("#{host.base_url}/burl", headers: headers)

        ["bytes=--64", "bytes=-+64", "bytes=+10-", "bytes=10--3"].each do |range|
          response = HTTP::Client.get("#{host.base_url}/burl",
            headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code, "Range" => range})
          {range, response.status_code}.should eq({range, 200})
          response.body.to_slice.should eq(whole.body.to_slice)
          response.headers[Burl::Serve::Host::DIGEST_HEADER]
            .should eq(whole.headers[Burl::Serve::Host::DIGEST_HEADER])
        end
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

  describe "POST /receive (#448)" do
    it "refuses without a code" do
      with_receiving_host do |home, host, _gate|
        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          body: related_upload(home))
        response.status_code.should eq(401)
      end
    end

    it "refuses receiving when it is disabled, even with the right code" do
      # `with_host`'s own default -- `receive_enabled: false` -- is the
      # "serves read-only, receiving refused" configuration ADR-0034's
      # amendment says must stay reachable. A correct code is not
      # enough on its own to reach a write; the opt-in is a second,
      # separate decision, checked after authentication so an
      # unauthenticated prober cannot use the status code to learn
      # whether receiving is even on.
      with_host do |db, host, gate|
        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code},
          body: related_upload(db))
        response.status_code.should eq(403)
      end
    end

    it "drains a related upload, applies it, and reports what it did" do
      with_receiving_host do |home, host, gate|
        root_before = home.merkle.root_hash

        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code},
          body: related_upload(home))
        response.status_code.should eq(200)

        body = JSON.parse(response.body)
        body["nothing_to_do"].as_bool.should be_false
        body["conflict_count"].as_i.should eq(0)
        body["import_id"].as_s.size.should be > 0
        # No base fields -- see `#serve_receive`'s own comment on why
        # (#450 is the ticket that adds them truthfully).
        body.as_h.has_key?("base_name").should be_false

        # Reopened: the drain ran on the host's own connection, and
        # `#save` (called because the result was not `nothing_to_do`)
        # is what makes it visible to a fresh handle.
        drained = Burl::Database.open(home.path)
        begin
          drained.merkle.root_hash.should_not eq(root_before)
          drained.db.scalar("SELECT count(*) FROM notes WHERE title = 'Sent back'")
            .as(Int64).should eq(1)
        ensure
          drained.close
        end
      end
    end

    it "reports nothing to do for a copy already consumed at this state" do
      with_receiving_host do |home, host, gate|
        bytes = related_upload(home)
        headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}

        first = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: headers, body: bytes)
        first.status_code.should eq(200)
        root_after_first = home.merkle.root_hash

        second = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: headers, body: bytes)
        second.status_code.should eq(200)
        JSON.parse(second.body)["nothing_to_do"].as_bool.should be_true
        home.merkle.root_hash.should eq(root_after_first)
      end
    end

    it "refuses a source with no shared root, and writes nothing" do
      # `Import::Refused` reaches this route from `discover_base`'s
      # "nothing in common at all" gate -- an ordinary business refusal
      # rather than a crash, and the response says so at 409 rather
      # than 500.
      with_receiving_host do |home, host, gate|
        root_before = home.merkle.root_hash

        with_test_db do |stranger|
          Burl::Notes.new(stranger.db).create(title: "Unrelated", body: "never forked from home", parent_id: nil)
          stranger.save

          with_scratch_path do |stranger_path|
            stranger.publish_snapshot_to(stranger_path)
            bytes = File.open(stranger_path, "rb") { |file| file.gets_to_end }.to_slice

            response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
              headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code},
              body: bytes)
            response.status_code.should eq(409)
            response.body.should contain("no common root")
          end
        end

        home.merkle.root_hash.should eq(root_before)
      end
    end

    it "refuses a Content-Length past its own cap, before reading a byte" do
      with_receiving_host(max_receive_bytes: 32_i64) do |home, host, gate|
        bytes = related_upload(home)
        bytes.size.should be > 32

        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code},
          body: bytes)
        response.status_code.should eq(413)
      end
    end

    it "refuses a chunked upload once the streaming count passes its cap" do
      # No `Content-Length` at all -- an `IO` body makes `HTTP::Client`
      # send `Transfer-Encoding: chunked` -- so only the running byte
      # count inside `#serve_receive` can catch this one. Proves the
      # second check is load-bearing and not merely defensive prose.
      with_receiving_host(max_receive_bytes: 32_i64) do |home, host, gate|
        bytes = related_upload(home)
        bytes.size.should be > 32

        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code},
          body: IO::Memory.new(bytes))
        response.status_code.should eq(413)
      end
    end

    it "leaves no partial file behind when the spool write itself fails" do
      # `with_file_size_limit` (`database_spec.cr`) is a disk-full
      # stand-in, not a request-size cap -- this is the property it
      # actually tests: a write that fails partway through answers
      # cleanly and cleans up after itself, rather than merely not
      # crashing the process. `#handle`'s top-level rescue would have
      # caught the exception either way; this proves the spool file
      # does not survive it.
      with_test_db do |home|
        Burl::Notes.new(home.db).create(title: "Home note", body: "before anything arrives", parent_id: nil)
        home.save
        bytes = related_upload(home)

        spool = File.tempname("burl-spec-spool", "")
        Dir.mkdir_p(spool)
        begin
          gate = Burl::Serve::Gate.new
          host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, receive_enabled: true)
          host.bind("127.0.0.1", 0)
          spawn { host.listen }
          Fiber.yield
          begin
            with_file_size_limit(bytes.size // 2) do
              response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
                headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code},
                body: bytes)
              response.status_code.should eq(500)
            end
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

  describe "the web sign-in surface (#437), and the receive form it serves (#448)" do
    it "answers a code-entry form at / with no code and no cookie" do
      with_host do |_db, host, _gate|
        response = HTTP::Client.get("#{host.base_url}/")
        response.status_code.should eq(200)
        response.body.should contain("Enter the code")
        response.body.should contain(Burl::Serve::Web::SESSION_ROUTE)
      end
    end

    # Security pass 1, S2: the sign-in form is open to anyone, so its body
    # is capped before it is read; a code form is tens of bytes.
    it "refuses a sign-in body over the cap with 413, unread and uncounted" do
      at = Time.utc
      with_host(PinnedGate.new(at)) do |_db, host, gate|
        cap = Burl::Serve::Host::MAX_SESSION_FORM_BYTES
        over = HTTP::Client.post("#{host.base_url}/session", form: "code=#{"1" * cap}")
        over.status_code.should eq(413)
        over.headers["Set-Cookie"]?.should be_nil
        gate.failures(at).should eq(0)

        # A body that declares nothing (chunked) is cut at the cap too.
        chunked = HTTP::Client.post("#{host.base_url}/session",
          headers: HTTP::Headers{"Transfer-Encoding" => "chunked", "Content-Type" => "application/x-www-form-urlencoded"},
          body: IO::Memory.new("code=#{"1" * cap}"))
        chunked.status_code.should eq(413)
        gate.failures(at).should eq(0)

        # An ordinary code form still signs in.
        ok = HTTP::Client.post("#{host.base_url}/session", form: {"code" => gate.code(at)})
        ok.status_code.should eq(303)
        ok.headers["Set-Cookie"]?.should_not be_nil
      end
    end

    it "trades a code for a cookie at POST /session, HttpOnly and SameSite=Strict, and the cookie authenticates every other route" do
      with_host do |_db, host, gate|
        exchange = HTTP::Client.post("#{host.base_url}/session", form: {"code" => gate.code})
        exchange.status_code.should eq(303)
        exchange.headers["Location"].should eq("/")

        # Attributes asserted off the wire, not off `HTTP::Cookie`'s own
        # accessors -- this is the string a browser actually parses, and
        # it is the whole of what #437 promised: `HttpOnly` (no script
        # can read it) and `SameSite=Strict` (no cross-site request
        # carries it). No `Secure`, deliberately -- `#serve_session_exchange`'s
        # own comment says why, and asserting its absence here is what
        # would catch it silently regressing into a cookie that never
        # returns over this plaintext channel.
        set_cookie = exchange.headers["Set-Cookie"]
        set_cookie.should contain("HttpOnly")
        set_cookie.should contain("SameSite=Strict")
        set_cookie.should_not contain("Secure")

        token = exchange.cookies[Burl::Serve::Host::SESSION_COOKIE]?.try(&.value)
        token.should_not be_nil
        cookie_header = HTTP::Headers{"Cookie" => "#{Burl::Serve::Host::SESSION_COOKIE}=#{token}"}

        # The download link and the upload form, not a browsable index
        # of notes -- ADR-0034 §12's 2026-09-07 correction, checked
        # against the actual page rather than the claim in a comment.
        home = HTTP::Client.get("#{host.base_url}/", headers: cookie_header)
        home.status_code.should eq(200)
        home.body.should contain(%(href="/burl"))
        home.body.should contain(%(action="/receive"))
        home.body.should contain(%(enctype="multipart/form-data"))
        home.body.should contain(%(type="file"))

        # No `CODE_HEADER` anywhere in this request -- the cookie alone
        # reaches a route that predates #437, which is the "accepted
        # wherever the header is accepted today" promise checked against
        # a route this feature did not add.
        snapshot = HTTP::Client.get("#{host.base_url}/burl", headers: cookie_header)
        snapshot.status_code.should eq(200)
      end
    end

    it "refuses a wrong code at POST /session and mints no cookie" do
      with_host do |_db, host, gate|
        wrong = wrong_code(gate)
        response = HTTP::Client.post("#{host.base_url}/session", form: {"code" => wrong})
        response.status_code.should eq(401)
        response.headers["Set-Cookie"]?.should be_nil
      end
    end

    it "drains a browser's own multipart upload, and answers a result page rather than JSON" do
      # The form `Web.home_page` renders posts exactly this shape --
      # `enctype="multipart/form-data"`, one file field named `burl` --
      # so this is what a person clicking "Send" after picking a file
      # actually produces, built with `HTTP::FormData.build` rather than
      # assembled by hand.
      with_receiving_host do |home, host, gate|
        bytes = related_upload(home)
        boundary = MIME::Multipart.generate_boundary
        io = IO::Memory.new
        HTTP::FormData.build(io, boundary) do |form|
          form.file("burl", IO::Memory.new(bytes), HTTP::FormData::FileMetadata.new(filename: "sent-back.burl"))
        end
        io.rewind

        exchange = HTTP::Client.post("#{host.base_url}/session", form: {"code" => gate.code})
        token = exchange.cookies[Burl::Serve::Host::SESSION_COOKIE]?.try(&.value)
        headers = HTTP::Headers{
          "Cookie"       => "#{Burl::Serve::Host::SESSION_COOKIE}=#{token}",
          "Content-Type" => "multipart/form-data; boundary=#{boundary}",
        }

        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: headers, body: io.to_s)
        response.status_code.should eq(200)
        response.body.should contain("Received")
        response.body.should contain("conflict(s) queued")

        drained = Burl::Database.open(home.path)
        begin
          drained.db.scalar("SELECT count(*) FROM notes WHERE title = 'Sent back'")
            .as(Int64).should eq(1)
        ensure
          drained.close
        end
      end
    end
  end

  # #520's serve half: the page offers a link, the click mints a
  # single-use HS256 JWT and 302s into `burl://import/...`, and the one
  # pull of `/burl` that token buys is the thing that spends it.
  describe "the import link (#520)" do
    it "offers the link on the signed-in page, above the download it does not replace" do
      with_host do |_db, host, gate|
        cookie = signed_in_cookie(host, gate)
        home = HTTP::Client.get("#{host.base_url}/", headers: cookie).body
        home.should contain(%(href="/import-link">Import into my burl</a>))
        home.should contain("asks before anything is merged")
        home.index!(%(href="/import-link")).should be < home.index!(%(href="/burl"))
      end
    end

    it "refuses to mint for somebody who has not signed in" do
      with_host do |_db, host, _gate|
        response = HTTP::Client.get("#{host.base_url}/import-link")
        response.status_code.should eq(401)
        response.headers["Location"]?.should be_nil
        host.import_tokens.outstanding.should eq(0)
      end
    end

    # The loopback case, pinned because it is the one a person meets by
    # clicking the link on the serving machine itself. The minted URL
    # names exactly the Host this browser used -- here 127.0.0.1 -- and
    # this slice deliberately does NOT refuse it: whether an address is
    # this machine is a question for the device that RECEIVES the link
    # (Paul's ruling 3, owned by the receiving burl -- `BurlUrl` refuses
    # the literal loopback spellings, and the receiving caller refuses
    # the rest). The serving side cannot know which device will click.
    it "mints at the click and sends the browser to burl://import at the address it was reached by" do
      with_host do |_db, host, gate|
        cookie = signed_in_cookie(host, gate)
        response = HTTP::Client.get("#{host.base_url}/import-link", headers: cookie)
        response.status_code.should eq(302)
        response.headers["Cache-Control"].should eq("no-store")
        port = host.address.not_nil!.port
        location = response.headers["Location"]
        location.should match(%r{\Aburl://import/127\.0\.0\.1:#{port}/[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\?key=#{host.host_key.pair.public_key.hexstring}\z})
        host.import_tokens.outstanding.should eq(1)

        localhost = HTTP::Client.get("#{host.base_url}/import-link",
          headers: cookie.merge!({"Host" => "localhost:#{port}"}))
        localhost.headers["Location"].should start_with("burl://import/localhost:#{port}/")
      end
    end

    it "writes the port out when the Host header leaves it implied, and refuses a Host it cannot use" do
      with_host do |_db, host, gate|
        cookie = signed_in_cookie(host, gate)
        {"studio.local" => "studio.local:80", "[::1]" => "[::1]:80",
         "[fe80::1]:7373" => "[fe80::1]:7373", "10.0.0.4:8080" => "10.0.0.4:8080"}.each do |header, authority|
          response = HTTP::Client.get("#{host.base_url}/import-link", headers: cookie.dup.merge!({"Host" => header}))
          response.headers["Location"].should start_with("burl://import/#{authority}/")
        end
        {"evil.test/x", "a b", "host:port", "::1"}.each do |header|
          response = HTTP::Client.get("#{host.base_url}/import-link", headers: cookie.dup.merge!({"Host" => header}))
          response.status_code.should eq(400)
        end

        # No Host at all: HTTP/1.0 lets a client omit it, and
        # `HTTP::Client` would fill one in, so this is written by hand.
        socket = TCPSocket.new("127.0.0.1", host.address.not_nil!.port)
        socket << "GET /import-link HTTP/1.0\r\nCookie: #{cookie["Cookie"]}\r\n\r\n"
        socket.flush
        socket.gets.to_s.should contain("400")
        socket.close
      end
    end

    it "admits exactly one pull of /burl per token, and then refuses it" do
      with_host do |db, host, gate|
        copies_before = db.published_copies.size
        roots_before = db.merkle.roots.size
        token = minted_token(host, gate)
        bearer = HTTP::Headers{"Authorization" => "Bearer #{token}"}
        first = HTTP::Client.get("#{host.base_url}/burl", headers: bearer)
        first.status_code.should eq(200)
        first.body.bytesize.should be > 0
        host.import_tokens.outstanding.should eq(0)

        HTTP::Client.get("#{host.base_url}/burl", headers: bearer).status_code.should eq(401)

        # The mint and the pull together wrote nothing to the served
        # file -- the same property the code-authenticated `/burl` holds.
        db.published_copies.size.should eq(copies_before)
        db.merkle.roots.size.should eq(roots_before)
      end
    end

    # A bearer is never also a code or a cookie, and it buys one `/burl`
    # plus `/host` while unspent (Paul's fork B): shown anywhere else it
    # is refused AND left unspent.
    it "refuses a token on any route but /host and /burl, without spending it" do
      with_host do |_db, host, gate|
        token = minted_token(host, gate)
        bearer = HTTP::Headers{"Authorization" => "Bearer #{token}"}
        {"/roots", "/import-link", "/file/#{"0" * 64}"}.each do |route|
          HTTP::Client.get("#{host.base_url}#{route}", headers: bearer).status_code.should eq(401)
        end
        host.import_tokens.outstanding.should eq(1)
        HTTP::Client.get("#{host.base_url}/burl", headers: bearer).status_code.should eq(200)
      end
    end

    # Fork B: the link asks the host who it is first, as a typed pull
    # does, and that costs the link nothing -- until the pull spends it,
    # after which `/host` is refused like everything else.
    it "admits /host while the token is outstanding, without spending it, and not after" do
      with_host do |_db, host, gate|
        token = minted_token(host, gate)
        bearer = HTTP::Headers{"Authorization" => "Bearer #{token}"}
        2.times do
          HTTP::Client.get("#{host.base_url}/host", headers: bearer).status_code.should eq(200)
        end
        host.import_tokens.outstanding.should eq(1)
        HTTP::Client.get("#{host.base_url}/burl", headers: bearer).status_code.should eq(200)
        HTTP::Client.get("#{host.base_url}/host", headers: bearer).status_code.should eq(401)
      end
    end

    # The client half S2 drives: authenticate with the link's bearer
    # (identity checked and pinned exactly as for a code), then fetch
    # once with the proof verified -- and a second fetch is refused with
    # a status the receiving burl can read, not only a sentence.
    it "lets the client identify, pin and pull once with a Bearer, and refuses the second pull with 401" do
      with_config do
        with_host do |_db, host, gate|
          token = Burl::Serve::Client::Bearer.new(minted_token(host, gate))
          identity, verdict = Burl::Serve::Client.authenticate(host.base_url, token)
          identity.fingerprint.should eq(host.host_key.fingerprint)
          verdict.should_not eq(Burl::Serve::KnownHosts::Verdict::Matched)
          dir = File.tempname("burl-520-pull")
          Dir.mkdir_p(dir)
          begin
            Burl::Serve::Client.fetch(host.base_url, token, File.join(dir, "a.burl"), identity: identity)
            Burl::Database.database_file?(File.join(dir, "a.burl")).should be_true
            error = expect_raises(Burl::Serve::Client::Refused) do
              Burl::Serve::Client.fetch(host.base_url, token, File.join(dir, "b.burl"), identity: identity)
            end
            error.status.should eq(401)
          ensure
            FileUtils.rm_rf(dir)
          end
        end
      end
    end

    # A spent or foreign bearer must not fall through to the cookie or
    # the code that the same request also carries.
    it "does not fall back to a code or a cookie when a bearer is refused" do
      with_host do |_db, host, gate|
        headers = signed_in_cookie(host, gate)
        headers["Authorization"] = "Bearer not.a.token"
        # The next code, since the sign-in used this one up; it is right too.
        headers[Burl::Serve::Host::CODE_HEADER] = gate.code(Time.utc + Burl::Totp::STEP_SECONDS.seconds)
        HTTP::Client.get("#{host.base_url}/burl", headers: headers).status_code.should eq(401)
      end
    end

    it "dies with the serve: another session's token is refused" do
      with_host do |_db, host, gate|
        other = Burl::Serve::ImportToken.new(Burl::Serve::Gate.new.secret)
        foreign = HTTP::Headers{"Authorization" => "Bearer #{other.mint}"}
        HTTP::Client.get("#{host.base_url}/burl", headers: foreign).status_code.should eq(401)
      end
    end

    # Paul, 2026-09-25: an unspent token expires about two minutes after
    # it is minted, and a late click is TOLD so. The token is minted at
    # the click on /import-link, BEFORE the browser's own "open burl?"
    # prompt, so a Cancel there left a live token until the serve
    # stopped. Minted in the past through the clock `#mint` already
    # takes, so nothing here sleeps.
    it "answers 410 with 'expired', on /host and /burl, to a token minted three minutes ago" do
      with_host do |_db, host, _gate|
        stale = host.import_tokens.mint(at: Time.utc - 3.minutes)
        bearer = HTTP::Headers{"Authorization" => "Bearer #{stale}"}
        answer = HTTP::Client.get("#{host.base_url}/host", headers: bearer)
        answer.status_code.should eq(410)
        answer.body.should contain("expired")
        HTTP::Client.get("#{host.base_url}/burl", headers: bearer).status_code.should eq(410)
      end
    end

    # "From the moment you click it": the mint is at the click on
    # /import-link, before the browser's prompt, so "once opened" was false.
    it "words the 410 from the lifetime constant, in the approved sentence" do
      Burl::Serve::Host::IMPORT_LINK_EXPIRED.should eq(
        "this import link has expired: a link lasts 2 minutes from the moment you click it; " \
        "ask the serve page for a new one")
    end

    # The 410 is the answer of the two routes a bearer can be admitted
    # to. Anywhere else an expired bearer is refused as any bearer is.
    it "answers an expired bearer on a route that admits no bearer with today's 401, not 410" do
      with_host do |_db, host, _gate|
        stale = host.import_tokens.mint(at: Time.utc - 3.minutes)
        bearer = HTTP::Headers{"Authorization" => "Bearer #{stale}"}
        HTTP::Client.get("#{host.base_url}/roots", headers: bearer).status_code.should eq(401)
      end
    end

    # Accepted (see import_token.cr): once aged, a spent link reads as
    # expired, because nothing can tell spent from pruned. Pinned so a
    # change to it is a decision rather than a drift.
    it "answers a link spent while fresh, and then aged past the lifetime, as expired" do
      with_host do |_db, host, _gate|
        minted = Time.utc - 3.minutes
        token = host.import_tokens.mint(at: minted)
        host.import_tokens.spend?(token, at: minted).should be_true
        bearer = HTTP::Headers{"Authorization" => "Bearer #{token}"}
        HTTP::Client.get("#{host.base_url}/host", headers: bearer).status_code.should eq(410)
      end
    end

    # The receiving burl reads the status, not the sentence -- the same
    # contract the 401 for a spent link has.
    it "lets the client read an expired link as a Refused with status 410" do
      with_config do
        with_host do |_db, host, _gate|
          stale = Burl::Serve::Client::Bearer.new(host.import_tokens.mint(at: Time.utc - 3.minutes))
          error = expect_raises(Burl::Serve::Client::Refused) do
            Burl::Serve::Client.authenticate(host.base_url, stale)
          end
          error.status.should eq(410)
        end
      end
    end
  end

  describe Burl::Serve::ImportToken do
    it "is a three-part HS256 JWT carrying this session's id and a token id" do
      tokens = Burl::Serve::ImportToken.new(Burl::Serve::Gate.new.secret)
      header, payload, signature = tokens.mint.split('.')
      JSON.parse(String.new(Base64.decode(header))).should eq(JSON.parse(%({"alg":"HS256","typ":"JWT"})))
      claims = JSON.parse(String.new(Base64.decode(payload)))
      claims["sid"].as_s.should eq(tokens.sid)
      claims["jti"].as_s.size.should eq(32)
      claims["exp"]?.should be_nil
      signature.should_not be_empty
    end

    it "spends a token once, and never a second time" do
      tokens = Burl::Serve::ImportToken.new(Burl::Serve::Gate.new.secret)
      token = tokens.mint
      tokens.spend?(token).should be_true
      tokens.spend?(token).should be_false
      tokens.outstanding.should eq(0)
    end

    # The JWT trap that matters: a verifier that believes the header can
    # be handed `alg: none` and an empty signature.
    it "refuses alg none, a tampered payload, and garbage, without raising" do
      tokens = Burl::Serve::ImportToken.new(Burl::Serve::Gate.new.secret)
      header, payload, signature = tokens.mint.split('.')
      none = Base64.urlsafe_encode(%({"alg":"none","typ":"JWT"}), padding: false)
      tokens.spend?("#{none}.#{payload}.").should be_false
      tokens.spend?("#{none}.#{payload}.#{signature}").should be_false
      forged = Base64.urlsafe_encode(%({"sid":"#{tokens.sid}","jti":"#{"0" * 32}","iat":0}), padding: false)
      tokens.spend?("#{header}.#{forged}.#{signature}").should be_false
      ["", "a", "a.b", "a.b.c.d", "#{header}.!!!.#{signature}", "#{header}.W10.#{signature}"].each do |junk|
        tokens.spend?(junk).should be_false
      end
      tokens.spend?(nil).should be_false
      tokens.outstanding.should eq(1)
      tokens.spend?("#{header}.#{payload}.#{signature}").should be_true
    end

    it "does not accept the gate's session cookie as a token, though both sign with one secret" do
      gate = Burl::Serve::Gate.new
      Burl::Serve::ImportToken.new(gate.secret).spend?(gate.mint_session).should be_false
    end

    # `total_minutes.to_i` said "1 minutes" at 90 s and "0 minutes" at 30 s.
    it "words a lifetime with the right unit and plural" do
      Burl::Serve::ImportToken.lifetime_words(2.minutes).should eq("2 minutes")
      Burl::Serve::ImportToken.lifetime_words(1.minute).should eq("1 minute")
      Burl::Serve::ImportToken.lifetime_words(90.seconds).should eq("90 seconds")
      Burl::Serve::ImportToken.lifetime_words(30.seconds).should eq("30 seconds")
      Burl::Serve::ImportToken.lifetime_words(1.second).should eq("1 second")
      Burl::Serve::ImportToken.lifetime_words.should eq("2 minutes")
    end

    # The Open line this closes: a token nobody fetches used to sit in the
    # set until the serve stopped. Now it is refused AND forgotten.
    it "refuses a token minted three minutes ago, and forgets it" do
      tokens = Burl::Serve::ImportToken.new(Burl::Serve::Gate.new.secret)
      stale = tokens.mint(at: Time.utc - 3.minutes)
      tokens.outstanding?(stale).should be_false
      tokens.spend?(stale).should be_false
      tokens.outstanding.should eq(0)
    end

    # The edge, on the injected clock. `iat` is whole seconds, so the mint
    # instant is taken on a second boundary to make "one second short"
    # exactly that.
    it "is good one second short of UNSPENT_LIFETIME, and expired at it" do
      tokens = Burl::Serve::ImportToken.new(Burl::Serve::Gate.new.secret)
      minted = Time.unix(Time.utc.to_unix)
      token = tokens.mint(at: minted)
      short = minted + Burl::Serve::ImportToken::UNSPENT_LIFETIME - 1.second
      edge = minted + Burl::Serve::ImportToken::UNSPENT_LIFETIME
      tokens.expired?(token, at: short).should be_false
      tokens.outstanding?(token, at: short).should be_true
      tokens.expired?(token, at: edge).should be_true
      tokens.outstanding?(token, at: edge).should be_false
      tokens.spend?(token, at: edge).should be_false
    end

    it "prunes expired ids when it mints, so a Cancel no longer leaks one" do
      tokens = Burl::Serve::ImportToken.new(Burl::Serve::Gate.new.secret)
      t0 = Time.utc
      3.times { tokens.mint(at: t0) }
      tokens.outstanding(at: t0).should eq(3)
      tokens.mint(at: t0 + Burl::Serve::ImportToken::UNSPENT_LIFETIME)
      tokens.outstanding(at: t0 + Burl::Serve::ImportToken::UNSPENT_LIFETIME).should eq(1)
    end

    # "Expired" and "used" are different sentences, so a spent fresh token
    # must not read as expired, and a forged one is neither.
    it "calls only a genuine, aged token expired" do
      tokens = Burl::Serve::ImportToken.new(Burl::Serve::Gate.new.secret)
      fresh = tokens.mint
      tokens.spend?(fresh).should be_true
      tokens.expired?(fresh).should be_false
      other = Burl::Serve::ImportToken.new(Burl::Serve::Gate.new.secret)
      tokens.expired?(other.mint(at: Time.utc - 3.minutes)).should be_false
      tokens.expired?("not.a.token").should be_false
      tokens.expired?(nil).should be_false
    end
  end

  describe Burl::Serve::Gate do
    it "admits the code it is showing" do
      gate = Burl::Serve::Gate.new
      gate.admit(gate.code).should eq(Burl::Serve::Gate::Verdict::Admitted)
    end

    it "denies a wrong code and counts it" do
      gate = Burl::Serve::Gate.new
      wrong = wrong_code(gate)
      gate.admit(wrong).should eq(Burl::Serve::Gate::Verdict::Denied)
      gate.failures.should eq(1)
    end

    it "denies a missing code without raising" do
      gate = Burl::Serve::Gate.new
      gate.admit(nil).should eq(Burl::Serve::Gate::Verdict::Denied)
    end

    # Security pass 1, S1: a request that carries no code at all is not a
    # guess, so it must not spend one of the step's attempts. Counted, three
    # bare GETs from a stranger lock the right code out for the step.
    it "does not count a missing code against the step" do
      gate = Burl::Serve::Gate.new
      at = Time.utc
      (Burl::Serve::Gate::MAX_ATTEMPTS + 2).times do
        gate.admit(nil, at).should eq(Burl::Serve::Gate::Verdict::Denied)
      end
      gate.failures(at).should eq(0)
      gate.admit(gate.code(at), at).should eq(Burl::Serve::Gate::Verdict::Admitted)
    end

    it "still answers the right code after code-less reads of an unknown path" do
      at = Time.utc
      with_host(PinnedGate.new(at)) do |_db, host, gate|
        Burl::Serve::Gate::MAX_ATTEMPTS.times do
          HTTP::Client.get("#{host.base_url}/no-such-route").status_code.should eq(401)
        end
        headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code(at)}
        HTTP::Client.get("#{host.base_url}/roots", headers: headers).status_code.should eq(200)
      end
    end

    it "burns the step after MAX_ATTEMPTS failures, right code included" do
      # The load-bearing assertion of this file. Six digits is a 10^6
      # space and the window is three steps wide, so without a limit a
      # LAN guesser walks it in minutes -- and with one honest client,
      # deleting the limit changes nothing anybody can observe, which is
      # exactly the shape of ADR-0015's `wal_autocheckpoint=0`.
      gate = Burl::Serve::Gate.new
      at = Time.utc
      wrong = wrong_code(gate, at)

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
      wrong = wrong_code(gate, at)

      Burl::Serve::Gate::MAX_ATTEMPTS.times { gate.admit(wrong, at) }
      gate.admit(wrong, at).should eq(Burl::Serve::Gate::Verdict::Throttled)
      gate.admit(gate.code(later), later).should eq(Burl::Serve::Gate::Verdict::Admitted)
    end

    # Plan 281's serve flake, the half that is certain: the old "wrong"
    # code ruled out only the current step's. With an all-zero secret, the
    # step after counter 137604 has the code 000000 (found by search,
    # 2026-10-14), so at that counter the old construction picked a code
    # the gate admits; `wrong_code` excludes the whole window.
    it "picks a wrong code outside every step the gate accepts" do
      gate = Burl::Serve::Gate.new(Bytes.new(20, 0_u8))
      at = Time.unix(137604_i64 * Burl::Totp::STEP_SECONDS)
      gate.code(at).should_not eq("000000")
      Burl::Totp.at_counter(gate.secret, 137605_i64).should eq("000000")
      old = gate.code(at) == "000000" ? "111111" : "000000"
      Burl::Serve::Gate.new(gate.secret).admit(old, at).should eq(Burl::Serve::Gate::Verdict::Admitted)
      gate.admit(wrong_code(gate, at), at).should eq(Burl::Serve::Gate::Verdict::Denied)
    end

    it "throttles the server's own route, not only the gate" do
      at = Time.utc
      with_host(PinnedGate.new(at)) do |_db, host, gate|
        wrong = wrong_code(gate, at)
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

    it "verifies its own minted session token, and rejects everything else (#437)" do
      gate = Burl::Serve::Gate.new
      token = gate.mint_session
      gate.valid_session?(token).should be_true

      gate.valid_session?(nil).should be_false
      gate.valid_session?("").should be_false
      gate.valid_session?("garbage").should be_false
      # Same nonce, wrong MAC -- a forged token rather than a malformed
      # one, which is the distinction `#valid_session?`'s constant-time
      # compare exists for.
      forged = "#{token.split('.').first}.#{"0" * 64}"
      gate.valid_session?(forged).should be_false
    end

    it "does not verify a session token minted by a different gate's secret" do
      # #437's whole design in one example: the token is not a value
      # stored anywhere to be looked up, it is a claim this gate's own
      # secret can recompute -- so a second gate, with a second secret,
      # cannot be made to agree with it. That is also what makes a
      # restarted server's tokens die on their own (`Gate#mint_session`'s
      # own comment): a fresh process is a fresh secret, which is
      # indistinguishable here from a second gate.
      one = Burl::Serve::Gate.new
      two = Burl::Serve::Gate.new
      two.valid_session?(one.mint_session).should be_false
    end
  end

  describe Burl::Serve::HostKey do
    it "renders an OpenSSH fingerprint, and derives it from the key" do
      # OpenSSH's own spelling rather than one burl invents: somebody
      # comparing two of these on two screens has done it before.
      key = Burl::Serve::HostKey.generate
      key.fingerprint.should match(/\ASHA256:[A-Za-z0-9+\/]{43}\z/)
      key.fingerprint.should eq(Burl::Serve::HostKey.fingerprint_of(key.key))
      Burl::Serve::HostKey.generate.fingerprint.should_not eq(key.fingerprint)
    end

    it "binds a proof to the nonce it was challenged with" do
      key = Burl::Serve::HostKey.generate
      key.proof("abc").should eq(Burl::Serve::HostKey.proof_with(key.key, "abc"))
      key.proof("abc").should_not eq(key.proof("abd"))
      Burl::Serve::HostKey.generate.proof("abc").should_not eq(key.proof("abc"))
    end

    it "separates the fingerprint domain from the proof domain" do
      # Not decoration. Without domain separation a fingerprint over a key
      # and a proof over the same key are two hashes of overlapping inputs,
      # and the day one of them is rendered somewhere the other is read
      # they would be interchangeable.
      Burl::Serve::HostKey::FINGERPRINT_DOMAIN
        .should_not eq(Burl::Serve::HostKey::PROOF_DOMAIN)
    end

    it "persists under XDG_CONFIG_HOME so a pin survives the next serve" do
      # The property the TOTP seed deliberately does not have. That seed
      # is minted per session, so under it every connection is a first
      # connection and a pin would mean nothing; this one persists, which
      # is what makes "the host you fetched from last week" checkable.
      with_config do |config|
        Burl::Serve::HostKey.path.should eq(File.join(config, "burl", "serve_host_key"))
        first = Burl::Serve::HostKey.load
        File.exists?(Burl::Serve::HostKey.path).should be_true
        File.info(Burl::Serve::HostKey.path).permissions.should eq(File::Permissions.new(0o600))
        Burl::Serve::HostKey.load.fingerprint.should eq(first.fingerprint)
      end
    end

    it "refuses rather than falling back when the key cannot be read" do
      # `DeviceId` shrugs at an unwritable config directory; this must
      # not. A host key that changed every start would make every client's
      # pin fail, and teach the person at the other screen that a changed
      # fingerprint is normal -- which is also what an impostor looks like.
      with_scratch_path(".key") do |path|
        File.write(path, "not a host key", perm: 0o600)
        expect_raises(ArgumentError, /hex characters/) do
          Burl::Serve::HostKey.load(path)
        end
      end
    end

    # Both halves of the test must hold, and the refusal names the rule:
    # under either half alone, a wrong length still fails later with the
    # constructor's byte count, and an uppercase key is read as the same
    # bytes, though `#hex` never writes one.
    it "reads only a key of 64 lowercase hex characters" do
      valid = "0123456789abcdef" * 4
      Burl::Serve::HostKey.key_from_hex(valid).hexstring.should eq(valid)
      refusal = "a host key is 64 hex characters"
      expect_raises(ArgumentError, refusal) { Burl::Serve::HostKey.key_from_hex(valid[0, 62]) }
      expect_raises(ArgumentError, refusal) { Burl::Serve::HostKey.key_from_hex(valid + "00") }
      expect_raises(ArgumentError, refusal) { Burl::Serve::HostKey.key_from_hex(valid[0, 63] + "g") }
      expect_raises(ArgumentError, refusal) { Burl::Serve::HostKey.key_from_hex(valid.upcase) }
    end

    # The Serve panel's list hides this machine's own server by this key
    # whether or not the window serves (plan 411, D1-2), and a panel that
    # only looks must not mint the key a later server is pinned by.
    it "reads the key's fingerprint without minting one" do
      with_config do |_config|
        Burl::Serve::HostKey.fingerprint_at.should be_nil
        File.exists?(Burl::Serve::HostKey.path).should be_false
        File.exists?(Burl::Serve::HostKeyPair.path).should be_false
        minted = Burl::Serve::HostKey.load
        Burl::Serve::HostKey.fingerprint_at.should eq(minted.fingerprint)
      end
    end
  end

  # #420/#433: what a served copy carries, said by the Serve panel and
  # by `burl-backend serve`. The panel's render scenarios hold the sum of
  # the two conflict queues (`serve-carries`); these hold the wording.
  describe ".carries" do
    it "says nothing when a copy carries neither" do
      Burl::Serve.carries("a copy", 0, 0).should be_nil
    end

    it "names conflicts and shortcuts, singular and plural, with separators" do
      Burl::Serve.carries("The copy", 3, 1).should eq("The copy includes 3 open conflicts; 1 shortcut stays on this machine")
      Burl::Serve.carries("a copy", 1, 0).should eq("a copy includes 1 open conflict")
      Burl::Serve.carries("a copy", 1_248, 37).should eq("a copy includes 1,248 open conflicts; 37 shortcuts stay on this machine")
    end

    it "drops the subject when only shortcuts are left behind" do
      Burl::Serve.carries("a copy", 0, 2).should eq("2 shortcuts stay on this machine")
    end

    it "counts a database's shortcuts" do
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        begin
          Burl::Serve.carry_counts(db).should eq({0, 0})
          note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
          Burl::Attachments.new(db.db).add_shortcut(note.id, "/home/somebody/talk.pdf")
          Burl::Serve.carry_counts(db).should eq({0, 1})
        ensure
          db.close
        end
      end
    end
  end

  describe Burl::Serve::KnownHosts do
    it "pins on first use and matches on the second" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        Burl::Serve::KnownHosts.check!("http://10.0.0.5:7373", "SHA256:aaa", path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Pinned)
        Burl::Serve::KnownHosts.check!("http://10.0.0.5:7373", "SHA256:aaa", path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Matched)
      end
    end

    it "ignores the port, because a machine that moved port is the machine" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        Burl::Serve::KnownHosts.check!("http://10.0.0.5:7373", "SHA256:aaa", path)
        Burl::Serve::KnownHosts.check!("http://10.0.0.5:9999", "SHA256:aaa", path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Matched)
      end
    end

    it "refuses a changed fingerprint, and says both and where the pin is" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        Burl::Serve::KnownHosts.check!("http://10.0.0.5:7373", "SHA256:aaa", path)
        message = expect_raises(Burl::Serve::KnownHosts::Mismatch) do
          Burl::Serve::KnownHosts.check!("http://10.0.0.5:7373", "SHA256:bbb", path)
        end.message.not_nil!
        message.should contain("pinned SHA256:aaa")
        message.should contain("offered SHA256:bbb")
        message.should contain("Nothing was fetched")
        message.should contain(path)
      end
    end

    it "holds no secret -- a fingerprint and a host, and nothing else" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        Burl::Serve::KnownHosts.check!("http://10.0.0.5:7373", "SHA256:aaa", path)
        File.read(path).strip.should eq("10.0.0.5 SHA256:aaa")
      end
    end

    it "matches a pin whatever case the host name is spelled in, and pins it once" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        Burl::Serve::KnownHosts.check!("http://nixos.local:7373", "SHA256:aaa", path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Pinned)
        Burl::Serve::KnownHosts.check!("http://Nixos.local:7373", "SHA256:aaa", path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Matched)
        Burl::Serve::KnownHosts.fingerprint_for("NIXOS.LOCAL", path).should eq("SHA256:aaa")
        File.read(path).should eq("nixos.local SHA256:aaa\n")
      end
    end

    # The trust half: a spelling that pinned on first use would accept any
    # key at all, once, under a name that is the pinned machine's.
    it "refuses another spelling of a pinned host that offers a different key, and pins nothing" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        Burl::Serve::KnownHosts.check!("http://nixos.local:7373", "SHA256:aaa", path)
        message = expect_raises(Burl::Serve::KnownHosts::Mismatch) do
          Burl::Serve::KnownHosts.check!("http://NixOS.local:7373", "SHA256:bbb", path)
        end.message.not_nil!
        # Named as the file spells it, so the line can be found to remove.
        message.should contain("remove the nixos.local line")
        Burl::Serve::KnownHosts.pin!("NixOS.local", "SHA256:bbb", path)
        File.read(path).should eq("nixos.local SHA256:aaa\n")
      end
    end

    it "keeps pins written before names folded, under whatever case they were written" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        written = "NixOS.local SHA256:aaa\n10.0.0.5 SHA256:ccc\n"
        File.write(path, written)
        Burl::Serve::KnownHosts.check!("http://nixos.local:7373", "SHA256:aaa", path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Matched)
        Burl::Serve::KnownHosts.check!("http://NixOS.local:7373", "SHA256:aaa", path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Matched)
        Burl::Serve::KnownHosts.check!("http://10.0.0.5:7373", "SHA256:ccc", path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Matched)
        File.read(path).should eq(written)
      end
    end

    # A file from before the fold can pin one host twice, the second line
    # made on first use of a second spelling. The first line is the pin.
    it "holds a host to its first pin when an older file pinned two spellings" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        written = "nixos.local SHA256:aaa\nNixos.local SHA256:bbb\n"
        File.write(path, written)
        expect_raises(Burl::Serve::KnownHosts::Mismatch, /pinned SHA256:aaa, offered SHA256:bbb/) do
          Burl::Serve::KnownHosts.check!("http://Nixos.local:7373", "SHA256:bbb", path)
        end
        File.read(path).should eq(written)
      end
    end

    # Removing only the first line would hand the host to the second,
    # silently, so the refusal names every line that would have to go.
    it "names every line pinning a refused host, so removing one cannot hand it to another" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        File.write(path, "nixos.local SHA256:aaa\n10.0.0.5 SHA256:ccc\nNixos.local SHA256:bbb\n")
        message = expect_raises(Burl::Serve::KnownHosts::Mismatch) do
          Burl::Serve::KnownHosts.check!("http://NIXOS.local:7373", "SHA256:ddd", path)
        end.message.not_nil!
        message.should contain("remove all 2 lines for it (nixos.local, Nixos.local) from #{path}")
        message.should_not contain("10.0.0.5")
      end
    end

    # The resolver takes `nixos.local.` as the FQDN `nixos.local` names, so
    # a pin that missed it would be pinned again on first use.
    it "takes a name with one trailing dot as the same host" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        Burl::Serve::KnownHosts.check!("http://nixos.local:7373", "SHA256:aaa", path)
        Burl::Serve::KnownHosts.check!("http://nixos.local.:7373", "SHA256:aaa", path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Matched)
        expect_raises(Burl::Serve::KnownHosts::Mismatch, /pinned SHA256:aaa, offered SHA256:bbb/) do
          Burl::Serve::KnownHosts.check!("http://Nixos.local.:7373", "SHA256:bbb", path)
        end
        File.read(path).should eq("nixos.local SHA256:aaa\n")
        # And the other way round: a pin written with the dot.
        File.write(path, "laptop.lan. SHA256:eee\n")
        Burl::Serve::KnownHosts.fingerprint_for("laptop.lan", path).should eq("SHA256:eee")
      end
    end

    # Every spelling the resolver turns into one address: IPv4-mapped IPv6,
    # and the inet_aton forms (one number, a.b.c, hex, octal).
    it "shares one pin across every spelling of one address" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        Burl::Serve::KnownHosts.check!("http://192.0.2.5:7373", "SHA256:aaa", path)
        Burl::Serve::KnownHosts.check!("http://[::ffff:192.0.2.5]:7373", "SHA256:aaa", path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Matched)
        expect_raises(Burl::Serve::KnownHosts::Mismatch, /pinned SHA256:aaa, offered SHA256:bbb/) do
          Burl::Serve::KnownHosts.check!("http://[::ffff:192.0.2.5]:7373", "SHA256:bbb", path)
        end
        ["3221225989", "192.0.517", "0xc0.0.2.5", "0300.0.2.5", "[::FFFF:c000:205]", "192.0.2.5."].each do |host|
          {host, Burl::Serve::KnownHosts.fingerprint_for(host, path)}.should eq({host, "SHA256:aaa"})
        end
        File.read(path).should eq("192.0.2.5 SHA256:aaa\n")
        # IPv6 zero compression and hex case.
        Burl::Serve::KnownHosts.pin!("[2001:db8::1]", "SHA256:fff", path)
        Burl::Serve::KnownHosts.fingerprint_for("[2001:DB8:0:0:0:0:0:1]", path).should eq("SHA256:fff")
        Burl::Serve::KnownHosts.fingerprint_for("[2001:db8::2]", path).should be_nil
        # One link-local address on two links can be two machines.
        Burl::Serve::KnownHosts.pin!("[fe80::1%eth0]", "SHA256:ggg", path)
        Burl::Serve::KnownHosts.fingerprint_for("[FE80:0::1%eth0]", path).should eq("SHA256:ggg")
        Burl::Serve::KnownHosts.fingerprint_for("[fe80::1%wlan0]", path).should be_nil
        Burl::Serve::KnownHosts.fingerprint_for("[fe80::1]", path).should be_nil
      end
    end

    it "never lets a different host satisfy a pin" do
      with_config do |config|
        path = File.join(config, "known_hosts")
        Burl::Serve::KnownHosts.pin!("key.local", "SHA256:aaa", path)
        Burl::Serve::KnownHosts.pin!("10.0.0.2", "SHA256:aaa", path)
        Burl::Serve::KnownHosts.pin!("[FE80::1]", "SHA256:aaa", path)
        # Same letters, other names; and U+212A KELVIN SIGN, which Unicode
        # lowercases to `k` and DNS does not fold at all.
        others = ["\u212Aey.local", "key.local.example", "ey.local", "akey.local",
                  "key.locaI", "key-local", "key.local..", "10.0.0.20", "10.0.0.2.example",
                  "167772180", "[::ffff:10.0.0.20]", "[::10.0.0.2]", "10.0.0.2 x", "[fe80::10]"]
        others.each do |host|
          {host, Burl::Serve::KnownHosts.fingerprint_for(host, path)}.should eq({host, nil})
        end
        # Unpinned, so the different host is pinned under its own line.
        Burl::Serve::KnownHosts.check!("http://\u212Aey.local:7373", "SHA256:bbb", path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Pinned)
        Burl::Serve::KnownHosts.fingerprint_for("key.local", path).should eq("SHA256:aaa")
        # The same address, hex in either case, is the same host.
        Burl::Serve::KnownHosts.fingerprint_for("[fe80::1]", path).should eq("SHA256:aaa")
      end
    end
  end

  describe Burl::Serve::Client do
    it "learns a host's fingerprint from its key rather than from its word" do
      # The host answers with the key and never with the fingerprint. A
      # host that stated its own fingerprint would be asking to be
      # believed about the one thing the client must derive.
      with_host do |_db, host, gate|
        raw = HTTP::Client.get("#{host.base_url}/host",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        raw.status_code.should eq(200)
        parsed = JSON.parse(raw.body)
        parsed["key"].as_s.should eq(host.host_key.hex)
        parsed["fingerprint"]?.should be_nil

        identity = Burl::Serve::Client.identify(host.base_url, gate.code)
        identity.fingerprint.should eq(host.host_key.fingerprint)
      end
    end

    it "requires the code before it says which machine it is" do
      # `/host` is behind the gate for a reason worth asserting: an
      # ungated one would hand every stranger on the network the key they
      # would need to impersonate this host, and the fingerprint would
      # then prove nothing at all.
      with_host do |_db, host, _gate|
        HTTP::Client.get("#{host.base_url}/host").status_code.should eq(401)
      end
    end

    it "verifies the proof on the answer it acts on, not only on /host" do
      with_host do |db, host, gate|
        identity = Burl::Serve::Client.identify(host.base_url, gate.code)
        answer = Burl::Serve::Client.roots(host.base_url, gate.code, identity)
        answer.live.should eq(db.merkle.root_hash)
      end
    end

    it "refuses an answer whose proof does not match the key it pinned" do
      # A splice: `/host` relayed to the real machine, `/burl` answered by
      # somebody else. The nonce is what makes a recorded proof useless in
      # a second exchange.
      with_host do |_db, host, gate|
        identity = Burl::Serve::Client.identify(host.base_url, gate.code)
        impostor = Burl::Serve::Client::Identity.new(
          Burl::Serve::HostKey.generate.key, identity.fingerprint)
        expect_raises(Burl::Serve::Client::Unverified, /does not match/) do
          Burl::Serve::Client.roots(host.base_url, gate.code, impostor)
        end
      end
    end

    it "refuses a host that sends no proof at all, in different words" do
      # A version problem, not an attack, and a person acts on the two
      # differently -- so they get different sentences.
      with_host do |_db, host, gate|
        identity = Burl::Serve::Client.identify(host.base_url, gate.code)
        head = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Type: application/json\r\n\r\n"
        with_raw_host(head, "{}".to_slice) do |url|
          expect_raises(Burl::Serve::Client::Unverified, /sent no #{Burl::Serve::Host::PROOF_HEADER}/) do
            Burl::Serve::Client.roots(url, gate.code, identity)
          end
        end
      end
    end

    it "refuses before a byte lands when a fetch cannot prove its host" do
      with_host do |_db, host, gate|
        identity = Burl::Serve::Client.identify(host.base_url, gate.code)
        impostor = Burl::Serve::Client::Identity.new(
          Burl::Serve::HostKey.generate.key, identity.fingerprint)
        with_fetch_path do |path|
          expect_raises(Burl::Serve::Client::Unverified) do
            Burl::Serve::Client.fetch(host.base_url, gate.code, path, identity: impostor)
          end
          File.exists?(path).should be_false
          File.exists?(Burl::Serve::Client.partial_path(path)).should be_false
        end
      end
    end

    # #434's progress hook, which exists so `burl-ui` can draw a footer
    # while a snapshot arrives. Before it, `.fetch` streamed to
    # completion and returned, and nothing could say how far along it
    # was.
    it "434: reports progress as the body streams, ending at the fetched size" do
      with_host do |_db, host, gate|
        with_scratch_path do |path|
          seen = [] of {Int64, Int64?}
          done = Burl::Serve::Client.fetch(host.base_url, gate.code, path,
            progress: ->(so_far : Int64, total : Int64?) { seen << {so_far, total}; nil })

          # That it fired at all, before anything about what it said --
          # a hook that silently stopped being called would leave every
          # assertion below vacuously true on an empty array.
          seen.should_not be_empty
          seen.last[0].should eq(done.bytes)
          seen.last[0].should eq(File.size(path))
          # Monotone, and counted in bytes on disk rather than bytes
          # this call moved, which is the distinction a resumed fetch
          # turns into a visible one.
          seen.map(&.[0]).should eq(seen.map(&.[0]).sort)
          seen.last[1].should eq(done.bytes)
        end
      end
    end

    # And the rule that keeps a footer from costing a transfer.
    it "434: a raising progress hook does not take the fetch down with it" do
      with_host do |db, host, gate|
        with_scratch_path do |path|
          calls = 0
          done = Burl::Serve::Client.fetch(host.base_url, gate.code, path,
            progress: ->(_so_far : Int64, _total : Int64?) do
              calls += 1
              raise "the footer fell over"
            end)

          # The fetch completed, whole and verified, and the hook really
          # did raise -- both halves, because "it did not crash" is also
          # what a hook that was never called looks like.
          calls.should be > 0
          done.bytes.should eq(File.size(path))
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

    # A 206 places its bytes by `bytes FIRST-LAST/TOTAL`. A `*` total is
    # legal only on a 416, so a resume answered with one is refused. The
    # same answer with the total is the control that the fake host is
    # believed.
    it "refuses a resume whose Content-Range has no total" do
      with_host do |_db, host, gate|
        whole = HTTP::Client.get("#{host.base_url}/burl",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        bytes = whole.body.to_slice
        half = bytes.size // 2
        rest = bytes[half, bytes.size - half]
        {bytes.size.to_s, "*"}.each do |total|
          head = String.build do |io|
            io << "HTTP/1.1 206 Partial Content\r\nContent-Length: #{rest.size}\r\n"
            io << "Content-Range: bytes #{half}-#{bytes.size - 1}/#{total}\r\n"
            io << "ETag: #{whole.headers["ETag"]}\r\n"
            io << Burl::Serve::Host::DIGEST_HEADER << ": "
            io << whole.headers[Burl::Serve::Host::DIGEST_HEADER] << "\r\n\r\n"
          end
          with_fetch_path do |path|
            partial = Burl::Serve::Client.partial_path(path)
            Dir.mkdir(File.dirname(partial), 0o700) # the pull directory burl makes (ATREST M2)
            File.write(partial, bytes[0, half])
            File.write("#{partial}.meta", {"etag" => whole.headers["ETag"], "length" => bytes.size}.to_json)
            with_raw_host(head, rest) do |url|
              if total == "*"
                expect_raises(Burl::Serve::Client::Corrupt, /no usable Content-Range/) do
                  Burl::Serve::Client.fetch(url, gate.code, path)
                end
              else
                Burl::Serve::Client.fetch(url, gate.code, path).resumed_from.should eq(half)
              end
            end
          end
        end
      end
    end

    it "leaves an earlier partial alone when the host simply says no" do
      # A 401 is evidence about this attempt and none at all about bytes
      # a previous one already verified the length of.
      with_host do |_db, host, gate|
        with_fetch_path do |path|
          partial = Burl::Serve::Client.partial_path(path)
          Dir.mkdir(File.dirname(partial), 0o700) # the pull directory burl makes (ATREST M2)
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
          Dir.mkdir(File.dirname(partial), 0o700) # the pull directory burl makes (ATREST M2)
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
          Dir.mkdir(File.dirname(partial), 0o700) # the pull directory burl makes (ATREST M2)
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
        with_config do
          with_test_db do |db|
            stdout, stderr = IO::Memory.new, IO::Memory.new
            Burl::CLI.run(
              ["serve", db.path, "--port=#{taken.local_address.port}"], stdout, stderr)
              .should eq(Burl::CLI::REFUSED)
            stderr.to_s.lines.size.should eq(1)
          end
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

    it "fetches a snapshot, says what it verified, and pins who it was" do
      with_config do |config|
        with_host do |_db, host, gate|
          with_scratch_path do |path|
            stdout, stderr = IO::Memory.new, IO::Memory.new
            Burl::CLI.run(["fetch", host.base_url, path, "--code=#{gate.code}"], stdout, stderr)
              .should eq(Burl::CLI::OK)
            stdout.to_s.should contain("sha256 verified")
            stdout.to_s.should contain("host #{host.host_key.pair.fingerprint} (new; pinned")
            stderr.to_s.should be_empty
            File.exists?(path).should be_true

            File.read(File.join(config, "burl", "known_hosts"))
              .should contain("127.0.0.1 #{host.host_key.fingerprint}")
          end
        end
      end
    end

    it "remembers where it fetched from, port included, for the Serve panel's list" do
      # Plan 411 D1-1: the list tries these by address over a VPN.
      with_config do |config|
        with_host do |_db, host, gate|
          with_scratch_path do |path|
            recent = File.join(config, "burl", "recent_hosts")
            File.exists?(recent).should be_false
            Burl::CLI.run(["fetch", host.base_url, path, "--code=#{gate.code}"],
              IO::Memory.new, IO::Memory.new).should eq(Burl::CLI::OK)
            entries = Burl::Serve::RecentHosts.entries(recent)
            entries.map { |e| {e.host, e.port} }.should eq([{"127.0.0.1", host.address.not_nil!.port.to_u16}])
          end
        end
      end
    end

    it "remembers nothing from a fetch that was refused" do
      with_config do |config|
        with_host do |_db, host, _gate|
          with_scratch_path do |path|
            Burl::CLI.run(["fetch", host.base_url, path, "--code=000000"],
              IO::Memory.new, IO::Memory.new).should_not eq(Burl::CLI::OK)
            File.exists?(File.join(config, "burl", "recent_hosts")).should be_false
          end
        end
      end
    end

    it "refuses a fingerprint that is not the one somebody read off the screen" do
      with_config do
        with_host do |_db, host, gate|
          with_scratch_path do |path|
            stdout, stderr = IO::Memory.new, IO::Memory.new
            Burl::CLI.run(
              ["fetch", host.base_url, path, "--code=#{gate.code}",
               "--fingerprint=SHA256:notthisone"], stdout, stderr)
              .should eq(Burl::CLI::REFUSED)
            stderr.to_s.should contain("you named SHA256:notthisone")
            stdout.to_s.should be_empty
            File.exists?(path).should be_false
          end
        end
      end
    end

    it "refuses a second host answering on an address it already pinned" do
      # The failure ADR-0034 named and left open: "nothing stops another
      # machine on the LAN answering on an address you typed". Two hosts,
      # one loopback address, and the second one is refused before a byte
      # of database moves.
      with_config do
        with_host do |_db, first, gate|
          with_scratch_path do |path|
            Burl::CLI.run(["fetch", first.base_url, path, "--code=#{gate.code}"],
              IO::Memory.new, IO::Memory.new).should eq(Burl::CLI::OK)
          end
        end

        with_host do |_db, second, gate|
          with_scratch_path do |path|
            stdout, stderr = IO::Memory.new, IO::Memory.new
            Burl::CLI.run(["fetch", second.base_url, path, "--code=#{gate.code}"],
              stdout, stderr).should eq(Burl::CLI::REFUSED)
            stderr.to_s.should contain("host key for 127.0.0.1 changed")
            stderr.to_s.should contain("Nothing was fetched")
            stderr.to_s.should contain("known_hosts")
            stdout.to_s.should be_empty
            File.exists?(path).should be_false
          end
        end
      end
    end

    it "says it is resuming, and says it is starting over" do
      with_config do
        with_host do |_db, host, gate|
          with_fetch_path do |path|
            partial = Burl::Serve::Client.partial_path(path)
            Dir.mkdir(File.dirname(partial), 0o700) # the pull directory burl makes (ATREST M2)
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
    end

    it "corrects itself when the resume it announced turned into a restart" do
      # The "resuming at N of M" line is printed before the transfer,
      # because a transfer takes time. It can turn out to have been
      # wrong -- `If-Range` may not match and the host sends the whole
      # file -- so the verb says so afterwards rather than leaving a
      # sentence that is true only some of the time.
      with_config do
        with_host do |_db, host, gate|
          with_fetch_path do |path|
            partial = Burl::Serve::Client.partial_path(path)
            Dir.mkdir(File.dirname(partial), 0o700) # the pull directory burl makes (ATREST M2)
            File.write(partial, "from a host that has since moved")
            File.write("#{partial}.meta",
              {"etag" => %("#{"0" * 64}"), "length" => 9_999_999}.to_json)

            stdout, stderr = IO::Memory.new, IO::Memory.new
            Burl::CLI.run(["fetch", host.base_url, path, "--code=#{gate.code}"],
              stdout, stderr).should eq(Burl::CLI::OK)
            stdout.to_s.should contain("resuming at 32 of 9999999 bytes")
            stdout.to_s.should contain("the host's snapshot had moved")
            stdout.to_s.should contain("sha256 verified")
            stderr.to_s.should be_empty

            Burl::Database.open(path).tap(&.close)
          end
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
      with_config do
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
    end

    it "lists a host's roots" do
      with_config do
        with_host do |db, host, gate|
          stdout, stderr = IO::Memory.new, IO::Memory.new
          Burl::CLI.run(["roots", host.base_url, "--code=#{gate.code}"], stdout, stderr)
            .should eq(Burl::CLI::OK)
          stdout.to_s.should contain(db.merkle.root_hash[0, 12])
          stdout.to_s.should contain("root(s)")
          stdout.to_s.should contain("host v2:")
        end
      end
    end
  end
end

# ADR-0034 §5's last sentence: "Phase 2 is this endpoint pointed the other
# way, not a second endpoint." Nothing below adds a route, a tool or a
# write surface -- it is `Import`, which has been in the tree since #195,
# reached over a socket that already existed.
describe "reintegrating from someone else's server" do
  describe Burl::Import do
    it "predicts, from /roots alone, the base the engine will actually choose" do
      # **The guard against two implementations of one rule drifting.**
      # `Import.shared_base` intersects a JSON array off a wire;
      # `Import.discover_base` intersects an attached database in SQL.
      # They are the same rule and cannot be the same code, so this
      # example makes the engine answer the question a second way and
      # compares.
      with_pair do |home, _theirs, host, gate|
        answer = Burl::Serve::Client.roots(host.base_url, gate.code)
        predicted = Burl::Import.shared_base(home, answer.roots.map(&.hash))

        with_fetch_path do |fetched|
          Burl::Serve::Client.fetch(host.base_url, gate.code, fetched)
          report = Burl::Import.report(home, fetched)
          report.base_root.should eq(predicted)
          # And it really is a discovered base, not a stamped one -- if
          # this were nil-checked the wrong way round the example above
          # would be testing the fast path instead.
          report.copy_id.should be_nil
        end
      end
    end

    it "refuses two strangers, whose only tree in common is the empty one" do
      # **Measured, and it is why the two refusals both have to exist.**
      # Two databases built here from nothing do intersect -- on the empty
      # forest, whose hash is identical in every `.burl` that ever
      # existed, and which each of them still names. Taking it as a base
      # would union two strangers' files without a word, so it is skipped
      # and the refusal says which situation this is rather than claiming
      # nothing was shared.
      with_test_db do |mine|
        Burl::Notes.new(mine.db).create(title: "Mine", body: "alone", parent_id: nil)
        mine.save

        with_test_db do |stranger|
          Burl::Notes.new(stranger.db).create(title: "Theirs", body: "alone", parent_id: nil)
          stranger.save

          shared = mine.merkle.roots.map(&.hash).to_set &
                   stranger.merkle.roots.map(&.hash).to_set
          shared.size.should eq(1)

          message = expect_raises(Burl::Import::Refused) do
            Burl::Import.shared_base(mine, stranger.merkle.roots.map(&.hash))
          end.message.not_nil!
          message.should contain("no shared root")
          message.should contain("the empty one every database passes through")
          message.should contain("Nothing was fetched")
        end
      end
    end

    it "names both meanings when there is nothing in common at all" do
      # ADR-0034 §4. "No shared root" is either "never related" or
      # "related, and the tree you parted at has since been pruned", and
      # nothing distinguishes them -- so the refusal must not pick one.
      # This is the branch a machine that has been away too long lands in,
      # which is what makes the checkpoint retention window a networking
      # parameter.
      with_test_db do |mine|
        Burl::Notes.new(mine.db).create(title: "Mine", body: "alone", parent_id: nil)
        mine.save

        message = expect_raises(Burl::Import::Refused) do
          Burl::Import.shared_base(mine, ["0" * 64])
        end.message.not_nil!
        message.should contain("no shared root")
        message.should contain("never related")
        message.should contain("pruned")
        message.should contain("nothing distinguishes the two")
        message.should contain("Nothing was fetched")
      end
    end
  end

  describe Burl::CLI do
    it "refuses a database that is not there before it says a word to a host" do
      # The one refusal available for free, taken first: a typo in the
      # local path should not be announced to a machine on the network,
      # and should not put a line on stdout ahead of the refusal.
      with_config do
        with_host do |_db, host, gate|
          stdout, stderr = IO::Memory.new, IO::Memory.new
          Burl::CLI.run(
            ["related", "/nowhere/absent.burl", host.base_url, "--code=#{gate.code}"],
            stdout, stderr).should eq(Burl::CLI::REFUSED)
          stdout.to_s.should be_empty
          stderr.to_s.lines.size.should eq(1)
        end
      end
    end

    it "answers relatedness without downloading anything" do
      with_config do
        with_pair do |home, _theirs, host, gate|
          before = File.size(home.path)
          stdout, stderr = IO::Memory.new, IO::Memory.new
          Burl::CLI.run(["related", home.path, host.base_url, "--code=#{gate.code}"],
            stdout, stderr).should eq(Burl::CLI::OK)
          stdout.to_s.should contain("shared root(s); a merge would use")
          stdout.to_s.should contain("nothing was fetched")
          stderr.to_s.should be_empty
          File.size(home.path).should eq(before)
        end
      end
    end

    it "refuses an unrelated host before a byte moves" do
      with_config do
        with_host do |_db, host, gate|
          with_test_db do |stranger|
            Burl::Notes.new(stranger.db).create(title: "Elsewhere", body: "x", parent_id: nil)
            stranger.save

            with_fetch_path do |fetched|
              stdout, stderr = IO::Memory.new, IO::Memory.new
              Burl::CLI.run(
                ["pull", stranger.path, host.base_url, fetched, "--code=#{gate.code}"],
                stdout, stderr).should eq(Burl::CLI::REFUSED)
              stderr.to_s.should contain("no shared root")
              # The point of asking `/roots` first: the refusal cost two
              # small requests, and the snapshot was never transferred.
              File.exists?(fetched).should be_false
              File.exists?(Burl::Serve::Client.partial_path(fetched)).should be_false
            end
          end
        end
      end
    end

    it "pulls, reports what a merge would do, and applies none of it" do
      # "A drain is never a side effect of a fetch." The assertion is
      # behavioural rather than a reading of the source: after a pull that
      # found real work to do, home's live root has not moved and there is
      # no import row -- which is what applying would leave behind.
      with_config do
        with_pair do |home, _theirs, host, gate|
          root_before = home.merkle.root_hash
          imports_before = home.db.scalar("SELECT count(*) FROM imports").as(Int64)

          with_fetch_path do |fetched|
            stdout, stderr = IO::Memory.new, IO::Memory.new
            Burl::CLI.run(
              ["pull", home.path, host.base_url, fetched, "--code=#{gate.code}"],
              stdout, stderr).should eq(Burl::CLI::OK)

            stdout.to_s.should contain("related: a merge would use base")
            # A pull by diff (plan 247 slice B); cli_pull_diff_spec covers
            # an older host's whole download.
            stdout.to_s.should contain("rebuilt from")
            stdout.to_s.should contain("Only theirs")
            stdout.to_s.should contain("nothing was written")
            stdout.to_s.should contain("to apply it: burl-backend merge")
            stderr.to_s.should be_empty

            File.exists?(fetched).should be_true
            home.merkle.root_hash.should eq(root_before)
            home.db.scalar("SELECT count(*) FROM imports").as(Int64).should eq(imports_before)
            home.db.scalar("SELECT count(*) FROM merge_conflicts").as(Int64).should eq(0)
            home.db.scalar("SELECT count(*) FROM notes WHERE title = 'Only theirs'")
              .as(Int64).should eq(0)
          end
        end
      end
    end

    it "applies only on the second command, which knows nothing about a network" do
      # The whole shape of phase 2's third item. `merge` predates all of
      # this, takes a local path, and could not name a host if it wanted
      # to -- so a remote drain cannot happen without somebody typing a
      # command about a file on this disk.
      with_config do
        with_pair do |home, _theirs, host, gate|
          with_fetch_path do |fetched|
            Burl::CLI.run(["pull", home.path, host.base_url, fetched, "--code=#{gate.code}"],
              IO::Memory.new, IO::Memory.new).should eq(Burl::CLI::OK)

            stdout, stderr = IO::Memory.new, IO::Memory.new
            Burl::CLI.run(["merge", home.path, fetched], stdout, stderr)
              .should eq(Burl::CLI::OK)
            stderr.to_s.should be_empty
          end

          # Reopened, because the drain ran on the CLI's own connection.
          drained = Burl::Database.open(home.path)
          begin
            drained.db.scalar("SELECT count(*) FROM notes WHERE title = 'Only theirs'")
              .as(Int64).should eq(1)
          ensure
            drained.close
          end
        end
      end
    end

    it "records nothing about the host, and mints no lineage" do
      # ADR-0034 §3 said a *fetch* writes nothing to the served database.
      # This is the other end of the same question, which nothing had to
      # answer before: what does a remote merge write to the *fetching*
      # one? Exactly what a local merge of the same file writes, and not
      # one row more.
      #
      # In particular no `published_copies` row and no `fork:` pin: the
      # fetched file is unstamped, so the drain goes through discovery and
      # the network mints no lineage in either direction. And nothing
      # names the host -- not the URL, not the fingerprint. ADR-0034's
      # rejected alternatives are why: anything written into a `.burl` is
      # inherited by every `cp` of it, so a note of which machine this
      # came from would be a claim every copy made about a machine most of
      # them never met. The client's own record of where it fetched from
      # lives in `known_hosts`, outside the database, where machine state
      # belongs.
      with_config do
        with_pair do |home, _theirs, host, gate|
          with_fetch_path do |fetched|
            Burl::CLI.run(["pull", home.path, host.base_url, fetched, "--code=#{gate.code}"],
              IO::Memory.new, IO::Memory.new).should eq(Burl::CLI::OK)
            Burl::CLI.run(["merge", home.path, fetched], IO::Memory.new, IO::Memory.new)
              .should eq(Burl::CLI::OK)

            drained = Burl::Database.open(home.path)
            begin
              drained.published_copies.size.should eq(0)
              drained.merkle.roots.map(&.name).any?(&.starts_with?("fork:")).should be_false

              drained.db.scalar("SELECT count(*) FROM imports").as(Int64).should eq(1)
              drained.db.scalar("SELECT source_kind FROM imports").as(String).should eq("copy")
              drained.db.query_one?("SELECT copy_id FROM imports", as: String?).should be_nil

              # Nothing anywhere in the file names the machine it came
              # from. Asked of the bytes rather than of a column list, so
              # a future column would have to answer it too.
              bytes = File.open(drained.path, "rb") { |file| file.gets_to_end }
              bytes.should_not contain(host.base_url)
              bytes.should_not contain(host.host_key.fingerprint)
            ensure
              drained.close
            end
          end
        end
      end
    end

    it "carries a lineage it is served, and still mints none" do
      # **Found by driving the real binary against `just play`'s pair,
      # and it corrects the easy version of the answer above.** A
      # `published_copies` row is inside the `.burl`, so a snapshot of a
      # file home once published *inherits* it -- #224's "whatever home
      # stamps into a file is copied along with the file", arriving by
      # network instead of by `cp`. The drain then takes the stamped fast
      # path and advances that lineage's row, which is correct: it really
      # is that copy's lineage, and the transport had no say in it.
      #
      # So the honest rule is narrower than "a remote merge records
      # nothing about copies": **a remote merge records exactly what a
      # local merge of the same bytes records**, and which path it takes
      # was decided by what the served file already carried. The network
      # mints no lineage in either direction (ADR-0034 §3 for the host,
      # the example above for the client) -- it can only carry one that
      # already existed.
      with_config do
        with_test_db do |home|
          Burl::Notes.new(home.db).create(title: "Shared", body: "before", parent_id: nil)
          home.save

          with_scratch_path do |copy_path|
            copy_id = home.publish_copy_to(copy_path)
            home.published_copies.size.should eq(1)

            copy = Burl::Database.open(copy_path)
            begin
              Burl::Notes.new(copy.db).create(title: "On the road", body: "later", parent_id: nil)
              copy.save

              gate = Burl::Serve::Gate.new
              host = Burl::Serve::Host.new(copy, gate, log: nil)
              host.bind("127.0.0.1", 0)
              spawn { host.listen }
              Fiber.yield
              begin
                with_fetch_path do |fetched|
                  Burl::CLI.run(
                    ["pull", home.path, host.base_url, fetched, "--code=#{gate.code}"],
                    IO::Memory.new, IO::Memory.new).should eq(Burl::CLI::OK)
                  Burl::CLI.run(["merge", home.path, fetched],
                    IO::Memory.new, IO::Memory.new).should eq(Burl::CLI::OK)
                end
              ensure
                host.close
              end
            ensure
              copy.close
            end

            drained = Burl::Database.open(home.path)
            begin
              # Still one, the one home minted at publish time. The pull
              # added none and the merge added none.
              drained.published_copies.size.should eq(1)
              drained.published_copies.first.copy_id.should eq(copy_id)
              drained.published_copies.first.consumed?.should be_true
            ensure
              drained.close
            end
          end
        end
      end
    end

    it "keeps a conflict a question, over the network as anywhere else" do
      # #149's rule, third venue. Both answers to a conflict discard
      # something somebody wrote, which is why burl's own resolver binds
      # `Enter` to neither -- so a pull may *predict* a conflict, a merge
      # may *queue* one, and nothing reachable from a socket answers one.
      with_config do
        with_pair do |home, theirs, host, gate|
          # One *block*, edited on both sides -- `import_spec.cr`'s tier 3
          # shape. Rewriting each side's whole body is not the same thing
          # and was the first draft of this example: it re-keys the
          # blocks, so the drain reads deletions and additions and merges
          # them without a question, and the example passed while
          # asserting nothing. A conflict is two edits to one stable id.
          shared = Burl::Notes.new(home.db).all.find { |note| note.title == "Shared" }.not_nil!
          sid = Burl::Blocks.new(home.db).of(shared.id)[0].stable_id
          Burl::Blocks.new(home.db).set_text(sid, "mine wrote this line")
          home.save

          Burl::Blocks.new(theirs.db).set_text(sid, "theirs wrote a different line")
          theirs.save

          with_fetch_path do |fetched|
            stdout, stderr = IO::Memory.new, IO::Memory.new
            status = Burl::CLI.run(
              ["pull", home.path, host.base_url, fetched, "--code=#{gate.code}"],
              stdout, stderr)
            status.should eq(Burl::CLI::CONFLICTS)
            stdout.to_s.should contain("conflict(s)")

            # Predicted, and still not queued: the pull applied nothing,
            # so there is nothing for anybody to answer yet.
            home.db.scalar("SELECT count(*) FROM merge_conflicts").as(Int64).should eq(0)

            Burl::CLI.run(["merge", home.path, fetched], IO::Memory.new, IO::Memory.new)
              .should eq(Burl::CLI::CONFLICTS)

            drained = Burl::Database.open(home.path)
            begin
              # Queued, unresolved, and waiting for a person at a screen.
              drained.db.scalar("SELECT count(*) FROM merge_conflicts WHERE resolved_at IS NULL")
                .as(Int64).should be > 0
            ensure
              drained.close
            end
          end
        end
      end
    end

    it "names related and pull in its usage, and says which one applies" do
      stderr = IO::Memory.new
      Burl::CLI.run([] of String, IO::Memory.new, stderr).should eq(Burl::CLI::REFUSED)
      stderr.to_s.should contain("burl-backend related PATH URL")
      stderr.to_s.should contain("burl-backend pull PATH URL DESTINATION")
      stderr.to_s.should contain("it never applies one")
    end
  end
end

# Serving a notebook that was replaced on disk while it was open (BUG
# note 666's backlog, burl-fb's ruling 2026-10-17). The host's pool
# refuses a connection on the replacement (`Database#refuse_stranger!`),
# so a request whose read overlaps the window's own is refused rather
# than answered from the other file. The refusal says why, in the
# footer's words, as a 409 rather than the catch-all 500.
#
# X and Y each carry a stored live root, and the WAL is empty at the
# rename: with X's frames still in it, a connection on Y reads them over
# Y's pages, and the overlapped read before this fix reported X's root
# out of a blend of the two files.
private def with_replaced_host(&)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(title: "x-served", body: "x", parent_id: nil)
    x_root = db.merkle.update_root!
    db.save
    other = "#{db.path}.y"
    y = Burl::Database.create(other)
    Burl::Notes.new(y.db).create(title: "y-own", body: "y", parent_id: nil)
    y_root = y.merkle.update_root!
    y.close
    File.rename(other, db.path)
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(db, gate, log: nil)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield db, host, gate, x_root, y_root
    ensure
      host.close
    end
  end
end

# The window's read, in flight while the request is answered.
private def with_the_window_reading(db : Burl::Database, &)
  held = db.db.pool.checkout
  begin
    yield
  ensure
    db.db.pool.release(held)
  end
end

describe "a host whose notebook was replaced on disk" do
  it "answers from the file it opened when no other read overlaps" do
    with_replaced_host do |_db, host, gate, x_root, y_root|
      response = HTTP::Client.get("#{host.base_url}/roots", headers: signed_in_cookie(host, gate))
      response.status_code.should eq(200)
      response.body.should contain(x_root)
      response.body.should_not contain(y_root)
    end
  end

  it "refuses a read that overlaps the window's with a 409 that says why" do
    with_replaced_host do |db, host, gate, _x_root, y_root|
      headers = signed_in_cookie(host, gate)
      response = with_the_window_reading(db) { HTTP::Client.get("#{host.base_url}/roots", headers: headers) }
      response.body.should_not contain(y_root)
      response.status_code.should eq(409)
      response.body.should eq("#{Burl::Serve::Host::REPLACED_ON_DISK}\n")
    end
  end

  # What a person pulling sees: `Client::Refused`'s message is the text
  # the pull panel shows (`app_pull.cr`).
  it "gives a pull the reason, not a generic failure" do
    with_replaced_host do |db, host, gate, _x_root, _y_root|
      with_scratch_path do |path|
        failure = with_the_window_reading(db) do
          Burl::Serve::Client.fetch(host.base_url, gate.code, path)
          nil
        rescue ex : Burl::Serve::Client::Refused
          ex
        end
        failure.should_not be_nil
        failure.try(&.status).should eq(409)
        failure.try(&.message).should eq("the host answered 409: #{Burl::Serve::Host::REPLACED_ON_DISK}")
      end
    end
  end
end

# `POST /receive` meets a replacement at two points (burl-ff's pass, F1).
# Before the drain commits, nothing lands and the 409 is the plain
# refusal. After it commits, `#save` is what is refused: the drain is in
# the notebook the host opened, and only the file at the path is new.
# The hook places the rename between the two; nil everywhere else.
class Burl::Database
  class_property after_import_for_spec : Proc(Nil)? = nil

  def import_from!(source_path : String, origin : String? = nil,
                   from_network : Bool = false, rebuild_record : Bool = false) : Burl::Import::Result
    result = previous_def
    Burl::Database.after_import_for_spec.try &.call
    result
  end
end

# A notebook with one note, `y-own`, renamed onto `path`.
private def rename_another_onto(path : String) : Nil
  other = "#{path}.y"
  y = Burl::Database.create(other)
  Burl::Notes.new(y.db).create(title: "y-own", body: "y", parent_id: nil)
  y.close
  File.rename(other, path)
end

private def sent_back_count(path : String) : Int64
  reader = Burl::Database.open_reader(path, checkpoint_on_close: false)
  begin
    reader.db.scalar("SELECT count(*) FROM notes WHERE title = 'Sent back'").as(Int64)
  ensure
    reader.close
  end
end

describe "a host receiving into a notebook replaced on disk" do
  it "refuses a push that arrives after the replacement, saying it was replaced" do
    with_receiving_host do |home, host, gate|
      upload = related_upload(home)
      rename_another_onto(home.path)
      response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: upload)
      response.status_code.should eq(409)
      response.body.should eq("#{Burl::Serve::Host::REPLACED_ON_DISK}\n")
      sent_back_count(home.path).should eq(0)
    end
  end

  it "says a push landed in the original when the replacement comes after it committed" do
    with_receiving_host do |home, host, gate|
      upload = related_upload(home)
      original = "#{home.path}.original"
      File.link(home.path, original)
      renamed = false
      Burl::Database.after_import_for_spec = -> do
        rename_another_onto(home.path)
        renamed = true
        nil
      end
      begin
        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: upload)
        renamed.should be_true # the hook ran, between the commit and the save
        response.status_code.should eq(409)
        response.body.should eq("#{Burl::Serve::Host::RECEIVED_THEN_REPLACED}\n")
        sent_back_count(original).should eq(1)
        sent_back_count(home.path).should eq(0)
      ensure
        Burl::Database.after_import_for_spec = nil
        File.delete(original) if File.exists?(original)
      end
    end
  end
end

# The replacement is read off the refusal itself -- a `ReplacedRefused`,
# or a COMMIT the replacement's hook refused during this request -- and
# not off "the notebook was replaced" alone, so a failure that has
# nothing to do with it keeps its own answer (burl-ff's re-pass).
describe "a host whose notebook was replaced, answering an unrelated failure" do
  it "gives a malformed push the answer it gets when nothing was replaced" do
    garbage = "not a burl at all\n".to_slice
    control = with_receiving_host do |_home, host, gate|
      HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: garbage)
    end
    with_receiving_host do |home, host, gate|
      rename_another_onto(home.path)
      response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: garbage)
      home.replaced?(save: false).should be_true # the replacement is there to be misread
      response.status_code.should eq(control.status_code)
      response.body.should eq(control.body)
    end
  end
end

# burl-ff's pass on lane-awaysave, W3: a notebook moved away from its path
# is a transient state, not a replacement. The commit hook refuses the
# drain's adoption there too, and the host used to read that refusal as a
# replacement and answer "replaced on disk - reopen it".
describe "a host receiving into a notebook that is not at its path" do
  it "refuses a push that arrives while the notebook is away, saying to try again later" do
    with_receiving_host do |home, host, gate|
      upload = related_upload(home)
      away = "#{home.path}.away"
      File.rename(home.path, away)
      begin
        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: upload)
        response.status_code.should eq(409)
        response.body.should eq("#{Burl::Serve::Host::NOT_AT_PATH}\n")
      ensure
        File.rename(away, home.path)
      end
      sent_back_count(home.path).should eq(0)
    end
  end

  it "says a push landed when the notebook moves away after it committed" do
    with_receiving_host do |home, host, gate|
      upload = related_upload(home)
      away = "#{home.path}.away"
      moved = false
      Burl::Database.after_import_for_spec = -> do
        File.rename(home.path, away)
        moved = true
        nil
      end
      begin
        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: upload)
        moved.should be_true # the hook ran, between the commit and the save
        response.status_code.should eq(409)
        response.body.should eq("#{Burl::Serve::Host::RECEIVED_THEN_AWAY}\n")
      ensure
        Burl::Database.after_import_for_spec = nil
        File.rename(away, home.path) if File.exists?(away)
      end
      sent_back_count(home.path).should eq(1)
    end
  end
end

# UNKNOWNSCHEMA (plan 285): an upload into a notebook whose schema this
# build does not know is a drain into it, and is refused as one, with the
# notebook unchanged. On v1.69.0 the drain's own transaction skipped the
# write guard, and the refusal escaped the receive handler.
describe "POST /receive into a notebook whose schema this build does not know (UNKNOWNSCHEMA)" do
  it "answers 409 naming the schema, and drains nothing" do
    with_receiving_host do |home, host, gate|
      upload = related_upload(home)
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(home.path))}")
      begin
        raw.exec "ALTER TABLE imports ADD COLUMN mystery_column TEXT"
        raw.exec "CREATE TABLE mystery_table (token TEXT PRIMARY KEY)"
      ensure
        raw.close
      end
      Burl::SchemaKnowledge.remember!(home.db)
      Burl::SchemaKnowledge.unknown_objects_for(home.db).size.should eq(2)
      root_before = home.merkle.root_hash
      imports_before = home.db.scalar("SELECT count(*) FROM imports").as(Int64)

      response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code},
        body: upload)
      response.status_code.should eq(409)
      response.body.should contain("this build does not recognize")

      home.merkle.root_hash.should eq(root_before)
      home.db.scalar("SELECT count(*) FROM imports").as(Int64).should eq(imports_before)
      home.db.scalar("SELECT count(*) FROM notes WHERE title = 'Sent back'").as(Int64).should eq(0)
    end
  end
end
