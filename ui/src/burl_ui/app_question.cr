require "./app"
# Plan 1009's boards: their heading is drawn here (`#append_heading`).
require "./app_board"
require "./question_tag"

module Burl
  module UI
    class App
      # Plan 308, slice 3: a question's controls in the reading view.
      #
      # A heading marked `{single}` or `{multi}` over a checkbox list is
      # one question (burl-md). This file draws it as frames Q1-Q3 (and
      # Q5a/c/d/e) on plan 308 show: the marker hidden behind a muted
      # tag, `( )`/`(o)` for `{single}`, `[ ]`/`[x]` for `{multi}`, a
      # `___` item as an underline field, and unchosen options muted once
      # the question is answered. A click on an option is
      # `#answer_question!` (app_markdown_tasks.cr); a click on a field
      # opens an inline editor here, on the table-cell editor's shape
      # (app_table_cell.cr): Enter commits, Escape cancels, a click
      # elsewhere commits.
      #
      # **Every write goes through `BurlMd.answer`**, never
      # `MarkdownFlush`: an answer line stays `- [x] Option A` (plan 308,
      # "question items are never adopted"). One answer is one undo step
      # (`TextEditor#replace_lines`), however many rows it moves.

      # How many fields a note's questions can name. A field's action is
      # its ordinal among every field in the body, in document order,
      # bounded like `MAX_TABLE_CELLS`: past it a field draws and is not
      # interactive.
      MAX_QUESTION_FIELDS = 64

      # The underline a field draws on, as frame Q1 measures it.
      QUESTION_FIELD_W = 220
      # The gap between the editor's left edge and its text, and the
      # hint under it (frames Q3b, Q3c).
      QUESTION_EDITOR_PAD = 4
      QUESTION_HINT       = "Enter saves - Esc cancels"

      # This pass's questions, keyed by 0-based body line: a heading's
      # line, and an item's. Armed by `#arm_questions!` for every
      # `#markdown_lines` pass, as `#arm_citations!` arms its numbers.
      @md_question_heads = {} of Int32 => BurlMd::Question
      @md_question_items = {} of Int32 => {BurlMd::Question, Int32}
      # Every field's line, in document order: an ordinal is an index.
      @md_question_fields = [] of Int32
      # Each question's ordinal in the body, by its heading line: what a
      # "mark stale" or "reopen" link names (plan 1303).
      @md_question_ordinals = {} of Int32 => Int32
      # The other way round: each ordinal's heading line and title as this
      # pass drew them, which a link's click must still find
      # (`#mark_question_stale!`).
      @md_question_drawn = {} of Int32 => {Int32, String}
      # Each field's question (heading line and title) and its index in that
      # question, by the field's ordinal, as this pass drew them: what a
      # click on `question-field:N` must still find (plan 308 backlog).
      @md_question_fields_drawn = [] of {Int32, String, Int32}
      # The note those fields were drawn for; nil until a pass draws one.
      @md_question_fields_drawn_note : Int64? = nil

      # The focused field, by ordinal, with its editor and the note it
      # belongs to -- `@table_cell`'s three, for its reasons.
      @question_field : Int32?
      @question_field_editor : RaylibWidgets::TextEditor?
      @question_field_note_id : Int64?

      def self.question_field_action(ordinal : Int32) : String
        "question-field:#{ordinal}"
      end

      def question_field_focused? : Bool
        !@question_field.nil?
      end

      def question_field_text : String?
        @question_field_editor.try &.text
      end

      def question_field_caret : Int32?
        @question_field_editor.try &.cursor.col
      end

      # What a `#markdown_lines` pass reads off the whole note before it
      # draws a block: slice 6's citation numbers (app_citations.cr), plan
      # 308's questions, and plan 1009's boards (app_board.cr). One call, so
      # that pass stays one line per concern.
      private def arm_markers!(document : Markdown::Node, source : String) : Nil
        arm_citations!(document, source)
        arm_questions!(source)
        arm_boards!(source)
      end

      private def arm_questions!(source : String) : Nil
        @md_question_heads = {} of Int32 => BurlMd::Question
        @md_question_items = {} of Int32 => {BurlMd::Question, Int32}
        @md_question_fields = [] of Int32
        @md_question_ordinals = {} of Int32 => Int32
        @md_question_drawn = {} of Int32 => {Int32, String}
        @md_question_fields_drawn = [] of {Int32, String, Int32}
        @md_question_fields_drawn_note = @body_note_id
        BurlMd.questions(source).each_with_index do |q, ordinal|
          @md_question_heads[q.line] = q
          @md_question_ordinals[q.line] = ordinal
          @md_question_drawn[ordinal] = {q.line, q.title}
          q.items.each_with_index do |item, i|
            @md_question_items[item.line] = {q, i}
            next unless item.field? || item.filled?
            @md_question_fields << item.line
            @md_question_fields_drawn << {q.line, q.title, i}
          end
        end
      end

      # The question whose heading `node` is, in this pass; nil inside an
      # embed card, which draws another note's line as that note has it.
      #
      # A heading carries no line of its own (`Markdown::Node` keeps three
      # source positions and argues against a fourth), so it is read off
      # its first text's `source_start`, the character offset #476 put
      # there, counted into lines of `@md_source`.
      private def question_at_heading(node : Markdown::Node) : BurlMd::Question?
        return nil if @md_embedding || @md_question_heads.empty?
        start = first_source_start(node)
        return nil unless start && start >= 0
        @md_question_heads[@md_source[0, start].count('\n')]?
      end

      private def first_source_start(node : Markdown::Node) : Int32?
        return node.source_start if node.source_start >= 0
        node.children.each do |child|
          if found = first_source_start(child)
            return found
          end
        end
        nil
      end

      # The question item on 1-based tasklist line `line`, or nil.
      private def question_item_at(line : Int32) : {BurlMd::Question, Int32}?
        return nil if @md_embedding || line <= 0
        @md_question_items[line - 1]?
      end

      # `node` without its `{single}` / `{multi}` marker, stale or not: the
      # reading view hides it (plan 308, ruled 2026-10-04) and the source
      # view keeps it. burl-md only reads a marker that ends the heading's last text
      # node, so that node is the only one touched; anything else comes
      # back unchanged rather than half-cut.
      private def without_question_marker(node : Markdown::Node) : Markdown::Node
        last = node.children.last?
        return node unless last && last.type.text?
        cut = last.literal.sub(/[ \t]*\{(?:single|multi)(?: stale)?\}\z/, "")
        return node if cut == last.literal
        kids = node.children.dup
        kids[-1] = last.with_literal(cut)
        node.with_children(kids)
      end

      # The muted tag that stands in for the marker (frame Q1): what the
      # question asks for, and once read so, whether it is answered. The
      # words are `QuestionTag`'s, which a search result row shares.
      private def question_tag(q : BurlMd::Question) : String
        QuestionTag.text(q)
      end

      # The widest `#question_tag` can be for this question, whatever
      # its state.
      private def question_tag_longest(q : BurlMd::Question) : String
        QuestionTag.longest(q)
      end

      # A heading, for `#append_block`: a question's with its marker hidden
      # and its tag after it, a board's the same way with the board under
      # it (plan 1009, app_board.cr), any other exactly as before.
      private def append_heading(lines : Array(StyledLine), node : Markdown::Node,
                                 heading_size : Int32, face : Fonts::Face, indent : Int32) : Nil
        if board = board_at_heading(node)
          spans = inline_spans(without_board_marker(node), Palette.heading, heading_size, face: face)
          append_tagged_heading(lines, spans, "board", "board", heading_size, indent)
          defer_board(lines, board, indent)
        elsif named = named_table_at_heading(node)
          # A `{table}` heading (RL9a): its marker hidden, as a board's is
          # (Paul, REVIEW 2792 Q5); with no table under it, Q2's sentence,
          # muted, as an empty board's is drawn (BR7).
          append_wrapped(lines, inline_spans(without_board_marker(node), Palette.heading, heading_size, face: face), indent)
          unless named.table
            append_wrapped(lines, [StyledSpan.new("#{named.name} has no table under it.", Palette.muted, @settings.font_size)], indent)
          end
        elsif question = question_at_heading(node)
          spans = inline_spans(without_question_marker(node), Palette.heading, heading_size, face: face)
          # A stale question draws in the muted gray, heading and all (plan
          # 1303, frame S3-stale-question-reopen-on-hover-r2).
          spans = spans.map { |s| s.color == Palette.heading ? s.copy_with(color: Palette.muted) : s } if question.state.stale?
          append_question_heading(lines, spans, question, heading_size, indent)
        else
          append_wrapped(lines, inline_spans(node, Palette.heading, heading_size, face: face), indent)
        end
      end

      # One of a question's options, for `#append_list`, which hands it
      # here before its hide-done filter: **an option is never hidden**
      # (coordinator ruling on plan 308, 2026-10-05). It is not a task
      # (slice 2), and a ticked one is the answer, which Q2 draws.
      #
      # A field draws its own line (`#append_question_field`). A choice
      # draws as `#append_list` draws a box -- its words through the
      # inline renderer, so markup in an option still renders, with
      # #309's adoption stamp hidden the same way (a pre-slice-2 burl
      # stamped Paul's first answers) -- under `( )`/`(o)` or `[ ]`/`[x]`,
      # and muted once the question is answered and it was not chosen.
      # Its click is the box's `todo-toggle:N`, which `#answer_question!`
      # routes through `BurlMd.answer`.
      private def append_question_option(lines : Array(StyledLine), item : Markdown::Node,
                                         found : {BurlMd::Question, Int32}, indent : Int32) : Nil
        q, qi = found
        option = q.items[qi]
        size = @settings.font_size
        marker = question_marker(q, option)
        content_indent = indent + measure_text(marker, size)
        line = item.tasklist_item_line
        action = @md_task_ordinals[line - 1]?.try { |t| App.todo_toggle_action(t) }
        # A stale question's options and fields do nothing when clicked
        # (plan 1303, frame S3-stale-question-reopen-on-hover-r2).
        action = nil if q.state.stale?
        if option.field? || option.filled?
          append_question_field(lines, q, option, marker, action, size, indent)
          item.children.each { |child| append_list(lines, child, content_indent) if Markdown.list?(child) }
          return
        end
        first_line = lines.size
        children = item.children
        if (raw = @md_source_lines[line - 1]?) && (hidden = Burl::MarkdownDisplay.hidden(raw)) &&
           (shown = Markdown.without_run(item, hidden.at, hidden.run))
          children = shown
        end
        muted = question_item_muted?(q, option)
        children.each do |child|
          if Markdown.list?(child)
            append_list(lines, child, content_indent)
          else
            from = lines.size
            append_block(lines, child, content_indent)
            (from...lines.size).each { |k| lines[k] = lines[k].copy_with(spans: mute_spans(lines[k].spans)) } if muted
          end
        end
        marker_span = StyledSpan.new(marker, q.state.stale? ? Palette.muted : Palette.marker, size, action: action)
        if head = lines[first_line]?
          lines[first_line] = StyledLine.new([marker_span] + head.spans, indent)
        else
          lines << StyledLine.new([marker_span], indent)
        end
      end

      # The gap between a heading's words and its tag (frame Q1's `dx`).
      QUESTION_TAG_GAP = 10

      # The words of a question's hover link (plan 1303, frames S2-r2 and
      # S3-r2), and the longer of the two, which every question's row holds
      # room for.
      QUESTION_STALE_LINK   = "mark stale"
      QUESTION_REOPEN_LINK  = "reopen"
      QUESTION_LINK_LONGEST = QUESTION_STALE_LINK

      # How many questions in a note can carry a link: a link's action is
      # its question's ordinal, bounded as `MAX_QUESTION_FIELDS` is.
      MAX_QUESTION_LINKS = 64

      def self.question_stale_action(ordinal : Int32) : String
        "question-stale:#{ordinal}"
      end

      def self.question_reopen_action(ordinal : Int32) : String
        "question-reopen:#{ordinal}"
      end

      # A script cannot move the pointer, so `question-hover:N` pins the
      # pointer on question N's heading row (`#hovered_row?`).
      @question_hover_pinned : Int32? = nil

      def pin_question_hover!(ordinal : Int32?) : Nil
        @question_hover_pinned = ordinal
      end

      # Is the pointer on the row a `hover_key` span was placed on, at *y*?
      # A pinned key answers alone; otherwise the pointer's last position,
      # which `#update_body_link_cursor` keeps (nil under a modal or while
      # editing), within the body pane and the row's band.
      private def hovered_row?(key : Int32, y : Int32) : Bool
        if pinned = @question_hover_pinned
          return pinned == key
        end
        point = @row_hover_point || return false
        px, py = point
        in_body_pane?(px, py) && py >= y && py < y + ROW_HEIGHT
      end

      # Closes question *ordinal* as stale, or reopens it, as one undo step:
      # the click on its "mark stale" or "reopen" link (plan 1303, slice 3).
      # Only an unanswered question can be closed, and only a heading that
      # carries the word can be reopened, which is when the link is drawn.
      def mark_question_stale!(ordinal : Int32, stale : Bool) : Nil
        return if read_only? || archived_selection?
        before = body_text
        question = BurlMd.questions(before)[ordinal]? || return
        # The link names a question by its place among the note's questions.
        # A write since the frame that drew it (an agent's edit, a drain)
        # can move another question into that place, so the click acts only
        # while the place still holds the heading that was drawn
        # (burl-support's F1, 2026-11-16).
        drawn = @md_question_drawn[ordinal]? || return
        return unless {question.line, question.title} == drawn
        return if stale && !question.state.unanswered?
        return if !stale && !question.stale_marked?
        edits = begin
          BurlMd.mark_stale(before, question, stale)
        rescue BurlMd::Error
          return
        end
        write_question_edits!(before, edits)
      end

      # A question's heading: its words wrapped as any heading's are,
      # then the tag after them -- on the last row when it fits, on a row
      # of its own when it does not. The tag is placed after the wrap
      # rather than wrapped with the words, because the wrap splits text
      # at whitespace and `pick one - answered` broken across two rows
      # reads as two labels.
      private def append_question_heading(lines : Array(StyledLine), spans : Array(StyledSpan),
                                          q : BurlMd::Question, heading_size : Int32, indent : Int32) : Nil
        # Fitted by the LONGEST tag this question can carry, not the one
        # it carries now: otherwise answering it lengthens the tag past
        # the row, the tag drops a row, and every line under it moves --
        # under the pointer that just answered it.
        #
        # Every question also leaves room for the longest link it could
        # show (plan 1303): "mark stale", or "reopen" once stale. The link
        # is drawn only while the pointer is on the row, so the room is
        # held either way and hovering moves nothing; the tag and the link
        # drop to their own row together when they do not fit (frame S2).
        append_tagged_heading(lines, spans, question_tag(q), question_tag_longest(q), heading_size, indent,
          link: question_link(q), link_room: QUESTION_LINK_LONGEST)
      end

      # What a question's heading row offers under the pointer, as {words,
      # action, hover key}: "mark stale" on an unanswered question and
      # "reopen" on a stale one (Paul, REVIEW 1306 items 1 and 3), nothing
      # on an answered or invalid one. Not offered where nothing may be
      # written: a read-only file, an archived note, an embed card.
      private def question_link(q : BurlMd::Question) : {String, String, Int32}?
        return nil if @md_embedding || read_only? || archived_selection?
        ordinal = @md_question_ordinals[q.line]? || return nil
        return nil if ordinal >= MAX_QUESTION_LINKS
        case q.state
        when .unanswered? then {QUESTION_STALE_LINK, App.question_stale_action(ordinal), ordinal}
        when .stale?      then {QUESTION_REOPEN_LINK, App.question_reopen_action(ordinal), ordinal}
        end
      end

      # A heading's words with a muted *tag* after them, placed as
      # `#append_question_heading` says, and fitted by *longest*. A board's
      # heading carries `board` the same way (app_board.cr).
      #
      # A question may also carry a *link*, placed after the tag and drawn
      # only while the pointer is on its row (`StyledSpan#hover_key`); the
      # fit then also holds room for *link_room* after the tag.
      private def append_tagged_heading(lines : Array(StyledLine), spans : Array(StyledSpan), tag : String,
                                        longest : String, heading_size : Int32, indent : Int32,
                                        link : {String, String, Int32}? = nil, link_room : String? = nil) : Nil
        rows = wrapped_spans(spans, indent)
        size = {heading_size - 6, 10}.max
        # Dropped to sit on the heading's baseline rather than its top.
        dy = heading_size - size - 1
        last = rows.last?
        used = last ? last.spans.sum { |s| span_width(s) } : 0
        need = measure_text(longest, size) + (link_room ? QUESTION_TAG_GAP + measure_text(link_room, size) : 0)
        on_last = !last.nil? && used + QUESTION_TAG_GAP + need <= body_text_width - indent
        tag_x = on_last ? used + QUESTION_TAG_GAP : 0
        row = on_last && last ? last.spans.dup : [] of StyledSpan
        row << (on_last ? StyledSpan.new(tag, Palette.muted, size, x: tag_x, dy: dy) : StyledSpan.new(tag, Palette.muted, size, dy: dy))
        if link
          words, action, key = link
          row << StyledSpan.new(words, Palette.link, size, x: tag_x + measure_text(tag, size) + QUESTION_TAG_GAP,
            dy: dy, action: action, hover_key: key)
        end
        if on_last && last
          rows[-1] = last.copy_with(spans: row)
        else
          rows << StyledLine.new(row, indent)
        end
        lines.concat(rows)
      end

      # The mark drawn in place of `[ ] ` for a question's item. A bare
      # field (`- [ ] ___`, or a short answer filled) draws none: frame
      # Q1 draws only its underline.
      private def question_marker(q : BurlMd::Question, item : BurlMd::Item) : String
        return "" if (item.label || item.filled_label) == ""
        if q.kind.single?
          item.checked? ? "(o) " : "( ) "
        else
          item.checked? ? "[x] " : "[ ] "
        end
      end

      # Frame Q2: once a question is answered, what was not chosen goes
      # muted; a stale question's options all do (plan 1303, frame S3-r2).
      # A link inside an option keeps its own colour.
      private def question_item_muted?(q : BurlMd::Question, item : BurlMd::Item) : Bool
        q.state.stale? || (q.answered? && !item.checked?)
      end

      private def mute_spans(spans : Array(StyledSpan)) : Array(StyledSpan)
        spans.map { |s| s.color == Palette.text ? s.copy_with(color: Palette.muted) : s }
      end

      # The field's ordinal, or nil past `MAX_QUESTION_FIELDS`.
      private def question_field_ordinal(item : BurlMd::Item) : Int32?
        i = @md_question_fields.index(item.line)
        i if i && i < MAX_QUESTION_FIELDS
      end

      # One field item's line: its marker, its label, and then either the
      # underline with any answer on it (Q1, Q2, Q5a/b/d) or, focused,
      # the editor (Q3, Q5e). Built here rather than from the item's
      # inline tree, because a field is not prose: `___` is cmark
      # delimiter text, and the answer is drawn as the person typed it.
      #
      # **Bounded by the pane.** The underline is `QUESTION_FIELD_W` or
      # the answer's width, whichever is wider, and never past the body
      # pane's edge. An answer wider than that wraps onto further rows,
      # each on its own underline, under the first row's: a long answer
      # is read whole rather than cut off at the pane's edge.
      private def append_question_field(lines : Array(StyledLine), q : BurlMd::Question,
                                        item : BurlMd::Item, marker : String,
                                        marker_action : String?, size : Int32, indent : Int32) : Nil
        label = item.label || item.filled_label || ""
        answer = item.filled? ? item.text[label.size..] : ""
        muted = question_item_muted?(q, item)
        ordinal = question_field_ordinal(item)
        # A stale question's field opens no editor (frame S3-r2).
        action = q.state.stale? ? nil : ordinal.try { |o| App.question_field_action(o) }
        # An open field's mark opens the editor too: there is nothing to
        # choose until something is typed.
        marker_action = action if item.field?
        spans = [] of StyledSpan
        spans << StyledSpan.new(marker, q.state.stale? ? Palette.muted : Palette.marker, size, action: marker_action) unless marker.empty?
        spans << StyledSpan.new(label, muted ? Palette.muted : Palette.text, size, action: action) unless label.empty?
        at = measure_text(marker, size) + measure_text(label, size)
        room = {body_text_width - indent - at, 1}.max
        if ordinal && ordinal == @question_field && (editor = @question_field_editor)
          append_question_editor(lines, spans, editor, at, room, size, indent, action)
          return
        end
        color = muted ? Palette.muted : Palette.text
        rows = answer.empty? ? [[] of StyledSpan] : wrap_rows([StyledSpan.new(answer, color, size, action: action)], room)
        rows.each_with_index do |row, i|
          used = row.sum { |s| span_width(s) }
          width = {QUESTION_FIELD_W, used}.max.clamp(1, room)
          row_spans = i.zero? ? spans.dup : [] of StyledSpan
          row_spans << StyledSpan.new("", Palette.muted, size, x: at,
            box: SpanBox.new(dy: ROW_HEIGHT - 4, w: width, h: 1), action: action)
          row.each_with_index do |s, k|
            row_spans << (k.zero? ? s.copy_with(x: at) : s)
          end
          lines << StyledLine.new(row_spans, indent)
        end
      end
    end
  end
end
