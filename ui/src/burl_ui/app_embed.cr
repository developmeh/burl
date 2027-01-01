require "./app"
require "./app_structured_view"
require "./body_display"
require "./fence_window"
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
    # `@embed_generation` forces on a flush, and its tree-rows entry on
    # any other write.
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
    # ## What a card is not
    #
    # Not selectable: no span has a `src`, so the reading caret (#476)
    # skips it by construction, which is decision D.
    #
    # ## Following a card (slice 3; frames S3-2 to S3-4, Paul 2026-10-06)
    #
    # **The header's title text follows to the source line**: it carries
    # an `embed-follow:<i>` action, so it takes the hand, the footer names
    # where it goes (`A nested note - line 3`), and a click is
    # `#follow_to_line!` -- the note selected, the editor entered with the
    # caret at the start of that line, the host pushed onto the Alt+Left
    # history by `#navigate_to!`. Alt+Left is the only way back; Escape
    # keeps its meaning. A card of a line that is gone follows to the
    # note by its title, which still exists (frame T4's header).
    #
    # **A card's links are links** ("every link in a card including code
    # rows"): a span keeps its `link` when the source would follow it --
    # a wikilink live in the SOURCE's set, or a URL -- so the ordinary
    # body click follows it. A dangling one keeps its ink and loses its
    # `link`, so it takes no hand and the click falls through, as a
    # dangling link does anywhere. An attachment reference would resolve
    # against the HOST's attachments, and a nested embed's id names a
    # line the follow cannot open; both stay inert (`#card_link`).
    #
    # **A card quoting the note it sits in pushes no history** (ruled
    # 2026-10-06, plan 188): `#navigate_to!` returns early for the open
    # note, so the follow only enters the editor and Alt+Left after it
    # does nothing.
    #
    # ## The exception: an open task's box ticks the SOURCE task
    #
    # Paul, 2026-09-26: "Tick through the embed". **This is the one place
    # a view writes text that is not its own**, and it is named here
    # because ADR-0033's rule -- "the view is a rendering that never
    # writes the text" -- is otherwise true of every card: the rendering
    # still writes nothing, and it is the click on one box that does,
    # into the note the line lives in. The plan (note 188) supersedes its
    # own "Not a write path" for task boxes only.
    #
    # The write is `Burl::TaskWrite#complete_line`: addressed by the
    # line's id, guarded by the line as this card drew it, merged into
    # the source note by the same `Notes#merge_body` the TASKS overlay's
    # tick uses, and keeping the line's id -- so the card that was clicked
    # still resolves. Only an OPEN box is live: the ruling says
    # "completes", and whether unticking is allowed is not ruled, so a
    # done box stays drawn and inert (frame Q4).
    @[Part("window")]
    class App
      EMBED_RULE_W      =  3
      EMBED_PAD         =  8
      EMBED_TEXT_X      = 12
      EMBED_HEADER_SIZE = 12

      # `#build_actions` registers this many `embed-tick:<i>` names, on
      # `MAX_TODO_TOGGLES`' pattern and for its reason: an action is a
      # name, so the table must hold every name a body could produce
      # before it is parsed. Counted per host layout, and only over
      # cards whose line is an open task, so 64 open tasks embedded in
      # one note is the limit; a box past it is drawn and inert.
      MAX_EMBED_TICKS = 64

      # The action a card's open box carries, and the name a scripted
      # `embed-tick:0` resolves. A helper for `App.todo_toggle_action`'s
      # reason: the producer and the table must not disagree.
      def self.embed_tick_action(index : Int32) : String
        "embed-tick:#{index}"
      end

      # `#build_actions` registers this many `embed-follow:<i>` names, one
      # per card header in a host layout, for `MAX_EMBED_TICKS`' reason. A
      # header past it is drawn and does not follow.
      MAX_EMBED_FOLLOWS = 64

      # The action a card's header title carries, and the name a scripted
      # `embed-follow:0` resolves.
      def self.embed_follow_action(index : Int32) : String
        "embed-follow:#{index}"
      end

      # What the `index`-th header in the last host layout follows to: the
      # line, or nil when it is gone, and the title as written -- which is
      # how a missing line still reaches its note. `named_line` is whether
      # the card named a line at all (its `::id`): `line_id` is nil both
      # for a card with no id and for one whose line is gone, and only the
      # second is a line that is gone (BELLCARET's notice).
      record EmbedFollow, line_id : String?, target : String, named_line : Bool
      @embed_follows = [] of EmbedFollow

      # A card's picture is the SOURCE note's attachment (plan 188, IMG-2
      # to IMG-5), and a click OPENS it, as the picture does in its own
      # note (Paul, 2026-10-06; #87). `open-attachment:<i>` cannot carry
      # it: that family indexes the open note's own `@attachments`. So a
      # card image gets the next free `embed-image:<i>`, recorded here with
      # the attachment it names, per host layout like `@embed_ticks`.
      # Every other attachment reference in a card stays inert (lane-follow,
      # `#card_link`): only a drawn picture is a target.
      MAX_EMBED_IMAGES   = 64
      EMBED_IMAGE_PREFIX = "embed-image:"

      def self.embed_image_action(index : Int32) : String
        "#{EMBED_IMAGE_PREFIX}#{index}"
      end

      @embed_images = [] of Burl::Attachment

      # The SOURCE note's attachments while a card's rows are laid out, and
      # nil otherwise: `#append_image_source` resolves against them ahead
      # of the open note's. `@card_image_width` is the card's wrap width,
      # `#image_max_width`'s bound while it is set.
      @card_attachments : Array(Burl::Attachment)? = nil
      @card_image_width : Int32? = nil

      # The next free `embed-image:<i>` for a picture drawn in a card, or
      # nil past `MAX_EMBED_IMAGES`, when it is drawn and does not open.
      private def embed_image_slot(attachment : Burl::Attachment) : String?
        slot = @embed_images.size
        return nil unless slot < MAX_EMBED_IMAGES
        @embed_images << attachment
        App.embed_image_action(slot)
      end

      # A click on a card's picture: the SOURCE attachment, opened the way
      # the source note's own picture opens it (`#open_attachment!`).
      #
      # **Only a picture that is on screen now** -- `#tick_embed!`'s "no
      # back door", for its reason: the name has to be on a span of the
      # body as drawn before the table is read.
      def open_embed_image!(index : Int32) : Nil
        name = App.embed_image_action(index)
        return unless structured_body_lines.try(&.any? { |line| line.spans.any? { |span| span.action == name } })
        return unless attachment = @embed_images[index]?
        open_attachment!(attachment)
      end

      # What the `index`-th tick in the last host layout names: the line's
      # id, and its text as the card drew it -- the guard
      # `TaskWrite#complete_line` compares before writing.
      record EmbedTick, stable_id : String, text : String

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
        return nil unless child.type.text? && child.literal.lstrip.starts_with?("![[")
        last = line_end(children, i)
        a, b = child.source_start, children[last].source_end
        ranged = a >= 0 && b > a && b <= source.size
        # Markup in the label splits the line into several nodes, and then
        # only the source spells the embed (note 2441, "Markup in an embed
        # label").
        return nil unless last == i || ranged
        text = (last == i ? child.literal : source[a...b]).strip
        refs = Burl::WikiLinks.extract(text)
        return nil unless refs.size == 1
        ref = refs[0]
        return nil unless ref.transclude && ref.start == 0 && ref.size == text.size
        return nil unless line_edge?(i > 0 ? children[i - 1] : nil)
        if ranged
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

      # The index of the last node on the line `children[i]` is on.
      private def line_end(children : Array(Markdown::Node), i : Int32) : Int32
        while !line_edge?(children[i + 1]?)
          i += 1
        end
        i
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
          at = line_end(children, i) + 1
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
      # is already blank, the header row, and the body rows. Answers the
      # header's row. `number` is a citation's, drawn bold before the
      # title in the foot (plan note 188, slice 6, frames C1-C3).
      private def append_embed_card(lines : Array(StyledLine), ref : Burl::WikiLinks::Ref,
                                    indent : Int32, number : Int32? = nil) : Int32
        width = {body_text_width - indent, EMBED_TEXT_X + EMBED_PAD + 1}.max
        block = ref.id.try { |id| @notes.blocks.find(id) }
        source = block.try { |b| @notes.find(b.note_id) }
        fence = nil.as(EmbedFence?)

        if source && block
          ink = Palette.link
          band = Palette.embed_band
          header = "#{source.title} ›"
          fence = embed_fence(source, block)
          rows = source_card_rows(source, block, fence, indent, width)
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
        title_x = EMBED_TEXT_X
        if number
          label = "#{number}  "
          head << StyledSpan.new(label, ink, EMBED_HEADER_SIZE, x: EMBED_TEXT_X, face: Fonts::Face::Bold)
          title_x += measure_text(label, EMBED_HEADER_SIZE, Fonts::Face::Bold)
        end
        # The title text is the follow target (S3-2, "the title text, as
        # drawn"): one span, so the header measures and draws exactly as
        # it did before it could be clicked.
        head << StyledSpan.new(header, ink, EMBED_HEADER_SIZE, x: title_x, action: embed_follow_slot(block, ref))
        # A fence card names the block's language in the header it
        # already has (frame L11 (A), approved): the card's band is the
        # block's band, so there is no second header row to put it in.
        if fence
          head.concat(code_chip_spans(Markdown.code_language(fence.node), width - EMBED_PAD,
            EMBED_CHIP_DY, 0))
        end
        header_row = lines.size
        lines << StyledLine.new(head, indent)

        # A picture reaches down over the rows reserved under it
        # (`#reserve_image_rows`), and every row paints its band before its
        # spans -- so a reserved row's band, painted after the picture,
        # covered all of it but its first row (measured: a 176 px card
        # image drawn 22 px tall). The picture's row therefore paints the
        # band for itself and the rows it reserves, and those rows paint
        # only the rule, which sits left of every picture.
        covered = 0
        rows.each_with_index do |(row, row_x), k|
          bottom = k == rows.size - 1
          spans = [] of StyledSpan
          if covered > 0
            covered -= 1
          else
            covered = {image_rows_under(row), rows.size - 1 - k}.min
            spans.concat(embed_band(band, width, top: false,
              bottom: k + covered == rows.size - 1, rows: 1 + covered))
          end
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
        header_row
      end

      # A live card's rows: the whole fenced block, or the line alone.
      #
      # Its links are coloured as its SOURCE note colours them, whatever
      # the host links (plan 188's backlog): `#dangling_link?` reads
      # `@card_dangling` instead of the host's list while the rows are
      # laid. Computed here only for a source `#refresh_dangling_links!`
      # has not judged yet.
      private def source_card_rows(source : Burl::Note, block : Burl::Blocks::Block, fence : EmbedFence?,
                                   indent : Int32, width : Int32) : Array({Array(StyledSpan), Int32})
        @card_dangling = @embed_dangling[source.id]? || dangling_of(embed_source_text(source))
        # The source's own attachments, for its images (plan 188, IMG-2 to
        # IMG-5): read per card, as the dangling set is, and dropped with
        # it, so nothing outside a card ever resolves against them.
        @card_attachments = @attachment_store.list(source.id)
        if fence
          fence_card_rows(fence, width)
        else
          embed_rows(block.text, source.format, indent, block.stable_id, source)
        end
      ensure
        @card_dangling = nil
        @card_attachments = nil
      end

      # The band's rectangles for one row. The first row reaches `EMBED_PAD`
      # up into the margin row above it and the last `EMBED_PAD` down into
      # the one below; the right-hand corners lose one pixel of width on
      # the outermost row and two on the next, which is the 3px radius.
      #
      # `rows` is how many grid rows this one band covers: more than one
      # only for a row holding a picture, which paints the band under the
      # rows it reserves (see `#append_embed_card`).
      private def embed_band(color : Raylib::Color, width : Int32,
                             top : Bool, bottom : Bool, rows : Int32 = 1) : Array(StyledSpan)
        boxes = [] of StyledSpan
        box = ->(dy : Int32, w : Int32, h : Int32) do
          boxes << StyledSpan.new("", color, 0, x: 0, box: SpanBox.new(dy: dy, w: w, h: h))
          nil
        end
        dy = 0
        h = ROW_HEIGHT * rows
        if top
          box.call(-EMBED_PAD, width - 2, 1)
          box.call(-EMBED_PAD + 1, width - 1, 1)
          dy = -EMBED_PAD + 2
          h += EMBED_PAD - 2
        end
        h += EMBED_PAD - 2 if bottom
        box.call(dy, width, h)
        if bottom
          box.call(ROW_HEIGHT * rows + EMBED_PAD - 2, width - 1, 1)
          box.call(ROW_HEIGHT * rows + EMBED_PAD - 1, width - 2, 1)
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
      # **An open task's box carries the card's tick** when `line_id` names
      # the line (see the header): the next free `embed-tick:<i>` is handed
      # down before the line is laid out -- to `#append_list` through
      # `@md_embed_tick`, and to the todo.txt arm as the box's own
      # `todo-toggle:0` -- and is kept, and the line recorded in
      # `@embed_ticks`, only if a box took it. Every other span loses its
      # `action`, and so does every span of a card with no `line_id` (a
      # dangling one). A done box is inert: Paul, 2026-09-26, "Refresh; no
      # untick". A done task stays visible under the host's *Hide done*
      # (`#append_list` asks `@md_embedding`).
      #
      # A line inside a fence never reaches here: `#append_embed_card` draws
      # the whole block for it (`#fence_card_rows`). A richtext
      # line keeps its spans (frame Q8's callout, approved): see
      # `#embed_richtext_lines`.
      #
      # Depth one is NOT by construction, and this comment used to say it
      # was: the markdown arm below goes through `#append_block`, whose
      # paragraph arm can make a card. It is `@md_embedding`, checked at
      # the top of `#append_paragraph_with_embeds`, that stops a source
      # line which is itself an embed from nesting; it then draws as its
      # reference text (the plan's decision B).
      private def embed_rows(text : String, format : String, indent : Int32,
                             line_id : String? = nil,
                             note : Burl::Note? = nil) : Array({Array(StyledSpan), Int32})
        # Laid out at an indent that leaves exactly the card's inner width
        # to the wrap: `#wrapped_spans` wraps at `body_text_width - indent`.
        base = indent + EMBED_TEXT_X + EMBED_PAD
        size = @settings.font_size
        slot = @embed_ticks.size
        tick = App.embed_tick_action(slot) if line_id && slot < MAX_EMBED_TICKS
        box = nil.as(String?)
        @md_embed_tick = tick
        # An image in the card is bounded by the width the card wraps its
        # words at (`#image_max_width`), not by the pane.
        @card_image_width = body_text_width - base
        laid = begin
          case format
          when "markdown" then embed_markdown_lines(text, base)
          when "richtext"
            if note && line_id
              embed_richtext_lines(text, note, line_id, base)
            end
          when "todotxt"
            if todo = Todotxt.parse(BodyDisplay.strip(text)).first?
              # An index for an OPEN line only. A done line's box and words
              # are one `Palette.muted` run that `#coalesce` merges -- unless
              # the box carries an action, which joins the merge key and
              # measures the line in two pieces: 1196 px moved in
              # `-kinds-b` when this passed 0 for every line.
              box = App.todo_toggle_action(0) unless todo.done
              wrapped_spans(todo_spans(todo, size, todo.done ? nil : 0), base)
            end
          end
        ensure
          @md_embed_tick = nil
          @card_image_width = nil
        end
        laid ||= wrapped_spans([StyledSpan.new(BodyDisplay.strip(text), Palette.text, size)], base)
        ticked = false
        rows = laid.map do |line|
          spans = line.spans.map do |span|
            record_card_link!(span)
            live = tick && (span.action == tick || (box && span.action == box))
            ticked ||= !!live
            # A card image keeps its `embed-image:<i>` (`#open_embed_image!`);
            # every other action but the tick is dropped, as before.
            kept = live ? tick : (span.action.try(&.starts_with?(EMBED_IMAGE_PREFIX)) ? span.action : nil)
            span.copy_with(link: card_link(span), action: kept, src: nil)
          end
          {spans, line.indent - base}
        end
        @embed_ticks << EmbedTick.new(line_id, text) if ticked && line_id
        rows
      end

      # A click on a card's open box: complete the SOURCE task (see the
      # header), then re-read every card. `index` is the tick's number in
      # the last host layout.
      #
      # **Only a box that is on screen now** -- `#build_actions`' "no back
      # door": the action has to be on a span of the body as drawn, which
      # is nil while editing, the virtual note's lines while TASKS is up,
      # and a new layout (with a new table) for another note. Asked before
      # the table is read, because asking can rebuild the layout and with
      # it the table.
      #
      # **Stale is a refresh, and nothing else** (Paul, 2026-09-26:
      # "Refresh; no untick"). When the line no longer reads what the card
      # drew, `#complete_line` writes nothing, and the card re-reads the
      # source here like every other outcome -- so it shows the line as
      # it is now, with no notice. A dangling line is `Missing`: the same.
      #
      # When the source is the loaded note itself (a note embedding its
      # own line), its unsaved buffer is flushed first so the write merges
      # against what the person sees, and reloaded after it, as the TASKS
      # overlay's tick does (`#reload_note_after_virtual_write!`).
      def tick_embed!(index : Int32) : Nil
        name = App.embed_tick_action(index)
        return unless structured_body_lines.try(&.any? { |line| line.spans.any? { |span| span.action == name } })
        return unless tick = @embed_ticks[index]?
        block = @notes.blocks.find(tick.stable_id)
        flush_body! if block && block.note_id == @body_note_id && @body_autosaver.dirty?
        result = Burl::TaskWrite.new(@notes).complete_line(tick.stable_id, tick.text, virtual_today,
          infer_creation: TODAY_OVERRIDE.nil?)
        if result.status.written? && block
          record_ticked_todo_line!(block.note_id, result)
          @tail_autosaver.edited
          reload_note_after_virtual_write!(block.note_id)
        end
        embeds_moved!
      end

      # Every card tick in the last host layout, by number: written only
      # here, and emptied by `#markdown_lines` through `#forget_embed_ticks!`
      # at the start of each layout, so a number always names the layout
      # that minted it.
      @embed_ticks = [] of EmbedTick

      # The action the card being laid out hands its open box, read by
      # `#append_list` while `@md_embedding`; nil outside a card.
      @md_embed_tick : String? = nil

      # The quoted note's dangling set while a card's rows are laid out,
      # and nil otherwise: `#dangling_link?` reads it ahead of the host's.
      @card_dangling : Array(DanglingLink)? = nil

      private def forget_embed_ticks! : Nil
        @embed_ticks.clear
        @embed_follows.clear
        @embed_images.clear
        @card_links.clear
      end

      # The next free `embed-follow:<i>` for this card's header, recorded
      # with what it follows to; nil past `MAX_EMBED_FOLLOWS`.
      private def embed_follow_slot(block : Burl::Blocks::Block?, ref : Burl::WikiLinks::Ref) : String?
        slot = @embed_follows.size
        return nil unless slot < MAX_EMBED_FOLLOWS
        @embed_follows << EmbedFollow.new(block.try(&.stable_id), ref.target, !ref.id.nil?)
        App.embed_follow_action(slot)
      end

      # A click on a card's header title: the source line in the editor,
      # or, when the line is gone, the note its title names (frame T4), and
      # the footer says the line is gone, as a `burl://` link to a gone line
      # does (BELLCARET; burl-coordinator, 2026-11-18: "An embed header is a
      # link to a line"). The hover had already said `line missing`; this is
      # what is left once the pointer is no longer on the card.
      #
      # **Only a header that is on screen now** -- `#tick_embed!`'s "no back
      # door", for its reason: the name has to be on a span of the body as
      # drawn before the table is read.
      def follow_embed!(index : Int32) : Nil
        name = App.embed_follow_action(index)
        return unless structured_body_lines.try(&.any? { |line| line.spans.any? { |span| span.action == name } })
        return unless follow = @embed_follows[index]?
        if (id = follow.line_id) && (block = @notes.blocks.find(id))
          follow_to_line!(block.note_id, @notes.blocks.of(block.note_id).index { |b| b.stable_id == id })
        elsif note_id = @notes.resolve_title(follow.target)
          follow_to_line!(note_id, nil, line_gone: follow.named_line)
        end
      end

      # The footer while the pointer is on a card's header title (S3-2):
      # where a click goes, 1-based as `burl://note/<id>#L3` counts, or
      # `line missing` when the card's line is gone.
      @embed_follow_hover : EmbedFollow? = nil

      private def note_embed_follow_hover(action : String?) : Nil
        index = action.try(&.lchop?("embed-follow:")).try(&.to_i?)
        @embed_follow_hover = index ? @embed_follows[index]? : nil
      end

      private def embed_follow_hover_text : String?
        return nil unless follow = @embed_follow_hover
        if (id = follow.line_id) && (block = @notes.blocks.find(id)) && (source = @notes.find(block.note_id))
          line = @notes.blocks.of(source.id).index { |b| b.stable_id == id }
          return "#{source.title} - line #{line + 1}" if line
        end
        "#{follow.target} - line missing"
      end

      # What a span inside a card keeps of its `link`: what the SOURCE
      # note would follow. Asked while the card's rows are laid, so
      # `#dangling_link?` reads the source's set (`@card_dangling`).
      private def card_link(span : StyledSpan) : LinkTarget?
        case link = span.link
        when Burl::WikiLinks::Ref
          link.transclude || dangling_link?(link) ? nil : link
        when ExternalLinks::Ref
          link
        end
      end

      # Every link the last host layout's cards drew, in order, and whether
      # it was drawn dangling -- the manifest's `body_card_links`. A card
      # keeps only the links its source would follow (`#card_link`), so
      # `body_links` cannot see a dangling one, and a golden sees a colour
      # without naming the link. Recorded at layout, as `@embed_ticks` is, and read
      # off the marks the span was GIVEN (its colour, or a richtext
      # underline): that is what was drawn, and it is the thing a card can
      # get wrong (plan 188's backlog, "a wikilink
      # coloured against the host's dangling set").
      record CardLink, target : String, dangling : Bool
      @card_links = [] of CardLink

      def card_links : Array(CardLink)
        @card_links
      end

      private def record_card_link!(span : StyledSpan) : Nil
        ref = span.link
        return unless ref.is_a?(Burl::WikiLinks::Ref)
        # Two marks mean dangling: the markdown and code arms recolour the
        # link, and the richtext arm keeps its run's colour and breaks
        # the underline instead (#97) -- reading only the colour scored
        # every richtext card link live (measured).
        dangling = span.color == Palette.link_dangling || span.underline.broken?
        @card_links << CardLink.new(link_manifest_target(ref), dangling)
      end

      # `remote-line:` (app_script.cr): a second writer changes or deletes
      # one line straight in `blocks`, and **tells this app nothing** --
      # no flush, no tree refresh, no `#embeds_moved!` -- so the host's
      # cards still show what they drew. That is the window a stale or a
      # dangling tick falls in, and the only way a scenario reaches it,
      # because the script runs before the first frame and a frame-2
      # external write would land after every scripted click.
      #
      # The body is laid out FIRST, as the frame before the write would
      # have drawn it: before any frame the layout does not exist yet, and
      # a click that built it after this write would see the new line and
      # never be stale at all.
      def script_remote_line!(stable_id : String, text : String?) : Nil
        structured_body_lines
        return unless @notes.blocks.find(stable_id)
        if text
          @notes.blocks.set_text(stable_id, text)
        else
          @notes.blocks.delete(stable_id)
        end
      end

      # A richtext line with its spans -- bold, italic, colour, and a link's
      # underline -- as `#richtext_lines` draws it in its own note (frame
      # Q8's callout, approved by Paul, 2026-09-26); nil when the note has
      # no spans, which falls back to the plain text.
      #
      # **The per-line variant.** `notes.rich_spans` is offsets into the
      # whole body, and `#richtext_lines` reads the OPEN note's hidden runs
      # and display spans (`#body_hidden_runs`, `#rich_display_spans`),
      # which are the host's here. So the line's own offset is found from
      # its block -- the sum of the lines above it, each plus its newline,
      # which is how `#rich_hidden_cuts` counts -- the note's spans are
      # sliced to it (`RichText.slice` re-bases them to the line), and the
      # line's own hidden runs are cut out of them (`RichText.hide`),
      # exactly the two steps `#rich_display_spans` takes for a whole note.
      # `blocks.rich_spans` would be the per-line column, and nothing writes
      # it yet (schema.sql); `notes.rich_spans` is what the note holds.
      #
      # Refuses rather than guesses: a line whose block text is not the one
      # drawn, or no such block, draws plain. **An image span draws the
      # SOURCE note's picture** (plan 188, frame IMG-5), through the same
      # `#append_image_source` the reading view uses, against
      # `@card_attachments` -- until then it was left out and its anchor
      # was not drawn, because it would have resolved against the host's
      # attachments. A link is
      # coloured against the SOURCE's dangling set (`@card_dangling`, which
      # `#append_rich_run` reads through `#dangling_link?`), and the card
      # keeps its `link` on the same terms as prose (`#card_link`).
      private def embed_richtext_lines(text : String, note : Burl::Note, line_id : String,
                                       base : Int32) : Array(StyledLine)?
        json = note.rich_spans
        return nil if json.nil? || json.empty?
        rows = @notes.blocks.of(note.id)
        row = rows.index { |b| b.stable_id == line_id }
        return nil unless row && rows[row].text == text
        start = rows[0...row].sum { |b| b.text.size + 1 }
        runs = BodyDisplay.runs(text)
        line = BodyDisplay.visible(text, runs)
        return nil if line.empty?
        line_spans = RichText.hide(RichText.slice(RichText.parse(json), start, start + text.size),
          runs.map { |(at, size)| {at, size} })
        links = rich_link_ranges(text, runs)
        size = @settings.font_size
        spans = [] of StyledSpan
        RichText.runs(line_spans, line.size).each do |(from, to, span)|
          if src = span.try(&.image_src)
            append_image_source(spans, src, "", size, rich_face(span), false)
            next
          end
          append_rich_run(spans, line, from, to, rich_color(span), size, links, rich_face(span))
        end
        wrapped_spans(spans, base)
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

      # --- the fence card (plan note 188, Q6b; note 254, L11) -------------
      #
      # A card whose line lies inside a fenced code block -- the opening
      # fence, a line of code, or the closing fence -- shows the WHOLE
      # block, highlighted as the reading view highlights it, with the
      # cited line tinted ("B, marked") and the language in the header.
      #
      # **Decided from the source note's parse, never the line alone**
      # (Paul, 2026-09-26 night). Read alone, a closing ```` ``` ```` and
      # a bare opener are the same text, and a line of code is prose; only
      # the note it sits in says which block it belongs to and what that
      # block's language is. So this parses the source note, once per card
      # per layout -- a layout the embed generation already re-runs when
      # any source moves.
      #
      # An indented code block is not a fence, and a card of one of its
      # lines keeps what it drew before: the line, read alone, as code.
      record EmbedFence, node : Markdown::Node, cited : Int32, source : SourceAlign::Source

      # The chip's box in a card header, against the header row's top: the
      # 12 px title is drawn from the row's top, and frame L6 puts the
      # chip 2 px above it, its label on the title's baseline.
      EMBED_CHIP_DY = -2

      # The fenced block `block` sits in, in `source`, or nil. `cited` is
      # the block's code line the reference names: -1 for the opening
      # fence and the code line count for the closing one.
      private def embed_fence(source : Burl::Note, block : Burl::Blocks::Block) : EmbedFence?
        return nil unless source.format == "markdown"
        line = @notes.blocks.of(source.id).index { |b| b.stable_id == block.stable_id }
        return nil unless line
        body = source.body
        starts = [0]
        body.each_char_with_index { |c, i| starts << i + 1 if c == '\n' }
        return nil unless at = starts[line]?
        text = SourceAlign::Source.new(body)
        node = fenced_block_at(Markdown.blocks(Markdown.parse(body)), at, text)
        return nil unless node
        opener = (starts.bsearch_index { |s| s > node.source_start } || starts.size) - 1
        EmbedFence.new(node, line - opener - 1, text)
      end

      # The fenced code block whose source range holds character `at`,
      # searched through every container (a fence in a list item is still
      # a fence).
      #
      # A container -- a list, a list item, a block quote -- carries no
      # source range of its own (`Markdown` sets one only on text, code
      # and markup), so it is searched through rather than skipped. It
      # was skipped, and a card of a fenced line in a list item drew the
      # line alone, as prose (plan 188's backlog,
      # `transclusion-embed-fence-in-list`).
      private def fenced_block_at(nodes : Array(Markdown::Node), at : Int32,
                                  text : SourceAlign::Source) : Markdown::Node?
        nodes.each do |node|
          if node.source_start < 0
            found = fenced_block_at(node.children, at, text)
            return found if found
            next
          end
          next if at < node.source_start || at >= node.source_end
          if Markdown.code_block?(node)
            return text.fence?(node.source_start, node.source_end) ? node : nil
          end
          if found = fenced_block_at(node.children, at, text)
            return found
          end
        end
        nil
      end

      # The card's body rows for a fence: every code line in the block's
      # own highlighting (tokenised from the block's first line, since a
      # `/* */` can open above the window), held to
      # `FenceWindow::MAX_ROWS` by `FenceWindow.window`, with a `⋯ N more lines`
      # row on each side that was cut and the cited line on
      # `Palette.embed_band_mark`.
      #
      # Rows are `{spans, x}` on `#embed_rows`' terms. A code row is
      # `STRUCT_INDENT_PX` in, as in the reading view; its first span is
      # pinned, because the tint before it is a pinned box and would
      # otherwise move the pen to its own right end.
      private def fence_card_rows(fence : EmbedFence, width : Int32) : Array({Array(StyledSpan), Int32})
        # Links laid over the highlighting as the source's own fence lays
        # them (#583, `#link_code_runs`), so a card's code row draws its
        # links as the source note does (plan 188 backlog). Each is recorded
        # below and keeps its `link` on `#embed_rows`' terms (`#card_link`).
        code = code_block_spans(fence.node, fence.source)
        from, to = FenceWindow.window(code.size, fence.cited)
        more = ->(n : Int32) do
          {[StyledSpan.new("⋯ #{n} more lines", Palette.muted, EMBED_HEADER_SIZE,
            x: 0, dy: EMBED_MORE_DY)], STRUCT_INDENT_PX}
        end
        rows = [] of {Array(StyledSpan), Int32}
        rows << more.call(from) if from > 0
        (from...to).each do |i|
          # Only the rows the window draws are recorded, and a span keeps its
          # `link` only where the source would follow it (`#card_link`).
          spans = code[i].map { |span| record_card_link!(span); span.copy_with(link: card_link(span)) }
          spans = [spans[0].copy_with(x: 0)] + spans[1..] unless spans.empty?
          if i == fence.cited
            spans.unshift(StyledSpan.new("", Palette.embed_band_mark, 0,
              x: EMBED_RULE_W - EMBED_TEXT_X - STRUCT_INDENT_PX,
              box: SpanBox.new(dy: 0, w: width - EMBED_RULE_W, h: ROW_HEIGHT)))
          end
          rows << {spans, STRUCT_INDENT_PX}
        end
        rows << more.call(code.size - to) if to < code.size
        rows
      end

      # `⋯ N more lines` on the code's baseline: 14 px into the row, where
      # a 12 px run drawn from the row's top would sit at 9.
      EMBED_MORE_DY = 5

      # Where the last card left its bottom margin row (`lines.size` just
      # after it), or -1. Written only here: `#markdown_lines` resets it
      # through `#forget_card_margin!` (`checks.burl-seams`, "app state is
      # written in one file").
      @md_card_margin_at = -1

      private def forget_card_margin! : Nil
        @md_card_margin_at = -1
      end

      # `StructuredKey`'s embed generation (app_body.cr), written only here
      # for the same rule; `#write_body!` (app.cr) and `#tick_embed!` call
      # `#embeds_moved!`.
      @embed_generation = 0_u64

      private def embeds_moved! : Nil
        @embed_generation += 1
      end
    end
  end
end
