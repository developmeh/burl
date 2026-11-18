require "./app"
require "./context_section"

module Burl
  module UI
    # Plan 185 slice 3: the CONTEXT column's ANNOTATIONS section (frames
    # A7-1280 and C6), so the note's margin can be read as a list
    # without scrolling the body.
    #
    # ## What a row is
    #
    # **One row per remarked line, with its count** -- C6's rows, which
    # supersede A7's: A7 drew an author on each row, and Paul ruled on
    # 2026-10-06 that no author is shown until signed authorship lands.
    # The line's first words come off the buffer, so a line being typed
    # reads as it stands; a line the buffer does not hold falls back to
    # the snapshot taken when the remark was written.
    #
    # **Orphans are listed last, one row per retired remark**, muted, as
    # `| (line deleted) <snapshot>` with a dismiss `[x]` at the right.
    # A7 put the author where the snapshot is; slice 1's snapshot exists
    # for exactly this row (Paul, 2026-10-05: "the snapshot is what an
    # orphan and the MCP read show once the line is gone").
    #
    # ## Dismissing writes nothing
    #
    # Paul, 2026-10-06: dismissing an orphan is remembered for the
    # session only, and the remark stays retired in the notebook (ruling
    # D). So `@dismissed_orphans` is a set of remark ids per note that
    # lives as long as the process, on `@hidden_completed_notes`'
    # reasoning: a fact about a view is not written into the document.
    #
    # ## [expand all] / [collapse all] (frame C6)
    #
    # Opens every remarked line's card, or closes them all, through the
    # same per-note, per-session set a mark's click toggles
    # (`@remark_cards`, app_annotations.cr) -- so it is not saved, and a
    # card it opens shows `+ add remark` and no editor until clicked
    # into. Drawn while a markdown note is edited or read, the two views
    # that draw cards (SLICE NAVREMARKS); a button whose effect cannot be
    # seen is the inert control this column refuses.
    #
    # ## Visible only on a note with remarks
    #
    # Like CITATIONS, and unlike BACKLINKS' `(none)`: a section on every
    # note would move every CONTEXT frame for an answer that is the same
    # empty one on almost all of them. Directly after LINKS OUT (A7),
    # and so above CITATIONS.
    class App
      CONTEXT_ANNOTATIONS_LABEL = "ANNOTATIONS"
      ANNOTATION_ORPHAN_PREFIX  = "(line deleted) "
      ANNOTATION_DISMISS        = "[x]"
      ANNOTATIONS_EXPAND_ALL    = "[expand all]"
      ANNOTATIONS_COLLAPSE_ALL  = "[collapse all]"
      # The amber stroke before each row (A7, C6): the mark's colour, so a
      # row reads as the line it names.
      ANNOTATION_ROW_BAR = "| "
      # The least room between the header's text and the button, and
      # between a row's words and its count; with less, the button is not
      # drawn (the hover count's D1 rule, said for the header).
      ANNOTATION_GAP = 8

      # One row of the section: a remarked line (`line_id`, how many live
      # remarks it has) or a retired remark (`remark_id`). `snapshot` is
      # the line's text when its first remark was written.
      #
      # `undo` is an orphan this session removed, whose row reads "remark
      # removed - undo" until the note is left (frame O1, f).
      record AnnotationRow, line_id : String?, remark_id : String?, snapshot : String, count : Int32,
        undo : Bool = false do
        def orphan? : Bool
          !remark_id.nil?
        end
      end

      # Every remark on the open note, retired ones included, in
      # `Annotations#of`'s order (live by line, then retired). Rebuilt by
      # `#rebuild_annotation_rows!` alone.
      @annotation_rows = [] of AnnotationRow
      # How many remarks the rows stand for: the header's count (C6's
      # "(4)" over two rows).
      @annotation_remark_total = 0
      # Session-only: note id to the retired remarks dismissed from its
      # list. Never written anywhere.
      @dismissed_orphans = {} of Int64 => Set(String)
      # What this frame drew, for the manifest.
      @drawn_annotation_rows = [] of String
      @drawn_annotations_toggle = ""

      # Called by `#refresh_body_remarks!` with the open note's remarks,
      # and by a dismiss: the rows are a function of those two inputs.
      def rebuild_annotation_rows!(remarks : Array(Burl::Annotations::Annotation)) : Nil
        @annotation_rows_source = remarks
        dismissed = (id = @body_note_id) ? (@dismissed_orphans[id]? || Set(String).new) : Set(String).new
        rows = [] of AnnotationRow
        index = {} of String => Int32
        total = 0
        remarks.each do |remark|
          # A removed remark is not listed or counted (ADR-0052's amendment),
          # except an orphan this session removed: its undo row stands in
          # its place (O1).
          if remark.removed?
            if remark.retired? && orphan_undo_showing?(remark.stable_id)
              rows << AnnotationRow.new(nil, remark.stable_id, remark.line_text, 0, undo: true)
            end
            next
          end
          if remark.retired?
            next if dismissed.includes?(remark.stable_id)
            rows << AnnotationRow.new(nil, remark.stable_id, remark.line_text, 1)
          elsif at = index[remark.line_stable_id]?
            row = rows[at]
            rows[at] = row.copy_with(count: row.count + 1)
          else
            index[remark.line_stable_id] = rows.size
            rows << AnnotationRow.new(remark.line_stable_id, nil, remark.line_text, 1)
          end
          total += 1
        end
        @annotation_rows = rows
        @annotation_remark_total = total
      end

      @annotation_rows_source = [] of Burl::Annotations::Annotation

      def annotations_section_visible? : Bool
        !@body_note_id.nil? && !@annotation_rows.empty?
      end

      def annotations_section : ContextSection
        context_section("context.annotations", CONTEXT_ANNOTATIONS_LABEL, @annotation_rows.size,
          bound: context_row_bound("context.annotations"), count: @annotation_remark_total)
      end

      # After LINKS OUT (A7).
      def context_annotations_top : Int32
        context_links_out_top + links_out_section.height(ROW_HEIGHT) + CONTEXT_SECTION_GAP
      end

      # Where whatever followed LINKS OUT before this section starts now:
      # under ANNOTATIONS when it is drawn, where ANNOTATIONS would be
      # otherwise.
      def context_after_annotations_top : Int32
        top = context_annotations_top
        return top unless annotations_section_visible?
        top + annotations_section.height(ROW_HEIGHT) + CONTEXT_SECTION_GAP
      end

      # --- [expand all] / [collapse all] ----------------------------------

      # The live remarked lines, in row order.
      private def remarked_line_ids : Array(String)
        @annotation_rows.compact_map(&.line_id)
      end

      # Every remarked line's card is open.
      def annotations_all_expanded? : Bool
        ids = remarked_line_ids
        !ids.empty? && ids.all? { |line_id| remark_card_open?(line_id) }
      end

      # The button's rectangle, or nil on a frame with no button: not
      # editing a markdown note, the section closed or scrolled out, or no
      # room after the header's text. Pure geometry, so a scripted click
      # resolves before any frame is drawn.
      def annotations_toggle_rect : {Int32, Int32, Int32, Int32}?
        return nil unless annotations_section_visible? && remark_gutter? &&
                          (editing_body? || reading_remarks_shown?)
        return nil if remarked_line_ids.empty?
        top = context_annotations_top
        return nil unless context_band_inside?(top, ROW_HEIGHT)
        section = annotations_section
        label = annotations_all_expanded? ? ANNOTATIONS_COLLAPSE_ALL : ANNOTATIONS_EXPAND_ALL
        size = CONTEXT_SECTION_FONT_SIZE
        w = measure_text(label, size)
        x = @window_w - CONTEXT_PAD - w
        header_end = @context_pane_x + CONTEXT_PAD + measure_text(section.header_text, size)
        return nil if x < header_end + ANNOTATION_GAP
        {x, top, w, ROW_HEIGHT}
      end

      def toggle_all_remark_cards! : Nil
        if annotations_all_expanded?
          remarked_line_ids.each { |line_id| close_remark_card!(line_id) }
        else
          remarked_line_ids.each { |line_id| open_remark_card!(line_id) }
        end
      end

      # --- drawing ----------------------------------------------------------

      private def draw_annotations_section(x : Int32) : Nil
        @drawn_annotation_rows.clear
        @drawn_annotations_toggle = ""
        return unless annotations_section_visible?
        section = annotations_section
        y = context_annotations_top
        if context_band_visible?(y, ROW_HEIGHT)
          draw_context_row(x, y, section.header_text, context_section_color, CONTEXT_SECTION_FONT_SIZE)
        end
        if rect = annotations_toggle_rect
          bx, by, bw, bh = rect
          label = annotations_all_expanded? ? ANNOTATIONS_COLLAPSE_ALL : ANNOTATIONS_EXPAND_ALL
          draw_text(label, bx, by + (bh - CONTEXT_SECTION_FONT_SIZE) // 2, CONTEXT_SECTION_FONT_SIZE, Palette.link)
          record_region("context.annotations.toggle", bx, by, bw, bh)
          @drawn_annotations_toggle = label
        end
        return if section.collapsed?
        @annotation_rows.first(section.shown_rows).each do |row|
          y += ROW_HEIGHT
          break if y >= content_h
          next unless context_band_visible?(y, ROW_HEIGHT)
          @drawn_annotation_rows << draw_annotation_row(x, y, row)
        end
        draw_context_overflow_row(x, y + ROW_HEIGHT, section)
      end

      # `| mine at the des.. 3` for a line, `| (line deleted) third li..
      # [x]` for an orphan. Returns what was drawn, `|` and all.
      #
      # O1: a hovered orphan row gains "remove" before its `[x]`, and the
      # words give way, never the controls; an orphan this session removed
      # is "remark removed - undo" in its place.
      private def draw_annotation_row(x : Int32, y : Int32, row : AnnotationRow) : String
        size = CONTEXT_FONT_SIZE
        top = y + (ROW_HEIGHT - size) // 2
        left = x + CONTEXT_PAD
        return draw_orphan_undo_row(left, top, y, row) if row.undo
        draw_text(ANNOTATION_ROW_BAR, left, top, size, row.orphan? ? context_section_color : Palette.remark)
        bar_w = measure_text(ANNOTATION_ROW_BAR, size)
        tail = row.orphan? ? ANNOTATION_DISMISS : row.count.to_s
        tail_w = measure_text(tail, size)
        tail_x = @window_w - CONTEXT_PAD - tail_w
        words_end = tail_x
        remove = nil
        if row.orphan? && (remark = row.remark_id) && orphan_row_hovered?(x, y)
          w = measure_text(REMARK_REMOVE, size)
          words_end = tail_x - ANNOTATION_GAP - w
          remove = RemarkAct.new(RemarkActKind::OrphanRemove, remark, nil, words_end, y, w, ROW_HEIGHT)
        end
        width = {words_end - ANNOTATION_GAP - (left + bar_w), 0}.max
        words = row.orphan? ? "#{ANNOTATION_ORPHAN_PREFIX}#{row.snapshot.strip}" : annotation_line_words(row)
        drawn = Footer.truncate(words, width) { |s| measure_text(s, size) }
        draw_text(drawn, left + bar_w, top, size, row.orphan? ? context_section_color : context_text_color)
        if act = remove
          draw_remark_control(act, REMARK_REMOVE, size, top, ORPHAN_REMOVE_HOVER)
          record_region("context.annotations.remove", act.x, act.y, act.w, act.h)
        end
        draw_text(tail, tail_x, top, size, context_section_color)
        "#{ANNOTATION_ROW_BAR}#{drawn} #{remove ? "#{REMARK_REMOVE} " : ""}#{tail}"
      end

      # `remark removed - undo`, the undo in link ink and underlined.
      private def draw_orphan_undo_row(left : Int32, top : Int32, y : Int32, row : AnnotationRow) : String
        size = CONTEXT_FONT_SIZE
        draw_text(REMARK_REMOVED, left, top, size, context_section_color)
        x = left + measure_text(REMARK_REMOVED, size)
        w = measure_text(REMARK_UNDO, size)
        draw_text(REMARK_UNDO, x, top, size, Palette.link)
        Raylib.draw_rectangle(x, top + size + 1, w, 1, Palette.link)
        if remark = row.remark_id
          note_drawn_remark_act!(RemarkAct.new(RemarkActKind::OrphanUndo, remark, nil, x, y, w, ROW_HEIGHT))
        end
        record_region("context.annotations.undo", x, y, w, ROW_HEIGHT)
        "#{REMARK_REMOVED}#{REMARK_UNDO}"
      end

      # Is the pointer on this orphan row (CONTEXT's width, the row's band)?
      private def orphan_row_hovered?(x : Int32, y : Int32) : Bool
        px, py = remark_pointer
        px >= x && px < @window_w && py >= y && py < y + ROW_HEIGHT
      end

      # The line's text as the buffer holds it now, else its snapshot.
      private def annotation_line_words(row : AnnotationRow) : String
        if (line_id = row.line_id) && (r = annotation_buffer_row(line_id))
          return @body_editor.line(r).strip
        end
        row.snapshot.strip
      end

      private def annotation_buffer_row(line_id : String) : Int32?
        (0...@body_editor.line_count).find { |r| @body_editor.line_id(r) == line_id }
      end

      def drawn_annotation_rows : Array(String)
        @drawn_annotation_rows
      end

      def drawn_annotations_toggle : String
        @drawn_annotations_toggle
      end

      # --- hit tests and gestures -----------------------------------------

      # Which row is under the pointer, by index into `@annotation_rows`.
      def annotation_row_at(px : Int32, py : Int32) : Int32?
        return nil unless annotations_section_visible?
        section = annotations_section
        return nil if section.collapsed?
        context_list_row_at(context_annotations_top, section.shown_rows, px, py)
      end

      # Is this point on an orphan row's `[x]`? Its index, or nil. The
      # target is the glyphs' own width and the row's height, at the right
      # edge where the draw put them.
      def annotation_dismiss_at(px : Int32, py : Int32) : Int32?
        index = annotation_row_at(px, py) || return nil
        row = @annotation_rows[index]? || return nil
        return nil if row.undo || !row.orphan?
        w = measure_text(ANNOTATION_DISMISS, CONTEXT_FONT_SIZE)
        px >= @window_w - CONTEXT_PAD - w ? index : nil
      end

      # Is the press on one of this section's controls -- the button or a
      # row? `#update_edit_body` asks it so that a press here is answered
      # in EditBody: leaving first (`LeaveAndClick`) would take away the
      # very cards the button opens, and move the caret off the line a row
      # scrolls to.
      def in_annotations_controls?(px : Int32, py : Int32) : Bool
        if rect = annotations_toggle_rect
          bx, by, bw, bh = rect
          return true if px >= bx && px < bx + bw && py >= by && py < by + bh
        end
        !annotation_row_at(px, py).nil?
      end

      # A press on [expand all] / [collapse all]. Asked by
      # `#handle_context_click` **before the chevron**: the button sits on
      # the header row, and every header row is the chevron's from edge to
      # edge, so asked after it the press collapsed the section instead
      # (measured: `annotations-expand-all` drew `> ANNOTATIONS (5)`).
      def handle_annotations_toggle_click(px : Int32, py : Int32) : Bool
        rect = annotations_toggle_rect || return false
        bx, by, bw, bh = rect
        return false unless px >= bx && px < bx + bw && py >= by && py < by + bh
        toggle_all_remark_cards!
        true
      end

      # A left-click on a row: true when it was ours. A line's row scrolls
      # to the line and puts the caret on it (`#land_caret_on_line!`), an
      # orphan's `[x]` dismisses it.
      #
      # The caret is TASKCARET's extension (burl-coordinator, 2026-11-18):
      # Paul asked for the TASKS count to go to its task "like annotations
      # do", and a row here only scrolled, so both now go to the item.
      def handle_annotations_click(px : Int32, py : Int32) : Bool
        # O1's controls first: "remove" sits beside `[x]`, and the undo row
        # is a row, so either would otherwise read as the row's own press.
        if (act = remark_act_at(px, py)) && (act.kind.orphan_remove? || act.kind.orphan_undo?)
          press_remark_act!(act)
          return true
        end
        if index = annotation_dismiss_at(px, py)
          dismiss_annotation_orphan!(index)
          return true
        end
        index = annotation_row_at(px, py) || return false
        remark_row = @annotation_rows[index]?
        if remark_row && (line_id = remark_row.line_id) && (row = annotation_buffer_row(line_id))
          land_caret_on_line!(row)
          # Named in the footer where the view cannot show the line (one
          # rule with NEXTACTION and the TASKS count).
          announce_unseen_target(row, annotation_line_words(remark_row), what: "remark")
        end
        true
      end

      # Hides one orphan for the rest of the session. Writes nothing: the
      # remark stays retired in the notebook (Paul, 2026-10-06).
      def dismiss_annotation_orphan!(index : Int32) : Nil
        id = @body_note_id || return
        row = @annotation_rows[index]? || return
        remark = row.remark_id || return
        (@dismissed_orphans[id] ||= Set(String).new) << remark
        rebuild_annotation_rows!(@annotation_rows_source)
        update_context_scroll!
      end

      # Scrolls the body so the remarked line is one row below the top,
      # in either view: the source editor by its visual rows (slots
      # included, so a card above it is counted), the reading view by
      # `StyledSpan#src`, the map app_read_caret.cr already keeps. A line
      # the view does not draw -- a calendar, a matrix -- leaves the
      # scroll where it is.
      #
      # `#scroll`, not `#scroll_to`: this is a person moving the view, so
      # it drops following, and the source editor's per-frame follow of
      # the caret does not snap it back.
      def scroll_to_remarked_line!(line_id : String) : Nil
        row = annotation_buffer_row(line_id) || return
        target = if lines = read_caret_lines
                   annotation_read_row(lines, row)
                 elsif structured_body_lines.nil?
                   annotation_source_row(row)
                 end
        return unless target
        @body_scroll.scroll({target - 1, 0}.max - @body_scroll.offset)
      end

      # The caret's visual row is handed to `#follow` first, exactly as the
      # draw's `#scroll_body_to_caret!` will hand it on the next frame, so
      # that frame sees no change and leaves following off. Without it a
      # bar that has not yet seen this caret -- a script's click runs
      # before the first frame -- re-arms there and snaps the view back
      # to the caret (measured: `annotations-row-scrolls-editing` read
      # body_scroll 21, the caret's, rather than the line's 19).
      private def annotation_source_row(row : Int32) : Int32?
        layout = body_layout
        wrapped = layout.wrapped_lines(@body_wrap)
        index = wrapped.index { |wl| wl.logical_row == row } || return nil
        rows = body_rows(wrapped)
        @body_scroll.update(rows.size, body_visible_rows)
        caret = layout.visual_index_of(display_pos(@body_editor.cursors[0].cursor), wrapped) || 0
        @body_scroll.follow(rows.visual_of(caret))
        rows.visual_of(index)
      end

      private def annotation_read_row(lines : Array(StyledLine), row : Int32) : Int32?
        from = body_offset_of(RaylibWidgets::TextEditor::Pos.new(row, 0))
        to = from + @body_editor.line(row).size
        @body_scroll.update(lines.size, body_visible_rows)
        read_stops(lines).index { |stops| stops.any? { |s| s.offset >= from && s.offset < to } }
      end
    end
  end
end
