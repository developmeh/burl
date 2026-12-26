require "json"
require "socket"
require "./settings"
require "./socket_path"
require "../peer_uid"
require "../code_words"

module Burl
  module Router
    # How a program talks to the router service: one JSON object on a line
    # to its control socket, one JSON object on a line back, then the
    # connection closes.
    #
    #     {"cmd":"attach","path":"/home/p/recipes.burl","name":"recipes"}
    #     {"ok":true,"result":{...}}      or      {"ok":false,"error":"..."}
    #
    # The commands are `list`, `attach` (`path`, optional `name`),
    # `detach`, `pause` and `resume` (each with `name`), `compact`, and,
    # for pairing (plan 1629, ROUTER-3), `pairs`, `accept` (`id` and
    # `half`, home's signature in base64) and `refuse` (`id`); then
    # `revoke-key` (`name`, `key`, `signature`), `stop`, `status` and `set-lan` (`on`). The socket is
    # the user's own: it is readable and writable by that user alone, so a
    # request carries no credential. It carries names, states, paths,
    # fingerprints and one signature, never a private key and never a
    # notebook's contents (ADR-0034 §6).
    module Control
      # A request or an answer over this is refused, so one connection
      # cannot make the service hold an unbounded line.
      MAX_LINE = 64 * 1024

      # Nothing answers at the socket: no file, or a file nothing accepts
      # on, which is what a service that died leaves.
      class Down < Exception; end

      # Something accepted the connection and did not answer in time.
      class Slow < Exception; end

      class Client
        TIMEOUT = 5.seconds

        # The only user whose service this client talks to. The socket's
        # path can be set to a directory others write in, so the kernel's
        # word on who accepted is asked before a request is sent, as the
        # service asks it of whoever connects. Settable so a spec can
        # prove the refusal.
        property expected_uid : UInt32 = PeerUid.own

        def initialize(@path : String = SocketPath.default, @timeout : Time::Span = TIMEOUT)
        end

        # This client, waiting `timeout` for an answer: for a question that is
        # slow to answer, asked off the frame.
        def waiting(timeout : Time::Span) : self
          dup.tap(&.timeout=(timeout))
        end

        protected setter timeout

        # The service's `result` for `cmd`. Raises `Down` when no service
        # is there, `Slow` when it does not answer, and `Refused` when the
        # service runs as another user (nothing is sent) or, with the
        # service's own sentence, when it says no.
        def call(cmd : String, args : Hash(String, String) = {} of String => String) : JSON::Any
          socket = connect
          begin
            socket.read_timeout = @timeout
            socket.write_timeout = @timeout
            socket << request(cmd, args) << '\n'
            socket.flush
            line = socket.gets(MAX_LINE + 1)
            raise Down.new("the router service at #{@path} closed the connection without answering") unless line
            answer(line)
          rescue IO::TimeoutError
            raise Slow.new("the router service at #{@path} did not answer within #{@timeout.total_seconds.to_i} s")
          rescue ex : IO::Error
            # A reset (ECONNRESET) or a broken pipe: the service dropped the
            # connection under us, which is not an answer. Every caller
            # already treats `Down` as "no service answering"; a bare
            # IO::Error took the router window down (plan 1723).
            raise Down.new("the router service at #{@path} dropped the connection: #{ex.message}")
          ensure
            socket.close
          end
        end

        private def connect : UNIXSocket
          socket = UNIXSocket.new(SocketPath.check!(@path))
          return socket if PeerUid.allowed?(socket, @expected_uid)
          socket.close
          raise Refused.new(CodeWords::ROUTER_OTHER)
        rescue ex : Socket::Error
          raise Down.new("no router service is answering at #{@path}")
        end

        private def request(cmd : String, args : Hash(String, String)) : String
          JSON.build do |json|
            json.object do
              json.field "cmd", cmd
              args.each { |key, value| json.field key, value }
            end
          end
        end

        private def answer(line : String) : JSON::Any
          raise Refused.new("the router service's answer is over #{MAX_LINE} bytes") if line.bytesize > MAX_LINE
          reply = JSON.parse(line)
          if reply["ok"]?.try(&.as_bool?)
            return reply["result"]? || JSON::Any.new(nil)
          end
          raise Refused.new(reply["error"]?.try(&.as_s?) || "Request rejected by the router service")
        rescue ex : JSON::ParseException
          raise Refused.new("the router service's answer is not JSON: #{ex.message.to_s.lines.first}")
        end
      end
    end
  end
end
