module Burl
  module MCP
    # Reads the client's requests a line at a time and holds every byte it
    # read past the current line, so a swap can hand those bytes to the
    # build it execs (MCPSELFUPGRADE, plan 284).
    #
    # `IO#each_line` over a buffered `STDIN` would keep a request the client
    # sent right behind another inside Crystal's buffer, and an exec
    # discards that buffer: the request would never be answered. So the
    # input is read unbuffered, into a buffer this class owns, and `#rest`
    # is everything not yet returned (`line_reader_spec.cr`).
    class LineReader
      CHUNK = 65_536

      def initialize(@io : IO, pending : Bytes = Bytes.empty)
        if (io = @io).is_a?(IO::Buffered)
          io.read_buffering = false
        end
        @buffer = Bytes.new(0)
        append(pending)
        @eof = false
      end

      # The next line, without its newline; nil at the end of input. A last
      # line with no newline is still a line.
      def gets : String?
        loop do
          if i = @buffer.index('\n'.ord.to_u8)
            line = String.new(@buffer[0, i])
            @buffer = @buffer[i + 1, @buffer.size - i - 1]
            return line.chomp('\r')
          end
          if @eof
            return nil if @buffer.empty?
            line = String.new(@buffer)
            @buffer = Bytes.new(0)
            return line
          end
          chunk = Bytes.new(CHUNK)
          n = @io.read(chunk)
          if n == 0
            @eof = true
          else
            append(chunk[0, n])
          end
        end
      end

      # The bytes read from the input and not yet returned by `#gets`.
      def rest : Bytes
        @buffer.dup
      end

      private def append(bytes : Bytes) : Nil
        return if bytes.empty?
        joined = Bytes.new(@buffer.size + bytes.size)
        @buffer.copy_to(joined)
        bytes.copy_to(joined + @buffer.size)
        @buffer = joined
      end
    end
  end
end
