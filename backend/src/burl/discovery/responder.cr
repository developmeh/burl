require "socket"
require "./advert"
require "./message"
require "./on_link"

module Burl
  module Discovery
    # The socket half: joins `224.0.0.251:5353` and answers questions
    # about `_burl._tcp.local` (RFC 6762, ticket #397).
    #
    # ## Started by the same act that starts serving, or not at all
    #
    # A responder is a listening socket -- UDP, multicast-joined,
    # answering strangers who typed nothing -- so ADR-0034 §6's "nothing
    # listens by default" covers it. `Serve::Host` is the only thing that
    # constructs one: when it serves a non-loopback address, and closed
    # with the host. `discovery_spec.cr` asserts that no other file under
    # `src/` names `Responder`.
    #
    # It is also why `advertise` takes an `Advert` rather than a
    # `Database`: this tree cannot open a `.burl`, so there is no version
    # of it that leaks one. Everything on the wire was chosen by the
    # caller.
    #
    # ## What this responder does not do, and the first one is the big one
    #
    #   - **No probing and no conflict defence** (RFC 6762 §8, §9). A
    #     real responder asks three times whether its name is taken
    #     before claiming it, and defends it afterwards. The fingerprint
    #     suffix in the instance name (`Advert.serving`) makes a clash
    #     need two machines with the same hostname, notebook name and
    #     first four fingerprint characters. Full probing is outside D1
    #     (plan 411).
    #   - **No known-answer suppression** (§7.1), so it answers questions
    #     a well-behaved responder would stay quiet for.
    #   - **No shared-port coexistence testing.** `SO_REUSEADDR` and
    #     `SO_REUSEPORT` are set, which is what lets this bind 5353
    #     beside the Avahi that owns it on most Linux desktops -- but
    #     whether Avahi then contradicts these answers is a question no
    #     network namespace can be asked. See `discovery.cr`.
    #   - **IPv4 only.** `ff02::fb` is the other half of every real mDNS
    #     deployment and a second set of everything.
    #
    # ## One Crystal-stdlib finding worth carrying forward
    #
    # `UDPSocket#join_group` fills `ip_mreq.imr_interface` with
    # `INADDR_ANY`, so the interface is chosen by the routing table and
    # there is no public way to name one. On a laptop with wifi and a
    # dock that is the wrong interface half the time. A permanent
    # implementation joins **per interface**, which needs a `setsockopt`
    # this class cannot reach without subclassing `Socket` -- so it is a
    # small piece of real work rather than a call that exists and was
    # not made.
    class Responder
      # RFC 6762 §10 recommends 75 minutes for records that name a host.
      TTL = 4500_u32

      # §10.1: a goodbye is the same record with a TTL of zero, which
      # tells every cache to drop it now rather than in an hour.
      GOODBYE_TTL = 0_u32

      ANNOUNCE_GAP = 1.second

      getter advert : Advert
      getter refusals : Int32 = 0
      getter answers : Int32 = 0
      getter off_link : Int32 = 0
      # Announcements and answers that could not be sent (no multicast route: a VPN, a sleeping interface).
      getter send_failures : Int32 = 0

      @links = OnLink::Cache.new { OnLink.subnets }

      def initialize(@advert : Advert, @log : IO? = STDERR)
        @socket = nil.as(UDPSocket?)
        @running = false
      end

      # Bind, join, and announce. Separate from `#run` so that a caller
      # can find out whether the group is joinable before committing a
      # fiber to it -- which on a machine with no multicast route is the
      # difference between an error somebody reads and a loop that never
      # receives anything.
      def open(bind_address : String = "0.0.0.0", port : Int32 = PORT) : Nil
        socket = UDPSocket.new(Socket::Family::INET)
        socket.reuse_address = true
        # Both, and neither is optional: `SO_REUSEADDR` alone is not
        # enough on Linux for two processes to receive the same multicast
        # datagrams on one port, and Avahi already holds 5353 on most
        # desktops this would run on.
        socket.reuse_port = true
        socket.bind(bind_address, port)
        socket.join_group(Socket::IPAddress.new(GROUP_V4, port))
        # §11. TTL 1 is what makes this link-local in fact and not only
        # by convention -- a router that ignored the reserved group would
        # still not forward it.
        socket.multicast_hops = 1
        attach(socket)
      end

      # Takes a socket that is already bound and joined, and announces on it. `#open` makes one; a spec can hand in a
      # plain bound one, since a sandbox has no multicast route to join.
      def attach(socket : UDPSocket) : Nil
        @socket = socket
        announce
      end

      # `goodbye: false` is for a host whose address changed: the
      # responder that replaces it announces the same instance at the new
      # address, and a goodbye would withdraw that instance.
      def close(goodbye say_goodbye : Bool = true) : Nil
        @running = false
        if socket = @socket
          (goodbye rescue nil) if say_goodbye
          socket.close
          @socket = nil
        end
      end

      # An unsolicited response, which is how anything already browsing
      # learns about a host that just started serving without having to
      # ask again.
      def announce : Nil
        send(response_packet(TTL))
      end

      def goodbye : Nil
        send(response_packet(GOODBYE_TTL))
      end

      # Runs the loop in a fiber, and announces a second time a second
      # after `#open`'s first: RFC 6762 §8.3 asks for at least two, so
      # one lost datagram does not hide a host for an hour.
      def start : Nil
        @running = true
        spawn { run }
        spawn do
          sleep ANNOUNCE_GAP
          announce if @running
        end
      end

      # The loop. Every packet is decoded inside a `rescue Refused`,
      # counted, and dropped -- because a responder that raised out of
      # its loop on a malformed packet is a responder anybody on the
      # segment can stop with two bytes.
      def run : Nil
        socket = @socket
        raise "the responder is not open" unless socket
        @running = true
        buffer = Bytes.new(Message::MAX_PACKET)
        while @running
          begin
            size, from = socket.receive(buffer)
          rescue IO::Error
            break
          end
          handle(socket, buffer[0, size], from)
        end
      end

      private def handle(socket : UDPSocket, bytes : Bytes, from : Socket::IPAddress) : Nil
        packet = Message.decode(bytes)
        return if packet.response?

        wanted = packet.questions.find do |question|
          Name.equal?(question.name, Discovery.service_name) &&
            (question.type == Message::TYPE_PTR || question.type == Message::TYPE_ANY)
        end
        return unless wanted

        # Only the local link is answered, by unicast or to the group:
        # `OnLink` says why, and what counts.
        unless OnLink.on_link?(from.address, @links.subnets)
          @off_link += 1
          log("ignored a question from #{from}: not on a directly attached subnet")
          return
        end

        reply = Message.encode(response_packet(TTL))
        if wanted.unicast
          # §5.4's QU bit. Answering the asker directly rather than the
          # group is what lets a browser use an ephemeral port, and it is
          # strictly less noise on the segment.
          socket.send(reply, to: from)
        else
          socket.send(reply, to: Socket::IPAddress.new(GROUP_V4, PORT))
        end
        @answers += 1
        log("answered #{from} about #{Discovery.service_name}")
      rescue ex : Refused
        @refusals += 1
        log("refused a packet from #{from}: #{ex.message}")
      rescue ex : IO::Error
        # An answer that cannot be sent (no route) is dropped like any other lost datagram; the loop goes on.
        @send_failures += 1
        log("could not answer #{from}: #{ex.message}")
      end

      private def response_packet(ttl : UInt32) : Message::Packet
        answers, additionals = @advert.records(ttl)
        Message.response(answers, additionals)
      end

      private def send(packet : Message::Packet) : Nil
        socket = @socket
        return unless socket
        transmit(socket, Message.encode(packet))
      rescue ex : IO::Error
        # `Socket::Error` is one: "Error sending datagram to 224.0.0.251:5353: No route to host" killed the router
        # service on a Mac (plan 1629, REVIEW 1693), raised out of a fiber nobody rescues. Not being heard on the
        # LAN for a moment is not a reason to stop serving: log it and carry on. `#start`'s second announcement is
        # the retry.
        @send_failures += 1
        log("could not send: #{ex.message}")
      end

      # The one place a datagram leaves; a spec overrides it to fail.
      protected def transmit(socket : UDPSocket, bytes : Bytes) : Nil
        socket.send(bytes, to: Socket::IPAddress.new(GROUP_V4, PORT))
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
