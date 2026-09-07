require "socket"
require "./advert"
require "./message"

module Burl
  module Discovery
    # The other socket half: asks who is serving a `.burl` on this
    # segment, and refuses to believe most of what comes back.
    #
    # ## An ephemeral port and the QU bit, deliberately
    #
    # A conventional mDNS browser binds 5353 and reads the group. This
    # one binds port zero and sets RFC 6762 §5.4's unicast-response bit,
    # so answers come back to it directly. Two reasons, and the second is
    # the one that generalises:
    #
    #   - it does not have to share a port with the Avahi that owns 5353,
    #     so browsing works on an ordinary desktop with no coordination;
    #   - it makes the browser *testable against a responder in another
    #     network namespace* without either of them needing a fixed port,
    #     which is the same rule `serve_spec.cr` follows for TCP ("a spec
    #     that names a port is a spec that fails when somebody else on
    #     the machine is running one").
    #
    # It does still join the group, because a responder announcing
    # unsolicited (a host that just started serving) sends to the group
    # and to nobody in particular.
    #
    # ## Every advert is refused until it survives `Advert.from_packet?`
    #
    # `#browse` returns adverts and *counts* refusals rather than raising
    # them, for the reason `Responder#run` does: a browser anybody on the
    # segment can stop by sending a bad packet is not a browser. The
    # count is returned rather than logged away, because "nothing found"
    # and "eleven things found and all of them refused" are different
    # answers and a person debugging needs to be told which.
    class Browser
      record Result, adverts : Array(Advert), refusals : Int32, packets : Int32

      def initialize(@log : IO? = nil)
      end

      def browse(timeout : Time::Span = 3.seconds,
                 bind_address : String = "0.0.0.0",
                 group_port : Int32 = PORT) : Result
        socket = UDPSocket.new(Socket::Family::INET)
        socket.reuse_address = true
        socket.reuse_port = true
        socket.bind(bind_address, 0)
        socket.join_group(Socket::IPAddress.new(GROUP_V4, group_port))
        socket.multicast_hops = 1
        begin
          query = Message.query([Message.question(Discovery.service_name, Message::TYPE_PTR, unicast: true)])
          socket.send(Message.encode(query), to: Socket::IPAddress.new(GROUP_V4, group_port))

          adverts = [] of Advert
          seen = Set(String).new
          refusals = 0
          packets = 0
          buffer = Bytes.new(Message::MAX_PACKET)
          deadline = Time.instant + timeout

          while (left = deadline - Time.instant) > Time::Span.zero
            socket.read_timeout = left
            begin
              size, from = socket.receive(buffer)
            rescue IO::TimeoutError
              break
            end
            packets += 1
            begin
              advert = Advert.from_packet?(Message.decode(buffer[0, size]))
              next unless advert
              # Keyed on the instance name, so a responder that answers
              # the query *and* announces is one entry rather than two.
              next unless seen.add?(advert.service_instance)
              adverts << advert
            rescue ex : Refused
              refusals += 1
              log("refused a packet from #{from}: #{ex.message}")
            end
          end

          Result.new(adverts, refusals, packets)
        ensure
          socket.close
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
