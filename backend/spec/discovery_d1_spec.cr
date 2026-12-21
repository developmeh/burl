require "./spec_helper"
require "../src/burl/serve"

# Plan 411 D1-1, the parts that need no network namespace: the advert a
# served notebook publishes, `recent_hosts`, and the live `Lister` with
# multicast off. The socket half is `spec/discovery/netns-serve.sh`, run
# by `checks.burl-discovery-netns` in network namespaces.

# The other recorder, as another process: this spec binary run again with
# `BURL_SPEC_RECENT_THROUGH` set to `<path> <prefix> <count>`. It waits
# for a line on stdin, so that two of them start together, then records
# hosts `<prefix>-0` .. `<prefix>-<count - 1>` into `path` and exits
# before the spec runner starts. A method, so its locals stay its own.
#
# Each host whose `record!` logged that it gave up on the lock is named
# on stdout as `refused <host>`. Every call gets a log of its own, so a
# refusal names the host it skipped rather than being read off a shared
# stream. The text still goes on to stderr for whoever reads the run.
private def record_through(spec : String) : NoReturn
  path, prefix, count = spec.split(' ', 3)
  STDOUT.puts "ready"
  STDOUT.flush
  STDIN.gets
  count.to_i.times do |i|
    host = "#{prefix}-#{i}.example"
    log = IO::Memory.new
    Burl::Serve::RecentHosts.record!("http://#{host}:7373", nil, Time.utc, path, log: log)
    STDERR.print log.to_s
    STDOUT.puts "refused #{host}" if log.to_s.includes?(Burl::Serve::RecentHosts::NOT_RECORDED)
  end
  STDOUT.flush
  LibC._exit(0)
end

if through = ENV["BURL_SPEC_RECENT_THROUGH"]?
  record_through(through)
end

private FP_A = "SHA256:ab12" + "A" * 39
private FP_B = "SHA256:c7E0" + "B" * 39

# A scratch `recent_hosts`, and the lock file `record!` leaves beside it.
private def with_recent_path(&)
  with_scratch_path do |path|
    yield path
  ensure
    File.delete?("#{path}.lock")
  end
end

private def recent(port : UInt16, fingerprint : String? = nil, host = "127.0.0.1") : Burl::Discovery::Lister::Recent
  Burl::Discovery::Lister::Recent.new(host, port, "notes on laptop",
    Time.utc(2026, 10, 14), fingerprint)
end

# Waits on a condition with a deadline, yielding to the Lister's fibers.
private def eventually(seconds = 5, &)
  deadline = Time.instant + seconds.seconds
  until yield
    raise "timed out" if Time.instant > deadline
    sleep 10.milliseconds
  end
end

private def udp_5353_holders : Int32
  # `/proc/net/udp` names ports in hex; 5353 is 14E9.
  File.read_lines("/proc/net/udp").count(&.split[1]?.try(&.ends_with?(":14E9")))
end

# Every listing and gate a spec makes, closed after each example whether
# it passed or not. A listing left open never releases 5353, and the next
# example's listing then waits a full `RELEASE_WAIT` to bind, which turns
# one failure into a second, misleading one.
private LISTERS = [] of Burl::Discovery::Lister
private GATES   = [] of Channel(Nil)

private def track(lister : Burl::Discovery::Lister) : Burl::Discovery::Lister
  LISTERS << lister
  lister
end

private def gate! : Channel(Nil)
  made = Channel(Nil).new
  GATES << made
  made
end

Spec.after_each do
  # Gates first, so a close they hold can finish.
  GATES.each(&.close)
  GATES.clear
  LISTERS.each(&.close)
  LISTERS.clear
end

# Records which execution context closes it, so a spec can tell a socket
# closed by the context that waits on it from one closed under it.
# Recorded, and logged, only once `super` has closed the socket: a spec
# that waits for `closed_in` and then binds the port reads it as
# "released", and recorded first it raced the close and lost under
# checks.burl-coverage ("Address already in use").
#
# With a `gate`, its close waits until the spec opens the gate, which
# holds the release back for as long as a spec needs. Opens and closes go
# into a shared log, so a spec can read their order across two listings.
private class SpyBrowser < Burl::Discovery::Browser
  getter closed_in = [] of Fiber::ExecutionContext

  def initialize(log, port, *, group, socket = nil, @tag = "", @gate : Channel(Nil)? = nil,
                 @events : Array(String)? = nil, @events_mutex : Mutex = Mutex.new)
    super(log, port, group: group, socket: socket)
  end

  def open : Nil
    super
    @events_mutex.synchronize { @events.try(&.<<("open #{@tag}")) }
  end

  def close : Nil
    @gate.try(&.receive?)
    super
    @closed_in << Fiber::ExecutionContext.current
    @events_mutex.synchronize { @events.try(&.<<("close #{@tag}")) }
  end
end

# An open browser on loopback, with loopback as its "group", so the whole
# listing runs where there is no multicast route. Returns it and its port.
private def loopback_browser(gate : Channel(Nil)? = nil) : {SpyBrowser, Int32}
  socket = UDPSocket.new(Socket::Family::INET)
  socket.bind("127.0.0.1", 0)
  port = socket.local_address.port
  {SpyBrowser.new(nil, port, group: "127.0.0.1", socket: socket, gate: gate), port}
end

# Sends `advert` to a loopback browser on `port`: an announce, or with
# `GOODBYE_TTL` a goodbye.
private def send_advert(advert : Burl::Discovery::Advert, port : Int32,
                        ttl : UInt32 = Burl::Discovery::Responder::TTL) : Nil
  answers, additionals = advert.records(ttl)
  sender = UDPSocket.new(Socket::Family::INET)
  sender.send(Burl::Discovery::Message.encode(Burl::Discovery::Message.response(answers, additionals)),
    to: Socket::IPAddress.new("127.0.0.1", port))
  sender.close
end

