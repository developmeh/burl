require "cmark"

module Burl
  module UI
    # A thin, deliberately raylib-free wrapper over `cr-cmark-gfm` — Crystal
    # bindings to GitHub's own `cmark-gfm` C library, the same parser GitHub
    # renders markdown with.
    #
    # Why a real C library and not a hand-rolled parser: CommonMark alone is
    # a ~60-page specification with genuinely hostile corner cases (nested
    # emphasis delimiter runs, lazy continuation lines, link reference
    # definitions), and GFM adds tables, task lists, strikethrough and
    # autolinks on top. `todotxt/src/todotxt.cr` *is* hand rolled,
    # and the contrast is the point: todo.txt is one flat regex-shaped
    # line grammar, markdown is not.
    #
    # This module's only dependency is `cmark` — no raylib, no raylib-cr, no
    # GPU, no display — so `ui/spec/markdown_spec.cr` runs under a bare
    # `crystal spec`. That is a deliberate constraint, not an accident: the
    # renderer that consumes this is the part that needs pixels, and keeping
    # the parse/inspect half separable means the AST logic stays testable
    # without any of that. Keep it that way — anything here that starts
    # wanting a font metric or a colour belongs in the renderer.
    #
    # ## No cmark memory outlives `.parse` — ticket #37
    #
    # `.parse` hands back a `Burl::UI::Markdown::Node`: an ordinary Crystal
    # object tree holding Crystal `String`s, with **no pointer into cmark's
    # heap anywhere in it**. The C AST is built, copied, and freed inside
    # one method, under an `ensure`.
    #
    # That shape is a bug fix, not a preference. It used to hand back
    # `Cmark::Node`, the shard's thin wrapper over a `cmark_node*`, and the
    # shard decides whether a wrapper owns its node by *dereferencing it*:
    #
    #     def finalize
    #       if LibCmark.cmark_node_parent(@node_p).null?   # <- the deref
    #         ... cmark_node_free(@node_p) ...
    #
    # A document wrapper owns the whole tree and frees all of it. Every
    # *child* wrapper — everything `Cmark::Node#children` and
    # `Cmark::EventIterator` hand back — is a separate Crystal object with
    # its own finalizer over a pointer it does not own. Boehm's finalizers
    # are **unordered**, so when a walk's wrappers all become garbage
    # together the document's finalizer can run first, `cmark_node_free` the
    # tree, and leave every child finalizer still queued over freed memory.
    # The next one to run reads it. That is ticket #37: an intermittent
    # `Invalid memory access (signal 11)` inside `GC_invoke_finalizers`,
    # with a large note open.
    #
    # Two things that look like they would fix it and do not:
    #
    # - **Keeping the document alive across the walk.** The old
    #   `App#markdown_lines` did exactly that (a `raise if
    #   document.type.none?` after the last use) and it was necessary for a
    #   *different* bug — the tree really was being freed mid-walk. It does
    #   nothing here, because this fires *after* the walk, whenever the
    #   collector gets round to the wrappers the walk produced.
    # - **Not letting a `Cmark::Node` escape the walk.** Also already true,
    #   here and in `backend/src/burl/html_export.cr`. It bounds *where* the
    #   wrappers can be used, not *when* they are collected; at the end of
    #   the walk the document and its children become unreachable in the
    #   same instant, which is precisely the unordered case.
    #
    # What does fix it is never constructing the wrapper: the parse below
    # goes at `Cmark::LibCmark` — the shard's own public bindings — so not
    # one `Cmark::Node` is created, not one finalizer is registered, and the
    # tree's lifetime is a lexical `begin`/`ensure` instead of a collector's
    # decision. It also frees a 60 KB note's C-side AST at the end of the
    # parse rather than at the next collection.
    #
    # The cost is that `.parse` no longer routes through
    # `Cmark.parse_document`, so the twenty lines below duplicate its parser
    # setup. That is deliberate and is the *whole* extent of the coupling —
    # nothing in the vendored shard is patched, and everything called here
    # is public API.
    module Markdown
      # Every GFM extension. burl renders whole note bodies, not user-
      # supplied HTML from the internet, so there is no reason to enable
      # only some of them — a table typed into a note should parse as a
      # table.
      EXTENSIONS = Cmark::Extension::All

      # What a GFM table's delimiter row (`:---`, `:---:`, `---:`) says a
      # column should do with a cell narrower than the column.
      #
      # burl's own enum rather than the raw `uint8_t` cmark stores,
      # which is the ASCII byte `'l'`/`'c'`/`'r'` or 0 — an in-band
      # sentinel of exactly the kind `.heading_level` already refuses to
      # hand a caller (see below). `None` is a real answer, not a
      # failure: GFM's default for an undecorated `---` is left, but the
      # renderer is entitled to know the author did not say so.
      enum Alignment
        None
        Left
        Center
        Right
      end

      # One node of a parsed document, owned by burl.
      #
      # The enums are `Cmark`'s (`Cmark::NodeType`, `Cmark::ListType`)
      # because they are plain integers with good predicate names — nothing
      # in them points at anything. Everything else is a Crystal `String`
      # copied out of cmark before the tree was freed.
      #
      # Fields that do not apply to a node's type hold their zero value, the
      # same convention cmark's own accessors use: a paragraph's
      # `heading_level` is 0, a text node's `children` is empty. `Markdown`'s
      # module-level predicates are what a caller should reach for instead of
      # reading those directly — `heading_level` next door returns nil rather
      # than 0 for a non-heading, for exactly that reason.
      class Node
        getter type : Cmark::NodeType
        getter literal : String
        getter heading_level : Int32
        getter list_type : Cmark::ListType
        getter list_start : Int32
        getter fence_info : String
        getter? tasklist_item : Bool
        getter? tasklist_item_checked : Bool
        getter children : Array(Node)
        # `Table` only: how many columns the delimiter row declared, and
        # what each one's alignment marker was. Both come off the table
        # node, not off its cells, because that is where cmark keeps
        # them — a `TableCell` has no alignment of its own, only a
        # position, so a renderer aligning a cell has to count its index
        # within its row and index into here.
        getter table_columns : Int32
        getter table_alignments : Array(Alignment)
        # `TableRow` only. Needed because `.node_type` below folds
        # cmark's `table_header` into `TableRow` (the enum has no
        # separate member), so the type alone can no longer tell a
        # header row from a body row — this flag is what survives that.
        getter? table_header_row : Bool
        # `TableRow` only: the 1-based source line this row was parsed
        # from. 0 for every other node, the same zero-value convention
        # the fields around it follow.
        #
        # **The one source position anything in this tree carries, and
        # it is narrow on purpose** (#213). `url`'s comment just below
        # states the rule this breaks -- "burl's `Node` carries no
        # source positions, so there is nothing to re-scan the body
        # with" -- and editing a rendered table cell is exactly the
        # feature that rule made impossible. A cell has to be written
        # back into the `|`-delimited line it came from; cmark is
        # one-way; and the delimiter row that would let a caller count
        # rows into the source by hand is consumed by the parser and
        # never appears here at all. So a row's line number is read
        # while the C node is still alive, on the same terms as
        # `table_columns` above it.
        #
        # Scoped to `TableRow` rather than filled in for every node, for
        # the reason `#snapshot` states about itself: it calls only the
        # accessors a node's type can answer, once per node on a tree
        # with tens of thousands of them. A row is the only thing #213
        # has to map back, and a general `start_line` would be a field
        # every future caller could reach for without any of them having
        # argued for the coupling. `BurlMd::TableSource` does the
        # other half of the mapping -- line to characters -- with no
        # parser at all.
        getter table_row_line : Int32
        # `Link` and `Image` only: the destination, exactly as cmark
        # resolved it (ticket #156). Empty for everything else, the same
        # zero-value convention every other field here follows.
        #
        # Copied out during the snapshot rather than reachable later,
        # for the reason the whole module comment above is about: the C
        # tree is freed inside `.parse`, and `cmark_node_get_url` returns
        # a pointer into it. This is the *only* thing that knows where a
        # rendered link goes -- burl's `Node` carries no source
        # positions, so there is nothing to re-scan the body with (see
        # `ExternalLinks` for what the source view does instead).
        #
        # It is deliberately **not** filtered here. `javascript:alert(1)`
        # and `file:///etc/passwd` are legal cmark destinations and this
        # hands them on untouched: a parser's job is to say what the
        # document contains, and the decision about what may be handed to
        # the operating system belongs at the boundary that does the
        # handing (`Platform.openable_url?`). Filtering in both places
        # would be two allowlists to keep in agreement, and filtering
        # *only* here would leave a renderer unable to tell a refused
        # link from an ordinary span of text.
        getter url : String
        # A **tasklist** `Item` only: the 1-based source line its
        # checkbox sits on. 0 for every other node, including an
        # ordinary list item, on `table_row_line`'s zero-value
        # convention.
        #
        # The second source position in this tree and the last one
        # argued for (#309). `table_row_line` above states the rule
        # both of them are exceptions to -- no general `start_line`,
        # because that is a field every future caller could reach for
        # without any of them having argued for the coupling -- and the
        # argument here is the same shape as #213's was.
        #
        # A checkbox line's todo.txt half is a fact about the *line*,
        # not about the item: whether burl has ever written it is read
        # off its creation date, by `Burl::MarkdownFlush.adopted?` and
        # by `Burl::Tasks::Task#adopted?`, from the raw text of the
        # body. cmark's item text is not that string -- markup is gone,
        # a wrapped item is one run, and softbreaks are spaces -- so a
        # renderer holding only the item cannot ask the question the
        # rest of burl answers, and asking a *different* question of
        # the drawn text instead is how one fact acquires two readings
        # that can disagree. This is the line number that lets it ask
        # the same one.
        #
        # Read on the tasklist branch of `#snapshot` and nowhere else,
        # so an ordinary bullet costs nothing.
        getter tasklist_item_line : Int32
        # `Text`, `Code` and `CodeBlock`, and the inline containers
        # `.markup?` names: the characters of the source this
        # node was parsed from, as a half-open range of *character*
        # offsets into the string `.parse` was given. -1 for every
        # other node -- not 0, which is a real offset.
        #
        # The third source position in this tree, and unlike the two
        # above it is general over inline text, so it needs its own
        # argument rather than borrowing theirs (#476). The reading
        # view puts a caret under a click and copies the *source* of a
        # selection, and both need to know which characters a drawn
        # glyph came from. cmark is one-way, the literal is not the
        # source (`&amp;` is `&`, `\*` is `*`, a code span loses its
        # backticks), and nothing after `.parse` can recover it -- so,
        # as with `table_row_line`, it is read while the C node is
        # alive or not at all.
        #
        # Scoped to the three leaf types that carry drawn text, which is
        # the whole population a glyph can come from; a container's
        # range is its children's. A fenced block's range includes its
        # fences, and the renderer skips them. Measured against the vendored
        # cmark-gfm rather than assumed, and the measurement is what
        # shaped this: a text node's range is exact at its ends but
        # *not* one column per character inside -- `soft &amp; broken `
        # is one node, 18 source columns for 14 drawn characters --
        # and a code span's range excludes its backticks. So this is a
        # range and deliberately not a mapping: the renderer aligns the
        # drawn text against it (`App#attach_source`).
        getter source_start : Int32
        getter source_end : Int32

        def initialize(@type : Cmark::NodeType,
                       @literal : String,
                       @heading_level : Int32,
                       @list_type : Cmark::ListType,
                       @list_start : Int32,
                       @fence_info : String,
                       @tasklist_item : Bool,
                       @tasklist_item_checked : Bool,
                       @children : Array(Node),
                       @table_columns : Int32 = 0,
                       @table_alignments : Array(Alignment) = EMPTY_ALIGNMENTS,
                       @table_header_row : Bool = false,
                       @table_row_line : Int32 = 0,
                       @url : String = "",
                       @tasklist_item_line : Int32 = 0,
                       @source_start : Int32 = -1,
                       @source_end : Int32 = -1)
        end

        # This node with `literal` replaced, everything else carried
        # through — the one field #309's projection edits.
        #
        # A `Node` is immutable by construction (getters, no setters),
        # which is what makes a snapshot safe to hand to two walks; this
        # keeps that and is why it copies rather than assigns. There is
        # no general `copy_with` on purpose: the fields here are read
        # off a C node under a rule about what each type can answer, and
        # a copy that let a caller set `type` or `children` freely could
        # produce a node cmark could never have produced.
        def with_literal(text : String) : Node
          Node.new(@type, text, @heading_level, @list_type, @list_start,
            @fence_info, @tasklist_item, @tasklist_item_checked, @children,
            @table_columns, @table_alignments, @table_header_row,
            @table_row_line, @url, @tasklist_item_line, @source_start, @source_end)
        end

        # A text node's slice: `text`, taken from this node's literal, at
        # the source range it came from. For a bound link cmark split
        # across nodes at its markup (app_split_links.cr): the text either
        # side of the link is drawn as a text node of its own, and has to
        # carry its own range or its characters align onto the link's.
        # Narrow for `#with_literal`'s reason -- the type, the children and
        # every other field come from this node.
        def with_literal(text : String, from : Int32, to : Int32) : Node
          Node.new(@type, text, @heading_level, @list_type, @list_start,
            @fence_info, @tasklist_item, @tasklist_item_checked, @children,
            @table_columns, @table_alignments, @table_header_row,
            @table_row_line, @url, @tasklist_item_line, from, to)
        end

        # :ditto: — for `children`, which is the rest of the same edit:
        # a literal several levels down is replaced by rebuilding the
        # spine above it.
        def with_children(kids : Array(Node)) : Node
          Node.new(@type, @literal, @heading_level, @list_type, @list_start,
            @fence_info, @tasklist_item, @tasklist_item_checked, kids,
            @table_columns, @table_alignments, @table_header_row,
            @table_row_line, @url, @tasklist_item_line, @source_start, @source_end)
        end
      end

      # Shared by every leaf, because a note body is mostly leaves and a
      # fresh empty `Array` each would be thousands of allocations per
      # parse. Never mutated — `Node#children` is read-only by construction,
      # there is no API here that appends to one.
      private EMPTY_CHILDREN = [] of Node

      # The same trick for `table_alignments`, which every node that is
      # not a `Table` — i.e. essentially all of them — would otherwise
      # allocate an empty array for.
      private EMPTY_ALIGNMENTS = [] of Alignment

      # Parses `source` as GitHub Flavored Markdown, returning the root
      # document node.
      #
      # The C tree exists only for the duration of this call; see the module
      # comment for why that is load-bearing rather than tidy.
      def self.parse(source : String) : Node
        root = parse_to_c(source)
        begin
          snapshot(root, SourceIndex.new(source))
        ensure
          Cmark::LibCmark.cmark_node_free(root)
        end
      end

      # `Cmark.parse_document`'s body, inlined so the `cmark_node*` stays a
      # raw pointer instead of becoming a finalizable `Cmark::Node`.
      private def self.parse_to_c(source : String) : Cmark::LibCmark::CmarkNode*
        allocator = Cmark::LibCmark.cmark_get_default_mem_allocator
        parser = Cmark::LibCmark.cmark_parser_new_with_mem(Cmark::Option::None.value, allocator)
        raise Cmark::Error.new("cmark_parser_new_with_mem returned NULL") if parser.null?
        begin
          EXTENSIONS.each do |extension|
            name = extension.to_s.downcase
            extension_p = Cmark::LibCmark.cmark_find_syntax_extension(name)
            raise Cmark::Error.new("Invalid syntax extension `#{name}`.") if extension_p.null?
            if Cmark::LibCmark.cmark_parser_attach_syntax_extension(parser, extension_p).zero?
              raise Cmark::Error.new("Could not attach syntax extension `#{name}`.")
            end
          end
          fed = BurlMd::Doc.spaced_returns(source)
          Cmark::LibCmark.cmark_parser_feed(parser, fed, LibC::SizeT.new(fed.bytesize))
          root = Cmark::LibCmark.cmark_parser_finish(parser)
          raise Cmark::Error.new("cmark_parser_finish returned NULL") if root.null?
          root
        ensure
          # Freeing the parser does not free the document it produced;
          # `cmark_parser_finish` hands ownership of that to the caller.
          Cmark::LibCmark.cmark_parser_free(parser)
        end
      end

      # One C node and everything under it, copied into burl's own tree.
      #
      # Recursive over *nesting depth*, not node count — a note body would
      # have to nest thousands of block quotes deep to trouble the stack,
      # and the renderer that consumes this recurses over the same shape.
      #
      # Only the accessors a node's type can answer are called: cmark
      # returns a benign zero for the rest, but this is once per node on a
      # tree with tens of thousands of them, and `cmark_node_get_fence_info`
      # in particular returns NULL off a non-code-block.
      private def self.snapshot(p : Cmark::LibCmark::CmarkNode*, index : SourceIndex) : Node
        children = EMPTY_CHILDREN
        child_p = Cmark::LibCmark.cmark_node_first_child(p)
        until child_p.null?
          children = [] of Node if children.same?(EMPTY_CHILDREN)
          children << snapshot(child_p, index)
          child_p = Cmark::LibCmark.cmark_node_next(child_p)
        end

        type = node_type(p)
        literal = ""
        heading_level = 0
        list_type = Cmark::ListType::None
        list_start = 0
        fence_info = ""
        tasklist_item = false
        tasklist_item_checked = false
        tasklist_item_line = 0
        table_columns = 0
        table_alignments = EMPTY_ALIGNMENTS
        table_header_row = false
        table_row_line = 0
        url = ""
        source_start = -1
        source_end = -1

        case type
        when .heading?
          heading_level = Cmark::LibCmark.cmark_node_get_heading_level(p).to_i
        when .list?
          list_type = Cmark::ListType.new(Cmark::LibCmark.cmark_node_get_list_type(p).value)
          list_start = Cmark::LibCmark.cmark_node_get_list_start(p).to_i
        when .item?
          # A tasklist item is an ordinary `Item` carrying the tasklist
          # syntax extension — GFM adds no node type for it.
          extension_p = Cmark::LibCmark.cmark_node_get_syntax_extension(p)
          # With its box on this line, as `Burl::MarkdownTasks.scan` takes
          # it: a click names a box by its place in that list.
          tasklist_item = !extension_p.null? && String.new(extension_p.value.name) == "tasklist" &&
                          Burl::MarkdownTasks.boxed?(index.line(Cmark::LibCmark.cmark_node_get_start_line(p).to_i - 1))
          if tasklist_item
            # From the box on the item's line: cmark takes a `[x]` anywhere
            # in a line, or on a later one, for a tick.
            box_line = index.line(Cmark::LibCmark.cmark_node_get_start_line(p).to_i - 1).scrub
            tasklist_item_checked = Burl::MarkdownTasks.checked?(box_line) == true
            # #309's anchor back into the body — see
            # `Node#tasklist_item_line`. An item's start line is the
            # line its marker, and therefore its checkbox, sits on;
            # `Burl::MarkdownTasks.walk` reads the same accessor for
            # the same purpose and calls it a task's address.
            tasklist_item_line = Cmark::LibCmark.cmark_node_get_start_line(p).to_i
          end
        when .code_block?
          literal = literal_of(p)
          info_p = Cmark::LibCmark.cmark_node_get_fence_info(p)
          fence_info = info_p.null? ? "" : String.new(info_p)
        when .text?, .code?, .html_block?, .html_inline?
          literal = literal_of(p)
        when .link?, .image?
          # A destination is a URL for a link and a source for an image,
          # and cmark keeps both on the same accessor. Read only for
          # these two types, on the same "only the accessors a node's
          # type can answer" rule the branches above follow --
          # `cmark_node_get_url` returns NULL off anything else.
          #
          # Every GFM autolink lands here too, which is what makes bare
          # `https://example.com` and `<https://example.com>` followable
          # without a line of extra code: the autolink extension is on
          # (`EXTENSIONS`), and it produces an ordinary `link` node whose
          # destination is the address and whose child text is the same
          # characters. Checked with `cmark-gfm -e autolink -t xml`, not
          # assumed from the extension's name.
          url = url_of(p)
        when .table?
          # The GFM table extension keeps the column count and the
          # per-column alignment on the table node's `opaque` payload,
          # reachable only through these two accessors — there is no
          # node type, literal or attribute carrying them, and the
          # delimiter row that declared them is consumed by the parser
          # and never appears in the tree. So a renderer that wants to
          # honour `:---:` has to read them *here*, while the C node is
          # still alive; ticket #37's rule (nothing of cmark's outlives
          # `.parse`) is why they are copied into a Crystal array rather
          # than handed on as a pointer.
          table_columns = Cmark::LibCmark.cmark_gfm_extensions_get_table_columns(p).to_i
          alignments_p = Cmark::LibCmark.cmark_gfm_extensions_get_table_alignments(p)
          if table_columns > 0 && !alignments_p.null?
            table_alignments = Array(Alignment).new(table_columns) do |i|
              case alignments_p[i]
              when 'l'.ord then Alignment::Left
              when 'c'.ord then Alignment::Center
              when 'r'.ord then Alignment::Right
              else              Alignment::None
              end
            end
          end
        when .table_row?
          table_header_row =
            Cmark::LibCmark.cmark_gfm_extensions_get_table_row_is_header(p) != 0
          # #213's write-back anchor -- see `Node#table_row_line` for
          # why it is read here and nowhere else. Checked against
          # cmark-gfm rather than assumed, and the check mattered: a
          # body row's line is *not* the header's line plus its index,
          # because the delimiter row sits between them and never
          # appears in this tree, and a table need not start at the top
          # of the note either.
          table_row_line = Cmark::LibCmark.cmark_node_get_start_line(p).to_i
        end

        if type.text? || type.code? || type.code_block? || markup?(type)
          # #476's range -- see `Node#source_start`. cmark counts
          # 1-based lines and 1-based *byte* columns, end inclusive.
          source_start, source_end = index.range(
            Cmark::LibCmark.cmark_node_get_start_line(p).to_i,
            Cmark::LibCmark.cmark_node_get_start_column(p).to_i,
            Cmark::LibCmark.cmark_node_get_end_line(p).to_i,
            Cmark::LibCmark.cmark_node_get_end_column(p).to_i)
        end

        Node.new(type, literal, heading_level, list_type, list_start,
          fence_info, tasklist_item, tasklist_item_checked, children,
          table_columns, table_alignments, table_header_row, table_row_line, url,
          tasklist_item_line, source_start, source_end)
      end

      # The inline containers whose markers are source nobody sees drawn
      # -- `*`, `**`, `~~`, `[`...`](url)` -- and so the ones a reading-
      # view copy widens over whole (#476): their range is the span of
      # source from the opening marker to the closing one.
      private def self.markup?(type : Cmark::NodeType) : Bool
        type.emph? || type.strong? || type.strikethrough? || type.link? || type.image?
      end

      # cmark's (line, byte column) pairs as character offsets into the
      # source, for `Node#source_start` (#476).
      #
      # Built once per `.parse` and asked once per text node, so the
      # line table is the whole cost. The byte-to-character step is a
      # no-op for an ASCII body, which is nearly every note, and a lookup
      # in `@char_at_byte` otherwise: `String#byte_index_to_char_index`
      # walks from the first byte, once per offset, which made a long
      # non-ASCII note quadratic to open (#574).
      private struct SourceIndex
        def initialize(@source : String)
          @ascii = @source.ascii_only?
          @line_bytes = [0]
          @source.each_byte.with_index { |b, i| @line_bytes << i + 1 if b == '\n'.ord }
          @char_at_byte = @ascii ? [] of Int32 : char_at_byte(@source)
        end

        # The 0-based line *n* of the source, without its newline.
        def line(n : Int32) : String
          from = @line_bytes[n]? || return ""
          upto = @line_bytes[n + 1]?.try(&.pred) || @source.bytesize
          @source.byte_slice(from, upto - from)
        end

        # For each byte index, the index of the character starting there,
        # or -1 inside a character; `bytesize` maps to `size`. Exactly
        # `byte_index_to_char_index`'s answers, `nil` as -1: `Char::Reader`
        # steps the same positions that method walks, invalid bytes
        # included.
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

        # A half-open character range, or {-1, -1} when cmark has no
        # position to give (a node it synthesised) or the position is
        # outside the source.
        def range(start_line : Int32, start_col : Int32,
                  end_line : Int32, end_col : Int32) : {Int32, Int32}
          a = offset(start_line, start_col)
          b = offset(end_line, end_col)
          return {-1, -1} unless a && b && b >= a
          {a, b + 1}
        end

        private def offset(line : Int32, col : Int32) : Int32?
          return nil if line < 1 || col < 1
          base = @line_bytes[line - 1]?
          return nil unless base
          byte = base + col - 1
          return nil if byte > @source.bytesize
          return byte if @ascii
          # An end column can name the *last* byte of a multi-byte
          # character, which is not a character boundary; step back to
          # the one it belongs to.
          bytes = @source.to_slice
          while byte > 0 && byte < bytes.size && bytes[byte] & 0xC0 == 0x80
            byte -= 1
          end
          char = @char_at_byte[byte]
          char < 0 ? nil : char
        end
      end

      private def self.literal_of(p : Cmark::LibCmark::CmarkNode*) : String
        result = Cmark::LibCmark.cmark_node_get_literal(p)
        result.null? ? "" : String.new(result)
      end

      # `#literal_of`'s twin for a link's destination -- a separate
      # accessor in cmark, and a separate copy here, both for the same
      # reason: `String.new` over the C pointer while the tree is still
      # alive, so nothing of cmark's outlives `.parse`.
      private def self.url_of(p : Cmark::LibCmark::CmarkNode*) : String
        result = Cmark::LibCmark.cmark_node_get_url(p)
        result.null? ? "" : String.new(result)
      end

      # `Cmark::Node#type`'s logic, which is not a plain enum cast: the GFM
      # extension types are registered at runtime, so their C values are not
      # the constants `Cmark::NodeType` holds and have to be recovered from
      # cmark's own type *string*. `table_header` is cmark's name for what
      # the enum calls `TableRow`.
      private def self.node_type(p : Cmark::LibCmark::CmarkNode*) : Cmark::NodeType
        value = Cmark::LibCmark.cmark_node_get_type(p).value
        if type = Cmark::NodeType.from_value?(value)
          return type
        end
        name = String.new(Cmark::LibCmark.cmark_node_get_type_string(p))
        name = "table_row" if name == "table_header"
        Cmark::NodeType.parse?(name) || Cmark::NodeType::None
      end

      # The top-level block nodes of a parsed document, in document order —
      # the list a renderer walks to lay a note body out.
      def self.blocks(node : Node) : Array(Node)
        node.children
      end

      def self.document?(node : Node) : Bool
        node.type.document?
      end

      def self.heading?(node : Node) : Bool
        node.type.heading?
      end

      # `1` for `#`, `6` for `######`, or nil when `node` is not a heading.
      # cmark reports 0 rather than raising for a non-heading, which is
      # exactly the kind of in-band sentinel that reads as a real level at
      # the call site; nil forces the caller to say what it means.
      def self.heading_level(node : Node) : Int32?
        return nil unless heading?(node)
        node.heading_level
      end

      # A list container (`Item` children hang off this, not off the
      # paragraph).
      def self.list?(node : Node) : Bool
        node.type.list?
      end

      def self.list_item?(node : Node) : Bool
        node.type.item?
      end

      # True for a bulleted list; false for an ordered one *and* for
      # anything that is not a list at all, so pair it with `list?`.
      def self.bullet_list?(node : Node) : Bool
        list?(node) && node.list_type.bullet?
      end

      def self.ordered_list?(node : Node) : Bool
        list?(node) && node.list_type.ordered?
      end

      # *item*'s children with `run` removed from column *at* of its
      # first text — #309's suppression, applied to the tree rather than
      # to the drawn spans — or **nil when the characters are not there**.
      #
      # ## Why the tree and not the line, and not the spans either
      #
      # Three places could carry this, and the two rejected ones are
      # rejected for concrete reasons rather than taste.
      #
      # *Rewriting the source line before the parse* is the obvious one
      # and it changes what the document **is**: content is re-parsed
      # from column zero of the item, so `- [ ] 2026-09-02 # heading`
      # becomes `- [ ] # heading` and a paragraph turns into a heading,
      # `- [ ] 2026-09-02 - a` grows a nested list, and a fence, a quote
      # or an ordered marker do the same. A projection that can change
      # the block structure of somebody's note is not a projection.
      #
      # *Deleting from the laid-out spans afterwards* keeps the parse
      # honest and moves the damage to the wrap: `#append_wrapped` has
      # already decided where the line breaks, so a task that wraps
      # would break as though 25 characters nobody sees were still
      # there. `BodyDisplay` accepts exactly that cost for a bound
      # link's id and says why -- there the alternative was a caret
      # landing where it is not drawn -- but there is no caret in this
      # view and so no reason to pay it.
      #
      # Editing the snapshot is the one place where the characters are
      # gone *before* anything measures them, and where cmark has
      # already finished deciding what the document is.
      #
      # ## The refusal is the contract
      #
      # `run` comes from `Burl::MarkdownDisplay.hidden`, which read it
      # off the **body line**; the literal here is cmark's, where markup
      # is gone and a softbreak is a space. Those agree for every line
      # whose todo.txt half the shard actually parsed as dated -- a date
      # is plain text or it is not a date -- and this method's job is to
      # say so out loud rather than to assume it. Nil means "draw the
      # item exactly as it was written", which is always a correct
      # frame.
      #
      # A nested `List` child is skipped rather than descended into: its
      # items are their own tasks with their own lines, which is
      # `MarkdownTasks.item_text`'s rule and the same one for the same
      # reason.
      def self.without_run(item : Node, at : Int32, run : String) : Array(Node)?
        item.children.each_with_index do |child, i|
          next if list?(child)
          replaced = drop_run(child, at, run)
          return nil unless replaced
          kids = item.children.dup
          kids[i] = replaced
          return kids
        end
        nil
      end

      # `run` dropped from the **first** text node under *node* in
      # document order, or nil when that node does not carry it there.
      #
      # First rather than best match, deliberately: the caller's offset
      # counts from the start of the item's content, so a later text run
      # holding the same characters is a different set of characters.
      private def self.drop_run(node : Node, at : Int32, run : String) : Node?
        if node.type.text?
          literal = node.literal
          return nil unless literal.size >= at + run.size
          return nil unless literal[at, run.size] == run
          return node.with_literal(literal[0, at] + literal[(at + run.size)..])
        end
        node.children.each_with_index do |child, i|
          next if list?(child)
          replaced = drop_run(child, at, run)
          return nil unless replaced
          kids = node.children.dup
          kids[i] = replaced
          return node.with_children(kids)
        end
        nil
      end

      # `*one asterisk*` — italic. cmark calls it "emph"; the predicate is
      # named for what a reader of burl's renderer will be looking for.
      def self.emphasis?(node : Node) : Bool
        node.type.emph?
      end

      # `**two asterisks**` — bold.
      def self.strong?(node : Node) : Bool
        node.type.strong?
      end

      # GFM's `~~two tildes~~`. An *extension* node type, so it reaches
      # `#node_type` with a runtime-registered C value that
      # `from_value?` cannot match and is recovered from cmark's type
      # string ("strikethrough") — exactly the path `table?` and
      # `table_cell?` already depend on. `EXTENSIONS` is
      # `Cmark::Extension::All`, so it has always parsed; until ticket
      # #86 nothing rendered it.
      def self.strikethrough?(node : Node) : Bool
        node.type.strikethrough?
      end

      # A fenced or indented code block (a whole block), as opposed to
      # `inline_code?`'s `` `backticks` `` inside a paragraph.
      def self.code_block?(node : Node) : Bool
        node.type.code_block?
      end

      def self.inline_code?(node : Node) : Bool
        node.type.code?
      end

      def self.paragraph?(node : Node) : Bool
        node.type.paragraph?
      end

      # A GFM table. Its children are `table_row?` nodes and theirs are
      # `table_cell?` nodes — three levels, always, with no paragraph in
      # between: a cell holds inlines directly.
      def self.table?(node : Node) : Bool
        node.type.table?
      end

      def self.table_row?(node : Node) : Bool
        node.type.table_row?
      end

      def self.table_cell?(node : Node) : Bool
        node.type.table_cell?
      end

      # How many columns a table occupies **on screen**: the delimiter
      # row's declaration, or a wider body row if there is one.
      #
      # `max` of the two because GFM tolerates a ragged body row. In
      # practice cmark truncates the excess cells of an over-long row
      # rather than handing them over (checked against cmark-gfm), so
      # the `max` is defensive rather than load-bearing today -- but it
      # is the number `App#append_table` has laid its grid out with
      # since #84, and #213 numbers cells against that same grid.
      #
      # One function rather than the same `max` written at both call
      # sites, and that is the whole reason it exists: the renderer and
      # the thing that resolves a click into `(table, row, column)` must
      # not be able to disagree about how many columns a row has, or a
      # click focuses a cell that is not the one under the pointer.
      def self.table_grid_columns(node : Node) : Int32
        return 0 unless table?(node)
        rows = node.children.select { |row| table_row?(row) }
        return 0 if rows.empty?
        widest = rows.max_of { |row| row.children.count { |cell| table_cell?(cell) } }
        {table_columns(node), widest}.max
      end

      # Every table in `node`'s subtree, in document order, however
      # deeply nested (#213).
      #
      # `.blocks` next door is deliberately *not* recursive -- it hands
      # a renderer the top-level blocks and lets it recurse itself,
      # which is how `App#append_block` walks a list item's contents. A
      # table inside a block quote or a list item is a real table on
      # screen and so has to be a real table to the ordinal scheme #213
      # identifies cells with, or a note with one would number every
      # cell after it wrongly. Depth-first pre-order, which is the same
      # order `#append_block` reaches them in and the same order they
      # appear in the source; the identity of a cell is where its table
      # comes in that sequence, so the two walks agreeing is the whole
      # contract.
      def self.tables(node : Node) : Array(Node)
        found = [] of Node
        collect_tables(node, found)
        found
      end

      private def self.collect_tables(node : Node, found : Array(Node)) : Nil
        found << node if table?(node)
        # A cell's inlines cannot contain a table, so this never
        # recurses into one -- but stopping at the table node is a
        # decision rather than an optimisation: a nested table would be
        # a second table with its own ordinal, and GFM has no such
        # thing.
        return if table?(node)
        node.children.each { |child| collect_tables(child, found) }
      end

      # The 1-based source line a table row was parsed from, or nil for
      # anything that is not a table row (#213). The accessor a caller
      # should reach for rather than reading `Node#table_row_line`
      # directly, on `.heading_level`'s rule: a paragraph's line number
      # here is 0, and 0 is not a line.
      def self.table_row_line(node : Node) : Int32?
        return nil unless table_row?(node)
        line = node.table_row_line
        line > 0 ? line : nil
      end

      # The single header row GFM requires of every table. Always the
      # first row in practice, but asked of the node rather than of its
      # index because cmark is the one that knows.
      def self.table_header_row?(node : Node) : Bool
        table_row?(node) && node.table_header_row?
      end

      # One `Alignment` per column, in column order, or an empty array
      # for anything that is not a table. Shorter than a given row's
      # cell count when the source is ragged (GFM allows a body row with
      # fewer or more cells than the header), so index into it with
      # `[]?` and fall back to `None`.
      def self.table_alignments(node : Node) : Array(Alignment)
        return EMPTY_ALIGNMENTS unless table?(node)
        node.table_alignments
      end

      # How many columns the delimiter row declared — the width of the
      # grid, which a ragged body row does not change.
      def self.table_columns(node : Node) : Int32
        return 0 unless table?(node)
        node.table_columns
      end

      # The language tag off a fenced code block's info string
      # (```` ```crystal ```` → `"crystal"`), or nil for a bare fence or an
      # indented block. cmark keeps the whole info string, which may carry
      # more than the language (```` ```crystal linenos ````), so take the
      # first word — that is the part every highlighter agrees on.
      def self.code_language(node : Node) : String?
        return nil unless code_block?(node)
        info = node.fence_info.strip
        return nil if info.empty?
        info.split(/\s+/).first
      end

      # The plain text of `node` and everything under it, markup stripped.
      #
      # Walked by hand rather than via cmark's own plaintext renderer: that
      # goes back through the C renderer, which hard-wraps at a column width
      # and re-emits list bullets and code fences — a *rendering* of the
      # node as text, not the node's text. This is what a caller asking
      # "what does this heading say" means.
      #
      # Softbreaks (a single newline inside a paragraph) become a space,
      # linebreaks (an explicit hard break) a newline, matching how the
      # source would read aloud.
      def self.text(node : Node) : String
        String.build { |io| append_text(io, node) }
      end

      private def self.append_text(io : IO, node : Node) : Nil
        case node.type
        when .text?, .code?, .code_block?
          io << node.literal
        when .softbreak?
          io << ' '
        when .linebreak?
          io << '\n'
        end
        node.children.each { |child| append_text(io, child) }
      end
    end
  end
end
