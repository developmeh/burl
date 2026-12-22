# Text burl did not write -- a file's name, a note's title, what another
# device sent -- made ready for the command line to print. A terminal acts
# on a control character instead of showing it, so each is printed as its
# escape, `\e` or `\r`.
module Burl::TerminalText
  # `text` for the middle of one line of output, where a line break or a
  # tab of its own would be confusing too.
  def self.line(text : String) : String
    text.gsub { |char| char.control? ? char.to_s.inspect_unquoted : char }
  end

  # An output that prints each control character but a line break and a tab
  # as its escape, a byte that is not UTF-8 as `\xFF`, and everything else
  # unchanged. `CLI.run` puts it around both of its outputs, so no command
  # has to remember it.
  class Output < IO
    # `io` itself when it is one already.
    def self.over(io : IO) : IO
      io.is_a?(Output) ? io : new(io)
    end

    # The start of a character whose other bytes have not been written yet:
    # one character may arrive in two writes.
    @partial = [] of UInt8

    def initialize(@io : IO)
    end

    def read(slice : Bytes) : Int32
      raise IO::Error.new("an output, not an input")
    end

    def write(slice : Bytes) : Nil
      return @io.write(slice) if @partial.empty? && slice.all? { |byte| plain?(byte) }
      shown = IO::Memory.new(slice.size + 16)
      slice.each { |byte| take(byte, shown) }
      @io.write(shown.to_slice)
    end

    def flush : Nil
      @io.flush
    end

    def close : Nil
      give_up(@io)
      @io.close
    end

    def closed? : Bool
      @io.closed?
    end

    # What the output underneath is: `Serve::CodeLines` asks.
    def tty? : Bool
      @io.tty?
    end

    private def take(byte : UInt8, shown : IO) : Nil
      unless @partial.empty?
        return add(byte, shown) if continues?(byte)
        give_up(shown)
      end
      if plain?(byte)
        shown.write_byte(byte)
      elsif byte < 0x80
        shown << byte.unsafe_chr.to_s.inspect_unquoted
      elsif length(byte) > 1
        @partial << byte
      else
        invalid(byte, shown)
      end
    end

    # One more byte of the character in `@partial`, printed once whole. Of
    # the characters longer than a byte, only U+0080 to U+009F are control
    # characters.
    private def add(byte : UInt8, shown : IO) : Nil
      @partial << byte
      return if @partial.size < length(@partial[0])
      if @partial[0] == 0xC2 && byte < 0xA0
        shown << byte.unsafe_chr.to_s.inspect_unquoted
      else
        @partial.each { |part| shown.write_byte(part) }
      end
      @partial.clear
    end

    # Whether `byte` can follow `@partial`. The second byte of some
    # characters has a narrower range than the rest (RFC 3629, section 4).
    private def continues?(byte : UInt8) : Bool
      return 0x80 <= byte <= 0xBF if @partial.size > 1
      case @partial[0]
      when 0xE0 then 0xA0 <= byte <= 0xBF
      when 0xED then 0x80 <= byte <= 0x9F
      when 0xF0 then 0x90 <= byte <= 0xBF
      when 0xF4 then 0x80 <= byte <= 0x8F
      else           0x80 <= byte <= 0xBF
      end
    end

    # How many bytes a character starting with `byte` has; 0 when none can.
    private def length(byte : UInt8) : Int32
      case byte
      when 0xC2..0xDF then 2
      when 0xE0..0xEF then 3
      when 0xF0..0xF4 then 4
      else                 0
      end
    end

    private def give_up(shown : IO) : Nil
      @partial.each { |part| invalid(part, shown) }
      @partial.clear
    end

    private def invalid(byte : UInt8, shown : IO) : Nil
      shown << "\\x" << byte.to_s(16, upcase: true, precision: 2)
    end

    private def plain?(byte : UInt8) : Bool
      0x20 <= byte < 0x7F || byte == 0x0A || byte == 0x09
    end
  end

  # Standard error for everything the backend prints there by itself: the
  # logs of `serve` and the router, burl-mcp's lines, a notice from an
  # open. Nothing else in `src` names `STDERR` (terminal_text_spec.cr).
  ERROR = Output.new(STDERR)

  # What Crystal prints for an exception nobody rescued, on `io` rather
  # than on bare standard error: its message can quote a name.
  def self.crash(error : Exception, io : IO = ERROR) : Nil
    io = Output.over(io)
    io << "Unhandled exception: "
    error.inspect_with_backtrace(io)
    io.flush
  end
end
