require "./protocol"
require "./tools"
require "./idle_compactor"
require "./line_reader"
require "./swap"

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
    #
    # `@swap`, when set, is asked before every request whether a newer
    # build should answer it, and after a call refused as newer whether
    # one can take the notebook over (MCPSELFUPGRADE). Both happen under
    # `@lock`, so a swap never lands inside a request or a compaction.
    #
    # ## Two ways to end, one way out
    #
    # EOF on stdin is the protocol's graceful shutdown: the client closes
    # the pipe and expects the process to leave promptly, escalating to
    # SIGTERM and then SIGKILL if it does not. `#stop` (which `src/mcp.cr`
    # wires to SIGTERM, plan 411 MCPTERM-SPANS) ends `#run` the same way,
    # so `mcp.cr`'s `ensure` flushes the exporter and closes the database
    # on either. The trap only signals: nothing is flushed or closed from
    # inside it. A request already under way finishes first, since `#run`
    # looks for a stop only between requests, and so does a compaction
    # already holding the lock, which `#run` waits out before returning.
    # No new compaction starts after a stop. That is the hazard `mcp.cr`'s
    # EOF comment names: a kill inside `#compact!`'s tail rewrite leaves the
    # file without its lean tail, and a compaction begun on the way out is
    # the one most likely to meet the SIGKILL.
    class Server
      # `pending` is input an older build read and handed over: it is
      # handled before stdin is read again. `list_changed` sends
      # `notifications/tools/list_changed` first, for a client whose tool
      # list came from that older build.
      def initialize(@protocol : Protocol, @input : IO = STDIN, @output : IO = STDOUT,
                     @lock : Mutex = Mutex.new, @compactor : IdleCompactor? = nil,
                     @swap : Swap? = nil, pending : Bytes = Bytes.empty,
                     @list_changed : Bool = false)
        @reader = LineReader.new(@input, pending)
        @stop = Channel(Nil).new(1)
      end

      # Asks `#run` to return at the next request boundary, as at EOF. Safe
      # to call from a signal trap, and more than once.
      def stop : Nil
        select
        when @stop.send(nil)
        else
        end
      end

      def run : Nil
        @protocol.list_changed_lines.each { |line| send(line) } if @list_changed
        wanted = Channel(Bool).new
        lines = Channel(String?).new
        read_when_asked(wanted, lines)
        while line = next_line(wanted, lines)
          @compactor.try(&.touch)
          swap_after = false
          response = @lock.synchronize do
            if (swap = @swap) && (found = swap.before_request)
              # Returns only when the exec failed; this build answers then.
              swap.swap!(found[0], found[1], unhandled(line))
            end
            answer = @protocol.handle_line(line)
            if swap = @swap
              case @protocol.take_newer_outcome
              when Tools::NewerOutcome::Clean
                # Refused before anything committed, so the newer build may
                # run the same request: it answers, and this answer is
                # dropped. Without one, this answer already says so.
                if candidate = swap.file_candidate
                  swap.swap!(candidate, Swap::NEWER_FILE, unhandled(line))
                end
              when Tools::NewerOutcome::Committed, Tools::NewerOutcome::Kept
                # Never run again: part of it landed, or the write log holds
                # it for the newer build's startup replay. Answered here,
                # and the swap follows.
                swap_after = true
              end
            end
            answer
          end
          send(response) if response
          # After the answer, and outside the lock: nothing waits on it.
          @protocol.answered
          if swap_after && (swap = @swap)
            @lock.synchronize do
              if candidate = swap.file_candidate
                swap.swap!(candidate, Swap::NEWER_FILE, @reader.rest)
              end
            end
          end
        end
        wanted.close
        # No compaction starts from here on, and one already running is
        # waited out: it holds the lock for its whole length (rule:stopcompact).
        @compactor.try(&.stop)
        @lock.synchronize { }
      end

      # Reads a line each time one is asked for, and never ahead of that: a
      # swap hands `@reader.rest` to the next build, so a line this fiber
      # held and `#run` had not taken would be lost.
      private def read_when_asked(wanted : Channel(Bool), lines : Channel(String?)) : Nil
        spawn(name: "burl-mcp stdin") do
          while wanted.receive?
            line = begin
              @reader.gets
            rescue IO::Error
              nil
            end
            lines.send(line)
          end
        end
      end

      # The next request line, or nil at the end of input or on a stop.
      private def next_line(wanted : Channel(Bool), lines : Channel(String?)) : String?
        wanted.send(true)
        select
        when line = lines.receive
          line
        when @stop.receive
          nil
        end
      end

      # `puts` plus an explicit flush, per message. The client blocks on a
      # complete line, so a buffered response is a hung session rather
      # than a slow one — and Crystal buffers a pipe by default, unlike a
      # terminal.
      private def send(message : String) : Nil
        @output.puts message
        @output.flush
      end

      # `line`, not yet handled, followed by everything read after it.
      private def unhandled(line : String) : Bytes
        rest = @reader.rest
        head = "#{line}\n".to_slice
        joined = Bytes.new(head.size + rest.size)
        head.copy_to(joined)
        rest.copy_to(joined + head.size)
        joined
      end
    end
  end
end
