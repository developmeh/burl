# The hand-run half of #397: `_burl._tcp` advertised and browsed, between
# two real machines on a real network.
#
# ## Why this is a `prototype/` and not a target in `shard.yml`
#
# Because a target is a thing `nix build` produces and ships, and this is
# neither. It is the `just play` half of #221's argument -- "what must not
# rot is the assertion, what must stay hand-runnable is the world" -- for
# a subsystem whose world is two laptops on a wifi network that no
# derivation can contain.
#
# It also compiles **without shards**, which is not an accident and is
# worth keeping. `src/burl/discovery/` requires nothing but Crystal's
# `socket`, so this builds in a plain checkout with no `shards install`,
# no vendored `cmark-gfm`, and no nix:
#
#     cd backend && crystal build prototype/discovery397.cr -o /tmp/burl-discover397
#
# That matters because the machine you most want to run this on is the
# *other* one -- a laptop that has never built burl, a phone's laptop, a
# friend's desktop -- and "first install nix" is how a two-machine test
# does not get run. `discovery_spec.cr` asserts the property rather than
# trusting this paragraph.
#
#     burl-discover397 advertise NAME PORT [--fingerprint=SHA256:...]
#     burl-discover397 browse [SECONDS]
#     burl-discover397 watch SECONDS [--own=FP] [--recent=HOST:PORT:NAME]...
#                            [--recent-file=PATH] [--known-hosts=PATH] [--epoch]
#
# `watch` runs the `Lister` the Serve panel reads and prints a line each
# time what it would draw changes. Nothing here opens a `.burl`.
#
# ## The two-machine procedure, which is the part no namespace replaces
#
# `just discovery397` builds two network namespaces joined by a veth pair
# and proves the responder and the browser find each other across it.
# What it cannot contain is an Avahi competing for port 5353, an
# IGMP-snooping switch, an access point converting multicast to unicast,
# a phone, or a second machine that also wants to be called `paul`. So:
#
#  1. On both machines, in a checkout:
#
#         cd backend && crystal build prototype/discovery397.cr -o /tmp/burl-discover397
#
#     No `shards install` and no nix. If `crystal` is missing on the
#     second machine, `nix shell nixpkgs#crystal` is enough.
#
#  2. On the host, start the real server on a LAN address. It advertises
#     itself from then until it stops:
#
#         burl-backend serve notes.burl --bind=0.0.0.0
#
#     `advertise` still exists, for a host that has no burl to serve.
#
#  3. On the client:
#
#         /tmp/burl-discover397 browse 5
#
#     Record all three numbers it prints -- packets seen, refusals, and
#     instances -- not just whether the host appeared. "Eleven packets,
#     eleven refused" and "no packets" are different failures and the
#     line says which.
#
#  4. Then the four questions a namespace cannot ask, and they are the
#     reason this procedure exists:
#
#     - **Is `avahi-daemon` running on either machine?** (`ss -lunp |
#       grep 5353`.) If it is, does browsing still work, and does
#       `avahi-browse -rt _burl._tcp` see the same instance? Two
#       responders on one port is the coexistence question ADR-0034 §8
#       raised and nothing here has answered.
#     - **Does it survive the access point?** Try wired and wireless, and
#       try a guest SSID, which is where mDNS is usually filtered. A
#       failure here is not a bug -- it is the measurement that makes
#       "the manual address is the product" (§8) a finding rather than a
#       preference.
#     - **What happens with two hosts advertising the same name?** This
#       prototype does not probe (RFC 6762 §8) and will happily answer
#       for a name another machine owns. Watch what each browser sees.
#     - **Does the fingerprint in the advert match the one on the host's
#       screen, and does fetching still refuse when it does not?** The
#       answer must be that discovery changed nothing about trust:
#       `known_hosts` and `GET /host` still decide.
#
# ## Measured here, 2026-09-06, so the next person starts from a number
#
#   - Two nested network namespaces, veth pair, browser one side and
#     responder the other: **found, one packet, zero refusals**, A record
#     round-tripped into a usable `http://10.97.0.2:7373`.
#   - The same, inside a real `nix build` sandbox: the namespaces build
#     and multicast is delivered across the veth. ADR-0034 §8's
#     "structurally untestable by this project's gate" is false as
#     stated.
#   - This host's own wifi interface, responder and browser both on it:
#     **zero packets seen**. Not a code failure -- the same binary works
#     in both namespace configurations -- and most likely inbound UDP
#     5353 being dropped locally (no `avahi-daemon` is running here, so
#     nothing has opened it). Unverified: reading the firewall ruleset
#     needs root, which this had none of. It is a useful reminder that
#     "it worked in a namespace" is not "it works on your LAN", which is
#     precisely why step 4 exists.
require "option_parser"
require "../src/burl/discovery"
# Stdlib-only like the discovery tree, so the prototype still builds with
# no shards: the pin file's own reader, for `watch --known-hosts`.
require "../src/burl/serve/known_hosts"