describe "Burl::Discovery::Advert.serving" do
  it "names an instance <notebook> on <host> (<4 fingerprint chars>)" do
    advert = Burl::Discovery::Advert.serving(
      notebook: "notes", hostname: "nixos", fingerprint: FP_A, port: 7373_u16, address: "10.97.0.2")
    advert.instance.should eq("notes on nixos (ab12)")
    advert.display_name.should eq("notes on nixos")
    advert.host.should eq("nixos.local")
    advert.base_url.should eq("http://10.97.0.2:7373")
    advert.fingerprint.should eq(FP_A)
  end

  it "keeps two default-named machines serving one notebook name as two instances" do
    a = Burl::Discovery::Advert.serving("notes", "nixos", FP_A, 7373_u16, "10.0.0.1")
    b = Burl::Discovery::Advert.serving("notes", "nixos", FP_B, 7373_u16, "10.0.0.2")
    a.service_instance.should_not eq(b.service_instance)
  end

  it "takes the first label of a dotted hostname" do
    Burl::Discovery::Advert.serving("notes", "laptop.home.arpa", FP_A, 7373_u16, "10.0.0.1")
      .host.should eq("laptop.local")
  end

  it "fits a long notebook name into one label, keeping the suffix and whole characters" do
    advert = Burl::Discovery::Advert.serving("é" * 60, "nixos", FP_A, 7373_u16, "10.0.0.1")
    advert.instance.bytesize.should be <= Burl::Discovery::Name::MAX_LABEL
    advert.instance.should end_with(" (ab12)")
    advert.instance.valid_encoding?.should be_true
    advert.display_name.bytesize.should be <= Burl::Discovery::Advert::MAX_NAME_BYTES
  end

  it "round-trips through the wire with its A record, and a goodbye reads as withdrawn" do
    advert = Burl::Discovery::Advert.serving("notes", "nixos", FP_A, 7374_u16, "10.97.0.2")
    {Burl::Discovery::Responder::TTL, Burl::Discovery::Responder::GOODBYE_TTL}.each do |ttl|
      answers, additionals = advert.records(ttl)
      packet = Burl::Discovery::Message.decode(
        Burl::Discovery::Message.encode(Burl::Discovery::Message.response(answers, additionals)))
      heard = Burl::Discovery::Advert.from_packet?(packet).not_nil!
      heard.base_url.should eq("http://10.97.0.2:7374")
      heard.instance.should eq("notes on nixos (ab12)")
      heard.withdrawn?.should eq(ttl.zero?)
    end
  end

  it "refuses a hostname with no first label, which would encode as an empty label" do
    # `Serve::Host` takes the refusal as "not advertising" and goes on
    # serving (netns-serve.sh, arm 7).
    {"", ".lan"}.each do |hostname|
      expect_raises(Burl::Discovery::Refused, /no first label/) do
        Burl::Discovery::Advert.serving("notes", hostname, FP_A, 7373_u16, "10.0.0.1")
      end
    end
  end

  it "refuses a fingerprint that is not one" do
    expect_raises(Burl::Discovery::Refused) do
      Burl::Discovery::Advert.serving("notes", "nixos", "SHA256:short", 7373_u16, "10.0.0.1")
    end
  end
end

