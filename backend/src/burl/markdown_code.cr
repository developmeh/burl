require "cmark"
require "./cmark_doc"

module Burl
  # Where the code is in a markdown body: every fenced or indented code
  # block (fences included) and every inline code span (backticks
  # excluded, as cmark reports it), as half-open *character* ranges into
  # the source.
  #
  # **Why the HTML export needs this** (#583; Paul, 2026-09-26: "a
  # [[link]] inside code IS a link", written in the HTML "as a link to
  # the bound page"). `HtmlExport` resolves wikilinks by rewriting them
  # into markdown links *before* cmark sees the body, and inside code
  # that rewrite is not a link: cmark prints `[label](<href>)` verbatim
  # in the `<code>`. So a link that starts inside one of these ranges has
  # to be written after cmark instead, and this is how the export knows
  # which links those are. Only the parser can say where code is -- a
  # fence inside a list item, a span with three backticks -- which is why
  # this asks cmark rather than scanning for backticks.
  #
  # Raw nodes only, and the document freed here, for `CmarkDoc`'s reason.
  module MarkdownCode
    def self.ranges(source : String) : Array({Int32, Int32})
      found = [] of {Int32, Int32}
      return found unless source.includes?('`') || source.includes?('~') || source.includes?("    ") || source.includes?('\t')
      root = CmarkDoc.parse(source)
      begin
        index = Index.new(source)
        walk(root, index, found)
      ensure
        Cmark::LibCmark.cmark_node_free(root)
      end
      found
    end

    # Is character `at` inside any of `ranges`?
    def self.inside?(ranges : Array({Int32, Int32}), at : Int32) : Bool
      ranges.any? { |(a, b)| at >= a && at < b }
    end

    private def self.walk(p : Cmark::LibCmark::CmarkNode*, index : Index,
                          found : Array({Int32, Int32})) : Nil
      type = CmarkDoc.core_type(p)
      if type.code_block? || type.code?
        range = index.range(
          Cmark::LibCmark.cmark_node_get_start_line(p).to_i,
          Cmark::LibCmark.cmark_node_get_start_column(p).to_i,
          Cmark::LibCmark.cmark_node_get_end_line(p).to_i,
          Cmark::LibCmark.cmark_node_get_end_column(p).to_i)
        found << range if range
        return
      end
      child = Cmark::LibCmark.cmark_node_first_child(p)
      until child.null?
        walk(child, index, found)
        child = Cmark::LibCmark.cmark_node_next(child)
      end
    end

    # cmark's 1-based line and byte-column positions, as character
    # offsets. The same arithmetic as `Burl::UI::Markdown`'s own
    # `SourceIndex` (ui/src/burl_ui/markdown.cr), which `backend/` cannot
    # require: an end column can name the last byte of a multi-byte
    # character, so it steps back to the character's first byte.
    #
    # Now the same construction as `SourceIndex` too: a byte-to-character
    # table made once, in place of `String#byte_index_to_char_index`, which
    # walks from the start of a non-ASCII string on every call. This ran it
    # twice per code node, and on a 101 KB non-ASCII note that was 54 ms of
    # every save's ZIP tail (plan 1509, 2026-11-18).
    private struct Index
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

      def range(start_line : Int32, start_col : Int32, end_line : Int32, end_col : Int32) : {Int32, Int32}?
        a = offset(start_line, start_col)
        b = offset(end_line, end_col)
        return nil unless a && b && b >= a
        {a, b + 1}
      end

      # Column 0 is cmark's end for an indented block: "before the first
      # byte of this line", which is the newline ending the one above.
      private def offset(line : Int32, col : Int32) : Int32?
        return nil if line < 1 || col < 0
        base = @line_bytes[line - 1]?
        return nil unless base
        return nil if col == 0 && base == 0
        byte = col == 0 ? base - 1 : base + col - 1
        return nil if byte > @source.bytesize
        bytes = @source.to_slice
        while byte > 0 && byte < bytes.size && bytes[byte] & 0xC0 == 0x80
          byte -= 1
        end
        # The table is only `byte_index_to_char_index` inside 0..bytesize:
        # outside it that method answered nil, while `@char_at_byte[-1]` is
        # the LAST entry and the ASCII shortcut would hand back -1. The
        # returns above keep `byte` in range today; this keeps the answer
        # right if one of them is ever loosened (burl-support's break pass).
        return nil unless 0 <= byte <= @source.bytesize
        return byte if @ascii
        char = @char_at_byte[byte]
        char < 0 ? nil : char
      end
    end
  end
end