module Burl::Discovery::Prototype
  def self.run(argv : Array(String), stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
    verb = argv.first?
    case verb
    when "advertise" then advertise(argv[1..], stdout, stderr)
    when "browse"    then browse(argv[1..], stdout, stderr)
    when "watch"     then watch(argv[1..], stdout, stderr)
    when "ask"       then ask(argv[1..], stdout, stderr)
    else
      stderr.puts(USAGE)
      1
    end
  rescue ex : Refused
    stderr.puts("refused: #{ex.message}")
    1
  rescue ex : Socket::Error
    # The failure this meets first on a machine with no multicast route,
    # and the one worth naming rather than backtracing: ENODEV on the
    # join, ENETUNREACH on the send.
    stderr.puts("socket: #{ex.message}")
    stderr.puts("  a join that fails ENODEV or a send that fails ENETUNREACH usually means")
    stderr.puts("  this stack has no multicast route.  Check `ip route get 224.0.0.251`.")
    1
  end

  USAGE = <<-TEXT
    burl-discover397 advertise NAME PORT [--fingerprint=SHA256:...]
    burl-discover397 browse [SECONDS]
    burl-discover397 watch SECONDS [--own=FP] [--recent=HOST:PORT:NAME]... [--recent-file=PATH] [--known-hosts=PATH] [--epoch]
    burl-discover397 ask HOST [SECONDS]

  A prototype for ticket #397.  Advertises or browses `_burl._tcp.local`
  and does nothing else -- it opens no database and starts no server.
  TEXT

  # One QU question sent by unicast to HOST:5353 from an ephemeral port,
  # which is the question a machine off this link can still send: no
  # router forwards the group, but any router forwards a unicast datagram.
  # Prints the first answer and exits 0, or exits 1 with none.
  private def self.ask(argv : Array(String), stdout : IO, stderr : IO) : Int32
    host = argv[0]?
    unless host
      stderr.puts(USAGE)
      return 1
    end
    seconds = argv[1]?.try(&.to_f?) || 3.0
    socket = UDPSocket.new(Socket::Family::INET)
    begin
      socket.bind("0.0.0.0", 0)
      question = Message.question(Discovery.service_name, Message::TYPE_PTR, unicast: true)
      socket.send(Message.encode(Message.query([question])), to: Socket::IPAddress.new(host, PORT))
      socket.read_timeout = seconds.seconds
      buffer = Bytes.new(Message::MAX_PACKET)
      size, from = socket.receive(buffer)
      advert = Advert.from_packet?(Message.decode(buffer[0, size]))
      unless advert
        stdout.puts("a packet from #{from.address} that is not an advert")
        return 1
      end
      stdout.puts("answered by #{from.address}: #{advert.base_url}")
      0
    rescue IO::TimeoutError
      stdout.puts("no answer from #{host} in #{seconds}s")
      1
    ensure
      socket.close
    end
  end

  private def self.advertise(argv : Array(String), stdout : IO, stderr : IO) : Int32
    fingerprint : String? = nil
    addresses = [] of String
    rest = [] of String
    OptionParser.parse(argv.dup) do |parser|
      parser.on("--fingerprint=FP", "the host key fingerprint to publish") { |v| fingerprint = v }
      parser.on("--address=IP", "an IPv4 to publish as an A record") { |v| addresses << v }
      parser.unknown_args { |args| rest = args }
    end

    name = rest[0]?
    port = rest[1]?.try(&.to_u16?)
    unless name && port
      stderr.puts(USAGE)
      return 1
    end

    advert = Advert.new(
      instance: name,
      host: "#{System.hostname}.#{DOMAIN}",
      port: port,
      addresses: addresses.empty? ? local_addresses : addresses,
      display_name: name,
      fingerprint: fingerprint,
    )
    responder = Responder.new(advert, STDERR)
    responder.open
    stdout.puts("advertising #{advert.service_instance} -> #{advert.base_url}")
    stdout.puts("  fingerprint: #{fingerprint || "(none -- see advert.cr on why it is opt-in)"}")
    stdout.puts("  ^C to send a goodbye and stop")
    stdout.flush

    Signal::INT.trap do
      responder.close
      exit 0
    end
    responder.run
    0
  end

  private def self.browse(argv : Array(String), stdout : IO, stderr : IO) : Int32
    seconds = (argv[0]?.try(&.to_f?) || 3.0)
    browser = Browser.new(log: stderr)
    adverts, heard_self = browse_once(browser, seconds.seconds)
    stdout.puts("#{browser.packets} packet(s) seen, #{browser.refusals} refused, " \
                "own question #{heard_self ? "heard" : "NOT heard (inbound mDNS filtered?)"}")
    if adverts.empty?
      stdout.puts("no _burl._tcp instance answered")
      return 1
    end
    adverts.each do |advert|
      stdout.puts("#{advert.display_name}  #{advert.base_url}")
      stdout.puts("  instance:    #{advert.service_instance}")
      stdout.puts("  fingerprint: #{advert.fingerprint || "(not advertised)"}")
      # Said every time, because the one way this feature goes wrong is
      # somebody treating a browse result as a reason to trust a host.
      stdout.puts("  a fingerprint here is a hint.  Trust is still GET /host behind the")
      stdout.puts("  code, checked against known_hosts.")
    end
    0
  end

  # One question and its answers: opens, asks, collects for `timeout`,
  # closes. Keyed on the instance name, so a responder that answers and
  # announces is one entry.
  private def self.browse_once(browser : Browser, timeout : Time::Span) : {Array(Advert), Bool}
    browser.open
    begin
      browser.ask
      adverts = [] of Advert
      seen = Set(String).new
      deadline = Time.instant + timeout
      while (left = deadline - Time.instant) > Time::Span.zero
        heard = browser.receive(left)
        next unless heard
        next if heard.advert.withdrawn?
        adverts << heard.advert if seen.add?(heard.advert.service_instance)
      end
      {adverts, browser.heard_self?}
    ensure
      browser.close
    end
  end

  # Prints `state=<State> rows=<n>` and one indented line per row each
  # time either changes, then exits after SECONDS. The namespace harness
  # reads these lines.
  private def self.watch(argv : Array(String), stdout : IO, stderr : IO) : Int32
    own = nil.as(String?)
    known = nil.as(String?)
    epoch = false
    recent = [] of Lister::Recent
    rest = [] of String
    OptionParser.parse(argv.dup) do |parser|
      parser.on("--own=FP", "this machine's fingerprint, hidden from the list") { |v| own = v }
      parser.on("--recent=HOST:PORT:NAME", "a recent host to probe by address") do |v|
        host, port, name = v.split(':', 3)
        recent << Lister::Recent.new(host, port.to_u16, name, Time.utc)
      end
      parser.on("--recent-file=PATH", "a recent_hosts file, read as the panel reads it") do |v|
        recent.concat(Lister::Recent.read(v))
      end
      parser.on("--known-hosts=PATH", "pins to give recent hosts their fingerprints") { |v| known = v }
      parser.on("--epoch", "print the wall clock at t=0 first, as epoch=<unix seconds>") { epoch = true }
      parser.unknown_args { |args| rest = args }
    end
    # Through `KnownHosts.fingerprint_for`, the lookup the panel's
    # `RecentHosts.recent` uses, so the namespace harness merges a recent
    # host with its LAN row by the same parse.
    if path = known
      recent = recent.map do |r|
        r.copy_with(fingerprint: Burl::Serve::KnownHosts.fingerprint_for(r.host, path) || r.fingerprint)
      end
    end
    seconds = rest[0]?.try(&.to_f?) || 10.0
    # `--own` in either spelling: a serve prints its key pair's, `v2:...`.
    own_new = own.try { |fp| fp.starts_with?("v2:") ? fp : nil }
    lister = Lister.new(recent, own_new ? nil : own, stderr, own_new_fingerprint: own_new)
    last = ""
    started = Time.instant
    # So a script can place its own `date +%s.%N` on this run's `t=` axis
    # (netns-serve.sh arm 4 times a goodbye from the stop that sent it).
    stdout.puts("epoch=%.3f" % Time.utc.to_unix_f) if epoch
    deadline = started + seconds.seconds
    while Time.instant < deadline
      snapshot = lister.snapshot
      text = String.build do |io|
        io << "state=" << snapshot.state << " rows=" << snapshot.rows.size << '\n'
        snapshot.rows.sort_by(&.name).each do |row|
          io << "  " << row.name << " (" << row.suffix << ") " << row.base_url
          # By name: a flags enum with every flag set prints as `All`.
          sources = [row.sources.lan? ? "Lan" : nil, row.sources.recent? ? "Recent" : nil].compact.join('|')
          io << " sources=" << sources << " misses=" << row.misses
          row.moved_from.try { |from| io << " moved_from=" << from }
          io << '\n'
        end
      end
      unless text == last
        stdout.print("t=#{(Time.instant - started).total_seconds.round(1)} #{text}")
        stdout.flush
        last = text
      end
      sleep 0.1.seconds
    end
    lister.close
    0
  end

  # Every non-loopback IPv4 this machine has, so the A records let a
  # client connect without needing an mDNS resolver of its own. Read off
  # `Socket::Addrinfo` rather than a shelled-out `ip`, because the
  # prototype's whole claim is that it needs nothing installed.
  private def self.local_addresses : Array(String)
    Socket::Addrinfo.resolve(System.hostname, 0, family: Socket::Family::INET, type: Socket::Type::STREAM)
      .map(&.ip_address.address)
      .reject { |address| address.starts_with?("127.") }
      .uniq
  rescue Socket::Error
    [] of String
  end
end

exit(Burl::Discovery::Prototype.run(ARGV))
