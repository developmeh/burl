require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # Plan 308, slice 3: the short-answer field's editor -- opening a
      # field, its key and draft, the commit, and its keys. Split from
      # app_question.cr, which draws the controls, when that file passed
      # burl-shape's 500-line limit; see that file's header for the whole.

      # Why the last commit wrote nothing, for the footer's save slot:
      # while the field is still open with the text in it, and for the
      # external-change notice's few frames after a field that vanished
      # closed itself.
      @question_notice : String? = nil
      @question_notice_frame = 0

      private def question_notice_text : String?
        notice = @question_notice
        return nil unless notice
        return notice if question_field_focused?
        return nil unless @frame - @question_notice_frame < EXTERNAL_CHANGE_FRAMES
        # Plan 1509 IDLECPU: it goes on its frame, with nothing else moving.
        redraw_at_frame(@question_notice_frame + EXTERNAL_CHANGE_FRAMES)
        notice
      end

      private def question_notice!(why : String) : Nil
        @question_notice = "answer not saved: #{why} - your text is kept"
        @question_notice_frame = @frame
      end

      # The editor's width for its scrollbar, inside the box's right edge.
      QUESTION_SCROLL_W = 6

      # The first wrapped row the editor shows, the grid line its caret is
      # on, and the width its text wraps at -- all written by the pass
      # that lays it out, and read by the keys and the reveal.
      @question_field_top = 0
      @question_field_caret_line : Int32? = nil
      @question_field_hint_line = 0
      @question_field_wrap_w = 1
      # Set by a typed character, so the next keys pass reveals the caret.
      @question_field_reveal = false

      # Frames Q3b and Q3c (approved by Paul, 2026-10-05): a white box
      # with a link-coloured edge where the underline was, as wide as the
      # pane allows, word-wrapped there. It is one grid row per wrapped
      # row, so whatever is under it moves down a row at a time as the
      # answer grows -- the reading view's grid, not a second layout.
      # It is capped at the pane's visible height less the hint's row,
      # and past that it scrolls inside itself, keeping the caret's row
      # on screen, with a thumb on its right edge. The answer stays one
      # source line: the wrap is drawing only.
      #
      # Drawn a row at a time, edge and fill on every row, rather than as
      # one tall rectangle on the first: the body scrolls a line at a
      # time, and a box that only its first line carried would vanish
      # when that line scrolled off. Filled rectangles only
      # (`checks.burl-gl-primitives`): the edge is a box under a box.
      private def append_question_editor(lines : Array(StyledLine), spans : Array(StyledSpan),
                                         editor : RaylibWidgets::TextEditor, at : Int32, room : Int32,
                                         size : Int32, indent : Int32, action : String?) : Nil
        text = editor.text
        # Where the underline began: at the text column for a bare field
        # (the body pane clips left of it), just after the label for an
        # Other (frame Q5e keeps a gap there). The text is one pad in.
        left = at
        text_x = left + QUESTION_EDITOR_PAD + 2
        w = at + room - left
        wrap_w = {w - QUESTION_EDITOR_PAD - 2 - QUESTION_SCROLL_W - 2, 1}.max
        @question_field_wrap_w = wrap_w
        rows = question_editor_rows(text, wrap_w, size)
        caret = editor.cursor.col.clamp(0, text.size)
        caret_row = question_caret_row(rows, caret)
        visible = {rows.size, {body_visible_rows - 1, 1}.max}.min
        top = @question_field_top.clamp(0, rows.size - visible)
        top = caret_row if caret_row < top
        top = caret_row - visible + 1 if caret_row >= top + visible
        @question_field_top = top
        track = visible * ROW_HEIGHT - 4
        thumb_h = {track * visible // rows.size, 8}.max
        thumb_y = 2 + (rows.size > visible ? (track - thumb_h) * top // (rows.size - visible) : 0)
        visible.times do |i|
          r = top + i
          first = i.zero?
          last = i == visible - 1
          row_spans = first ? spans.dup : [] of StyledSpan
          row_spans << StyledSpan.new("", Palette.link, size, x: left,
            box: SpanBox.new(dy: 0, w: w, h: ROW_HEIGHT), action: action)
          inset_top = first ? 1 : 0
          row_spans << StyledSpan.new("", RENAME_FIELD_BG, size, x: left + 1,
            box: SpanBox.new(dy: inset_top, w: w - 2, h: ROW_HEIGHT - inset_top - (last ? 1 : 0)))
          if rows.size > visible
            row_top = i * ROW_HEIGHT
            from = {thumb_y, row_top}.max
            to = {thumb_y + thumb_h, row_top + ROW_HEIGHT}.min
            if to > from
              row_spans << StyledSpan.new("", Chrome.thumb, size, x: left + w - QUESTION_SCROLL_W,
                box: SpanBox.new(dy: from - row_top, w: 4, h: to - from))
            end
          end
          a, b = rows[r]
          row_spans << StyledSpan.new(text[a...b], Palette.text, size, x: text_x) if b > a
          if r == caret_row
            dx = caret > a ? measure_text(text[a...caret], size) : 0
            row_spans << StyledSpan.new("", Chrome.ink, size, x: text_x + dx,
              box: SpanBox.new(dy: 3, w: 2, h: ROW_HEIGHT - 6))
            @question_field_caret_line = lines.size
          end
          lines << StyledLine.new(row_spans, indent)
        end
        hint_size = {size - 4, 10}.max
        @question_field_hint_line = lines.size
        lines << StyledLine.new([StyledSpan.new(QUESTION_HINT, Palette.muted, hint_size, x: left)], indent)
      end

      # The editor's text as wrapped rows of character ranges, never
      # none: an empty answer is one empty row, which is where the caret
      # stands.
      private def question_editor_rows(text : String, width : Int32, size : Int32) : Array({Int32, Int32})
        rows = text.empty? ? [] of {Int32, Int32} : wrap_source_rows(text, width, size)
        rows.empty? ? [{0, text.size}] : rows
      end

      # The row the caret is on: the last that could hold it, so a caret
      # at the very end lands on the final row (`#table_caret_span`'s rule).
      private def question_caret_row(rows : Array({Int32, Int32}), caret : Int32) : Int32
        rows.index { |(a, b)| caret >= a && caret <= b } || rows.size - 1
      end

      # Up or Down by `delta` wrapped rows, keeping the caret's x as near
      # as the target row allows -- the body editor's rule for a wrapped
      # line, over this field's own rows.
      private def move_question_caret_rows(editor : RaylibWidgets::TextEditor, delta : Int32, extending : Bool) : Nil
        text = editor.text
        size = @settings.font_size
        rows = question_editor_rows(text, @question_field_wrap_w, size)
        caret = editor.cursor.col.clamp(0, text.size)
        row = question_caret_row(rows, caret)
        target = (row + delta).clamp(0, rows.size - 1)
        if target == row
          col = delta < 0 ? 0 : text.size
        else
          a, _ = rows[row]
          x = caret > a ? measure_text(text[a...caret], size) : 0
          ta, tb = rows[target]
          col = ta
          while col < tb && measure_text(text[ta..col], size) <= x
            col += 1
          end
        end
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, col), extending)
      end

      # The wheel over the focused field moves its caret by rows, which
      # scrolls the field (Q3c), instead of scrolling the body behind it.
      private def handle_question_field_wheel(mx : Int32, my : Int32, wheel : Float32) : Bool
        ordinal = @question_field
        editor = @question_field_editor
        return false unless ordinal && editor && wheel != 0
        return false unless body_action_at(mx, my) == App.question_field_action(ordinal)
        move_question_caret_rows(editor, -(wheel * 3).to_i, false)
        reveal_question_field!
        true
      end

      # Scrolls the body so the caret's row is on screen, as
      # `#reveal_table_cell!` does for a cell.
      #
      # The caret's line is NOT cleared first, as `#reveal_table_cell!`
      # clears its own: `#structured_body_lines` is memoised, and on a hit
      # the pass that writes the line does not run, so a cleared line
      # stays nil and nothing is revealed. The memo's key carries the
      # field's text and caret, so a hit means the stored line is current.
      #
      # And the scrollbar learns the new line count before it is asked:
      # it last heard one at the previous draw, before the field grew,
      # and `#ensure_visible` clamps to that, so a caret on a row the
      # field just grew onto was clamped back out of view.
      private def reveal_question_field! : Nil
        lines = structured_body_lines
        line = @question_field_caret_line
        return unless lines && line
        @body_scroll.update(lines.size, body_visible_rows)
        # The hint first, then the caret: the box is capped a row short of
        # the pane, so both fit, and the caret wins if they ever do not.
        @body_scroll.ensure_visible(@question_field_hint_line)
        @body_scroll.ensure_visible(line)
      end

      # The field `ordinal` names in the body as it is now, with its
      # question and index, or nil. Only for OPENING a field, from the
      # pass that just drew it: once open, a field is its key
      # (`#question_field_by_key`), because an ordinal counts every field
      # above it and a second writer can add one.
      private def question_field(ordinal : Int32) : {BurlMd::Question, Int32}?
        seen = 0
        BurlMd.questions(body_text).each do |q|
          q.items.each_with_index do |item, i|
            next unless item.field? || item.filled?
            return {q, i} if seen == ordinal
            seen += 1
          end
        end
        nil
      end

      # The heading's half of a field's key: its line id, which survives
      # lines inserted above it where a line number would not.
      private def question_line_key(q : BurlMd::Question) : String
        @body_editor.line_id(q.line) || "line #{q.line}"
      end

      # The field `key` names in the body as it is now -- its question,
      # its index there, and its ordinal for drawing -- or nil when that
      # heading is gone or the item there is no longer a field (burl-ff's
      # break 3, ruled 2026-10-05). Re-finding it by ordinal instead made
      # Enter fill whichever field had slid into that slot.
      private def question_field_by_key(key : QuestionDraftKey) : {BurlMd::Question, Int32, Int32}?
        note, line_key, index = key
        return nil unless note == @body_note_id
        seen = 0
        BurlMd.questions(body_text).each do |q|
          mine = question_line_key(q) == line_key
          q.items.each_with_index do |item, i|
            next unless item.field? || item.filled?
            return {q, i, seen} if mine && i == index
            seen += 1
          end
        end
        nil
      end

      # Esc keeps what was typed (Paul, 2026-10-05, answering plan 308 in
      # burl: *"Esc keeps a draft for this session"*). A draft is held in
      # memory, never written, and comes back when the same field is
      # opened again; it is gone when burl closes. Keyed by the note, the
      # question heading's line id (which survives lines inserted above
      # it, where a line number would not), and the field's index in the
      # question, since a question can hold more than one field.
      alias QuestionDraftKey = {Int64, String, Int32}
      @question_drafts = {} of QuestionDraftKey => String
      @question_field_key : QuestionDraftKey? = nil
      # What the editor opened with, so closing it unchanged leaves no draft.
      @question_field_opened = ""
      # The field's own line as it read when the editor opened, so an
      # answer that reached it from elsewhere meanwhile is not overwritten
      # (burl-ff's N2).
      @question_field_raw = ""

      # Opens the editor on field `ordinal`: a draft left by Esc if there
      # is one, else empty for an open field and the answer for a filled
      # one, so a refill starts from it (plan 308, P1). The same guards
      # `#focus_table_cell!` keeps: markdown, the reading view, a note on
      # screen.
      def focus_question_field!(ordinal : Int32) : Nil
        return unless @body_format == "markdown"
        return if editing_body?
        note = @body_note_id
        return unless note
        return if ordinal < 0 || ordinal >= MAX_QUESTION_FIELDS
        return if gesture_refused?("answer a question")
        return if ordinal == @question_field
        # A commit that refused leaves its field open with the text, and
        # this one does not open over it.
        return if @question_field && !commit_question_field!
        found = question_field(ordinal)
        return unless found
        q, i = found
        # A field is named by its place among the note's fields. A write
        # since the frame that drew it (an agent's insert, a drain) can move
        # another field into that place, so the editor opens only while the
        # place still holds the field that was drawn -- plan 1303's guard
        # for the stale link (`#mark_question_stale!`), here for the field
        # (plan 308 backlog, burl-support's break pass on 1303).
        #
        # A note no pass has drawn yet has nothing to compare: that is a
        # script's step replayed before the first frame (`#run_script`), or
        # a windowless spec, and it acts on the note as it stands. A click
        # always comes after a frame drew the note it lands on.
        if @md_question_fields_drawn_note == note
          drawn = @md_question_fields_drawn[ordinal]? || return
          return unless {q.line, q.title, i} == drawn # rule:fielddrawn
        end
        # A stale question takes no answer until it is reopened (plan 1303):
        # its field draws with no action, and this refuses a scripted press.
        return if q.state.stale?
        item = q.items[i]
        label = item.filled_label || ""
        opened = item.filled? ? item.text[label.size..] : ""
        key = {note, question_line_key(q), i}
        source = @question_drafts[key]? || opened
        editor = RaylibWidgets::TextEditor.new(source)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, source.size))
        @question_field = ordinal
        @question_field_note_id = note
        @question_field_editor = editor
        @question_field_key = key
        @question_field_opened = opened
        @question_field_raw = item.raw
        @question_field_top = 0
        @question_field_synced = body_text
        @question_notice = nil
        reveal_question_field!
      end

      # Esc: the field closes, nothing is written, and what was typed is
      # kept as this session's draft (or dropped, when it is what the
      # field opened with).
      def cancel_question_field! : Nil
        if (key = @question_field_key) && (text = question_field_text)
          if text.strip.empty? || text == @question_field_opened
            @question_drafts.delete(key)
          else
            @question_drafts[key] = text
          end
        end
        close_question_field!
      end

      private def close_question_field! : Nil
        @question_field = nil
        @question_field_editor = nil
        @question_field_note_id = nil
        @question_field_key = nil
        @question_field_caret_line = nil
      end

      # Writes what was typed as the field's answer, through
      # `BurlMd.answer`, as one undo step, and only then closes the field
      # and drops its draft. True when the field closed.
      #
      # **A write that cannot land loses nothing** (burl-ff's break 2,
      # ruled 2026-10-05). The draft used to go first, so a raise or a
      # moved body threw the text away. Now a refusal -- the field's key
      # no longer names a field, burl-md refuses the answer (one ending
      # in `___`, say), or the body moved under the edit -- leaves the
      # field open with the text in it, says why in the footer, and
      # returns false. When the field cannot stay open because the note
      # itself is gone from under it, the text becomes the Esc draft.
      #
      # Nothing typed writes nothing: an empty answer is not one, and the
      # field closes as it was.
      def commit_question_field! : Bool
        key = @question_field_key
        text = question_field_text || ""
        return true unless key
        unless @question_field_note_id == @body_note_id && @body_format == "markdown"
          cancel_question_field!
          return true
        end
        if text.strip.empty?
          @question_drafts.delete(key)
          close_question_field!
          return true
        end
        found = question_field_by_key(key)
        return question_refused("the question changed") unless found
        q, i, _ = found
        # Someone else answered this field while it was open -- an agent over
        # the MCP, or a second burl. Enter does not write over them; the
        # text stays, and Esc then reopening it (which reads the line
        # afresh) is how to replace their answer on purpose (burl-ff's N2,
        # ruled 2026-10-05).
        unless q.items[i].raw == @question_field_raw
          return question_refused("the answer changed while you were typing")
        end
        before = body_text
        edits = begin
          BurlMd.answer(before, q, i, text)
        rescue ex : BurlMd::Error
          return question_refused(ex.message || "burl-md rejected it")
        end
        unchanged = edits.all? { |e| e.before == e.after }
        return question_refused("the note changed") unless unchanged || write_question_edits!(before, edits, answer: true)
        @question_drafts.delete(key)
        close_question_field!
        true
      end

      # Keeps the field open with the text and says why; false, for the
      # commit to return.
      private def question_refused(why : String) : Bool
        question_notice!(why)
        false
      end

      # `edits` into the buffer as one undo entry, then the flush a box
      # toggle does. Every row is checked against the buffer before any
      # is written, so a body that moved under the edit writes nothing.
      #
      # `answer: true` also remembers the edit as the newest answer, for
      # `#undo_last_answer!`. Any other write through here forgets it: it
      # is then no longer the newest edit.
      private def write_question_edits!(before : String, edits : Array(BurlMd::Edit), answer : Bool = false,
                                        what : String = "answer") : Bool
        return false if edits.empty?
        current = edits.all? { |e| e.line < @body_editor.line_count && @body_editor.line(e.line) == e.before }
        return false unless current
        return false unless @body_editor.replace_lines(edits.map { |e| {e.line, e.after} })
        sync_rich_spans!(before, body_text)
        @body_autosaver.edited
        flush_body_or_defer!
        id = @body_note_id
        @last_answer = answer && id ? LastAnswer.new(id, edits, body_text, @ctl.history_generation, what) : nil
        @undone_answer = nil
        true
      end

      # A change that adds lines as well as rewriting them, written into
      # the buffer as one undo entry (`TextEditor#reshape_lines`): each of
      # `shape`'s lines names the row of `before` it keeps, or nil for a
      # line it adds. The recipe fix that writes a verb's empty clause is
      # one (RL8). Refused, writing nothing, when the buffer no longer
      # holds `before`. As `#write_question_edits!`, `answer: true`
      # remembers it as the newest answer, so Ctrl+Z in the reading view
      # takes it back.
      private def write_reshape!(before : String, shape : Array({Int32?, String}), answer : Bool = false,
                                 what : String = "answer") : Bool
        return false unless body_text == before && @body_editor.reshape_lines(shape)
        sync_rich_spans!(before, body_text)
        @body_autosaver.edited
        flush_body_or_defer!
        id = @body_note_id
        @last_answer = if answer && id
                         LastAnswer.new(id, [] of BurlMd::Edit, body_text, @ctl.history_generation, what, shape, before)
                       end
        @undone_answer = nil
        true
      end

      # The shape that takes `shape`, applied to `before`, back: every row
      # of `before`, at the line of the result that kept it.
      private def unshape(before : String, shape : Array({Int32?, String})) : Array({Int32?, String})
        kept = shape.each_with_index.compact_map { |(row, _), at| row ? {row, at} : nil }.to_h
        before.split('\n').map_with_index { |line, row| {kept[row]?, line} }
      end

      # The newest answer written from the reading view (plan 285, Q15,
      # ruled in REVIEW 1604 item 15): the note, the rows it changed, the
      # body it left, and the tree controller's history generation at that
      # moment. The body editor's own undo stack holds the answer too, but
      # only Ctrl+Z inside the editor reaches it. An answer that added lines
      # (`#write_reshape!`) keeps its `shape` and the body before it in
      # place of `edits`.
      record LastAnswer, note_id : Int64, edits : Array(BurlMd::Edit), after : String, generation : Int32,
        what : String = "answer", shape : Array({Int32?, String})? = nil, before : String = ""
      @last_answer : LastAnswer? = nil

      # Ctrl+Z in the reading view: takes back the last answer when it is
      # still the newest edit, and says so. True when it did; false leaves
      # the key to the tree's undo.
      #
      # "Newest" is three facts, each failing closed: the tree's history
      # has not moved (a tree verb, undo, redo or clear since), the same
      # note is open, and its body is exactly what the answer left (a
      # typed edit, an agent's write or a reload since).
      def undo_last_answer! : Bool
        answered = @last_answer
        return false unless answered && answer_still_newest?(answered)
        if shape = answered.shape
          after = body_text
          return false unless write_reshape!(after, unshape(answered.before, shape))
        else
          reverted = answered.edits.map { |e| BurlMd::Edit.new(e.line, e.after, e.before) }
          return false unless write_question_edits!(body_text, reverted)
        end
        @undone_answer = LastAnswer.new(answered.note_id, answered.edits, body_text, answered.generation, answered.what,
          answered.shape, answered.before)
        say_status!(undone_status(answered.what))
        true
      end

      # What the footer says after Ctrl+Z took back `what`.
      private def undone_status(what : String) : String
        return Footer::COLUMN_UNDONE if what.starts_with?("column")
        what == "fix" ? Footer::FIX_UNDONE : Footer::ANSWER_UNDONE
      end

      # What the footer says after Ctrl+Shift+Z put `what` back.
      private def redone_status(what : String) : String
        return Footer::COLUMN_REDONE if what == "column"
        what == "fix" ? Footer::FIX_REDONE : Footer::ANSWER_REDONE
      end

      # The answer `#undo_last_answer!` took back, and the body that left
      # (Paul, REVIEW 1797: "Yes, Ctrl+Shift+Z redoes it."). Any other
      # write through `#write_question_edits!` clears it, as does a tree
      # edit, which moves the history generation.
      @undone_answer : LastAnswer? = nil

      # Ctrl+Shift+Z in the reading view: puts the undone answer back
      # under the same newest-edit rule. False leaves the key to the
      # tree's redo. The answer is remembered again, so Ctrl+Z takes it
      # back a second time.
      def redo_last_answer! : Bool
        undone = @undone_answer
        return false unless undone && answer_still_newest?(undone)
        if shape = undone.shape
          return false unless write_reshape!(body_text, shape, answer: true, what: undone.what)
        else
          return false unless write_question_edits!(body_text, undone.edits, answer: true, what: undone.what)
        end
        say_status!(redone_status(undone.what))
        true
      end

      private def answer_still_newest?(answer : LastAnswer) : Bool
        return false if editing_body? || question_field_focused?
        answer.note_id == @body_note_id &&
          answer.generation == @ctl.history_generation &&
          body_text == answer.after
      end

      # The body the open field's ordinal was last found in.
      @question_field_synced = ""

      # Keeps the open field's ordinal -- what the pass draws the editor
      # at -- on its key, when a second writer has moved the body (break
      # 3's drawing half: the commit already writes by key). True while
      # the field is still there.
      #
      # When its key no longer names a field, the field cannot stay open
      # on nothing, so it closes the way Esc does: the text becomes this
      # session's draft for that key, and comes back if the question
      # does. The footer says so.
      def resync_question_field! : Bool
        key = @question_field_key
        return false unless key
        text = body_text
        return true if text == @question_field_synced
        if found = question_field_by_key(key)
          @question_field = found[2]
          @question_field_synced = text
          return true
        end
        question_notice!("the question changed")
        cancel_question_field!
        false
      end

      # The table cell's keys, for the field: Enter, Escape, the caret
      # keys and typing, and Up/Down by wrapped row. True when the field
      # had the keyboard.
      private def update_question_field_keys : Bool
        return false unless @question_field
        if @body_format != "markdown" || editing_body? || @body_note_id != @question_field_note_id
          cancel_question_field!
          return false
        end
        editor = @question_field_editor
        unless editor
          close_question_field!
          return false
        end
        return false unless resync_question_field!
        before = {editor.text, editor.cursor.col}
        handled = question_field_keys
        moved = before != {editor.text, editor.cursor.col} || @question_field_reveal
        @question_field_reveal = false
        reveal_question_field! if @question_field && moved
        handled
      end

      # The field's keys are the `inline-*` family (`app_inline_field.cr`).
      private def question_field_keys : Bool
        if key_input.mods.accel?
          # Ctrl+V pastes the clipboard's first line, and Ctrl+Left/Right
          # move by word. Undo and redo are consumed, and do nothing: the
          # field has no history of its own, and letting them through
          # reached the app's undo behind it (burl-ff, 2026-10-05: a
          # cosmetic "unsaved", no data changed).
          return dispatch_inline(Keys::Chain::InlineAccel, :question)
        end
        return true if dispatch_inline(Keys::Chain::InlineCommit, :question)
        dispatch_inline(Keys::Chain::InlineMotion, :question)
        while (ch = Raylib.get_char_pressed) != 0
          question_field_type_char(ch.chr)
        end
        true
      end

      # A typed character, from the keyboard or a scenario's `type:`.
      def question_field_type_char(ch : Char) : Nil
        editor = @question_field_editor
        return unless editor
        return if ch == '\n' || ch == '\r'
        editor.insert_char(ch)
        # A scripted `type:` arrives here and not through the keys, so it
        # asks for the reveal the next frame's keys pass does.
        @question_field_reveal = true
      end

      # A click anywhere but the focused field commits it, as a table
      # cell's does: no arm may discard what somebody typed.
      private def commit_question_field_on_click!(px : Int32, py : Int32) : Nil
        ordinal = @question_field
        return unless ordinal
        return if body_action_at(px, py) == App.question_field_action(ordinal)
        commit_question_field!
      end
    end
  end
end
