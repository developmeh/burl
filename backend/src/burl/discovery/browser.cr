require "socket"
require "./advert"
require "./message"

module Burl
  module Discovery
    # The address this machine sends to the mDNS group from, or nil when it
    # has no route to the group. Connecting a UDP socket sends nothing: it
    # asks the routing table which source address it would use (measured
    # 2026-10-16 on this host: `IpExtOutMcastPkts` unchanged across the
    # connect). That address is what an advert carries, because the
    # hostname resolves to 127.0.0.2 on NixOS (plan 411 D1b, gap C).
    def self.source_address(group : String = GROUP_V4, port : Int32 = PORT) : String?
      socket = UDPSocket.new(Socket::Family::INET)
      begin
        socket.connect(group, port)
        socket.local_address.address
      ensure
        socket.close
      end
    rescue Socket::Error
      nil
    end

    # The socket that asks who is serving a `.burl` on this segment, and
    # refuses to believe most of what comes back.
    #
    # It binds 5353 and asks without the QU bit, so every answer goes to
    # the group and arrives on 5353. A host firewall such as nixos-fw drops
    # inbound UDP that is not allow-listed, and an answer sent to an
    # ephemeral port is a NEW flow to it, dropped whether or not 5353 is
    # open (measured in network namespaces, plan 411 D1b, gap A).
    #
    # The socket stays open between questions, so announces and goodbyes
    # sent to the group reach it too. It never answers anything.
    #
    # ## Hearing its own question
    #
    # The kernel loops a copy of every multicast datagram back to member
    # sockets on the sending host (`IP_MULTICAST_LOOP`, on by default, and
    # this socket is a member). So a question this socket sent and never
    # heard was dropped on the way in: inbound mDNS is filtered here, and
    # an empty list means "cannot hear", not "nothing serving" (gap B).
    # Both defaults are what the check depends on; neither is changed.
    class Browser
      record Heard, advert : Advert, from : Socket::IPAddress

      getter refusals : Int32 = 0
      getter packets : Int32 = 0
      # The source address the last question went out from; nil when there
      # was no route, so no question went out.
      getter source : String? = nil

      # `group` and `socket` exist for specs: a socket bound on loopback
      # and a unicast loopback "group" let the ask and receive paths run
      # in a sandbox that has no multicast route.
      def initialize(@log : IO? = nil, @port : Int32 = PORT, *,
                     @group : String = GROUP_V4, socket : UDPSocket? = nil)
        @socket = socket
        @asked = nil.as(Bytes?)
        @heard_self = false
      end

      # Binds and joins. Raises `Socket::Error` when this stack has no
      # multicast route (ENODEV on the join), which the caller reports as
      # "no route" rather than as a failure.
      def open : Nil
        socket = UDPSocket.new(Socket::Family::INET)
        socket.reuse_address = true
        # Beside a responder in this process or another, and beside Avahi.
        socket.reuse_port = true
        begin
          socket.bind("0.0.0.0", @port)
          # Only for a multicast group: the loopback stand-in specs use has
          # none to join. The production group always joins
          # (`discovery_d1_spec.cr`). netns-serve.sh arms 1 and 5 fail
          # without the join; arm 3 does not, because there this host's own
          # responder has joined the group on the interface.
          socket.join_group(Socket::IPAddress.new(@group, @port)) if Browser.multicast?(@group)
          socket.multicast_hops = 1
        rescue ex
          socket.close
          raise ex
        end
        @socket = socket
      end

      # 224.0.0.0/4, or ff00::/8 for an IPv6 browser (plan 411, gap G, not
      # in D1).
      def self.multicast?(address : String) : Bool
        return address.downcase.starts_with?("ff") if address.includes?(':')
        first = address.partition('.').first.to_i?
        !first.nil? && (224..239).includes?(first)
      end

      def open? : Bool
        !@socket.nil?
      end

      def close : Nil
        if socket = @socket
          @socket = nil
          socket.close
        end
      end

      # Sends one question to the group. Returns false, sending nothing,
      # when there is no route.
      def ask : Bool
        socket = @socket
        return false unless socket
        @heard_self = false
        source = Discovery.source_address(@group, @port)
        @source = source
        return false unless source
        bytes = Message.encode(Message.query([Message.question(Discovery.service_name, Message::TYPE_PTR)]))
        @asked = bytes
        socket.send(bytes, to: Socket::IPAddress.new(@group, @port))
        true
      rescue Socket::Error
        # Also a socket `#close` shut between taking it and sending: that
        # send fails EBADF (measured 2026-10-16, Crystal 1.21.0).
        @source = nil
        false
      end

      # Whether the looped-back copy of the last question has come back.
      def heard_self? : Bool
        @heard_self
      end

      # Reads one datagram, waiting at most `timeout`. Returns an advert,
      # or nil for a timeout, a refusal, our own question or anything that
      # is not about `_burl._tcp`. Raises `IO::Error` once closed.
      def receive(timeout : Time::Span) : Heard?
        socket = @socket
        raise IO::Error.new("the browser is closed") unless socket
        socket.read_timeout = timeout
        buffer = Bytes.new(Message::MAX_PACKET)
        begin
          size, from = socket.receive(buffer)
        rescue IO::TimeoutError
          return nil
        end
        @packets += 1
        bytes = buffer[0, size]
        if (asked = @asked) && bytes == asked && from.address == @source
          @heard_self = true
          return nil
        end
        begin
          advert = Advert.from_packet?(Message.decode(bytes))
          advert ? Heard.new(advert, from) : nil
        rescue ex : Refused
          # Counted and dropped: a browser anybody on the segment could
          # stop with a bad packet is not a browser.
          @refusals += 1
          log("refused a packet from #{from}: #{ex.message}")
          nil
        end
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
