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
      end

      def run : Nil
        @protocol.list_changed_lines.each { |line| send(line) } if @list_changed
        while line = @reader.gets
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
        # Falling out of the loop is EOF on stdin, which is the protocol's
        # only graceful-shutdown signal: the client closes the pipe and
        # expects the process to leave promptly, escalating to SIGTERM and
        # then SIGKILL if it does not.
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
