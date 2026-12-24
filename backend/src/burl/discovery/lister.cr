require "http/client"
require "./listing"
require "./browser"
require "./lister_remembered"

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
    # A row is keyed on its new fingerprint when it has one, else on its
    # old one, else on its address and port, so a host found both on the
    # LAN and by its recent address is one row with both tags (frame 05,
    # `#row_key`).
    class Lister < Listing::Source
      # One line of `recent_hosts`, plus the fingerprint pinned for its
      # host in `known_hosts`, if any, and the new key kept for it in
      # `known_host_keys`, if any.
      record Recent, host : String, port : UInt16, name : String,
        recorded_at : Time, fingerprint : String? = nil, new_fingerprint : String? = nil,
        path : String = "", tls : Bool = false do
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

      # The addresses a recent host recorded by name resolves to, each as
      # `Recent.key` writes it. The lister asks only after the host's probe
      # answered, from the probe's own fiber, so a slow lookup holds up
      # only that host, as the probe's own lookup does.
      alias Resolve = Proc(Recent, Array(String))

      def self.resolve(recent : Recent) : Array(String)
        Socket::Addrinfo.tcp(recent.host, recent.port.to_i).map { |info| Recent.key(info.ip_address.address) }.uniq!
      rescue Socket::Error
        [] of String
      end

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
        client = HTTP::Client.new(recent.host, recent.port.to_i, tls: recent.tls)
        client.connect_timeout = timeout
        client.read_timeout = timeout
        begin
          response = client.get("#{recent.path}/host")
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
      @recent : Array(Recent)

      @@last_mutex = Mutex.new
      @@last_released : Channel(Nil)? = nil
      @after : Channel(Nil)?

      # `mdns: false` leaves the browser closed and reports no route. It
      # exists for specs run outside a namespace, which must not send a
      # question on the LAN of whoever runs them. `browser` is for specs
      # too: an already open one on loopback runs the whole listing in a
      # sandbox with no multicast route. `own_new_fingerprint` is this
      # machine's key pair's: its own row is hidden by either key.
      def initialize(recent : Array(Recent), @own_fingerprint : String? = nil,
                     @log : IO? = nil, *, @mdns : Bool = true,
                     @port : Int32 = PORT,
                     @look : Time::Span = Listing::LOOK,
                     @reask : Time::Span = Listing::REASK,
                     @probe : Probe = ->Lister.http_probe(Recent, Time::Span),
                     @resolve : Resolve = ->Lister.resolve(Recent),
                     launch : Launch = SPAWN,
                     browser : Browser? = nil,
                     @own_new_fingerprint : String? = nil,
                     remembered : Array(Remembered) = [] of Remembered)
        @mutex = Mutex.new
        @rows = {} of String => Listing::Row
        # For a row listed under its new fingerprint: the key its old
        # fingerprint alone would give, and the row's key (`#row_key`).
        @old_keys = {} of String => String
        # Where each row's answers come from: the address a LAN row's
        # announcements were sent from, or a recent host's recorded host
        # (`Recent.key`). An answer for a row's key from anywhere else is
        # another machine (`#same_machine?`).
        @origins = {} of String => String
        # The remembered computers by their row's key, and each of their
        # keys, with the path, to that row's key.
        @known = {} of String => Known
        @key_rows = {} of String => String
        # Answers for a row's key from another machine in the current
        # look, each with where it came from, while the row still answered.
        @claims = {} of String => {String, Listing::Row}
        # For a row whose recent host was recorded by name: that name, as
        # `Recent.key` writes it, and the addresses it resolved to when its
        # probe last answered. `#same_machine?` counts them as the name.
        @resolved = {} of String => {String, Array(String)}
        @answered = Set(String).new
        # The rows a goodbye has withdrawn, each with when its first
        # goodbye arrived. An announce takes its row back out.
        @goodbyes = {} of String => Time::Instant
        # The subnets this machine is attached to, for `#announced_address`.
        @links = OnLink::Cache.new { OnLink.subnets }
        remembered.each { |computer| remember(computer) }
        # A recent host at a remembered computer's address is that row.
        @recent = recent.reject do |host|
          @known.each_value.any? { |known| known.port == host.port && Recent.key(known.host) == Recent.key(host.host) }
        end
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
          @claims.clear
        end
        asked = @browser.open? && @browser.ask
        done = Channel(Nil).new(@recent.size + @known.size)
        probe_all(done)
        deadline = Time.instant + @look
        (@recent.size + @known.size).times do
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
          count_misses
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

      # Asks each recent host and each remembered computer by address, one
      # fiber each, which sends on `done` when it has its answer or none.
      private def probe_all(done : Channel(Nil)) : Nil
        @recent.each do |recent|
          spawn do
            if @probe.call(recent, @look)
              name = Recent.key(recent.host)
              addresses = Socket::IPAddress.valid?(name.partition('%')[0]) ? nil : @resolve.call(recent)
              heard_recent(recent, addresses)
            end
          ensure
            done.send(nil)
          end
        end
        @known.each do |key, known|
          spawn do
            recent = known.probe
            if @probe.call(recent, @look)
              name = Recent.key(recent.host)
              addresses = Socket::IPAddress.valid?(name.partition('%')[0]) ? nil : @resolve.call(recent)
              heard_remembered(key, known, addresses)
            end
          ensure
            done.send(nil)
          end
        end
      end

      # Counts a miss for each row that did not answer this look. A row that
      # is quiet now, and for whose key another machine answered in this
      # look, moves there (`#heard_lan`). Called with `@mutex` held.
      private def count_misses : Nil
        @rows.each do |key, row|
          next if @answered.includes?(key)
          # A remembered computer that has never answered is not answering
          # after one look: it has nothing to be quiet after.
          misses = row.misses + 1
          misses = {misses, Listing::MISSES_BEFORE_QUIET}.max if row.synced_at && !row.last_answered
          missed = copy(row, misses: misses, asking: false)
          claim = @claims[key]?
          if claim && !missed.answering?
            @origins[key] = claim[0]
            @goodbyes.delete(key)
            @rows[key] = claim[1]
          else
            @rows[key] = missed
          end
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
        return if own?(advert.fingerprint, advert.new_fingerprint)
        source = heard.from.address
        address = announced_address(advert.addresses, source)
        path = advert.path || ""
        @mutex.synchronize do
          # The path is part of the key: one router is one machine key and
          # one port, and each notebook it serves is its own row.
          key = listed_key(advert.fingerprint, advert.new_fingerprint, "#{address}:#{advert.port}", path)
          existing = @rows[key]?
          if existing && !same_machine?(key, existing, source, address)
            # Another machine announces this row's key (REVIEW 2582, C).
            # While the row still answers, its announcement is kept only as
            # a claim, and a goodbye from it withdraws only that claim. At the
            # end of the look in which the row stops answering, it moves to
            # the claim (`#look`) and says where from. That is also how a
            # host that changes address comes back.
            if advert.withdrawn?
              @claims.delete(key) if @claims[key]?.try(&.[0]) == source
              return
            end
            claim = dress(key, lan_row(advert, address, path, Listing::Sources::Lan, "#{existing.address}:#{existing.port}"))
            if existing.answering?
              @claims[key] = {source, claim}
            else
              take(key, source, claim)
            end
            return
          end
          if advert.withdrawn?
            # Reached only from the machine the row was heard from: a
            # goodbye from any other was answered above.
            @goodbyes[key] ||= Time.instant if existing
            return
          end
          # A full list takes no new row: the earliest heard stay.
          return if existing.nil? && @rows.size >= MAX_ROWS
          sources = existing ? existing.sources | Listing::Sources::Lan : Listing::Sources::Lan
          take(key, source, dress(key, lan_row(advert, address, path, sources, existing.try(&.moved_from),
            existing.try(&.new_fingerprint))))
        end
      end

      # `kept` is the new key the row already had, for an announcement
      # from the same machine that carries none.
      private def lan_row(advert : Advert, address : String, path : String,
                          sources : Listing::Sources, moved_from : String?,
                          kept : String? = nil) : Listing::Row
        Listing::Row.new(
          name: advert.display_name,
          host: advert.host.rchop(".#{DOMAIN}"),
          address: address,
          port: advert.port,
          sources: sources,
          fingerprint: advert.fingerprint,
          last_answered: Time.utc,
          path: path,
          pairing: advert.pairing?,
          moved_from: moved_from,
          new_fingerprint: advert.new_fingerprint || kept,
        )
      end

      # Puts `row` in the list under `key`, as answered from `origin` in
      # this look. Called with `@mutex` held.
      private def take(key : String, origin : String, row : Listing::Row) : Nil
        @goodbyes.delete(key)
        @claims.delete(key)
        @origins[key] = origin
        @rows[key] = row
        @answered << key
      end

      # Whether these are this machine's own keys: its server's row is
      # hidden by either.
      private def own?(old : String?, new : String?) : Bool
        (!old.nil? && old == @own_fingerprint) || (!new.nil? && new == @own_new_fingerprint)
      end

      # The key an answer's row is listed under: its new fingerprint when
      # it has one, else its old one, else `fallback`, each followed by
      # `path`.
      #
      # One computer can answer with both fingerprints, as an updated burl
      # announces, and with the old one alone, as a recent host does whose
      # new key is not kept yet. So a row listed under its old fingerprint
      # moves under the new one when an answer carries both, and an answer
      # with the old one alone then finds it there (`@old_keys`). The first
      # row to list under an old fingerprint keeps it, as the first heard
      # keeps a key (`#heard_lan`). Called with `@mutex` held.
      private def row_key(old : String?, new : String?, fallback : String, path : String) : String
        old_key = old.try { |fingerprint| "#{fingerprint}#{path}" }
        unless new
          return "#{fallback}#{path}" unless old_key
          return @old_keys[old_key]? || old_key
        end
        key = "#{new}#{path}"
        return key unless old_key
        listed = @old_keys[old_key]?
        return key if listed && listed != key && @rows.has_key?(listed)
        rekey(old_key, key) if @rows.has_key?(old_key) && !@rows.has_key?(key)
        @old_keys[old_key] = key
        key
      end

      # Moves everything kept under the key `from` to `to`. Called with
      # `@mutex` held.
      private def rekey(from : String, to : String) : Nil
        @rows.delete(from).try { |row| @rows[to] = row }
        @origins.delete(from).try { |origin| @origins[to] = origin }
        @claims.delete(from).try { |claim| @claims[to] = claim }
        @resolved.delete(from).try { |resolved| @resolved[to] = resolved }
        @goodbyes.delete(from).try { |at| @goodbyes[to] = at }
        @answered << to if @answered.delete(from)
      end

      # Whether an answer for `key` from `source`, naming `address`, comes
      # from the machine the row was heard from: sent from the row's
      # origin, and naming the address the row shows. A recent host
      # recorded by name matches any address it resolved to (`@resolved`).
      # Called with `@mutex` held.
      private def same_machine?(key : String, row : Listing::Row, source : String, address : String) : Bool
        origin = @origins[key]?
        return false unless origin
        alike?(key, origin, source) && alike?(key, row.address, address)
      end

      private def alike?(key : String, a : String, b : String) : Bool
        spelled(key, a).any? { |one| spelled(key, b).includes?(one) }
      end

      # The addresses `host` stands for: itself, or for the row's recorded
      # name, what that name resolved to.
      private def spelled(key : String, host : String) : Array(String)
        host = Recent.key(host)
        name, addresses = @resolved[key]? || return [host]
        host == name ? addresses : [host]
      end

      # Withdraws each row whose goodbye is `GOODBYE_GRACE` old. A row that
      # is also a recent host stays, as a recent row. Called with `@mutex`
      # held.
      private def drop_goodbyes : Nil
        now = Time.instant
        @goodbyes.reject! do |key, at|
          next false if now - at < GOODBYE_GRACE
          row = @rows[key]?
          if row && (row.sources.recent? || row.synced_at)
            @rows[key] = copy(row, sources: row.sources & Listing::Sources::Recent)
          else
            @rows.delete(key)
            @origins.delete(key)
            @resolved.delete(key)
            @old_keys.reject! { |_, listed| listed == key }
          end
          true
        end
      end

      # `addresses`: what the recorded host resolved to, when it is a name.
      private def heard_recent(recent : Recent, addresses : Array(String)? = nil) : Nil
        return if own?(recent.fingerprint, recent.new_fingerprint)
        origin = Recent.key(recent.host)
        @mutex.synchronize do
          key = listed_key(recent.fingerprint, recent.new_fingerprint, "#{recent.host}:#{recent.port}", "")
          @resolved[key] = {origin, addresses} if addresses
          existing = @rows[key]?
          if existing && !same_machine?(key, existing, origin, recent.host)
            # The row's key answers at another address, as in `#heard_lan`.
            claim = dress(key, recent_row(recent, "#{existing.address}:#{existing.port}"))
            if existing.answering?
              @claims[key] = {origin, claim}
            else
              take(key, origin, claim)
            end
            return
          end
          take(key, origin,
            if existing && existing.synced_at
              copy(existing, last_answered: Time.utc, misses: 0, asking: false)
            elsif existing && existing.sources.lan?
              copy(existing, sources: existing.sources | Listing::Sources::Recent,
                last_answered: Time.utc, misses: 0,
                new_fingerprint: existing.new_fingerprint || recent.new_fingerprint)
            else
              dress(key, recent_row(recent, existing.try(&.moved_from)))
            end)
        end
      end

      private def recent_row(recent : Recent, moved_from : String?) : Listing::Row
        Listing::Row.new(
          name: recent.name,
          host: recent.host,
          address: recent.host,
          port: recent.port,
          sources: Listing::Sources::Recent,
          fingerprint: recent.fingerprint,
          last_answered: Time.utc,
          name_recorded_at: recent.recorded_at,
          moved_from: moved_from,
          new_fingerprint: recent.new_fingerprint,
        )
      end

      private def copy(row : Listing::Row, *, sources : Listing::Sources = row.sources,
                       last_answered : Time? = row.last_answered,
                       misses : Int32 = row.misses,
                       new_fingerprint : String? = row.new_fingerprint, name : String = row.name,
                       synced_at : Time? = row.synced_at, asking : Bool = row.asking?,
                       url : String? = row.url) : Listing::Row
        Listing::Row.new(name, row.host, row.address, row.port, sources,
          row.fingerprint, last_answered, misses, row.name_recorded_at, row.path, row.pairing?,
          row.moved_from, new_fingerprint, synced_at, asking, url)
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
