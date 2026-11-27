require "./protocol"
require "./tools"
require "./idle_compactor"

module Burl
  module MCP
    # The one place that touches real pipes: read a line, hand it to
    # `Protocol`, write back whatever comes out.
    #
    # `@input`/`@output` are injectable so a spec can run a whole session
    # through an `IO::Memory` pair. That is not test scaffolding for its
    # own sake — the stdio contract has three rules that are only
    # observable at this layer (one message per line, nothing but messages
    # on stdout, exit on EOF), and a spec that could not see the bytes
    # could not check any of them.
    #
    # `@lock` is held around each request, and the idle compactor takes
    # the same one, so a request never runs inside a compaction (plan 247,
    # COMPACTMCP). A line read during one waits for it.
    class Server
      def initialize(@protocol : Protocol, @input : IO = STDIN, @output : IO = STDOUT,
                     @lock : Mutex = Mutex.new, @compactor : IdleCompactor? = nil)
      end

      def run : Nil
        @input.each_line do |line|
          @compactor.try(&.touch)
          response = @lock.synchronize { @protocol.handle_line(line) }
          next unless response

          # `puts` plus an explicit flush, per message. The client blocks
          # on a complete line, so a buffered response is a hung session
          # rather than a slow one — and Crystal buffers a pipe by
          # default, unlike a terminal.
          @output.puts response
          @output.flush
        end
        # Falling out of the loop is EOF on stdin, which is the protocol's
        # only graceful-shutdown signal: the client closes the pipe and
        # expects the process to leave promptly, escalating to SIGTERM and
        # then SIGKILL if it does not.
      end
    end
  end
end
