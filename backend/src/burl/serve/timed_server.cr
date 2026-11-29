require "http/server"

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
    class TimedServer < HTTP::Server
      getter read_timeout : Time::Span

      def initialize(@read_timeout : Time::Span, handler : HTTP::Handler::HandlerProc)
        super(handler)
      end

      protected def dispatch(io)
        io.read_timeout = @read_timeout if io.is_a?(Socket) # rule:readtimeout
        super
      end
    end
  end
end
