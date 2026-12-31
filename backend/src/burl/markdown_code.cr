require "cmark"
require "./cmark_doc"
require "./source_offsets"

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
        walk(root, index, source.split('\n'), found)
      ensure
        Cmark::LibCmark.cmark_node_free(root)
      end
      found
    end

    # Is character `at` inside any of `ranges`?
    def self.inside?(ranges : Array({Int32, Int32}), at : Int32) : Bool
      ranges.any? { |(a, b)| at >= a && at < b }
    end

    # *lead* is where the paragraph around *p* is, when cmark gave it no
    # position (`BurlMd::Doc.lead`).
    private def self.walk(p : Cmark::LibCmark::CmarkNode*, index : Index, lines : Array(String),
                          found : Array({Int32, Int32}), lead : BurlMd::Doc::Lead? = nil) : Nil
      type = CmarkDoc.core_type(p)
      if type.code_block? || type.code?
        range = index.range(*BurlMd::Doc.position(p, lead))
        found << range if range
        return
      end
      lead = BurlMd::Doc.lead(p) { |i| lines[i]? } if type.paragraph?
      child = Cmark::LibCmark.cmark_node_first_child(p)
      until child.null?
        walk(child, index, lines, found, lead)
        child = Cmark::LibCmark.cmark_node_next(child)
      end
    end

    # cmark's 1-based line and byte-column positions, as character
    # offsets. The same arithmetic as `Burl::UI::Markdown`'s own
    # `SourceIndex` (ui/src/burl_ui/markdown.cr), which `backend/` cannot
    # require: an end column can name the last byte of a multi-byte
    # character, so it steps back to the character's first byte.
    #
    # Both look bytes up in `SourceOffsets`' table rather than call
    # `String#byte_index_to_char_index`, which walks from the start of a
    # non-ASCII string on every call: twice per code node, 54 ms of a save's
    # ZIP tail on a 101 KB non-ASCII note (plan 1509, 2026-11-18).
    private struct Index
      include SourceOffsets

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
