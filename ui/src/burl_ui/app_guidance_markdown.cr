require "./app"

module Burl
  module UI
    # The guidance box's READ-ONLY rendering: its text as markdown
    # (ADR-0045).
    #
    # **Its own small walker, not `#markdown_lines`.** That method lays
    # out the note body and arms per-pass state the body's clicks,
    # tables, task boxes and copy all read back (`@md_source`,
    # `@md_table_index`, `@md_markup`, the task ordinals). Calling it for
    # the box would overwrite the body's state with the box's, one frame
    # at a time. What is shared is what has no such state:
    # `Markdown.parse`, `StyledSpan`/`StyledLine`, and `#wrap_rows`,
    # which is width-parameterised and face-aware.
    #
    # **Muted, by Paul's pick on wireframe W2 (option a).** Every run is
    # `Palette.muted`; markdown shows by weight, slant and layout. The
    # grey is what tells a reader the box is instructions for a model
    # and not the note. So headings are bold at EVERY level here, unlike
    # a note's h3 and below (`BOLD_HEADING_MAX_LEVEL`): that rule rests
    # on the heading colour, and in this box weight is the only signal a
    # heading has.
    #
    # **Hard line breaks** (ADR-0045 decision 4). A single newline ends
    # the line rather than joining the paragraph, so guidance written as
    # one rule per line reads exactly as it did before it was markdown,
    # and no existing guidance needed rewriting or re-accepting.
    #
    # **Links are text** (ADR-0045 decision 7): a link's label is drawn
    # and nothing is recorded to click, for the inversion argument
    # `#draw_guidance_section` gives.
    @[Part("window")]
    class App
      # Indent for a block quote and for a code block's lines, in pixels.
      GUIDANCE_BLOCK_INDENT = 12

      @guidance_rows_memo : {Array(String), Int32, Int32, Array(StyledLine)}? = nil

      # The box's reading rows for the guidance lines `own` at `width`,
      # memoised on both and on the font size: the section asks for these
      # several times a frame (its height, its scroll and its drawing).
      #
      # Keyed on `own`'s identity, not its text. The text was joined and
      # compared on every hit, which cost the length of the guidance on
      # each of those calls. `own` is the array `GuidanceView` was built
      # with, and nothing writes to it afterwards: a change to the
      # guidance builds a new view, and so a new array.
      def guidance_markdown_rows(own : Array(String), width : Int32) : Array(StyledLine)
        size = @settings.font_size
        if (memo = @guidance_rows_memo) && memo[0].same?(own) && memo[1] == width && memo[2] == size
          return memo[3]
        end
        text = own.join("\n")
        lines = [] of StyledLine
        # No blank row between blocks, as wireframe W2 was approved: the
        # box is capped at a third of the pane and a spacer row costs a
        # rule. A block's own layout -- a heading's weight, a list's
        # markers -- is what separates it.
        Markdown.blocks(Markdown.parse(text)).each do |block|
          guidance_block(lines, block, 0, width)
        end
        @guidance_rows_memo = {own, width, size, lines}
        lines
      end

      private def guidance_block(lines : Array(StyledLine), node : Markdown::Node,
                                 indent : Int32, width : Int32) : Nil
        size = @settings.font_size
        case
        when Markdown.heading?(node)
          guidance_wrap(lines, guidance_inline(node, Fonts::Face::Bold), indent, width)
        when Markdown.list?(node)
          guidance_list(lines, node, indent, width)
        when Markdown.code_block?(node)
          node.literal.chomp.split('\n').each do |code|
            lines << StyledLine.new([StyledSpan.new(code, Palette.muted, size)], indent + GUIDANCE_BLOCK_INDENT)
          end
        when node.type.block_quote?
          node.children.each do |child|
            guidance_block(lines, child, indent + GUIDANCE_BLOCK_INDENT, width)
          end
        when node.type.thematic_break?
          lines << StyledLine.new([StyledSpan.new("---", Palette.muted, size)], indent)
        when Markdown.table?(node)
          # A table as its rows of text, cells joined by a bar: the box is
          # a third of the pane wide at most, and a grid that narrow would
          # wrap every cell into illegibility.
          node.children.each do |row|
            cells = row.children.map { |cell| guidance_inline(cell, Fonts::Face::Regular).map(&.text).join }
            guidance_wrap(lines, [StyledSpan.new(cells.join(" | "), Palette.muted, size)], indent, width)
          end
        else
          guidance_wrap(lines, guidance_inline(node, Fonts::Face::Regular), indent, width)
        end
      end

      # A list's items, each marker hanging: the item's first line starts
      # with the marker at `indent`, and every other line of the item sits
      # at the marker's width in, under the item's text.
      private def guidance_list(lines : Array(StyledLine), list : Markdown::Node,
                                indent : Int32, width : Int32) : Nil
        size = @settings.font_size
        number = {list.list_start.to_i, 1}.max
        list.children.each do |item|
          next unless Markdown.list_item?(item)
          marker = if item.tasklist_item?
                     item.tasklist_item_checked? ? "[x] " : "[ ] "
                   elsif Markdown.ordered_list?(list)
                     "#{number}. "
                   else
                     "- "
                   end
          number += 1
          content_indent = indent + measure_text(marker, size)
          item_lines = [] of StyledLine
          item.children.each { |child| guidance_block(item_lines, child, content_indent, width) }
          item_lines << StyledLine.new([] of StyledSpan, content_indent) if item_lines.empty?
          first = item_lines[0]
          item_lines[0] = StyledLine.new([StyledSpan.new(marker, Palette.muted, size)] + first.spans, indent)
          lines.concat(item_lines)
        end
      end

      # A block's inline content as muted spans. Strong and emphasis are
      # a face, never a colour; code is its text; a link is its label; a
      # break of either kind ends the line (hard breaks).
      private def guidance_inline(node : Markdown::Node, face : Fonts::Face) : Array(StyledSpan)
        spans = [] of StyledSpan
        guidance_append_inline(spans, node, face)
        spans
      end

      private def guidance_append_inline(spans : Array(StyledSpan), node : Markdown::Node,
                                         face : Fonts::Face) : Nil
        size = @settings.font_size
        node.children.each do |child|
          case
          when child.type.text?, child.type.code?
            spans << StyledSpan.new(child.literal, Palette.muted, size, face: face)
          when Markdown.strong?(child)
            guidance_append_inline(spans, child, face.with_bold)
          when Markdown.emphasis?(child)
            guidance_append_inline(spans, child, face.with_oblique)
          when child.type.linebreak?, child.type.softbreak?
            spans << StyledSpan.new("", Palette.muted, size, hard_break: true)
          else
            # Links, images, strikethrough and anything else inline: their
            # text, in the face around them.
            guidance_append_inline(spans, child, face)
          end
        end
      end

      # The removal the box shows: the selected note's, while guidance is
      # enabled for the file. With the pin off the heading says disabled and
      # nothing is offered, as for a text.
      def guidance_removed : Burl::Guidance::Removed?
        return nil unless view = guidance_view
        view.enabled ? view.removed : nil
      end

      @guidance_removed_memo : {Array(StyledLine), Array(StyledLine)}? = nil

      # The rows under "GUIDANCE - removed": the text that was in force
      # here, as it read, struck through. No rows when this file no longer
      # holds that text: the heading stands alone. Memoised on the rows it
      # strikes, which are memoised themselves.
      def guidance_removed_rows(removed : Burl::Guidance::Removed) : Array(StyledLine)
        lines = removed.lines
        return [] of StyledLine if lines.nil? || lines.empty?
        _, _, w, _ = guidance_header_bounds
        rows = guidance_markdown_rows(lines, {w - 2 * GUIDANCE_PAD, 1}.max)
        if (memo = @guidance_removed_memo) && memo[0].same?(rows)
          return memo[1]
        end
        struck = rows.map do |row|
          StyledLine.new(row.spans.map { |span| span.copy_with(strike: true) }, row.indent)
        end
        @guidance_removed_memo = {rows, struck}
        struck
      end

      # The sentence above the text when a note's lines differ from its
      # stored text (Paul, DESIGN 2658: "the gray sentence above the
      # text").
      GUIDANCE_NOTICE_DIFFER = "Agents get this text. The editor opens different lines."
      # The sentence above lines that no stored text names.
      GUIDANCE_NOTICE_NOT_IN_FORCE = "This text is not in force. Save it again to accept it."

      # What the box says above its text, or nil when it has nothing to
      # say: the lines are the stored text, there is no guidance, or the
      # file's guidance is turned off and the heading says so. A stored
      # text with no lines says nothing either, since the editor opens
      # that text and not different lines.
      def guidance_notice : String?
        return nil unless view = guidance_view
        return nil unless view.enabled
        if view.standing.not_in_force?
          GUIDANCE_NOTICE_NOT_IN_FORCE
        elsif view.standing.lines_differ? && view.own_lines
          GUIDANCE_NOTICE_DIFFER
        end
      end

      # The notice as the frame carries it: the sentence while the box is
      # open and reading, "" when it is shut, is the editor, or has
      # nothing to say. The manifest's `guidance_notice`.
      def drawn_guidance_notice : String
        return "" unless guidance_shown? && @mode != Mode::EditGuidance
        guidance_notice || ""
      end

      @guidance_notice_memo : {String, Int32, Array(StyledLine)}? = nil
      @guidance_noticed_memo : {Array(StyledLine), Array(StyledLine), Array(StyledLine)}? = nil

      # The notice's rows: the sentence wrapped to the box in the
      # heading's size, then one blank row, which with the size is what
      # tells it from the muted text under it. No rows with no notice.
      # Memoised on the sentence and the width, as the text's rows are.
      def guidance_notice_rows : Array(StyledLine)
        notice = guidance_notice || return [] of StyledLine
        _, _, w, _ = guidance_header_bounds
        width = {w - 2 * GUIDANCE_PAD, 1}.max
        if (memo = @guidance_notice_memo) && memo[0].same?(notice) && memo[1] == width
          return memo[2]
        end
        rows = [] of StyledLine
        guidance_wrap(rows, [StyledSpan.new(notice, Palette.muted, GUIDANCE_FONT)], 0, width)
        rows << StyledLine.new([] of StyledSpan, 0)
        @guidance_notice_memo = {notice, width, rows}
        rows
      end

      # The height the notice's rows take, in pixels: none while the box
      # is the editor, which draws no notice.
      def guidance_notice_h : Int32
        return 0 if @mode == Mode::EditGuidance
        guidance_notice_rows.size * ROW_HEIGHT
      end

      # `text` under `notice`, as one list: the list the height, the
      # scroll and the drawing all count. `text` itself with no notice.
      # Memoised on both lists, each of which is memoised.
      private def guidance_under_notice(notice : Array(StyledLine), text : Array(StyledLine)) : Array(StyledLine)
        return text if notice.empty?
        if (memo = @guidance_noticed_memo) && memo[0].same?(notice) && memo[1].same?(text)
          return memo[2]
        end
        rows = notice + text
        @guidance_noticed_memo = {notice, text, rows}
        rows
      end

      # The read-only rows, drawn from `left`, `top` down: each span at its
      # own face, one after another along the row, in the row's indent.
      # Nothing is recorded as a link, which is what keeps links inert.
      def draw_guidance_reading(left : Int32, top : Int32) : Nil
        y = top
        guidance_scrolled_reading_rows.each do |line|
          drew_guidance_box_row!(line.spans.map(&.text).join)
          cx = left + line.indent
          line.spans.each do |span|
            # A run smaller than the text, the notice, sits in the middle of
            # its row as the heading does in its band.
            dy = {(@settings.font_size - span.size) // 2, 0}.max
            draw_text(span.text, cx, y + dy, span.size, span.color, span.face)
            # A struck run, the note pane's rule: one pixel, just above the
            # middle of the glyphs.
            Raylib.draw_rectangle(cx, y + span.size // 2, span_width(span), 1, span.color) if span.strike
            cx += span_width(span)
          end
          y += ROW_HEIGHT
        end
      end

      # One visual row of the guidance SOURCE while it is edited, in the
      # note editor's token colours (wireframe W3): `line` is the row's
      # text, `from` its first column in logical line `row`.
      #
      # **Colours, never faces.** The box wraps by measuring the regular
      # face (`#guidance_row_positions`), and the caret, the selection
      # band and a click all measure the same prefix of the same face. A
      # bold heading here would draw wider than it was wrapped and put
      # every caret on the row out of step with its glyphs. So the box
      # takes the note editor's colours and leaves its weights to the
      # note, where the wrap is face-aware.
      #
      # Each run is placed by measuring the row's PREFIX up to it, the rule
      # the band and the caret follow, so they land on the same pixels.
      def draw_guidance_source_row(line : String, row : Int32, from : Int32,
                                   left : Int32, y : Int32,
                                   tokens : Array(Array(BodyTokens::Token))) : Nil
        size = @settings.font_size
        at = 0
        (tokens[row]? || [] of BodyTokens::Token).each do |token|
          a = (token.start_col - from).clamp(0, line.size)
          b = (token.end_col - from).clamp(0, line.size)
          next if b <= a
          draw_text(line[at, a - at], left + measure_text(line[0, at], size), y, size, Palette.text) if a > at
          color = Palette.token_colors[token.kind]? || Palette.text
          draw_text(line[a, b - a], left + measure_text(line[0, a], size), y, size, color)
          at = b
        end
        draw_text(line[at..], left + measure_text(line[0, at], size), y, size, Palette.text) if at < line.size
      end

      private def guidance_wrap(lines : Array(StyledLine), spans : Array(StyledSpan),
                                indent : Int32, width : Int32) : Nil
        wrap_rows(spans, width - indent).each { |row| lines << StyledLine.new(row, indent) }
      end
    end
  end
end