describe Burl::Serve::RecentHosts do
  it "writes one line per host, the newest pull winning, port and name included" do
    with_recent_path do |path|
      Burl::Serve::RecentHosts.entries(path).should be_empty
      Burl::Serve::RecentHosts.record!("http://10.0.0.2:7373", "notes on nixos", Time.utc(2026, 10, 1), path)
      Burl::Serve::RecentHosts.record!("http://10.0.0.3:7373", nil, Time.utc(2026, 10, 2), path)
      Burl::Serve::RecentHosts.record!("http://10.0.0.2:7374", "notes on nixos", Time.utc(2026, 10, 3), path)
      entries = Burl::Serve::RecentHosts.entries(path).sort_by(&.host)
      entries.map { |e| {e.host, e.port, e.name, e.pulled_at} }.should eq([
        {"10.0.0.2", 7374_u16, "notes on nixos", Time.utc(2026, 10, 3)},
        # No name known: the host stands in.
        {"10.0.0.3", 7373_u16, "10.0.0.3", Time.utc(2026, 10, 2)},
      ])
    end
  end

  # Two processes, each recording its own 200 hosts flat out. Without a
  # lock around the read-modify-rename, a writer that read before the
  # other's rename puts back a file without the other's host, and that
  # host is gone. Every line read off the file meanwhile has to be a whole
  # one, and no temporary file is left behind.
  #
  # A writer may still give up on the lock after `LOCK_WAIT` and skip its
  # pull, because a recent host is a convenience and recording one must
  # not hold up a pull (burl-p8-coordinator, 2026-10-30, BUG RECENTFLAKE).
  # Under kcov in the full check one writer did, and 1 host of 400 was
  # missing. So a host may be missing only when its own `record!` logged
  # the refusal, and every refusal logged must be missing. What fails here
  # is a host lost without a word.
  it "keeps every host when two processes record at once, and never shows a torn file" do
    with_recent_path do |path|
      count = 200
      prefixes = %w(left right)
      children = prefixes.map do |prefix|
        Process.new(Process.executable_path.not_nil!,
          env: {"BURL_SPEC_RECENT_THROUGH" => "#{path} #{prefix} #{count}"},
          input: Process::Redirect::Pipe, output: Process::Redirect::Pipe,
          error: Process::Redirect::Inherit)
      end
      begin
        children.each(&.output.gets.should(eq("ready")))
        children.each { |child| child.input.puts("go"); child.input.flush }
        torn = [] of String
        reads = 0
        until children.all?(&.terminated?)
          if File.exists?(path)
            reads += 1
            File.read_lines(path).each do |line|
              torn << line unless line.matches?(/\A\S+ \d+ \S+ \S+\z/)
            end
          end
          Fiber.yield
        end
        refused = children.flat_map do |child|
          child.output.gets_to_end.lines.compact_map(&.lchop?("refused "))
        end
        children.each(&.wait.success?.should(be_true))
        torn.should be_empty
        # The control that the watch above watched something.
        reads.should be > 0
        hosts = Burl::Serve::RecentHosts.entries(path).map(&.host).to_set
        missing = prefixes.flat_map { |prefix| (0...count).map { |i| "#{prefix}-#{i}.example" } }
          .reject { |host| hosts.includes?(host) }
        unless missing.empty? && refused.empty?
          STDERR.puts "  (#{missing.size} of #{count * 2} hosts missing, " \
                      "#{refused.size} refused with the lock held, #{reads} reads)"
        end
        missing.sort.should eq(refused.sort)
        # Both spellings of a temporary: this module's own before plan 186
        # moved the write to `AtomicReplace`, and the helper's hidden one.
        Dir.glob(["#{path}.*.tmp", File.join(File.dirname(path), ".#{File.basename(path)}.*.tmp")]).should be_empty
      ensure
        children.each { |child| child.terminate unless child.terminated? }
      end
    end
  end

  it "knows a host by any spelling of its name, keeping the newest spelling" do
    with_recent_path do |path|
      Burl::Serve::RecentHosts.record!("http://nixos.local:7373", nil, Time.utc(2026, 10, 1), path)
      Burl::Serve::RecentHosts.record!("http://Nixos.local:7374", "notes on nixos", Time.utc(2026, 10, 2), path)
      Burl::Serve::RecentHosts.entries(path).map { |e| {e.host, e.port, e.name} }
        .should eq([{"Nixos.local", 7374_u16, "notes on nixos"}])
      # An IP literal has no letters to fold, so distinct addresses stay
      # distinct.
      Burl::Serve::RecentHosts.record!("http://10.0.0.2:7373", nil, Time.utc(2026, 10, 3), path)
      Burl::Serve::RecentHosts.record!("http://10.0.0.20:7373", nil, Time.utc(2026, 10, 4), path)
      Burl::Serve::RecentHosts.entries(path).map(&.host).sort
        .should eq(["10.0.0.2", "10.0.0.20", "Nixos.local"])
    end
  end

  it "lists a host recorded under two spellings as one row" do
    with_recent_path do |path|
      Burl::Serve::RecentHosts.record!("http://nixos.local:7373", nil, Time.utc(2026, 10, 1), path)
      Burl::Serve::RecentHosts.record!("http://Nixos.local:7373", nil, Time.utc(2026, 10, 2), path)
      answers = ->(_recent : Burl::Discovery::Lister::Recent, _timeout : Time::Span) { true }
      lister = track Burl::Discovery::Lister.new(Burl::Serve::RecentHosts.recent(path, "#{path}.known"),
        mdns: false, probe: answers, launch: Burl::Discovery::Lister::SPAWN)
      eventually { lister.snapshot.looked_at }
      lister.snapshot.rows.map(&.host).should eq(["Nixos.local"])
      lister.close
    end
  end

  it "collapses spellings already in the file on the next write, keeping the newer entry" do
    with_recent_path do |path|
      # The newer spelling first, so position cannot stand in for age.
      File.write(path, "NixOS.local 7374 2026-10-03T00:00:00Z newer\n" \
                       "nixos.local 7373 2026-10-01T00:00:00Z older\n")
      Burl::Serve::RecentHosts.record!("http://10.0.0.9:7373", nil, Time.utc(2026, 10, 5), path)
      Burl::Serve::RecentHosts.entries(path).map { |e| {e.host, e.port, e.name} }.sort
        .should eq([{"10.0.0.9", 7373_u16, "10.0.0.9"}, {"NixOS.local", 7374_u16, "newer"}])
    end
  end

  it "reads spellings already in the file as one host, the newer entry, before any write" do
    with_recent_path do |path|
      # The newer spelling first, so position cannot stand in for age.
      written = "NixOS.local 7374 2026-10-03T00:00:00Z newer\n" \
                "nixos.local 7373 2026-10-01T00:00:00Z older\n"
      File.write(path, written)
      Burl::Serve::RecentHosts.recent(path, "#{path}.known").map { |r| {r.host, r.port, r.name} }
        .should eq([{"NixOS.local", 7374_u16, "newer"}])
      # Reading folds; only a write changes the file.
      File.read(path).should eq(written)
    end
  end

  it "takes the default port when the URL has none, and records nothing for a URL with no host" do
    with_recent_path do |path|
      Burl::Serve::RecentHosts.record!("http://laptop", nil, Time.utc, path)
      Burl::Serve::RecentHosts.record!("not a url", nil, Time.utc, path)
      Burl::Serve::RecentHosts.entries(path).map(&.port).should eq([7373_u16])
    end
  end

  it "skips a line it cannot read rather than refusing the file" do
    with_recent_path do |path|
      File.write(path, "garbage\n10.0.0.2 7374 2026-10-03T00:00:00Z notes\n10.0.0.4 port x y\n")
      Burl::Serve::RecentHosts.entries(path).map(&.host).should eq(["10.0.0.2"])
    end
  end

  it "builds the panel's listing from the file, trying each recent host" do
    with_recent_path do |path|
      Burl::Serve::RecentHosts.record!("http://127.0.0.1:1", "x", Time.utc, path)
      lister = track Burl::Serve::RecentHosts.listing(nil, nil, path, "#{path}.known", mdns: false,
        launch: Burl::Discovery::Lister::SPAWN)
      eventually { lister.snapshot.looked_at }
      lister.snapshot.recent_tried.should eq(1)
      lister.close
    end
  end

  it "gives each recent host the fingerprint pinned for it, and none to a host never pinned" do
    with_recent_path do |path|
      known = "#{path}.known"
      begin
        Burl::Serve::RecentHosts.record!("http://10.0.0.2:7374", "notes on nixos", Time.utc, path)
        Burl::Serve::RecentHosts.record!("http://10.0.0.3:7373", nil, Time.utc, path)
        Burl::Serve::KnownHosts.pin!("10.0.0.2", FP_A, known)
        Burl::Serve::RecentHosts.recent(path, known).map { |r| {r.host, r.port, r.fingerprint} }
          .sort_by(&.[0]).should eq([{"10.0.0.2", 7374_u16, FP_A}, {"10.0.0.3", 7373_u16, nil}])
      ensure
        File.delete?(known)
      end
    end
  end

  # The row is recorded as the newest spelling, and the pin was made under
  # the first; without the pin folding case, the row reads as unverified.
  it "keeps a recent row's fingerprint when the pin spells the host differently" do
    with_recent_path do |path|
      known = "#{path}.known"
      begin
        Burl::Serve::KnownHosts.pin!("nixos.local", FP_A, known)
        Burl::Serve::RecentHosts.record!("http://nixos.local:7373", nil, Time.utc(2026, 10, 1), path)
        Burl::Serve::RecentHosts.record!("http://Nixos.local:7373", nil, Time.utc(2026, 10, 2), path)
        Burl::Serve::RecentHosts.recent(path, known).map { |r| {r.host, r.fingerprint} }
          .should eq([{"Nixos.local", FP_A}])
      ensure
        File.delete?(known)
      end
    end
  end

  it "keeps the newer entry when an older pull is recorded after it" do
    with_recent_path do |path|
      Burl::Serve::RecentHosts.record!("http://Nixos.local:7374", "newer", Time.utc(2026, 10, 2), path)
      Burl::Serve::RecentHosts.record!("http://nixos.local:7373", "older", Time.utc(2026, 10, 1), path)
      Burl::Serve::RecentHosts.entries(path).map { |e| {e.host, e.port, e.name} }
        .should eq([{"Nixos.local", 7374_u16, "newer"}])
    end
  end

  it "records without the lock, and says so, on a filesystem that refuses flock" do
    with_recent_path do |path|
      log = IO::Memory.new
      Burl::Serve::RecentHosts.record!("http://10.0.0.2:7373", nil, Time.utc, path, log: log)
      # The absence control: a lock that is granted says nothing.
      log.to_s.should be_empty
      asked = 0
      refuses = ->(_lock : File) { asked += 1; raise IO::Error.from_os_error("flock", Errno::ENOLCK) }
      Burl::Serve::RecentHosts.record!("http://10.0.0.3:7373", nil, Time.utc, path,
        log: log, try_lock: refuses)
      # Asked once, not retried until LOCK_WAIT: the witness instead of a
      # wall-clock bound (plan 281 LOADBOUNDS-2).
      asked.should eq(1)
      Burl::Serve::RecentHosts.entries(path).map(&.host).sort.should eq(["10.0.0.2", "10.0.0.3"])
      log.to_s.should contain("ENOLCK")
      log.to_s.lines.size.should eq(1)
    end
  end

  # The two-writer example above accepts a logged refusal, so it would
  # also pass a `record!` that gave up at the first EAGAIN. This one pins
  # the wait itself, with no clock in it: the lock is refused 20 times,
  # about 40 ms of retries and far inside `LOCK_WAIT`, and then granted.
  it "waits for a lock that is busy at first, and records the pull without a word" do
    with_recent_path do |path|
      log = IO::Memory.new
      busy = 20
      attempts = 0
      busy_at_first = ->(lock : File) do
        attempts += 1
        raise IO::Error.from_os_error("flock", Errno::EAGAIN) if attempts <= busy
        Burl::Serve::RecentHosts::TRY_LOCK.call(lock)
      end
      Burl::Serve::RecentHosts.record!("http://10.0.0.2:7373", nil, Time.utc, path,
        log: log, try_lock: busy_at_first)
      # The control that the refusals were met, not skipped past.
      attempts.should eq(busy + 1)
      Burl::Serve::RecentHosts.entries(path).map(&.host).should eq(["10.0.0.2"])
      log.to_s.should be_empty
    end
  end

  it "skips a pull, and says so, when another writer holds the lock past the wait" do
    with_recent_path do |path|
      log = IO::Memory.new
      # flock belongs to an open file, so a second open in this process
      # contends with it as another process would.
      File.open("#{path}.lock", "a") do |held|
        held.flock_exclusive
        Burl::Serve::RecentHosts.record!("http://10.0.0.2:7373", nil, Time.utc, path, log: log)
      end
      Burl::Serve::RecentHosts.entries(path).should be_empty
      log.to_s.should contain("still held")
      log.to_s.should contain("EAGAIN")
    end
  end
