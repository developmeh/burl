require "http/server"
require "./home_channel"
require "./host_key_pair"

module Burl
  module Serve
    # An `HTTP::Server` whose every accepted socket carries a read timeout
    # (READTIMEOUT, plan 247; the break pass on 34d819f14, F1). Without
    # one, any caller, a stranger included, could hold a connection and
    # its fiber open for good by stalling its request line, its headers or
    # its body, on every route (the pairing request's body comes before any
    # credential at all).
    #
    # The limit is per read, never a total: each read waits at most
    # `read_timeout` for any bytes, so an upload that keeps moving, however
    # slowly, never meets it, and neither does a long answer, since a host
    # writing a response is not reading. It also closes a kept-alive
    # connection that sits idle between requests that long.
    #
    # It answers on the channel too (`HomeChannel`, plan 2622), at the same
    # port: the first byte says which one a connection is. That byte is
    # waited for in the connection's own fiber, under the same limit, and so
    # is the handshake.
    class TimedServer < HTTP::Server
      getter read_timeout : Time::Span

      def initialize(@read_timeout : Time::Span, pair : HostKeyPair, handler : HTTP::Handler::HandlerProc)
        super(handler)
        @channel = pair.channel_context.as(OpenSSL::SSL::Context::Server)
      end

      protected def dispatch(io)
        io.read_timeout = @read_timeout if io.is_a?(Socket) # rule:readtimeout
        return super unless io.is_a?(TCPSocket)
        # The handshake's end and the answer are two small writes: without
        # this the second waits some 40 ms for the first to be acknowledged.
        io.tcp_nodelay = true
        spawn { answer(io) }
      end

      private def answer(io : TCPSocket) : Nil
        opening = begin
          io.peek
        rescue IO::Error
          return io.close
        end
        return handle_client(io) unless opening.try(&.first?) == HomeChannel::OPENS_WITH
        channel = begin
          OpenSSL::SSL::Socket::Server.new(io, @channel, sync_close: true, accept: false)
        rescue OpenSSL::Error
          return io.close
        end
        handle_client(channel)
      end
    end
  end
end
