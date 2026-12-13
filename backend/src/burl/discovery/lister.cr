require "http/client"
require "./listing"
require "./browser"

lib LibC
  # POSIX: glibc and macOS's libc both have it. `Lister::Recent.ip_key`
  # uses it to read an IPv4 literal exactly as the resolver does.
  fun inet_aton(cp : Char*, inp : InAddr*) : Int
end

module Burl
  module Discovery
    # The live listing: a browser on 5353 for the LAN, and a TCP probe of
    # each recent host for the VPN, merged into the rows the Serve panel
    # draws (plan 411 D1-1, D1a Revision 1).
    #
    # Constructing one opens nothing. A fiber binds 5353, runs the first
    # look, then re-asks every `REASK` until `#close`. The browser socket
    # stays bound for the listing's whole life so announces and goodbyes
    # reach it between looks, which is how a stopped host is withdrawn
    # about a second after its goodbye (`GOODBYE_GRACE`) rather than after
    # two misses.
    #
    # A row is keyed on its fingerprint when there is one, else on its
    # address and port, so a host found both on the LAN and by its recent
    # address is one row with both tags (frame 05).
    class Lister < Listing::Source
      # One line of `recent_hosts`, plus the fingerprint pinned for its
      # host in `known_hosts`, if any.
      record Recent, host : String, port : UInt16, name : String,
        recorded_at : Time, fingerprint : String? = nil do
        # Reads `recent_hosts`, which `Serve::RecentHosts` writes: one line
        # per host, `<host> <port> <pulled-at> <name>`, the name last
        # because it may hold spaces. Here rather than in the serve tree so
        # the namespace harness reads the file the panel reads. A line it
        # cannot read is skipped, and an unreadable file lists nothing.
        #
        # Two spellings of one host (`key`) come back as one, the newer
        # pull's, so a file written before hosts were folded lists one row
        # without waiting for the next pull to rewrite it.
        def self.read(path : String) : Array(Recent)
          found = {} of String => Recent
          return [] of Recent unless File.exists?(path)
          File.each_line(path) do |line|
            parts = line.strip.split(' ', 4)
            next unless parts.size == 4
            next if parts[0].empty?
            port = parts[1].to_u16?
            at = Time::Format::RFC_3339.parse(parts[2]) rescue nil
            next unless port && at
            older = found[key(parts[0])]?
            next if older && older.recorded_at > at
            found[key(parts[0])] = new(parts[0], port, parts[3], at)
          end
          found.values
        rescue File::Error | IO::Error
          [] of Recent
        end

        # One spelling for every way of writing the host the resolver would
        # reach. `Serve::KnownHosts` matches pins by it, so a spelling this
        # misses is a second pin, made on first use, for a machine already
        # pinned.
        #
        # - One trailing dot goes: `nixos.local.` is the FQDN `nixos.local`
        #   names.
        # - An IP literal becomes its address (`ip_key`).
        # - A name folds ASCII letters only, because that is all DNS folds
        #   (RFC 4343). Crystal's default `downcase` folds Unicode, and that
        #   would make two different names one host: the Kelvin sign U+212A
        #   lowercases to `k`, so a host spelled with it would find
        #   `key.local`'s pin.
        #
        # Not handled: names that IDNA treats as equal (punycode, fullwidth
        # letters, UTS-46 mappings) stay separate pins. That is only a way
        # round a pin through a resolver that applies IDNA mapping itself.
        def self.key(host : String) : String
          name = host.chomp('.')
          ip_key(name) || name.downcase(Unicode::CaseOptions::ASCII)
        end
      end

      # Outside `record`'s block, because `crystal docs` cannot parse a
      # `private def self.` there (burl-backend-docs: "unexpected token:
      # NEWLINE"), though the compiler can.
      struct Recent
        # The address an IP literal names, written one way, or nil for a
        # name. IPv6, bracketed or not, is written compressed in lower case,
        # and an IPv4-mapped one as the IPv4 address it maps. IPv4 is read by
        # libc's own `inet_aton`, the parser the resolver uses for a numeric
        # host, so `3221225989`, `192.0.517` and `0xc0.0.2.5` are all
        # 192.0.2.5 here because they are all 192.0.2.5 there.
        private def self.ip_key(host : String) : String?
          bare = host.starts_with?('[') && host.ends_with?(']') ? host[1..-2] : host
          if fields = Socket::IPAddress.parse_v6_fields?(bare)
            if fields.to_slice[0, 5].all?(&.zero?) && fields[5] == 0xffff
              return "#{fields[6] >> 8}.#{fields[6] & 0xff}.#{fields[7] >> 8}.#{fields[7] & 0xff}"
            end
            # The parser drops a zone (`fe80::1%eth0`), and one link-local
            # address on two links can be two machines, so it stays, as
            # written: an interface name is not case-folded.
            _, percent, zone = bare.partition('%')
            return "#{Socket::IPAddress.v6(fields, 0_u16).address}#{percent}#{zone}"
          end
          # glibc's inet_aton stops at whitespace and takes anything after
          # it, so only hand it what a numeric host can be made of.
          return unless bare.matches?(/\A[0-9a-fA-FxX.]+\z/)
          address = LibC::InAddr.new
          return unless LibC.inet_aton(bare, pointerof(address)) == 1
          bytes = pointerof(address).as(UInt8*)
          "#{bytes[0]}.#{bytes[1]}.#{bytes[2]}.#{bytes[3]}"
        end
      end

      # Whether a recent host answered. The default asks `GET /host` and
      # takes burl's own refusal as a burl: without a code that refusal is
      # all a burl server says to anyone, and the host-key proof comes only
      # after admission (ADR-0034). So the name stays the one remembered
      # from the last pull (plan 411 D1b, gap J).
      alias Probe = Proc(Recent, Time::Span, Bool)

      # The start of `Serve::Host#admit`'s 401 sentence. Matching it as
      # well as the status keeps another service that answers 401 on the
      # port from being listed as a burl. `discovery_d1_spec.cr` probes a
      # real host, so a change to the sentence fails there.
      REFUSAL = "a current code is required"

      # The lookup inside `HTTP::Client` is a blocking getaddrinfo, so a
      # recent host recorded by name can hold its thread for seconds. That
      # is why the UI launches a lister off the frame's thread (`launch:`).
      # It holds up only its own probe: crystal 1.21 makes the call inside
      # `Fiber.syscall`, and the runtime's monitor moves the context's
      # other fibers to another thread within about 10 ms. Measured with a
      # 6 s lookup, the other rows still answered in 10 ms (BUG DISCKEY,
      # note 794).
      def self.http_probe(recent : Recent, timeout : Time::Span) : Bool
        client = HTTP::Client.new(recent.host, recent.port.to_i)
        client.connect_timeout = timeout
        client.read_timeout = timeout
        begin
          response = client.get("/host")
          response.status_code == 401 && response.body.includes?(REFUSAL)
        ensure
          client.close
        end
      rescue IO::Error | Socket::Error
        false
      end

      # Starts the listing's first fiber. Every other fiber it spawns runs
      # in the same execution context, so a launcher into a context of its
      # own (burl-ui's `Network.launcher`) keeps sockets and lookups off
      # the caller's thread (as #569 S2 did for the OTel exporter). The
      # default spawns where the caller runs, which suits the CLI.
      alias Launch = Proc(Proc(Nil), Nil)

      SPAWN = ->(body : Proc(Nil)) { spawn { body.call }; nil }

      # How long a new listing waits, in its own context, for the one
      # before it to release 5353. A ceiling: the receive fiber wakes every
      # `RECEIVE_SLICE`, so the usual wait is one slice.
      RELEASE_WAIT  = 1.second
      RECEIVE_SLICE = 100.milliseconds

      # How long a row outlives its host's goodbye. RFC 6762 §10.1 has a
      # browser keep a goodbye'd record for one more second, so an announce
      # that arrives behind the goodbye keeps the row with no gap.
      # `#snapshot` drops the row once this has passed.
      GOODBYE_GRACE = 1.second

      # The most rows a listing holds. Past it an announcement for a host
      # not yet listed is dropped, and nothing on screen says so.
      MAX_ROWS = 64

      # The release channel of the listing constructed last in this
      # process. Each new listing waits on it before binding, so re-opening
      # the panel in the frame that closed it never puts two of our sockets
      # on the port, and `#close` never has to wait.
      @@last_mutex = Mutex.new
      @@last_released : Channel(Nil)? = nil
      @after : Channel(Nil)?

      # `mdns: false` leaves the browser closed and reports no route. It
      # exists for specs run outside a namespace, which must not send a
      # question on the LAN of whoever runs them. `browser` is for specs
      # too: an already open one on loopback runs the whole listing in a
      # sandbox with no multicast route.
      def initialize(@recent : Array(Recent), @own_fingerprint : String? = nil,
                     @log : IO? = nil, *, @mdns : Bool = true,
                     @port : Int32 = PORT,
                     @look : Time::Span = Listing::LOOK,
                     @reask : Time::Span = Listing::REASK,
                     @probe : Probe = ->Lister.http_probe(Recent, Time::Span),
                     launch : Launch = SPAWN,
                     browser : Browser? = nil)
        @mutex = Mutex.new
        @rows = {} of String => Listing::Row
        @answered = Set(String).new
        # The rows a goodbye has withdrawn, each with when its first
        # goodbye arrived. An announce takes its row back out.
        @goodbyes = {} of String => Time::Instant
        # The address each row was last announced from on the LAN.
        @heard_from = {} of String => String
        # The subnets this machine is attached to, for `#announced_address`.
        @links = OnLink::Cache.new { OnLink.subnets }
        @state = Listing::State::Looking
        @look_started = Time.instant.as(Time::Instant?)
        @looked_at = nil.as(Time?)
        @recent_tried = 0
        # Set from the caller's thread and read in the launched context.
        @closed = Atomic(Bool).new(false)
        @browser = browser || Browser.new(@log, @port)
        @wake = Channel(Nil).new(1)
        # Closed by `#close`, which wakes every fiber waiting on it at once.
        @stop = Channel(Nil).new
        # Closed, not sent on, when 5353 is released, so any number of
        # waiters wake.
        @released = Channel(Nil).new
        @after = @@last_mutex.synchronize do
          before = @@last_released
          @@last_released = @released
          before
        end
        launch.call(-> { main })
      end

      def snapshot : Listing::Snapshot
        @mutex.synchronize do
          drop_goodbyes
          progress = @look_started.try { |started| ((Time.instant - started) / @look).clamp(0.0, 1.0) }
          # A goodbye can empty the list between looks, and a late answer
          # can fill it, so these two follow the rows rather than the look.
          state = @state
          if state.listed? || state.nothing?
            state = @rows.empty? ? Listing::State::Nothing : Listing::State::Listed
          end
          Listing::Snapshot.new(state, @rows.values, @recent_tried, progress, @looked_at,
            taken_at: Time.utc)
        end
      end

      def look_again : Nil
        return if @mutex.synchronize { @look_started }
        select
        when @wake.send(nil)
        else
        end
      end

      # Stops the listing and returns at once; the frame never waits on the
      # release. The launched context closes the socket itself, within one
      # `RECEIVE_SLICE`: closed from the caller's thread, its descriptor
      # number could be reused while the launched event loop still had it
      # registered. The next listing waits for that release before it
      # binds (`@@last_released`).
      def close : Nil
        return if @closed.swap(true)
        @stop.close
      end

      def closed? : Bool
        @closed.get
      end

      private def main : Nil
        receiving = nil.as(Channel(Nil)?)
        if before = @after
          select
          when before.receive?
          when timeout(RELEASE_WAIT)
            log("the previous listing did not release 5353 within #{RELEASE_WAIT}")
          end
        end
        # Closed before it ran: bind nothing. The ensure still releases, so
        # the next listing does not wait on a bind it never needed.
        return if @closed.get
        if @mdns
          begin
            @browser.open unless @browser.open?
            done = Channel(Nil).new(1)
            receiving = done
            spawn do
              receive_loop
            ensure
              done.send(nil)
            end
          rescue ex : Socket::Error
            log("no multicast route: #{ex.message}")
          end
        end
        until @closed.get
          look
          break if @closed.get
          select
          when @wake.receive
          when @stop.receive?
          when timeout(@reask)
          end
        end
      ensure
        receiving.try(&.receive)
        @browser.close
        @released.close
      end

      private def look : Nil
        @mutex.synchronize do
          @look_started = Time.instant
          @answered.clear
        end
        asked = @browser.open? && @browser.ask
        done = Channel(Nil).new(@recent.size)
        @recent.each do |recent|
          spawn do
            heard_recent(recent) if @probe.call(recent, @look)
          ensure
            done.send(nil)
          end
        end
        deadline = Time.instant + @look
        @recent.size.times do
          left = deadline - Time.instant
          break unless left > Time::Span.zero
          select
          when done.receive
          when @stop.receive?
            return
          when timeout(left)
            break
          end
        end
        left = deadline - Time.instant
        if left > Time::Span.zero
          select
          when @stop.receive?
            return
          when timeout(left)
          end
        end
        @mutex.synchronize do
          drop_goodbyes
          @rows.each do |key, row|
            next if @answered.includes?(key)
            @rows[key] = copy(row, misses: row.misses + 1)
          end
          @recent_tried = @recent.size
          @state =
            if !asked
              Listing::State::NoRoute
            elsif !@browser.heard_self?
              Listing::State::Filtered
            elsif @rows.empty?
              Listing::State::Nothing
            else
              Listing::State::Listed
            end
          @looked_at = Time.utc
          @look_started = nil
        end
      end

      private def receive_loop : Nil
        until @closed.get
          heard = begin
            @browser.receive(RECEIVE_SLICE)
          rescue IO::Error
            break
          end
          heard_lan(heard) if heard
        end
      end

      # Where a row connects: the first address the announcement names that
      # is the one it was sent from, or a host's address on a subnet this
      # machine is attached to. With none, the address it was sent from.
      private def announced_address(named : Array(String), from : String) : String
        named.find { |a| a == from || (Lister.host_address?(a) && OnLink.on_link?(a, @links.subnets)) } || from
      end

      # Whether `address` can be one machine's on a network: not loopback,
      # not 0.0.0.0/8, and not multicast, reserved or broadcast.
      def self.host_address?(address : String) : Bool
        ip = OnLink.parse(address) || return false
        first = ip >> 24
        first != 0 && first != 127 && first < 224
      end

      private def heard_lan(heard : Browser::Heard) : Nil
        advert = heard.advert
        fingerprint = advert.fingerprint
        return if fingerprint && fingerprint == @own_fingerprint
        address = announced_address(advert.addresses, heard.from.address)
        path = advert.path || ""
        # The path is part of the key: one router is one machine key and
        # one port, and each notebook it serves is its own row.
        key = "#{fingerprint || "#{address}:#{advert.port}"}#{path}"
        @mutex.synchronize do
          existing = @rows[key]?
          if advert.withdrawn?
            # A goodbye withdraws a row only from where the row was heard.
            @goodbyes[key] ||= Time.instant if existing && @heard_from[key]? == heard.from.address
            return
          end
          # A full list takes no new row: the earliest heard stay.
          return if existing.nil? && @rows.size >= MAX_ROWS
          @heard_from[key] = heard.from.address
          @goodbyes.delete(key)
          sources = existing ? existing.sources | Listing::Sources::Lan : Listing::Sources::Lan
          @rows[key] = Listing::Row.new(
            name: advert.display_name,
            host: advert.host.rchop(".#{DOMAIN}"),
            address: address,
            port: advert.port,
            sources: sources,
            fingerprint: fingerprint,
            last_answered: Time.utc,
            path: path,
            pairing: advert.pairing?,
          )
          @answered << key
        end
      end

      # Withdraws each row whose goodbye is `GOODBYE_GRACE` old. A row that
      # is also a recent host stays, as a recent row. Called with `@mutex`
      # held.
      private def drop_goodbyes : Nil
        now = Time.instant
        @goodbyes.reject! do |key, at|
          next false if now - at < GOODBYE_GRACE
          row = @rows[key]?
          if row && row.sources.recent?
            @rows[key] = copy(row, sources: Listing::Sources::Recent)
          else
            @rows.delete(key)
          end
          @heard_from.delete(key)
          true
        end
      end

      private def heard_recent(recent : Recent) : Nil
        return if (fingerprint = recent.fingerprint) && fingerprint == @own_fingerprint
        key = recent.fingerprint || "#{recent.host}:#{recent.port}"
        @mutex.synchronize do
          existing = @rows[key]?
          @rows[key] =
            if existing && existing.sources.lan?
              copy(existing, sources: existing.sources | Listing::Sources::Recent,
                last_answered: Time.utc, misses: 0)
            else
              Listing::Row.new(
                name: recent.name,
                host: recent.host,
                address: recent.host,
                port: recent.port,
                sources: Listing::Sources::Recent,
                fingerprint: recent.fingerprint,
                last_answered: Time.utc,
                name_recorded_at: recent.recorded_at,
              )
            end
          @answered << key
        end
      end

      private def copy(row : Listing::Row, *, sources : Listing::Sources = row.sources,
                       last_answered : Time? = row.last_answered,
                       misses : Int32 = row.misses) : Listing::Row
        Listing::Row.new(row.name, row.host, row.address, row.port, sources,
          row.fingerprint, last_answered, misses, row.name_recorded_at, row.path, row.pairing?)
      end

      private def log(line : String) : Nil
        io = @log
        return unless io
        io.puts("burl-discovery: #{line}")
        io.flush
      end
    end
  end
end