end

describe Burl::Discovery::Browser do
  it "joins the group for the production address, and only for a multicast one" do
    Burl::Discovery::Browser.multicast?(Burl::Discovery::GROUP_V4).should be_true
    Burl::Discovery::Browser.multicast?("127.0.0.1").should be_false
    Burl::Discovery::Browser.multicast?("ff02::fb").should be_true
    Burl::Discovery::Browser.multicast?("fe80::1").should be_false
  end

  # A socket bound on loopback, with loopback standing in for the group, so
  # the ask and receive paths run in a sandbox with no multicast route.
  it "hears its own question come back (the control for the arm below)" do
    socket = UDPSocket.new(Socket::Family::INET)
    socket.bind("127.0.0.1", 0)
    port = socket.local_address.port
    browser = Burl::Discovery::Browser.new(nil, port, group: "127.0.0.1", socket: socket)
    browser.ask.should be_true
    browser.receive(1.second).should be_nil
    browser.heard_self?.should be_true
    browser.close
  end

  it "returns false rather than raising when closed between taking the socket and sending" do
    socket = UDPSocket.new(Socket::Family::INET)
    socket.bind("127.0.0.1", 0)
    port = socket.local_address.port
    # The socket `#ask` holds is closed under it, as `Lister#close` from the
    # frame's thread would do mid-look.
    socket.close
    browser = Burl::Discovery::Browser.new(nil, port, group: "127.0.0.1", socket: socket)
    browser.ask.should be_false
  end
end

