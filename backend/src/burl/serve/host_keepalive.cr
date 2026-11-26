require "http/server"

# Crystal's response writes its status line and headers together on the
# first write, and a handler has no public way to write before that. The
# keep-alive needs exactly that, so this reaches for the socket the
# response writes to.
class HTTP::Server::Response
  # The connection under the response, before anything of it has been
  # written. Only `Burl::Serve::Host::KeepAlive` calls it.
  def burl_raw_io : IO
    @io
  end
end

module Burl
  module Serve
    # Plan 412, Serve keep-alive. A host building a fork or merging a Send
    # can take longer than a client will sit in silence, and a client
    # cannot tell that host from one that has hung. So a request that asks
    # for it (`X-Burl-Keepalive: 1`) gets its response begun at once and
    # one filler header line every `keepalive_interval`, until the work is
    # done. Then the real headers and body follow, so the result streams
    # the moment it exists.
    #
    # ## Why a header line, and not SSE or a 1xx
    #
    # Measured on 2026-11-25 in Crystal 1.21.0's own `HTTP::Client`:
    #
    # - A `102` or `100` every second is returned as the final answer.
    #   The parser has no step that skips an interim status.
    # - A chunked body with nothing in it is as silent as no response.
    #   Filler inside the body corrupts a binary fork, and the copy id
    #   and digest would have to become trailers, which the client does
    #   not expose.
    # - Server-sent events carry no raw bytes. A fork inside them is
    #   base64, a third larger on the wire, and its digest and copy id
    #   can only come in a closing event. 64 MiB through a stock client:
    #   first byte of the file at 4.00 s and 4.18 s in total for SSE, 4.09 s
    #   and 4.18 s for the header trickle, so the time did not separate
    #   them and the bytes on the wire did.
    # - A filler header line before the real headers passes through the
    #   stock client, the file keeps its own framing and `Content-Length`,
    #   and `Content-Encoding: gzip` still streams from the file in
    #   flight (`encoded_body`). A 3 s read limit survived a 4 s wait.
    #
    # ## What a client sees
    #
    # The head is begun as `HTTP/1.1 200 OK`, so the status is spent
    # before the work is. An outcome that is not a 200 therefore travels
    # as `X-Burl-Status: 409 Conflict`, in the place the status line
    # would have been, and `Client` reads it ahead of the 200. Only a
    # request that asked is answered this way; every other request is
    # answered as it always was.
    class Host
      # The request header that opts in. An older host ignores it.
      KEEPALIVE_HEADER = "X-Burl-Keepalive"

      # What the host writes while it works. A client reads the merged
      # value and ignores it.
      WAIT_HEADER = "X-Burl-Wait"

      # The real status, as `<code> <reason>`, once the 200 has been spent.
      STATUS_HEADER = "X-Burl-Status"

      # Gap between two filler lines. A client's limit is 30 s, so 10 s
      # leaves it two missed beats.
      KEEPALIVE_INTERVAL = 10.seconds

      # `HTTP::MAX_HEADERS_SIZE` is 16 KiB and a filler line is 16 bytes.
      # Measured: 1,020 lines passed and 1,030 did not. This stops
      # earlier, which is 2.8 hours at the default interval, long after any
      # sane client has given up on the host.
      MAX_WAITS = 1000

      # The gap between filler lines. A spec shortens it.
      property keepalive_interval : Time::Span = KEEPALIVE_INTERVAL

      # Runs inside the kept-alive stretch, before the real work. A spec
      # sets it to stand in for a build or a merge that takes a while.
      property work_probe : Proc(Nil)? = nil

      # One response's filler writer.
      #
      # Its fiber runs in an execution context of its own: a merge that
      # holds the scheduler for as long as it runs (`import_from!` is
      # synchronous SQLite) would otherwise hold the filler with it, and
      # the filler is the one thing that must not wait for the work.
      #
      # A `-Dwithout_mt` build has no execution contexts (the same test
      # `Burl::Runtime` uses), so there the fiber is a plain `spawn` on the
      # one scheduler and the guarantee above does not hold. That build is
      # the phone's engine (android/flake-module.nix), which links this file
      # in for `Serve::Client` and never constructs a `Serve::Host`, so
      # nothing there ever answers a request through a filler.
      class KeepAlive
        {% unless flag?(:without_mt) && !flag?(:execution_context) %}
          @@context : Fiber::ExecutionContext::Concurrent?

          protected def self.context : Fiber::ExecutionContext::Concurrent
            @@context ||= Fiber::ExecutionContext::Concurrent.new("burl-keepalive")
          end
        {% end %}

        # Begins the response: the 200 line is written and flushed here,
        # before the work, and the response is told its own status line
        # is spent.
        def self.begin(response : HTTP::Server::Response, interval : Time::Span) : KeepAlive
          io = response.burl_raw_io
          io << "HTTP/1.1 200 OK\r\n"
          io.flush
          response.version = "#{STATUS_HEADER}:"
          keep = new(io, interval)
          keep.start
          keep
        end

        def initialize(@io : IO, @interval : Time::Span)
          @stop = Channel(Nil).new
          @done = Channel(Nil).new
        end

        protected def start : Nil
          {% if flag?(:without_mt) && !flag?(:execution_context) %}
            spawn(name: "keepalive") { run }
          {% else %}
            self.class.context.spawn(name: "keepalive") { run }
          {% end %}
        end

        private def run : Nil
          sent = 0
          loop do
            select
            when @stop.receive?
              break
            when timeout(@interval)
              break if sent >= MAX_WAITS
              begin
                @io << WAIT_HEADER << ": 1\r\n"
                @io.flush
                sent += 1
              rescue IO::Error
                # The client went away. The work's own answer will fail
                # to write the same way, and says so there.
                break
              end
            end
          end
        ensure
          @done.send(nil)
        end

        # Ends the filler and waits for its fiber, so nothing it writes
        # can land inside the real headers.
        def stop : Nil
          @stop.close
          @done.receive
        end
      end

      # Whether this request asked for the filler. HTTP/1.0 has no way to
      # carry the head this writes.
      private def keepalive_requested?(request : HTTP::Request) : Bool
        request.version == "HTTP/1.1" && request.headers[KEEPALIVE_HEADER]?.try(&.strip) == "1"
      end

      # Runs `work`, with the filler going while it does when the request
      # asked for it. Whatever `work` returns, or raises, the filler has
      # stopped by then, and the response head is begun if it was asked
      # for, so the caller answers as usual and `refuse` still works.
      private def keeping_alive(context : HTTP::Server::Context, &)
        keep = keepalive_requested?(context.request) ? KeepAlive.begin(context.response, @keepalive_interval) : nil
        begin
          @work_probe.try(&.call)
          yield
        ensure
          keep.try(&.stop)
        end
      end
    end
  end
end
