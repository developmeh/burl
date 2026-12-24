require "./host"

module Burl
  module Serve
    # A serve on all interfaces follows its computer's address (plan 411
    # slice D2). It is kept apart from `host.cr` to keep that file under
    # the `burl-shape` gate's 500 lines.
    class Host
      # How often a serve on all interfaces re-reads its address. A laptop
      # that roams to another Wi-Fi network or onto a dock is announced at
      # its new address within this long.
      ADDRESS_POLL = 5.seconds

      # The addresses last read for a serve on all interfaces, as one
      # string, kept apart from the advert: a refused advert is nil too,
      # and must not read as a change at every poll. `@joined` is the
      # interfaces they are on, which the responder joins and announces
      # on (plan 411 slice D3).
      @followed : String? = nil
      @joined = [] of Discovery::Interface

      # For a host a router mounts, which never binds: the router tells it
      # what it bound, and it advertises as `listen` would, at its own
      # path. The router's `Hosts` is the only caller, and it is reached
      # only by a person starting `router` on an address that is not
      # loopback (ADR-0034 §6, amended for plan 1629).
      def announce(bound : Socket::IPAddress) : Nil
        @address = bound
        @advert = advert_for(bound)
        advertise
        follow_addresses
      end

      # Re-reads the address every `address_poll` until the host closes.
      # A serve that had no route at bind, and so started with no advert,
      # follows too.
      private def follow_addresses : Nil
        return unless (bound = @address) && bound.unspecified?
        spawn do
          until @closed
            sleep @address_poll
            follow_address! unless @closed
          end
        end
      end

      # One step of the loop: read the address again and, when it has
      # changed, advertise the new one. The old responder closes without a
      # goodbye: a browser keys its row on the fingerprint, and a goodbye
      # arriving after the new announcement would remove the row the
      # announcement just moved. The announcement's A record carries the
      # cache-flush bit, which tells other mDNS caches to drop the old
      # address (RFC 6762 §10.2). With no address at all (no route to the
      # group), the responder closes with a goodbye, and nothing is
      # advertised until a route returns. That goodbye usually cannot
      # leave the machine: removing an interface's last address removes
      # its multicast route too (measured 2026-10-30), so other lists mark
      # this host not answering after two missed looks.
      def follow_address! : Nil
        bound = @address
        return unless bound && bound.unspecified?
        was = @followed
        choice = @interfaces.call
        now = Host.addresses_of(choice.joined)
        return if now == was
        report(choice)
        @followed = now
        @joined = choice.joined
        if responder = @responder
          @responder = nil
          responder.close(goodbye: now.nil?)
        end
        first = choice.joined.first?
        @advert = first ? advert_at(first.address, bound.port) : nil
        if now
          log("address changed from #{was || "none"} to #{now}")
          advertise
        else
          log("not advertising: no route to the mDNS group")
        end
      end

      # The addresses of the interfaces in use, as the log names them, or
      # nil for none.
      def self.addresses_of(interfaces : Array(Discovery::Interface)) : String?
        interfaces.empty? ? nil : interfaces.map(&.address).join(", ")
      end

      # The routed address is what announcing on one interface, as
      # before slice D3, would have used; the span compares the two.
      private def report(choice : Discovery::Interfaces::Choice) : Nil
        Discovery::Interfaces.report("serve", choice, Discovery.source_address)
      end

      private def advert_for(bound : Socket::IPAddress) : Discovery::Advert?
        return nil if bound.loopback?
        address = bound.address
        if bound.unspecified?
          choice = @interfaces.call
          report(choice)
          @joined = choice.joined
          @followed = Host.addresses_of(@joined)
          return nil unless first = @joined.first?
          address = first.address
        end
        advert_at(address, bound.port)
      end

      private def advert_at(address : String, port : Int32) : Discovery::Advert?
        # Under a router's mount the notebook is named by its attached
        # name, which the router keeps unique, and the advert carries the
        # path so a list row reaches `/n/<name>/` (plan 1629, ROUTER-6).
        Discovery::Advert.serving(
          notebook: @mount.empty? ? File.basename(@database.path, ".burl") : File.basename(@mount),
          hostname: System.hostname,
          fingerprint: @host_key.fingerprint,
          port: port.to_u16,
          address: address,
          path: @mount.empty? ? nil : "#{@mount}/",
          new_fingerprint: @host_key.pair.fingerprint,
          notebook_id: Identity::Link.notebook_of(@database.db)).with_pairing(@person_pairing)
      rescue ex : Discovery::Refused
        log("not advertising: #{ex.message}")
        nil
      end
    end
  end
end