describe Burl::Discovery::Lister do
  it "closes its socket in the launched context, soon after close returns" do
    context = Fiber::ExecutionContext::Concurrent.new("lister-spec-close")
    launch = ->(body : Proc(Nil)) { context.spawn { body.call }; nil }
    browser, port = loopback_browser
    lister = track Burl::Discovery::Lister.new([] of Burl::Discovery::Lister::Recent,
      look: 100.milliseconds, launch: launch, browser: browser)
    eventually { lister.snapshot.looked_at }
    # Hearing its own question on loopback is the control that the
    # listing ran on this socket at all.
    lister.snapshot.state.should eq(Burl::Discovery::Listing::State::Nothing)
    lister.close
    eventually { !browser.closed_in.empty? }
    browser.closed_in.each(&.should(be(context)))
    # Released: the port binds again with no reuse option.
    again = UDPSocket.new(Socket::Family::INET)
    again.bind("127.0.0.1", port)
    again.close
  end

  it "returns from close without waiting for the release (the frame never waits)" do
    context = Fiber::ExecutionContext::Concurrent.new("lister-spec-close-wait")
    launch = ->(body : Proc(Nil)) { context.spawn { body.call }; nil }
    gate = gate!
    browser, _port = loopback_browser(gate)
    lister = track Burl::Discovery::Lister.new([] of Burl::Discovery::Lister::Recent,
      look: 100.milliseconds, launch: launch, browser: browser)
    eventually { lister.snapshot.looked_at }
    # The gate holds the launched context's socket close open, so a close
    # that waited for the release would wait out its whole ceiling.
    started = Time.instant
    lister.close
    took = Time.instant - started
    STDERR.puts "  (close returned in #{took.total_milliseconds.round(3)} ms with the release held)"
    # The event, not the time (plan 281 LOADBOUNDS): the gate is still
    # holding the socket's close, so nothing has closed yet. A close that
    # waited for the release could not return before it. The `< 50 ms`
    # bound that stood here flaked under box load and proved no more.
    browser.closed_in.should be_empty
    gate.close
    eventually { !browser.closed_in.empty? }
  end

  it "re-opened in the frame that closed it, binds only after the previous listing released" do
    events = [] of String
    events_mutex = Mutex.new
    probe_socket = UDPSocket.new(Socket::Family::INET)
    probe_socket.bind("127.0.0.1", 0)
    port = probe_socket.local_address.port
    probe_socket.close
    gate = gate!
    first = SpyBrowser.new(nil, port, group: "127.0.0.1", tag: "first", gate: gate,
      events: events, events_mutex: events_mutex)
    second = SpyBrowser.new(nil, port, group: "127.0.0.1", tag: "second",
      events: events, events_mutex: events_mutex)
    one = track Burl::Discovery::Lister.new([] of Burl::Discovery::Lister::Recent,
      look: 50.milliseconds, browser: first)
    eventually { one.snapshot.looked_at }
    one.close
    two = track Burl::Discovery::Lister.new([] of Burl::Discovery::Lister::Recent,
      look: 50.milliseconds, browser: second)
    # While the first release is held, the second listing has not bound.
    sleep 200.milliseconds
    events_mutex.synchronize { events.includes?("open second") }.should be_false
    gate.close
    eventually { events_mutex.synchronize { events.includes?("open second") } }
    order = events_mutex.synchronize { events.dup }
    order.index!("close first").should be < order.index!("open second")
    two.close
  end

  it "merges a LAN row and a recent row with one fingerprint into one row, the LAN name winning" do
    browser, port = loopback_browser
    probe = ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) { true }
    lister = track Burl::Discovery::Lister.new([recent(7374_u16, FP_B)],
      look: 300.milliseconds, probe: probe, browser: browser)
    advert = Burl::Discovery::Advert.serving("notes", "nixos", FP_B, 7374_u16, "127.0.0.1")
    answers, additionals = advert.records
    sender = UDPSocket.new(Socket::Family::INET)
    sender.send(Burl::Discovery::Message.encode(Burl::Discovery::Message.response(answers, additionals)),
      to: Socket::IPAddress.new("127.0.0.1", port))
    sender.close
    eventually { lister.snapshot.looked_at }
    rows = lister.snapshot.rows
    lister.close
    rows.size.should eq(1)
    rows.first.sources.should eq(Burl::Discovery::Listing::Sources::Lan | Burl::Discovery::Listing::Sources::Recent)
    rows.first.name.should eq("notes on nixos")
  end

  # RFC 6762 §10.1 gives a goodbye'd record one more second
  # (`Lister::GOODBYE_GRACE`). The three examples below send the packets
  # themselves, so the order a goodbye and an announce arrive in is the
  # spec's to choose.
  it "drops a goodbye'd row between one and two seconds after the goodbye, not at once" do
    browser, port = loopback_browser
    lister = track Burl::Discovery::Lister.new([] of Burl::Discovery::Lister::Recent,
      look: 300.milliseconds, browser: browser)
    advert = Burl::Discovery::Advert.serving("notes", "nixos", FP_B, 7374_u16, "127.0.0.1")
    send_advert(advert, port)
    eventually { lister.snapshot.rows.size == 1 }
    said = Time.instant
    send_advert(advert, port, Burl::Discovery::Responder::GOODBYE_TTL)
    sleep 500.milliseconds
    lister.snapshot.rows.size.should eq(1)
    eventually { lister.snapshot.rows.empty? }
    gone = Time.instant - said
    lister.close
    gone.should be >= Burl::Discovery::Lister::GOODBYE_GRACE
    # The time is the property, so the lower bound stays exact. The upper
    # was 2 s, a second over the grace for load to eat; 4 s (plan 281
    # LOADBOUNDS-2) catches a grace of four times the RFC's, and a row
    # never dropped fails `eventually` at 5 s.
    gone.should be < 4.seconds
  end

  it "keeps a row through a goodbye that an announce follows inside the grace, with no gap" do
    browser, port = loopback_browser
    lister = track Burl::Discovery::Lister.new([] of Burl::Discovery::Lister::Recent,
      look: 300.milliseconds, browser: browser)
    advert = Burl::Discovery::Advert.serving("notes", "nixos", FP_B, 7374_u16, "127.0.0.1")
    send_advert(advert, port)
    eventually { lister.snapshot.rows.size == 1 }
    said = Time.instant
    send_advert(advert, port, Burl::Discovery::Responder::GOODBYE_TTL)
    announced = false
    sizes = [] of Int32
    # Past the grace by a second, so a goodbye the announce failed to
    # cancel would have dropped the row inside the window.
    while Time.instant - said < Burl::Discovery::Lister::GOODBYE_GRACE + 1.second
      if !announced && Time.instant - said >= 300.milliseconds
        send_advert(advert, port)
        announced = true
      end
      sizes << lister.snapshot.rows.size
      sleep 10.milliseconds
    end
    lister.close
    sizes.size.should be > 100
    sizes.uniq.should eq([1])
  end

  it "keeps a goodbye'd row that is also a recent host, as a recent row, once the grace has passed" do
    browser, port = loopback_browser
    probe = ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) { true }
    lister = track Burl::Discovery::Lister.new([recent(7374_u16, FP_B)],
      look: 300.milliseconds, probe: probe, browser: browser)
    advert = Burl::Discovery::Advert.serving("notes", "nixos", FP_B, 7374_u16, "127.0.0.1")
    both = Burl::Discovery::Listing::Sources::Lan | Burl::Discovery::Listing::Sources::Recent
    send_advert(advert, port)
    eventually { lister.snapshot.rows.first?.try(&.sources) == both }
    send_advert(advert, port, Burl::Discovery::Responder::GOODBYE_TTL)
    sleep 500.milliseconds
    lister.snapshot.rows.first.sources.should eq(both)
    eventually { lister.snapshot.rows.first?.try(&.sources) == Burl::Discovery::Listing::Sources::Recent }
    lister.close
  end

  it "binds nothing when it is closed before its first fiber runs" do
    events = [] of String
    probe_socket = UDPSocket.new(Socket::Family::INET)
    probe_socket.bind("127.0.0.1", 0)
    port = probe_socket.local_address.port
    probe_socket.close
    browser = SpyBrowser.new(nil, port, group: "127.0.0.1", tag: "early", events: events)
    held = [] of Proc(Nil)
    launch = ->(body : Proc(Nil)) { held << body; nil }
    lister = track Burl::Discovery::Lister.new([] of Burl::Discovery::Lister::Recent,
      look: 50.milliseconds, launch: launch, browser: browser)
    lister.close
    held.each(&.call)
    events.should_not contain("open early")
  end

  it "runs its probes in the context it is launched into" do
    ran_in = Channel(Fiber::ExecutionContext).new(1)
    probe = ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) do
      select
      when ran_in.send(Fiber::ExecutionContext.current)
      else
      end
      true
    end
    context = Fiber::ExecutionContext::Concurrent.new("lister-spec-network")
    launch = ->(body : Proc(Nil)) { context.spawn { body.call }; nil }
    lister = track Burl::Discovery::Lister.new([recent(7374_u16)], mdns: false,
      look: 50.milliseconds, probe: probe, launch: launch)
    select
    when ran = ran_in.receive
      ran.should be(context)
    when timeout(5.seconds)
      raise "the probe never ran"
    end
    lister.close
  end

  it "takes burl's own 401 as a burl, and another service's 401 as nothing" do
    server = HTTP::Server.new do |context|
      context.response.status_code = 401
      context.response.print("Unauthorized")
    end
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen }
    Fiber.yield
    begin
      Burl::Discovery::Lister.http_probe(recent(address.port.to_u16), 1.second).should be_false
    ensure
      server.close
    end
    # The burl half is "lists a recent host that a burl answers on" above,
    # which uses this probe against a real `Serve::Host`.
  end

  it "opens on Looking, with the bar at its start, before any look ends" do
    lister = track Burl::Discovery::Lister.new([] of Burl::Discovery::Lister::Recent, mdns: false,
      look: 1.second, probe: ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) { false })
    snapshot = lister.snapshot
    snapshot.state.should eq(Burl::Discovery::Listing::State::Looking)
    snapshot.looking?.should be_true
    snapshot.looked_at.should be_nil
    lister.close
  end

  it "lists a recent host that a burl answers on, by its remembered name and port" do
    with_test_db do |db|
      host = Burl::Serve::Host.new(db, Burl::Serve::Gate.new, log: nil)
      port = host.bind("127.0.0.1", 0).port.to_u16
      spawn { host.listen }
      Fiber.yield
      begin
        lister = track Burl::Discovery::Lister.new([recent(port, FP_A)], mdns: false, look: 500.milliseconds)
        eventually { lister.snapshot.looked_at }
        snapshot = lister.snapshot
        lister.close
        # Multicast off reports no route; the recent row is listed under it,
        # as frame 05 draws over WiFiman.
        snapshot.state.should eq(Burl::Discovery::Listing::State::NoRoute)
        snapshot.recent_tried.should eq(1)
        row = snapshot.rows.first
        row.name.should eq("notes on laptop")
        row.base_url.should eq("http://127.0.0.1:#{port}")
        row.sources.should eq(Burl::Discovery::Listing::Sources::Recent)
        row.suffix.should eq("ab12")
        row.name_recorded_at.should eq(Time.utc(2026, 10, 14))
        row.answering?.should be_true
      ensure
        host.close
      end
    end
  end

  it "does not list a recent host nothing answers on, and still counts it as tried" do
    # Port 1 on loopback: refused at once, which the probe reads as silence.
    lister = track Burl::Discovery::Lister.new([recent(1_u16)], mdns: false, look: 300.milliseconds)
    eventually { lister.snapshot.looked_at }
    snapshot = lister.snapshot
    lister.close
    snapshot.rows.should be_empty
    snapshot.recent_tried.should eq(1)
  end

  it "re-asks on its own every REASK, with no look_again call" do
    probes = Atomic(Int32).new(0)
    probe = ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) { probes.add(1); true }
    lister = track Burl::Discovery::Lister.new([recent(7374_u16)], mdns: false,
      look: 50.milliseconds, reask: 100.milliseconds, probe: probe)
    eventually { probes.get >= 3 }
    lister.close
  end

  it "re-asks at once on look_again, rather than at the next REASK" do
    probes = Atomic(Int32).new(0)
    probe = ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) { probes.add(1); true }
    lister = track Burl::Discovery::Lister.new([recent(7374_u16)], mdns: false,
      look: 50.milliseconds, reask: 1.hour, probe: probe)
    eventually { lister.snapshot.looked_at }
    probes.get.should eq(1)
    lister.look_again
    eventually { probes.get == 2 }
    lister.close
  end

  it "marks a row not answering after two missed looks, and keeps it listed" do
    answers = Atomic(Int32).new(1)
    probe = ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) { answers.sub(1) > 0 }
    lister = track Burl::Discovery::Lister.new([recent(7374_u16)], mdns: false,
      look: 30.milliseconds, reask: 30.milliseconds, probe: probe)
    eventually { (row = lister.snapshot.rows.first?) && !row.answering? }
    lister.snapshot.rows.size.should eq(1)
    lister.close
  end

  it "hides this machine's own server, matched by fingerprint" do
    probe = ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) { true }
    lister = track Burl::Discovery::Lister.new([recent(7373_u16, FP_A), recent(7374_u16, FP_B, "10.0.0.2")], FP_A,
      mdns: false, look: 50.milliseconds, probe: probe)
    eventually { lister.snapshot.looked_at }
    lister.snapshot.rows.map(&.fingerprint).should eq([FP_B])
    lister.close
  end

  it "stops looking once closed" do
    probes = Atomic(Int32).new(0)
    probe = ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) { probes.add(1); true }
    lister = track Burl::Discovery::Lister.new([recent(7374_u16)], mdns: false,
      look: 20.milliseconds, reask: 20.milliseconds, probe: probe)
    eventually { probes.get >= 2 }
    lister.close
    lister.closed?.should be_true
    sleep 100.milliseconds
    settled = probes.get
    sleep 150.milliseconds
    probes.get.should eq(settled)
  end
