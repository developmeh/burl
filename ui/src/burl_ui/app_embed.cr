require "./app"
require "./app_structured_view"
require "./body_display"
require "./markdown"

module Burl
  module UI
    # The embed card: another note's line, drawn in place in the reading
    # view (plan note 188, slice 1; frames T2 and T4).
    #
    #     The claim I keep citing:
    #     ![[A nested note::<line id>|Depth 2, with a bold claim]]
    #     And my own line after it.
    #
    # draws the host's two lines with a card between them: a tinted band
    # the body's inner width, a 3px rule in `Palette.link` down its left
    # edge, a 12px header naming the source note, and the source line
    # rendered and wrapped inside it. The text stays the data (ADR-0033):
    # nothing here writes, and the card is read off `Blocks#find` each
    # time the body's layout is rebuilt -- which `StructuredKey`'s
    # `@embed_generation` forces on a flush or an external write.
    #
    # ## When a reference is a card
    #
    # **Alone on its source line** (the plan's decision F, ruled by Paul;
    # the coordinator's Q3 ruling reads "alone" as the source line). cmark
    # consolidates text, and splits it at soft breaks, so a line that is
    # only `![[...]]` is a text node whose neighbours are a soft break, a
    # hard break or the paragraph's edge. That is the whole test; see
    # `#embed_alone`. An embed inside a sentence is a citation, slice 6's,
    # and until then draws as it always has -- a `!` and a link.
    #
    # ## How it sits on the row grid
    #
    # The view is a grid of `ROW_HEIGHT` rows and a card is made of them:
    # a margin row, the header row, one row per wrapped line of the body,
    # a margin row. The band's 8px padding is drawn *into* the two margin
    # rows -- 8 of their 22px -- so the card never touches the host's own
    # lines, as T2 draws. Where the card starts or ends its paragraph the
    # blank row between blocks is its margin, rather than a second one.
    #
    # Everything is `SpanBox`es and glyphs, the only two things burl's
    # chrome is made of (`ui/gl-primitive-check.sh`): the 3px radius is
    # two one-pixel steps cut out of each right-hand corner, and the left
    # corners sit under the rule, which T2 draws square.
    #
    # ## What a card is not, in slice 1
    #
    # Not clickable: its spans carry no `link` and no `action`, so the
    # header's follow is slice 3's and a link inside the line is drawn as
    # a link and goes nowhere. Not selectable: no span has a `src`, so the
    # reading caret (#476) skips it by construction, which is decision D.
    class App
      EMBED_RULE_W      =  3
      EMBED_PAD         =  8
      EMBED_TEXT_X      = 12
      EMBED_HEADER_SIZE = 12

      # The embed `children[i]` is, when it is alone on its source line,
      # or nil. `source` is the body the nodes were parsed from.
      #
      # The escape is asked of `source`, not of the node: cmark consumes
      # the backslash in `\![[...]]`, so the literal it hands back reads
      # as an embed. The raw line up to the node's end is scanned by the
      # same `WikiLinks` that decides everywhere else.
      private def embed_alone(children : Array(Markdown::Node), i : Int32,
                              source : String) : Burl::WikiLinks::Ref?
        child = children[i]
        return nil unless child.type.text?
        text = child.literal.strip
        return nil unless text.starts_with?("![[")
        refs = Burl::WikiLinks.extract(text)
        return nil unless refs.size == 1
        ref = refs[0]
        return nil unless ref.transclude && ref.start == 0 && ref.size == text.size
        return nil unless line_edge?(i > 0 ? children[i - 1] : nil)
        return nil unless line_edge?(children[i + 1]?)
        a, b = child.source_start, child.source_end
        if a >= 0 && b > a && b <= source.size
          line_start = a > 0 ? (source.rindex('\n', a - 1).try(&.+(1)) || 0) : 0
          raw = source[line_start...b]
          return nil unless Burl::WikiLinks.extract(raw).any? { |r| r.transclude && r.id == ref.id }
        end
        ref
      end

      # The line ids of every embed in `source` that draws as a card: the
      # renderer's own predicate (`#embed_alone`, over every paragraph),
      # asked by the CONTEXT column so LINKS OUT lists exactly the cards
      # and no embed that draws as a `!` and a link -- inside a sentence,
      # after `wow`, inside a fence.
      def card_embed_ids(source : String) : Set(String)
        ids = Set(String).new
        return ids unless source.includes?("![[")
        walk_card_embeds(Markdown.parse(source), source, ids)
        ids
      end

      private def walk_card_embeds(node : Markdown::Node, source : String, ids : Set(String)) : Nil
        if Markdown.paragraph?(node)
          children = node.children
          children.size.times do |i|
            embed_alone(children, i, source).try(&.id).try { |id| ids << id }
          end
          return
        end
        node.children.each { |child| walk_card_embeds(child, source, ids) }
      end

      private def line_edge?(node : Markdown::Node?) : Bool
        node.nil? || node.type.softbreak? || node.type.linebreak?
      end

      # A paragraph holding at least one embed alone on its line, laid out
      # as its prose runs with a card between them; false, having appended
      # nothing, when it holds none -- the caller then draws the paragraph
      # as it always has.
      #
      # **Never inside a card: this is the whole of "depth one".** A card
      # lays its line out through `#append_block`, whose paragraph arm
      # asks this method -- so without the guard a line that is itself an
      # embed made a card inside the card, and a line embedding itself (or
      # two lines embedding each other, or one through a list item or a
      # quote) recursed until the stack ran out: burl-ui died at startup
      # with SIGSEGV, 12,591 frames deep, found by the coordinator's seat
      # on ba186c62. With it, the inner reference draws as its reference
      # text, which is the plan's decision B. `-cycles` renders all three
      # shapes.
      private def append_paragraph_with_embeds(lines : Array(StyledLine), node : Markdown::Node,
                                               indent : Int32) : Bool
        return false if @md_embedding
        children = node.children
        cards = (0...children.size).compact_map { |i| embed_alone(children, i, @md_source).try { |ref| {i, ref} } }
        return false if cards.empty?

        at = 0
        cards.each do |(i, ref)|
          # The card adds its own top margin under any prose drawn here.
          append_prose_run(lines, children[at...i], indent)
          append_embed_card(lines, ref, indent)
          at = i + 1
        end
        tail = children[at..]
        # The card's bottom margin, always. A card that ends its paragraph
        # used to lean on the blank row between blocks for it, and inside a
        # list item there is none: the next item was drawn in the band's
        # 8px of padding (`-cycles`). `@md_card_margin_at` tells
        # `#markdown_lines` not to add a second blank row where this one
        # already separates two top-level blocks.
        lines << StyledLine.new([] of StyledSpan, 0)
        append_prose_run(lines, tail, indent) if tail.any? { |n| !line_edge?(n) }
        @md_card_margin_at = lines.size if lines.last?.try(&.spans.empty?)
        true
      end

      # The inline nodes of one stretch of a paragraph between cards,
      # wrapped; false when there was nothing but line breaks in it. The
      # soft breaks either side of a card end its line and are not a
      # space to draw, so they are trimmed first.
      private def append_prose_run(lines : Array(StyledLine), nodes : Array(Markdown::Node),
                                   indent : Int32) : Bool
        from = 0
        to = nodes.size
        while from < to && line_edge?(nodes[from])
          from += 1
        end
        while to > from && line_edge?(nodes[to - 1])
          to -= 1
        end
        return false if from == to
        spans = [] of StyledSpan
        append_inline_nodes(spans, nodes[from...to], Palette.text, @settings.font_size)
        append_wrapped(lines, spans, indent)
        true
      end

      # One card, appended to `lines`: a margin row unless the line above
      # is already blank, the header row, and the body rows.
      private def append_embed_card(lines : Array(StyledLine), ref : Burl::WikiLinks::Ref,
                                    indent : Int32) : Nil
        width = {body_text_width - indent, EMBED_TEXT_X + EMBED_PAD + 1}.max
        block = ref.id.try { |id| @notes.blocks.find(id) }
        source = block.try { |b| @notes.find(b.note_id) }

        if source && block
          ink = Palette.link
          band = Palette.embed_band
          header = "#{source.title} ›"
          rows = embed_rows(block.text, source.format, indent)
        else
          # T4: the label as minted, greyed, and the header saying why.
          # Nothing resolves by content -- that is the citations plan.
          ink = Palette.link_dangling
          band = Palette.embed_band_dangling
          header = "#{ref.target} › line missing"
          rows = embed_rows(ref.display, "plain", indent).map do |(spans, x)|
            {spans.map(&.copy_with(color: Palette.link_dangling)), x}
          end
        end
        rows = [{[] of StyledSpan, 0}] if rows.empty?

        last = lines.last?
        lines << StyledLine.new([] of StyledSpan, 0) if last && !last.spans.empty?

        head = embed_band(band, width, top: true, bottom: false)
        head << embed_rule(ink, top: true, bottom: false)
        head << StyledSpan.new(header, ink, EMBED_HEADER_SIZE, x: EMBED_TEXT_X)
        lines << StyledLine.new(head, indent)

        rows.each_with_index do |(row, row_x), k|
          bottom = k == rows.size - 1
          spans = embed_band(band, width, top: false, bottom: bottom)
          spans << embed_rule(ink, top: false, bottom: bottom)
          # Every span a row pins is relative to that row's own indent,
          # which is now the card's line; the first unpinned one starts it.
          offset = EMBED_TEXT_X + row_x
          row.each_with_index do |span, j|
            if pinned = span.x
              spans << span.copy_with(x: offset + pinned)
            else
              spans << (j.zero? ? span.copy_with(x: offset) : span)
            end
          end
          lines << StyledLine.new(spans, indent)
        end
      end

      # The band's rectangles for one row. The first row reaches `EMBED_PAD`
      # up into the margin row above it and the last `EMBED_PAD` down into
      # the one below; the right-hand corners lose one pixel of width on
      # the outermost row and two on the next, which is the 3px radius.
      private def embed_band(color : Raylib::Color, width : Int32,
                             top : Bool, bottom : Bool) : Array(StyledSpan)
        boxes = [] of StyledSpan
        box = ->(dy : Int32, w : Int32, h : Int32) do
          boxes << StyledSpan.new("", color, 0, x: 0, box: SpanBox.new(dy: dy, w: w, h: h))
          nil
        end
        dy = 0
        h = ROW_HEIGHT
        if top
          box.call(-EMBED_PAD, width - 2, 1)
          box.call(-EMBED_PAD + 1, width - 1, 1)
          dy = -EMBED_PAD + 2
          h += EMBED_PAD - 2
        end
        h += EMBED_PAD - 2 if bottom
        box.call(dy, width, h)
        if bottom
          box.call(ROW_HEIGHT + EMBED_PAD - 2, width - 1, 1)
          box.call(ROW_HEIGHT + EMBED_PAD - 1, width - 2, 1)
        end
        boxes
      end

      # The rule down the band's left edge, square, over the band's whole
      # height on this row.
      private def embed_rule(color : Raylib::Color, top : Bool, bottom : Bool) : StyledSpan
        dy = top ? -EMBED_PAD : 0
        h = ROW_HEIGHT + (top ? EMBED_PAD : 0) + (bottom ? EMBED_PAD : 0)
        StyledSpan.new("", color, 0, x: 0, box: SpanBox.new(dy: dy, w: EMBED_RULE_W, h: h))
      end

      # The source line, rendered as the card's body, as rows of inert
      # spans with no source offsets: `{spans, x}` where `x` is how far
      # right of the card's text inset the row starts (a list item's
      # continuation, a quote's indent).
      #
      # **The line keeps its look** (Paul, 2026-09-26, frames Q1, Q2, Q4,
      # Q5, Q7 and Q8 on plan note 188): a heading is heading-sized, a list
      # item keeps its bullet, a task its box, a quote its indent, and a
      # todo.txt line reads as the todo.txt view draws it. The line is
      # parsed **alone**, which is what keeps this affordable: a list item,
      # a quote line, a task and a numbered item each parse as their own
      # block, so none of them needs the source note around it. What that
      # gets wrong is a line whose look comes from a line above it -- a
      # lazy continuation of a list item, and a line inside a fence, which
      # both read as prose here.
      #
      # **An open task's box is drawn and inert.** Paul ruled that ticking
      # it completes the source task ("Tick through the embed"); that is
      # the first write path through an embed and its own slice, on Open.
      # Until it lands every span here loses its `action`, the box's
      # included. A done task stays visible under the host's *Hide done*
      # (`#append_list` asks `@md_embedding`).
      #
      # A fence line itself (```` ``` ````) draws its text: Paul ruled the
      # card shows the whole block, which is a later slice. A richtext
      # line draws its text without its spans, also on Open: its spans are
      # offsets into the whole note and `#richtext_lines` reads the open
      # note's state.
      #
      # Depth one is NOT by construction, and this comment used to say it
      # was: the markdown arm below goes through `#append_block`, whose
      # paragraph arm can make a card. It is `@md_embedding`, checked at
      # the top of `#append_paragraph_with_embeds`, that stops a source
      # line which is itself an embed from nesting; it then draws as its
      # reference text (the plan's decision B).
      private def embed_rows(text : String, format : String, indent : Int32) : Array({Array(StyledSpan), Int32})
        # Laid out at an indent that leaves exactly the card's inner width
        # to the wrap: `#wrapped_spans` wraps at `body_text_width - indent`.
        base = indent + EMBED_TEXT_X + EMBED_PAD
        size = @settings.font_size
        laid = case format
               when "markdown" then embed_markdown_lines(text, base)
               when "todotxt"
                 if todo = Todotxt.parse(BodyDisplay.strip(text)).first?
                   wrapped_spans(todo_spans(todo, size), base)
                 end
               end
        laid ||= wrapped_spans([StyledSpan.new(BodyDisplay.strip(text), Palette.text, size)], base)
        laid.map do |line|
          spans = line.spans.map { |span| span.copy_with(link: nil, action: nil, src: nil) }
          {spans, line.indent - base}
        end
      end

      # A markdown line through the markdown producer's own block pass, so
      # it looks exactly as it would in its own note; nil for a line that
      # parses to nothing to draw, or to a fence.
      private def embed_markdown_lines(text : String, base : Int32) : Array(StyledLine)?
        node = Markdown.blocks(Markdown.parse(text)).first?
        return nil unless node
        fence = text.lstrip
        return nil if Markdown.code_block?(node) && (fence.starts_with?("```") || fence.starts_with?("~~~"))
        lines = embedded_block_lines(text, node, base)
        lines.empty? ? nil : lines
      end

      # Where the last card left its bottom margin row (`lines.size` just
      # after it), or -1. Written only here: `#markdown_lines` resets it
      # through `#forget_card_margin!` (`checks.burl-seams`, "app state is
      # written in one file").
      @md_card_margin_at = -1

      private def forget_card_margin! : Nil
        @md_card_margin_at = -1
      end

      # `StructuredKey`'s embed generation (app_body.cr), written only here
      # for the same rule; `#write_body!` and `#adopt_external_change_work!`
      # (app.cr) call `#embeds_moved!`.
      @embed_generation = 0_u64

      private def embeds_moved! : Nil
        @embed_generation += 1
      end
    end
  end
end
