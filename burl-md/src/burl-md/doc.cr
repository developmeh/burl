require "cmark"
require "./table_source"

module BurlMd
  # Parsing a body to cmark-gfm's raw tree, with every GFM extension
  # attached, as burl's renderer and backend scans parse it. A question
  # read with fewer extensions would disagree with the reading view about
  # what the note contains, which is the one thing a parser must not do.
  #
  # Raw `LibCmark` pointers throughout, never `Cmark::Node`: the wrapper
  # registers a finalizer per node over a pointer into a tree the caller
  # frees, so constructing them over a document is a crash waiting for a
  # collection. `backend/src/burl/cmark_doc.cr` makes the same choice for
  # the same reason. This is a second copy of its parse, across a shard
  # boundary the backend cannot be required across.
  module Doc
    alias Lib = Cmark::LibCmark
    alias NodeP = Lib::CmarkNode*

    EXTENSIONS = Cmark::Extension::All

    # `body`'s tree, handed to the block and freed after it.
    def self.with_tree(body : String, & : NodeP ->) : Nil
      root = parse(body)
      begin
        yield root
      ensure
        Lib.cmark_node_free(root)
      end
    end

    # *source* with a space for each carriage return that ends no CRLF: cmark
    # would end a line there, and burl ends one at a newline. The same
    # length, so columns stay. Read as bytes, as a body need not be UTF-8.
    def self.spaced_returns(source : String) : String
      bytes = source.to_slice
      return source unless bytes.index('\r'.ord.to_u8)
      copy = bytes.dup
      copy.size.times do |i|
        copy[i] = ' '.ord.to_u8 if copy[i] == '\r'.ord && bytes[i + 1]? != '\n'.ord
      end
      String.new(copy)
    end

    private def self.parse(source : String) : NodeP
      parser = Lib.cmark_parser_new_with_mem(Cmark::Option::None.value, Lib.cmark_get_default_mem_allocator)
      raise Cmark::Error.new("cmark_parser_new_with_mem returned NULL") if parser.null?
      begin
        EXTENSIONS.each do |extension|
          name = extension.to_s.downcase
          extension_p = Lib.cmark_find_syntax_extension(name)
          raise Cmark::Error.new("Invalid syntax extension `#{name}`.") if extension_p.null?
          if Lib.cmark_parser_attach_syntax_extension(parser, extension_p).zero?
            raise Cmark::Error.new("Could not attach syntax extension `#{name}`.")
          end
        end
        Lib.cmark_parser_feed(parser, source, LibC::SizeT.new(source.bytesize))
        root = Lib.cmark_parser_finish(parser)
        raise Cmark::Error.new("cmark_parser_finish returned NULL") if root.null?
        root
      ensure
        # Freeing the parser does not free the document it produced.
        Lib.cmark_parser_free(parser)
      end
    end

    # Core node types only; GFM's extension types are registered at
    # runtime and read as `None`, which no caller here asks about.
    def self.type(p : NodeP) : Cmark::NodeType
      Cmark::NodeType.from_value?(Lib.cmark_node_get_type(p).value) || Cmark::NodeType::None
    end

    # The 0-based body line a node starts on. cmark's lines are 1-based.
    def self.line(p : NodeP) : Int32
      Lib.cmark_node_get_start_line(p).to_i - 1
    end

    def self.children(p : NodeP, & : NodeP ->) : Nil
      c = Lib.cmark_node_first_child(p)
      until c.null?
        yield c
        c = Lib.cmark_node_next(c)
      end
    end

    # The text under `p`, markup stripped: literals in document order, a soft
    # or hard break as a space.
    def self.append_text(io : IO, p : NodeP) : Nil
      t = type(p)
      if t.softbreak? || t.linebreak?
        io << ' '
      elsif lit = literal(p)
        io << lit
      end
      children(p) { |c| append_text(io, c) }
    end

    def self.literal(p : NodeP) : String?
      lit = Lib.cmark_node_get_literal(p)
      lit.null? ? nil : String.new(lit)
    end

    # A tasklist item is an ordinary `Item` carrying the tasklist
    # extension: GFM adds no node type for it.
    def self.tasklist_item?(p : NodeP) : Bool
      return false unless type(p).item?
      extension_p = Lib.cmark_node_get_syntax_extension(p)
      !extension_p.null? && String.new(extension_p.value.name) == "tasklist"
    end

    # Whether the box on the item's own line *raw* is ticked, false with no
    # box there. Not cmark's reading, which takes a `[x]` anywhere in the
    # line, or on a later one, for a tick.
    def self.checked?(raw : String) : Bool
      line = raw.scrub
      cell = Reader::CHECKBOX.match(line) || return false
      line[cell[1].size] != ' '
    end

    # A line's block quote markers and indent, and a list marker after them.
    CONTAINER   = /\A(?:[ \t]*>)*[ \t]*/
    LIST_MARKER = /\A(?:[-+*]|\d{1,9}[.)])[ \t]+/

    # A GFM table's delimiter row, its container's markers taken off.
    DELIMITER_ROW = /\A\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?\s*\z/

    # The line a table's header is on, counted from 0 as cmark counts
    # lines; the block answers a line's text, or nil past the last.
    # *start* is the line cmark gives the table, *columns* its width.
    #
    # cmark-gfm gives a header that interrupts a paragraph the paragraph's
    # first line (upstream issue 400), and an edit of the header then
    # rewrites that line. So the header is found: it is the line above the
    # first delimiter row from *start* on that both lines' cell counts fit,
    # which is where the parser itself made the table.
    def self.table_header_line(start : Int32, columns : Int32, & : Int32 -> String?) : Int32
      above = yield start
      at = start + 1
      while line = yield at
        below = line.scrub.sub(CONTAINER, "")
        if above && DELIMITER_ROW.matches?(below) && cells_on(below) == columns
          head = above.scrub.sub(CONTAINER, "")
          head = head.sub(LIST_MARKER, "") if at - 1 == start
          return at - 1 if cells_on(head) == columns
        end
        above = line
        at += 1
      end
      start
    end

    # The cells GFM counts on a row: one for text with no pipe in it.
    private def self.cells_on(row : String) : Int32
      count = TableSource.cell_count(row)
      count.zero? && !row.blank? ? 1 : count
    end

    # cmark's line numbers as indexes into `body.split('\n')`. They
    # differ when the body holds a lone carriage return: the CommonMark
    # spec ends a line at LF, CR or CRLF, so cmark counts one more line
    # for each lone CR, and a burl line (a block) does not. Element *n*
    # is the burl line cmark's 0-based line *n* is in.
    def self.line_map(body : String) : Array(Int32)
      map = [0]
      burl = 0
      bytes = body.to_slice
      i = 0
      while i < bytes.size
        case bytes[i]
        when '\n'.ord
          burl += 1
          map << burl
        when '\r'.ord
          if bytes[i + 1]? == '\n'.ord
            i += 1
            burl += 1
          end
          map << burl
        end
        i += 1
      end
      map
    end

    # Whether cmark's line *n* is the whole of its burl line, which a
    # lone carriage return before or after it on that line would break.
    def self.own_line?(line_of : Array(Int32), n : Int32) : Bool
      burl = line_of[n]? || return false
      return false if n > 0 && line_of[n - 1] == burl
      line_of[n + 1]? != burl
    end
  end
end