end

describe "nothing listens on 5353 unless serving a LAN address" do
  it "holds no mDNS socket for a host bound to loopback, listening or closed" do
    # A count compared before and after, not an absolute zero: something
    # else on this machine may hold 5353. The presence control, a host on
    # a LAN address holding it, runs in `just discovery397`.
    before = udp_5353_holders
    with_test_db do |db|
      host = Burl::Serve::Host.new(db, Burl::Serve::Gate.new, log: nil)
      host.bind("127.0.0.1", 0)
      host.advert.should be_nil
      spawn { host.listen }
      Fiber.yield
      udp_5353_holders.should eq(before)
      host.close
    end
    udp_5353_holders.should eq(before)
  end

  it "holds no mDNS socket for a Lister built with multicast off" do
    before = udp_5353_holders
    lister = track Burl::Discovery::Lister.new([] of Burl::Discovery::Lister::Recent, mdns: false,
      look: 50.milliseconds)
    eventually { lister.snapshot.looked_at }
    udp_5353_holders.should eq(before)
    lister.close
  end
end

# Plan 411 slice D2. The address source is the spec's own, and every
# responder is a `FakeResponder`, which opens no socket: nothing here is
# announced on the network of the machine running it. The wire half is
# arms 9 and 9b of `spec/discovery/netns-serve.sh`.

