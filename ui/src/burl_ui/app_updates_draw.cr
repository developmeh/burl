require "./app_updates"
require "./app_updates_convert"

module Burl
  module UI
    # The Updates view drawn, and its '← Updates' link (plan 369 slice 3).
    # What is drawn, and where a press lands, is `app_updates.cr`'s.
    @[Part("window")]
    class App
      # Text at an SVG baseline, as the frames place it (`#bell_text`).
      private def updates_text(text : String, x : Int32, baseline : Int32, size : Int32,
                               color : Raylib::Color, face : Fonts::Face = Fonts::Face::Regular) : Int32
        draw_text(text, x, baseline - size * 4 // 5, size, color, face)
        measure_text(text, size, face)
      end

      # The line under the control row, cut with ".." at the pane's inset as
      # the rows are (burl-coordinator, 2026-11-06, with F1), and moved down
      # with a wrapped filter. Its region is what it drew.
      private def draw_updates_count(text : String, x : Int32) : Nil
        baseline = UPDATES_COUNT_Y + updates_dy
        clear_w = updates_clear_offered? ? measure_text(CLEAR_ALL, UPDATES_LINE_PX) + 16 : 0
        cut = Footer.truncate(text, updates_right - x - clear_w) { |s| measure_text(s, UPDATES_LINE_PX) }
        if updates_clear_offered?
          updates_text(CLEAR_ALL, updates_right - measure_text(CLEAR_ALL, UPDATES_LINE_PX), baseline, UPDATES_LINE_PX, Palette.link)
        end
        w = updates_text(cut, x, baseline, UPDATES_LINE_PX, Chrome.hint)
        record_region("body.updates.count", x, baseline - UPDATES_LINE_PX, w, UPDATES_LINE_PX + 4)
      end

      # The main pane, as U6-U12 draw it, in place of the note.
      private def draw_updates_view : Nil
        draw_updates_header
        draw_updates_controls
        draw_updates_sort
        x = body_text_x
        if @updates_filter
          draw_updates_asking(x)
        elsif @updates_remarks
          draw_updates_remarked(x)
        elsif updates_strip?
          draw_updates_count(UpdatesFace.off_line(@bell.try(&.open) || 0), x)
          draw_updates_strip(x)
        else
          draw_updates_changes(x)
        end
        updates_targets.each do |hit|
          name = case hit.target
                 in .tab?            then "body.updates.tab"
                 in .filter?         then "body.updates.filter"
                 in .remarks_filter? then "body.updates.remarks_filter"
                 in .row?            then "body.updates.row"
                 in .further?        then "body.updates.further"
                 in .turn_on?        then "body.updates.turn_on"
                 in .clear_all?      then "body.updates.clear_all"
                 in .undo?           then "body.updates.undo"
                 in .convert_open?   then "body.updates.convert_open"
                 in .sort_time?      then "body.updates.sort_time"
                 in .sort_who?       then "body.updates.sort_who"
                 end
          record_region(name, *hit.rect)
        end
        draw_updates_convert
      end

      # "UPDATES  esc", or "UPDATES ?open  esc" with the filter on (U8): the
      # search's header row (`#draw_virtual_header`).
      private def draw_updates_header : Nil
        y = virtual_header_top + (TASKS_HEADER_H - MENU_FONT_SIZE) // 2
        title = UpdatesFace.title(@updates_filter, @updates_remarks)
        draw_text(title, body_text_x, y, MENU_FONT_SIZE, tasks_label_color)
        hint_x = body_text_x + measure_text(title, MENU_FONT_SIZE) + 2 * TASKS_CHIP_PAD
        draw_text(UpdatesFace::ESC_HINT, hint_x, y, MENU_FONT_SIZE, tasks_label_color)
      end

      # "since", the four tabs, and the filter, each lit as the search's
      # lenses are: a band behind the lit one. Dimmed tabs stay live (P8).
      private def draw_updates_controls : Nil
        updates_text(UpdatesFace::SINCE, body_text_x, virtual_lens_y + 15, UPDATES_SINCE_PX, Chrome.hint)
        each_updates_control do |target, window, label, x, y, w|
          lit = case target
                when .filter?         then @updates_filter
                when .remarks_filter? then @updates_remarks
                else                       !updates_tabs_dim? && window == @updates_window
                end
          dim = target.tab? && updates_tabs_dim?
          Raylib.draw_rectangle(x, y, w, TASKS_CHIP_H, Chrome.selection) if lit
          colour = lit ? tasks_chip_on_color : (dim ? tasks_chip_dim_color : tasks_chip_off_color)
          draw_text(label, x + TASKS_CHIP_PAD, y + (TASKS_CHIP_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, colour)
        end
      end

      # U6 and U9's rows, or U10's empty state.
      private def draw_updates_changes(x : Int32) : Nil
        if @updates_rows.empty?
          draw_updates_empty(x)
          return
        end
        open = @bell.try(&.open) || 0
        remarks = @updates_rows.sum(&.remarks)
        draw_updates_count(UpdatesFace.count_line(@updates_window, @updates_rows.size, open, remarks), x)
        if @updates_sort.who?
          draw_updates_who_rows(x)
        else
          draw_updates_change_rows(@updates_rows, x, @updates_who)
        end
      end

      # The remarks chip's list: a row per note with remarks new to you,
      # saying how many and whose newest (369-R2).
      private def draw_updates_remarked(x : Int32) : Nil
        if @updates_remarked.empty?
          draw_updates_count(UpdatesFace::NO_REMARKS, x)
          return
        end
        draw_updates_count(UpdatesFace.remarks_line(@updates_remarked.sum(&.remarks), @updates_remarked.size), x)
        draw_updates_change_rows(@updates_remarked, x)
      end

      # Rows of the change list's shape: title and markers, then when ·
      # what changed, or what was remarked.
      private def draw_updates_change_rows(rows : Array(Burl::Updates::Row), x : Int32,
                                           who : Hash(Int64, Array(UpdatesWho::Share))? = nil) : Nil
        each_updates_row_band do |i, y|
          row = rows[i]
          draw_updates_row_title(row.title, row.open, x, y, row.remarks)
          meta_x = x + updates_text(BellFace.when_prefix(row.updated_at, CLOCK_OVERRIDE, TODAY_OVERRIDE),
            x, y + 36, UPDATES_META_PX, Chrome.hint)
          shares = who.try(&.[row.note_id]?)
          meta_x = draw_updates_names(shares, meta_x, y + 36, row) if shares && !row.said.remarked?
          draw_updates_what(row, meta_x, y + 36)
        end
      end

      # A row's counts, or its word.
      private def draw_updates_what(row : Burl::Updates::Row, x : Int32, baseline : Int32) : Nil
        UpdatesFace.what(row).each do |(part, kind)|
          x += updates_text("#{part} ", x, baseline, UPDATES_META_PX, updates_part_color(kind))
        end
      end

      # A row's writers after its time (W-1, W-2): each name in the author
      # card's ink, newest first, joined with ", " and followed by the
      # separator its counts come after. Cut with ".." where the names do
      # not fit before the counts, so the counts always show. Returns where
      # the counts start.
      private def draw_updates_names(shares : Array(UpdatesWho::Share), x : Int32, baseline : Int32,
                                     row : Burl::Updates::Row) : Int32
        counts = UpdatesFace.what(row).map(&.[0]).join(" ")
        tail = "#{BellFace::SEP}#{counts}"
        room = updates_right - x - measure_text(tail, UPDATES_META_PX)
        whole = UpdatesWho.names(shares)
        cut = Footer.truncate(whole, room) { |s| measure_text(s, UPDATES_META_PX) }
        # Not even ".." fits (a narrow pane): the row keeps its counts and drops the names.
        return x if cut.empty?
        drawn = 0
        shares.each_with_index do |share, i|
          break if drawn >= cut.size
          text = i.zero? ? share.name : ", #{share.name}"
          piece = cut[drawn, text.size]
          drawn += piece.size
          x += updates_text(piece, x, baseline, UPDATES_META_PX, author_card_ink(share.card.tone))
        end
        x + updates_text(BellFace::SEP, x, baseline, UPDATES_META_PX, Chrome.hint)
      end

      # 'sort  time | who' at the header row's right end (W-3), lit as the
      # tabs are. Only on the change list.
      private def draw_updates_sort : Nil
        return unless updates_sort_offered?
        first = true
        each_updates_sort_chip do |target, label, x, y, w|
          if first
            sw = measure_text(UpdatesFace::SORT, UPDATES_SINCE_PX)
            updates_text(UpdatesFace::SORT, x - TASKS_CHIP_GAP - sw - TASKS_CHIP_PAD, y + 15, UPDATES_SINCE_PX, Chrome.hint)
            first = false
          end
          lit = target.sort_who? == @updates_sort.who?
          Raylib.draw_rectangle(x, y, w, TASKS_CHIP_H, Chrome.selection) if lit
          draw_text(label, x + TASKS_CHIP_PAD, y + (TASKS_CHIP_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE,
            lit ? tasks_chip_on_color : tasks_chip_off_color)
        end
      end

      # Sort by who: a heading per writer, in the card's ink, with how many
      # notes; a divider above each after the first; and under each the
      # notes that writer's lines are in, each with only that writer's counts.
      private def draw_updates_who_rows(x : Int32) : Nil
        each_updates_who_band do |i, y|
          s, e = @updates_slots[i]
          section = @updates_sections[s]
          if e.nil?
            base = y
            unless s.zero?
              Raylib.draw_rectangle(x, y + 6, updates_right - x, 1, Chrome.rule)
              base = y + 14
            end
            w = updates_text(section.name, x, base + 16, UPDATES_LINE_PX, author_card_ink(section.card.tone), Fonts::Face::Bold)
            updates_text(UpdatesFace.notes_count(section.entries.size), x + w + 10, base + 16, UPDATES_META_PX, Chrome.hint)
          else
            row, share = section.entries[e]
            draw_updates_row_title(row.title, row.open, x, y, row.remarks)
            meta_x = x + updates_text(BellFace.when_prefix(row.updated_at, CLOCK_OVERRIDE, TODAY_OVERRIDE),
              x, y + 36, UPDATES_META_PX, Chrome.hint)
            if share.lines.zero? || !@updates_window.looked? || row.said.remarked?
              draw_updates_what(row, meta_x, y + 36)
            else
              BellFace.what_parts(share.added, share.changed, share.removed).each do |(part, kind)|
                meta_x += updates_text("#{part} ", meta_x, y + 36, UPDATES_META_PX, updates_part_color(kind.as(BellFace::Part?)))
              end
            end
          end
        end
      end

      private def updates_part_color(kind : BellFace::Part?) : Raylib::Color
        case kind
        in Nil                     then Chrome.hint
        in BellFace::Part::Added   then Palette.seen_added
        in BellFace::Part::Changed then Palette.text
        in BellFace::Part::Removed then Palette.seen_removed
        in BellFace::Part::Remark  then Palette.remark
        end
      end

      # U10, and the empty windows ruled on 2026-11-06 (P7): the sentence,
      # then the wider windows when there are any.
      #
      # Under them, 369-R4b's strip while a clear can be taken back.
      private def draw_updates_empty(x : Int32) : Nil
        if cleared = cleared_at(ClearPlace::Updates)
          Raylib.draw_rectangle(x, 134 + updates_dy, updates_right - x, 30, cleared_band)
          updates_text(cleared.label, x + 10, 154 + updates_dy, UPDATES_META_PX, Palette.text)
          # Bold, as 369-R4b draws it and the bell's strip does.
          uw = measure_text(UNDO, UPDATES_META_PX, Fonts::Face::Bold)
          updates_text(UNDO, updates_right - 10 - uw, 154 + updates_dy, UPDATES_META_PX, Palette.link, Fonts::Face::Bold)
        end
        draw_updates_count(UpdatesFace.empty(@updates_window), x)
        return if UpdatesFace.wider(@updates_window).empty?
        updates_text(UpdatesFace::FURTHER, x, 118 + updates_dy, UPDATES_LINE_PX, Palette.text)
        updates_targets.each do |hit|
          next unless hit.target.further?
          updates_text(hit.window.try(&.key) || "", hit.rect[0], 118 + updates_dy, UPDATES_LINE_PX, Palette.link)
        end
      end

      # U8 and U12b: a row per note holding open questions, naming its first.
      private def draw_updates_asking(x : Int32) : Nil
        if @updates_asking.empty?
          draw_updates_count(UpdatesFace::NO_OPEN, x)
          return
        end
        line = UpdatesFace.questions_line(@updates_asking.sum(&.open), @updates_asking.size)
        draw_updates_count(line, x)
        each_updates_row_band do |i, y|
          row = @updates_asking[i]
          draw_updates_row_title(row.title, row.open, x, y)
          asked = BellFace.asked_label(row.asked_ms, CLOCK_OVERRIDE, TODAY_OVERRIDE)
          meta = asked.empty? ? row.question : "#{asked}#{BellFace::SEP}#{row.question}"
          room = updates_right - x
          updates_text(Footer.truncate(meta, room) { |s| measure_text(s, UPDATES_META_PX) }, x, y + 36, UPDATES_META_PX, Chrome.hint)
        end
      end

      # A row's title, and its markers at the right: '? N open' (U6, U8),
      # and '✎ N new' left of it (369-R2), each only when it counts.
      private def draw_updates_row_title(title : String, open : Int32, x : Int32, y : Int32, remarks : Int32 = 0) : Nil
        markers = [BellFace.remark_marker(remarks), BellFace.open_marker(open)].compact
        widths = markers.map { |m| measure_text(m, UPDATES_MARK_PX) + 12 }
        used = widths.sum + widths.size * 8
        room = updates_right - x - used
        updates_text(Footer.truncate(title, room) { |s| measure_text(s, UPDATES_TITLE_PX) }, x, y + 16, UPDATES_TITLE_PX, Palette.link)
        mx = updates_right - used + 8
        markers.each_with_index do |marker, i|
          draw_thin_outline(mx, y + 3, widths[i], 17, Palette.link)
          updates_text(marker, mx + 6, y + 16, UPDATES_MARK_PX, Palette.link)
          mx += widths[i] + 8
        end
      end

      # U12's strip: a grey band holding the sentence and 'Turn it on'.
      private def draw_updates_strip(x : Int32) : Nil
        band_x = x - 6
        Raylib.draw_rectangle(band_x, 100 + updates_dy, updates_right - band_x, 26, updates_strip_band)
        said = updates_text(UpdatesFace::STRIP, x + 2, 118 + updates_dy, UPDATES_LINE_PX, Palette.text)
        updates_text(UpdatesFace::TURN_ON, x + 2 + said + 10, 118 + updates_dy, UPDATES_LINE_PX, Palette.link)
      end

      # U12 fills the strip (232, 232, 232): the page moved 7% toward the
      # text, mixed here so it follows the theme.
      private def updates_strip_band : Raylib::Color
        bg = Palette.background
        ink = Palette.text
        mix = ->(a : UInt8, b : UInt8) { (a.to_i + (b.to_i - a.to_i) * 7 // 100).to_u8 }
        Raylib::Color.new(r: mix.call(bg.r, ink.r), g: mix.call(bg.g, ink.g), b: mix.call(bg.b, ink.b), a: 255)
      end

      # --- '← Updates' (U11) -------------------------------------------------

      # Offered on the note a row opened, while it is the note shown and is
      # being read: not over the view itself, a reference, or the editor.
      def updates_back_offered? : Bool
        back = @updates_back || return false
        back == @body_note_id && !@updates_open && @shown.nil? && !editing_body?
      end

      # Floating at the top right of the pane, over the end of the note's
      # first line, on a patch of the pane's own background (ruled
      # 2026-11-06 with U11's position: 908-998 on a 1040 px pane edge).
      # Kept inside the pane, and nil in a pane too narrow for it, where
      # only Esc goes back (`UpdatesFace.back_x`; burl-support's F2).
      def updates_back_bounds : Tuple(Int32, Int32, Int32, Int32)?
        w = measure_text(UpdatesFace::BACK, UPDATES_META_PX) + 16
        x = UpdatesFace.back_x(@body_pane_x, @body_pane_width, w) || return nil
        # Below the path row, over the end of the note's first line (`#path_row_h`
        # moves the note down, and a press above `TEXT_TOP + path_row_h` is not
        # in the body pane, so a link on the row could not be pressed).
        {x, virtual_header_top + path_row_h, w, ROW_HEIGHT}
      end

      # A press on the link, and only inside the pane: in a narrow window
      # the link's old place reached into the tree (F2).
      def updates_back_at?(px : Int32, py : Int32) : Bool
        return false unless updates_back_offered? && in_body_pane?(px, py)
        x, y, w, h = updates_back_bounds || return false
        px >= x && px < x + w && py >= y && py < y + h
      end

      private def draw_updates_back : Nil
        return unless updates_back_offered?
        x, y, w, h = updates_back_bounds || return
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        updates_text(UpdatesFace::BACK, x + 8, y + 15, UPDATES_META_PX, Palette.link)
        record_region("body.updates_back", x, y, w, h)
      end

      # --- the manifest ------------------------------------------------------

      # `updates`: whether the view is up, its window and filter, the rows
      # it lists by title, and whether '← Updates' is offered.
      private def manifest_updates(j : JSON::Builder) : Nil
        j.field "updates" do
          j.object do
            j.field "open", @updates_open
            j.field "window", @updates_window.key
            j.field "filter", @updates_filter
            j.field "remarks_filter", @updates_remarks
            j.field "strip", @updates_open && updates_strip?
            j.field "back", updates_back_offered?
            j.field "wrapped", @updates_open && updates_filter_wrapped?
            j.field "sort", @updates_sort.to_s.downcase
            # Plan 369 slice 4: under time, each row's writers in row order; under
            # who, each heading with its rows.
            j.field "who" do
              j.array do
                if !@updates_filter && !@updates_remarks && !updates_strip? && !@updates_sort.who?
                  @updates_rows.each { |row| j.string UpdatesWho.names(@updates_who[row.note_id]? || [UpdatesWho.none_share]) }
                end
              end
            end
            j.field "groups" do
              j.array do
                if !@updates_filter && !@updates_remarks && !updates_strip? && @updates_sort.who?
                  @updates_sections.each { |s| j.string "#{s.name}: #{s.entries.map { |(row, _)| row.title }.join(" | ")}" }
                end
              end
            end
            j.field "rows" do
              j.array do
                if @updates_filter
                  @updates_asking.each { |row| j.string row.title }
                elsif @updates_remarks
                  @updates_remarked.each { |row| j.string row.title }
                elsif !updates_strip?
                  @updates_rows.each { |row| j.string row.title }
                end
              end
            end
          end
        end
      end
    end
  end
end
