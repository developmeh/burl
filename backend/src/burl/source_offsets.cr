module Burl
  # The byte-to-character table behind a cmark position, shared by the
  # backend's code ranges and the window's `SourceIndex`. An includer adds
  # `range`, which differs between the two.
  module SourceOffsets
    @source : String
    @ascii : Bool
    @line_bytes : Array(Int32)
    @char_at_byte : Array(Int32)

    def initialize(@source : String)
      @ascii = @source.ascii_only?
      @line_bytes = [0]
      @source.each_byte.with_index { |b, i| @line_bytes << i + 1 if b == '\n'.ord }
      @char_at_byte = @ascii ? [] of Int32 : char_at_byte(@source)
    end

    # For each byte index, the index of the character starting there, or
    # -1 inside a character; `bytesize` maps to `size`. Exactly
    # `byte_index_to_char_index`'s answers, `nil` as -1: `Char::Reader`
    # steps the same positions that method walks, invalid bytes included.
    private def char_at_byte(source : String) : Array(Int32)
      table = Array(Int32).new(source.bytesize + 1, -1)
      reader = Char::Reader.new(source)
      index = 0
      while reader.has_next?
        table[reader.pos] = index
        index += 1
        reader.next_char
      end
      table[source.bytesize] = index
      table
    end
  end
end