# Records what the host does with each responder, in order, as
# "open <address>" and "close <address> goodbye=<bool>". `on_open` runs
# inside `#open`, where a real responder's open could let another fiber
# run.
private class FakeResponder < Burl::Discovery::Responder
  def initialize(advert : Burl::Discovery::Advert, @events : Array(String), @on_open : Proc(Nil)? = nil)
    super(advert, log: nil)
  end

  def open(bind_address : String = "0.0.0.0", port : Int32 = Burl::Discovery::PORT) : Nil
    @events << "open #{advert.addresses.first?}"
    @on_open.try &.call
  end

  def start : Nil
  end

  def close(goodbye say_goodbye : Bool = true) : Nil
    @events << "close #{advert.addresses.first?} goodbye=#{say_goodbye}"
  end
end

# One interface at the spec's address, or none while it is nil.
private def interfaces_at(source : Proc(String?)) : Proc(Burl::Discovery::Interfaces::Choice)
  -> {
    address = source.call
    joined = address ? [Burl::Discovery::Interface.at(address)] : [] of Burl::Discovery::Interface
    Burl::Discovery::Interfaces::Choice.new(joined, [] of Burl::Discovery::Interfaces::Skipped)
  }
end

private def following_host(db, events : Array(String), source : Proc(String?), log : IO? = nil,
                           address_poll : Time::Span = 1.hour, on_open : Proc(Nil)? = nil)
  Burl::Serve::Host.new(db, Burl::Serve::Gate.new, log: log, interfaces: interfaces_at(source),
    address_poll: address_poll,
    responder_for: ->(advert : Burl::Discovery::Advert) {
      FakeResponder.new(advert, events, on_open).as(Burl::Discovery::Responder)
    })
end

