require "./app"
require "./app_structured_view"
require "./markdown"
require "./source_align"

module Burl
  module UI
    # Citations: an embed written INSIDE a sentence (plan note 188, slice 6;
    # frames C1-C4, approved by Paul 2026-09-26).
    #
    #     The page count moved when the store was rebuilt,![[A nested note::<id>|..]] and
    #
    # draws a superscript number where the reference sits and the cited
    # line as a card at the foot of the note, under a thin rule labelled
    # SOURCES. One reference, two renderings, chosen by position (the
    # plan's decision F): alone on its source line it is the card in place
    # (`app_embed.cr`), anywhere else it is this.
    #
    # ## Numbering
    #
    # Order of first appearance, restarted per note, and **one number per
    # line id**: the same line cited twice is one citation, one number at
    # both places and one card (C3). Deduped on the id alone, not on
    # `WikiLinks::Ref#identity`, because every citation is bound and a
    # transclude by definition -- so the id IS its identity here -- and the
    # first reference's label is the one the card shows when the line is
    # missing (C3's callout).
    #
    # The numbers are a pre-pass (`#citation_refs`) over the same parse the
    # layout walks, so the renderer, LINKS OUT and the CITATIONS section
    # all read one list: a marker's number and its card's number and its
    # CONTEXT row's number cannot disagree.
    #
    # ## Which references are citations
    #
    # A bound `![[...]]` in any text node of the host -- a paragraph, a
    # heading, a list item, a table cell -- **except** one that
    # `#embed_alone` makes a card, one inside an image's alt text (drawn as
    # alt text, not through `#append_text_with_links`), and one whose `!`
    # is escaped in the source (`\![[...]]`: cmark eats the backslash, so
    # the node's literal lies, and the raw source is asked instead, as
    # `#embed_alone` does). Never inside a card: a cited line that itself
    # cites draws its reference text, which is depth one (decision B).
    #
    # ## What a marker and a card do
    #
    # The marker's click scrolls to its card (`cite:<n>`); the card is the
    # slice-1 card with its number in the header, and is not selectable,
    # so the reading caret skips the whole foot (decision D) -- nothing in
    # it has a `src`. Hover on a marker names the source in the footer.
    @[Part("window")]
    class App
      # `cite:<n>` names, registered up front for `MAX_TODO_TOGGLES`'
      # reason: an action is a name, and the table is built before any body
      # is parsed. A citation past this is drawn and numbered, and its
      # marker is inert.
      MAX_CITATIONS = 64

      # The row under the foot's rule: 12px, muted, as C1 draws it.
      SOURCES_LABEL = "SOURCES"

      # How far above the SOURCES label the rule sits, inside the blank
      # row before it: C1 draws it 8px above the label's glyphs.
      SOURCES_RULE_LIFT = 8

      def self.citation_action(number : Int32) : String
        "cite:#{number}"
      end

      # One citation of the laid-out or listed note: its number and the
      # first reference that named its line.
      record Citation, number : Int32, ref : Burl::WikiLinks::Ref do
        def line_id : String
          ref.id.not_nil!
        end
      end

      # Every citation in `source`, numbered, for anything that lists them
      # outside a layout pass -- CONTEXT's CITATIONS and LINKS OUT. Empty
      # for a body with no `![[`, without parsing it.
      def citations_of(source : String) : Array(Citation)
        return [] of Citation unless source.includes?("![[")
        citation_refs(Markdown.parse(source), source, SourceAlign::Source.new(source))
      end

      # The pre-pass: the citations of an already-parsed `document`, in
      # order of first appearance. `aligned` is `source` as a
      # `SourceAlign::Source`, which the layout pass already holds.
      private def citation_refs(document : Markdown::Node, source : String,
                                aligned : SourceAlign::Source) : Array(Citation)
        found = [] of Citation
        return found unless source.includes?("![[")
        seen = Set(String).new
        walk_citations(document, source, aligned) do |ref|
          id = ref.id.not_nil!
          found << Citation.new(found.size + 1, ref) if seen.add?(id)
        end
        found
      end

      private def walk_citations(node : Markdown::Node, source : String, aligned : SourceAlign::Source,
                                 &block : Burl::WikiLinks::Ref ->) : Nil
        children = node.children
        paragraph = Markdown.paragraph?(node)
        children.each_with_index do |child, i|
          next if child.type.image?
          next if paragraph && embed_alone(children, i, source)
          if child.type.text?
            citation_site_refs(child, source, aligned).each { |(ref, _)| block.call(ref) }
          else
            walk_citations(child, source, aligned, &block)
          end
        end
      end

      # The references in one text node that are citations, each with the
      # offset in the node's literal where its marker starts.
      #
      # **The raw source decides, not the literal.** cmark consumes escapes,
      # so a literal can say the opposite of the source in both directions:
      # `\![[...]]` reaches it as `![[...]]` (reads live, is escaped) and
      # `\\![[...]]` as `\![[...]]` (reads escaped, is live -- the backslash
      # is the escaped one). So the SOURCE LINE is rescanned from its start,
      # as `#embed_alone` rescans it, because a text node can begin just
      # after the backslash (`**b**\![[...]]`, a hard break) and a scan from
      # the node's own start would never see it. The support seat predicted
      # both, 2026-09-26; `citation-escaped` renders them.
      #
      # **Matched by position, not by id or by count.** Each literal ref is
      # mapped to the source through `SourceAlign` -- the reading caret's
      # own map from a drawn character to the one it came from, which
      # already knows an escape's backslash is removed -- and paired with
      # the raw ref whose `[[` is at that offset. Asking "is this id an embed
      # anywhere on the line" confirmed an escaped reference whenever a real
      # one to the same line sat beside it; asking "do the two lists have
      # the same length" dropped every citation in a node the moment a
      # link's text half carried markup (`[[Getting **started**::id]]` is
      # one ref in the source and none in any single literal, cmark splits
      # it at the bold) -- the seat's two predictions, 2026-09-26, rendered
      # by `citation-escaped` and `citation-markup-links`. A literal ref with
      # no raw partner is dropped alone. Where cmark gave no source range
      # the literal is trusted, as `#embed_alone` trusts it.
      #
      # A live reference the literal reads as escaped (the even run) starts
      # at its `!`, one before the literal's `[[`, so its marker replaces the
      # `!` too and the escaped backslash stays drawn.
      private def citation_site_refs(node : Markdown::Node, source : String,
                                     aligned : SourceAlign::Source,
                                     partners = source_partners(node, source, aligned)) : Array({Burl::WikiLinks::Ref, Int32})
        refs = Burl::WikiLinks.extract(node.literal).select(&.bound?)
        found = [] of {Burl::WikiLinks::Ref, Int32}
        return found if refs.empty?
        return refs.select(&.transclude).map { |ref| {ref, ref.start} } unless partners
        refs.each do |ref|
          raw = partners[ref.start]?
          next unless raw && raw.transclude
          found << {ref, ref.transclude ? ref.start : ref.start - 1}
        end
        found
      end

      # Each wikilink in `node`'s literal, by where it starts there, paired
      # with the raw ref in the source it was drawn from -- `#citation_site_refs`'
      # pairing, for every link rather than only the bound ones, because the
      # raw ref is the one that knows its kind (an escaped `\![[...]]` is a
      # plain link there and an embed in the literal). nil when cmark gave
      # the node no source range, which is when nothing can be paired; a
      # literal ref with no raw partner is simply absent.
      private def source_partners(node : Markdown::Node, source : String,
                                  aligned : SourceAlign::Source) : Hash(Int32, Burl::WikiLinks::Ref)?
        refs = Burl::WikiLinks.extract(node.literal)
        partners = {} of Int32 => Burl::WikiLinks::Ref
        return partners if refs.empty?
        a, b = node.source_start, node.source_end
        return nil unless a >= 0 && b > a && b <= source.size
        line_start = a > 0 ? (source.rindex('\n', a - 1).try(&.+(1)) || 0) : 0
        # Every raw ref on the line up to this node's end, by where its `[[`
        # opens in the source.
        opens = {} of Int32 => Burl::WikiLinks::Ref
        Burl::WikiLinks.extract(source[line_start...b]).each do |raw|
          opens[line_start + raw.start + (raw.transclude ? 1 : 0)] = raw
        end
        offsets = SourceAlign.align(node.literal, aligned, a, b)
        refs.each do |ref|
          at = offsets[ref.start + (ref.transclude ? 1 : 0)]?
          raw = at.try { |offset| opens[offset]? }
          partners[ref.start] = raw if raw
        end
        partners
      end

      # --- the layout pass's half -----------------------------------------

      # This pass's citations, by line id, armed by `#arm_citations!` at the
      # top of `#markdown_lines` and read by `#append_text_with_links`.
      @md_citations = [] of Citation
      @md_citation_numbers = {} of String => Int32
      # The text node being drawn's citations, by where the literal's ref
      # starts, each with where its marker starts: set around each text node
      # by `#with_citation_site`, nil everywhere else -- inside a card, in a
      # code span, in an image's alt. By position, so an escaped reference
      # beside a real one to the same line is not drawn as a marker.
      @md_cite_here : Hash(Int32, Int32)? = nil
      # The text node being drawn's links, each by where it starts in the
      # literal, paired with its raw source ref (`#source_partners`): set by
      # `#with_citation_site` on every text node, a card's included (against
      # the card's own text), nil elsewhere. What `#reading_dangling?` asks first.
      @md_source_refs : Hash(Int32, Burl::WikiLinks::Ref)? = nil
      # The row of each card's header in the last layout, by number: where
      # `#scroll_to_citation!` goes.
      @citation_card_rows = {} of Int32 => Int32
      # The citation under the pointer, for the footer; nil when none.
      @citation_hover : Citation? = nil

      private def arm_citations!(document : Markdown::Node, source : String) : Nil
        @md_citations = citation_refs(document, source, @md_align_source)
        @md_citation_numbers = @md_citations.to_h { |c| {c.line_id, c.number} }
        @md_cite_here = nil
        @citation_card_rows = {} of Int32 => Int32
      end

      # Runs `block` with `node`'s citations, and its links' source partners,
      # armed for `#append_text_with_links`, and disarms them after.
      #
      # Inside a card too, for the links (P1 inside a card, plan 188's
      # backlog): `#embedded_block_lines` swaps `@md_source` and
      # `@md_align_source` to the card's own text, the text its node was
      # parsed from, so a card's links pair with their raw refs there as the
      # host's do in the host's. A live embed beside a dead plain link of
      # its pair then draws live against the source's dangling set. Never
      # the citations: a card draws no markers.
      private def with_citation_site(node : Markdown::Node, &) : Nil
        partners = source_partners(node, @md_source, @md_align_source)
        @md_source_refs = partners
        unless @md_embedding || @md_citations.empty?
          @md_cite_here = citation_site_refs(node, @md_source, @md_align_source, partners).to_h { |(ref, from)| {ref.start, from} }
        end
        begin
          yield
        ensure
          @md_cite_here = nil
          @md_source_refs = nil
        end
      end

      # Is this reading-view link (or citation) dangling? Asked of its raw
      # source partner exactly when there is one (burl-ff's P1 and P2, plan
      # 188): the partner's `transclude` is the source's, so an escaped
      # `\![[...]]` is matched as the plain link it is and a live embed only
      # against embeds -- `#dangling_link?`'s `exact`, which the source view
      # has passed since lane-p1. With no partner (no source range,
      # a ref cmark split) it is the default, asymmetric question.
      # The ref a reading-view link span carries: its raw source partner
      # where it has one, so everything later asked of the span -- the
      # manifest's recorder, the hover hand, a click -- asks of the ref its
      # colour was decided by. Here rather than inline because
      # app_markdown.cr sits at `checks.burl-shape`'s 500 lines.
      private def reading_link(ref : Burl::WikiLinks::Ref) : Burl::WikiLinks::Ref
        @md_source_refs.try(&.[ref.start]?) || ref
      end

      private def reading_dangling?(ref : Burl::WikiLinks::Ref) : Bool
        if raw = @md_source_refs.try(&.[ref.start]?)
          dangling_link?(raw, exact: true)
        else
          dangling_link?(ref)
        end
      end

      # Where the text before `ref` ends: its start, or one before it for a
      # citation whose `!` the literal reads as escaped (the even run).
      private def citation_lead(ref : Burl::WikiLinks::Ref) : Int32
        @md_cite_here.try(&.[ref.start]?) || ref.start
      end

      # The marker for `ref`, or nil when `ref` is not a citation here.
      # About two thirds of the body face and drawn at the row's top, which
      # is what raises it: every glyph in this view is drawn from the top
      # of its row, so a smaller face sits higher against its neighbours'
      # baseline without the engine learning a vertical offset.
      private def citation_marker(ref : Burl::WikiLinks::Ref, size : Int32) : StyledSpan?
        return nil unless (here = @md_cite_here) && (id = ref.id) && here.has_key?(ref.start)
        return nil unless number = @md_citation_numbers[id]?
        color = reading_dangling?(ref) ? Palette.link_dangling : Palette.link
        action = number <= MAX_CITATIONS ? App.citation_action(number) : nil
        StyledSpan.new(number.to_s, color, citation_marker_size(size), action: action, cite: number)
      end

      private def citation_marker_size(size : Int32) : Int32
        {(size * 2 + 2) // 3, Settings::MIN_FONT_SIZE}.max
      end

      # One text node of the markdown producer (`#append_inline_nodes`): its
      # text with its links and its citations' markers, then the source
      # offset of each drawn character (#476) -- skipping the markers, whose
      # digits are not in the source and would otherwise be aligned onto a
      # digit of the id each one replaces. Here rather than in that arm so
      # the producer stays under `checks.burl-shape`'s 500 lines.
      private def append_text_node(spans : Array(StyledSpan), node : Markdown::Node,
                                   color : Raylib::Color, size : Int32,
                                   face : Fonts::Face, strike : Bool) : Nil
        first = spans.size
        with_citation_site(node) do
          append_text_with_links(spans, node.literal, color, size, face, strike)
        end
        drawn = (first...spans.size).reject { |i| citation_marker?(spans[i]) }
        if drawn.size == spans.size - first
          attach_source(spans, first, node)
        elsif node.source_start >= 0
          attach_source(spans, drawn, node.source_start, node.source_end)
        end
      end

      # Is this span a marker? What `#attach_source` leaves out, since a
      # marker's digit is not in the source and would otherwise be aligned
      # onto a digit of the id it replaces.
      private def citation_marker?(span : StyledSpan) : Bool
        !span.cite.nil?
      end

      # Every marker the body pane drew this frame, in draw order, and
      # whether it was drawn dangling -- the manifest's `citation_markers`.
      # A marker is not a body link (its span carries an action, not a
      # ref), so `body_links_dangling` cannot see it, and a golden sees its
      # colour without naming it: before this, only the golden pinned P1's
      # reading-view half (plan 188's backlog). Read off the colour the
      # span was GIVEN, as `#record_card_link!` reads a card's link,
      # because the colour is the thing a marker gets wrong. Every marker,
      # one past `MAX_CITATIONS` too, by its `cite` (burl-ff's F1).
      record DrawnMarker, number : Int32, dangling : Bool
      @drawn_citation_markers = [] of DrawnMarker

      def drawn_citation_markers : Array(DrawnMarker)
        @drawn_citation_markers
      end

      # Called where `@drawn_body_links` is cleared, every body frame.
      private def forget_citation_markers! : Nil
        @drawn_citation_markers.clear
      end

      # Called from `#draw_structured` for every span it draws.
      private def record_citation_marker!(span : StyledSpan) : Nil
        return unless number = span.cite
        @drawn_citation_markers << DrawnMarker.new(number, span.color == Palette.link_dangling)
      end

      # The foot: a blank row, a blank row carrying the rule, the SOURCES label, and the
      # cards in number order. Nothing for a note with no citations, so a
      # note with block embeds only has no foot (C2's callout).
      private def append_sources_foot(lines : Array(StyledLine)) : Nil
        return if @md_citations.empty?
        width = {body_text_width, 1}.max
        lines << StyledLine.new([] of StyledSpan, 0)
        rule = StyledSpan.new("", md_table_column_color, 0, x: 0,
          box: SpanBox.new(dy: ROW_HEIGHT - SOURCES_RULE_LIFT, w: width, h: 1))
        lines << StyledLine.new([rule], 0)
        lines << StyledLine.new([StyledSpan.new(SOURCES_LABEL, Palette.muted, EMBED_HEADER_SIZE)], 0)
        @md_citations.each do |citation|
          @citation_card_rows[citation.number] = append_embed_card(lines, citation.ref, 0, citation.number)
          lines << StyledLine.new([] of StyledSpan, 0)
        end
      end

      # --- gestures ---------------------------------------------------------

      # A marker's click, or a CITATIONS row's: scroll the body so the
      # card's top margin is the first row. Clamped by the scrollbar, so a
      # foot already on screen does not move. Nothing while editing: the
      # source view draws no foot to go to.
      def scroll_to_citation!(number : Int32) : Nil
        return unless lines = structured_body_lines
        return unless row = @citation_card_rows[number]?
        # Sized first, as `#draw_structured` sizes it every frame: before the
        # first frame (a scripted click) the bar still holds 0 rows, and
        # `#scroll_to` clamps against what it holds.
        @body_scroll.update(lines.size, body_visible_rows)
        @body_scroll.scroll_to({row - 1, 0}.max)
      end

      # The marker under the pointer this frame, from
      # `#update_body_link_cursor`: remembers the citation it names, for
      # the footer.
      private def note_citation_hover(number : Int32?) : Nil
        @citation_hover = number ? @md_citations.find { |c| c.number == number } : nil
      end

      # The number of the citation marker at the point, or nil. Asked of
      # the marker's own number (`StyledSpan#cite`), not its `cite:<n>`
      # action, so a marker past `MAX_CITATIONS` -- drawn, numbered and
      # inert, with no action, no click and no hand -- still names its
      # source in the footer as every other marker does (plan 188's
      # backlog; burl-coordinator, 2026-11-20).
      private def citation_marker_at(px : Int32, py : Int32) : Int32?
        return nil unless in_body_pane?(px, py) && (lines = structured_body_lines)
        structured_span_at(lines, px, py) { |span| !span.cite.nil? }.try(&.cite)
      end

      # `A nested note` while the pointer is on its marker; the title as
      # written, and `line missing`, when the line is gone. First in the
      # footer's chain beside the drag status: both are the hand, now.
      private def citation_hover_text : String?
        return nil unless citation = @citation_hover
        line = citation.ref.id.try { |id| @notes.blocks.find(id) }
        source = line.try { |b| @notes.find(b.note_id) }
        source ? "#{citation.number}  #{source.title}" : "#{citation.number}  #{citation.ref.target} - line missing"
      end

      # --- CONTEXT: CITATIONS (C4) -------------------------------------------

      # This note's citations as CONTEXT lists them: computed on
      # `#refresh_dangling_links!`'s clock, from the same pre-pass, so the
      # numbers are the markers' numbers. `source` is nil when the line is
      # gone.
      record CitationRow, number : Int32, line_id : String, title : String, source : Note?

      @citation_rows = [] of CitationRow

      private def refresh_citation_rows!(text : String) : Nil
        @citation_rows = citations_of(text).map do |citation|
          source = @notes.blocks.find(citation.line_id).try { |b| @notes.find(b.note_id) }
          CitationRow.new(citation.number, citation.line_id, source.try(&.title) || citation.ref.target, source)
        end
      end

      private def forget_citation_rows! : Nil
        @citation_rows = [] of CitationRow
      end

      # Only when the note has inline references (C4's callout).
      def citations_section_visible? : Bool
        !@citation_rows.empty?
      end

      def citations_section : ContextSection
        context_section("context.citations", "CITATIONS", @citation_rows.size,
          bound: context_row_bound("context.citations"))
      end

      # After LINKS OUT -- and after ANNOTATIONS when that is drawn (plan
      # 185 slice 3, app_annotations_context.cr) -- and the top of
      # whatever followed LINKS OUT before.
      def context_citations_top : Int32
        context_after_annotations_top
      end

      # Where the REFLOW / EXTENSION / TODO slot starts: under CITATIONS
      # when it is drawn, where CITATIONS would be otherwise.
      def context_after_citations_top : Int32
        top = context_citations_top
        return top unless citations_section_visible?
        top + citations_section.height(ROW_HEIGHT) + CONTEXT_SECTION_GAP
      end

      # `1  A nested note`: the number in bold link ink, the title in row
      # ink, as C4 draws them; a missing line's row dimmed, with its number
      # in `link_dangling`, as LINKS OUT dims one (C2).
      @drawn_citations = [] of String

      private def draw_citations_section(x : Int32) : Nil
        @drawn_citations.clear
        return unless citations_section_visible?
        section = citations_section
        y = context_citations_top
        if context_band_visible?(y, ROW_HEIGHT)
          draw_context_row(x, y, section.header_text, context_section_color, CONTEXT_SECTION_FONT_SIZE)
        end
        return if section.collapsed?
        @citation_rows.first(section.shown_rows).each do |row|
          y += ROW_HEIGHT
          break if y >= content_h
          next unless context_band_visible?(y, ROW_HEIGHT)
          @drawn_citations << draw_citation_row(x, y, row)
        end
        draw_context_overflow_row(x, y + ROW_HEIGHT, section)
      end

      private def draw_citation_row(x : Int32, y : Int32, row : CitationRow) : String
        size = CONTEXT_FONT_SIZE
        top = y + (ROW_HEIGHT - size) // 2
        number = "#{row.number}  "
        live = !row.source.nil?
        draw_text(number, x + CONTEXT_PAD, top, size, live ? Palette.link : Palette.link_dangling, Fonts::Face::Bold)
        indent = measure_text(number, size, Fonts::Face::Bold)
        title = live ? row.title : "#{row.title} (line missing)"
        width = {context_row_width(x) - indent, 0}.max
        drawn = Footer.truncate(title, width) { |s| measure_text(s, size) }
        draw_text(drawn, x + CONTEXT_PAD + indent, top, size, live ? context_text_color : context_section_color)
        "#{number}#{drawn}"
      end

      def drawn_citations : Array(String)
        @drawn_citations
      end

      # Which CITATIONS row is under the pointer, as its citation's number.
      def citation_row_at(px : Int32, py : Int32) : Int32?
        return nil unless citations_section_visible?
        section = citations_section
        return nil if section.collapsed?
        index = context_list_row_at(context_citations_top, section.shown_rows, px, py)
        index.try { |i| @citation_rows[i]?.try(&.number) }
      end
    end
  end
end