describe "a serve on all interfaces follows its address" do
  it "advertises the new address, nothing while there is none, and the address that returns" do
    with_test_db do |db|
      source = "10.0.0.1".as(String?)
      log = IO::Memory.new
      host = following_host(db, Array(String).new, -> { source }, log: log)
      host.bind("0.0.0.0", 0)
      first = host.advert.should_not be_nil
      first.addresses.should eq(["10.0.0.1"])

      source = "10.0.0.2"
      host.follow_address!
      moved = host.advert.should_not be_nil
      moved.addresses.should eq(["10.0.0.2"])
      # The same instance, so a browser moves its row rather than adding one.
      moved.service_instance.should eq(first.service_instance)
      moved.fingerprint.should eq(first.fingerprint)
      log.to_s.should contain("address changed from 10.0.0.1 to 10.0.0.2")

      source = nil
      host.follow_address!
      host.advert.should be_nil
      log.to_s.should contain("not advertising: no route to the mDNS group")

      source = "10.0.0.3"
      host.follow_address!
      returned = host.advert.should_not be_nil
      returned.addresses.should eq(["10.0.0.3"])
      log.to_s.should contain("address changed from none to 10.0.0.3")
      host.close
    end
  end

  # Plan 2622, HK6d: the announcement names the key pair too, so a list
  # shows the fingerprint this machine's own panel shows.
  it "announces its key pair's fingerprint beside its old key's, at each address" do
    with_test_db do |db|
      source = "10.0.0.1".as(String?)
      host = following_host(db, Array(String).new, -> { source })
      host.bind("0.0.0.0", 0)
      first = host.advert.should_not be_nil
      first.fingerprint.should eq(host.host_key.fingerprint)
      first.new_fingerprint.should eq(host.host_key.pair.fingerprint)

      source = "10.0.0.2"
      host.follow_address!
      moved = host.advert.should_not be_nil
      moved.addresses.should eq(["10.0.0.2"])
      moved.new_fingerprint.should eq(host.host_key.pair.fingerprint)
      host.close
    end
  end

  # A goodbye withdraws the instance, and a browser keys its row on the
  # instance's fingerprint. Sent on a move, a goodbye that reached a
  # browser after the new announcement would remove the row that the
  # announcement had just moved. With no address, and at close, there is
  # nothing to move to, so a goodbye is sent.
  it "closes the old responder without a goodbye on a move, and with one when the address goes and at close" do
    with_test_db do |db|
      source = "10.0.0.1".as(String?)
      events = [] of String
      host = following_host(db, events, -> { source })
      host.bind("0.0.0.0", 0)
      spawn { host.listen }
      eventually { events == ["open 10.0.0.1"] }

      source = "10.0.0.2"
      host.follow_address!
      source = nil
      host.follow_address!
      source = "10.0.0.3"
      host.follow_address!
      host.close
      events.should eq([
        "open 10.0.0.1",
        "close 10.0.0.1 goodbye=false", "open 10.0.0.2",
        "close 10.0.0.2 goodbye=true",
        "open 10.0.0.3",
        "close 10.0.0.3 goodbye=true",
      ])
    end
  end

  it "closes a responder that was opening when the host closed, and leaves none open" do
    with_test_db do |db|
      source = "10.0.0.1".as(String?)
      events = [] of String
      host = nil.as(Burl::Serve::Host?)
      # The second responder's open is where the host is closed: the
      # moment a cooperative yield in follow_address! would allow.
      on_open = -> { host.try(&.close) if events.size > 1; nil }
      h = following_host(db, events, -> { source }, on_open: on_open)
      host = h
      h.bind("0.0.0.0", 0)
      spawn { h.listen }
      eventually { events == ["open 10.0.0.1"] }

      source = "10.0.0.2"
      h.follow_address!
      events.should eq([
        "open 10.0.0.1",
        "close 10.0.0.1 goodbye=false", "open 10.0.0.2",
        "close 10.0.0.2 goodbye=true",
      ])
    end
  end

  it "says nothing when the address has not changed" do
    with_test_db do |db|
      log = IO::Memory.new
      host = following_host(db, Array(String).new, -> { "10.0.0.1".as(String?) }, log: log)
      host.bind("0.0.0.0", 0)
      3.times { host.follow_address! }
      log.to_s.should_not contain("address changed")
      host.close
    end
  end

  it "does not follow a host bound to one address" do
    with_test_db do |db|
      source = "10.0.0.1".as(String?)
      host = following_host(db, Array(String).new, -> { source })
      host.bind("127.0.0.1", 0)
      source = "10.0.0.2"
      host.follow_address!
      host.advert.should be_nil
      host.close
    end
  end

  it "re-reads the address on its own while listening, every address_poll" do
    with_test_db do |db|
      source = "10.0.0.1".as(String?)
      host = following_host(db, Array(String).new, -> { source }, address_poll: 20.milliseconds)
      host.bind("0.0.0.0", 0)
      spawn { host.listen }
      source = "10.0.0.2"
      eventually { host.advert.try(&.addresses) == ["10.0.0.2"] }
      host.close
    end
  end
end

# Plan 1629 ROUTER-6: a notebook a router serves is advertised with the
# path it answers under, so a list row reaches `/n/<name>/` and not the
# port's root.
describe "Burl::Discovery::Advert with a path (plan 1629)" do
  it "adds the path to its base URL and publishes it as a path= TXT key" do
    advert = Burl::Discovery::Advert.serving(
      notebook: "recipes", hostname: "nixos", fingerprint: FP_A, port: 7374_u16,
      address: "10.97.0.2", path: "/n/recipes/")
    advert.base_url.should eq("http://10.97.0.2:7374/n/recipes/")
    advert.txt_strings.map { |s| String.new(s) }.should contain("path=/n/recipes/")
  end

  it "publishes no path= key when there is no path, so a plain serve reads as before" do
    advert = Burl::Discovery::Advert.serving("notes", "nixos", FP_A, 7373_u16, "10.97.0.2")
    advert.txt_strings.map { |s| String.new(s).split('=', 2).first }.should_not contain("path")
    advert.base_url.should eq("http://10.97.0.2:7373")
  end

  it "reads the path back from the wire" do
    advert = Burl::Discovery::Advert.serving(
      "recipes", "nixos", FP_A, 7374_u16, "10.97.0.2", path: "/n/recipes/")
    answers, additionals = advert.records
    heard = Burl::Discovery::Advert.from_packet?(
      Burl::Discovery::Message.decode(
        Burl::Discovery::Message.encode(Burl::Discovery::Message.response(answers, additionals)))).not_nil!
    heard.path.should eq("/n/recipes/")
    heard.base_url.should eq("http://10.97.0.2:7374/n/recipes/")
  end

  it "refuses a path that is not a mount, because a list row would send a request there" do
    ["n/recipes/", "/n/recipes", "/n/../x/", "//evil.example/", "/n/Recipes/", "http://x/"].each do |bad|
      expect_raises(Burl::Discovery::Refused, /path/) do
        Burl::Discovery::Advert.new(instance: "r", host: "r.local", port: 7374_u16, path: bad)
      end
    end
  end
end

describe "Burl::Discovery::Lister with a router's notebooks (plan 1629)" do
  it "lists two notebooks of one machine as two rows, each reaching its own path" do
    browser, port = loopback_browser
    lister = track Burl::Discovery::Lister.new([] of Burl::Discovery::Lister::Recent,
      look: 300.milliseconds, browser: browser)
    %w[recipes taxes].each do |name|
      send_advert(Burl::Discovery::Advert.serving(
        name, "nixos", FP_B, 7374_u16, "127.0.0.1", path: "/n/#{name}/"), port)
    end
    eventually { lister.snapshot.rows.size == 2 }
    urls = lister.snapshot.rows.map(&.base_url).sort
    lister.close
    urls.should eq(["http://127.0.0.1:7374/n/recipes/", "http://127.0.0.1:7374/n/taxes/"])
  end

  it "keeps one row when the same notebook announces twice" do
    browser, port = loopback_browser
    lister = track Burl::Discovery::Lister.new([] of Burl::Discovery::Lister::Recent,
      look: 300.milliseconds, browser: browser)
    2.times do
      send_advert(Burl::Discovery::Advert.serving(
        "recipes", "nixos", FP_B, 7374_u16, "127.0.0.1", path: "/n/recipes/"), port)
    end
    eventually { lister.snapshot.looked_at }
    rows = lister.snapshot.rows
    lister.close
    rows.size.should eq(1)
    rows.first.base_url.should eq("http://127.0.0.1:7374/n/recipes/")
  end
end
