require "./app"
require "./tree_tooltip"

module Burl
  module UI
    # A date that is not a date, in a todo.txt note (plan 2875, slice
    # BADDATE; note 2910, frame date-2-mark): the misspelled word's wave
    # under it, and one sentence when the pointer rests on it. Which dates
    # those are is `Burl::BadDates`' answer in both views. The changes view,
    # the matrix, the calendar and the Tasks list draw none.
    @[Part("window")]
    class App
      # A marked date and the line it is on: the task's place among the
      # drawn note's tasks in the reading view, the buffer row in the editor.
      record BadDateSpot, line : Int32, date : Burl::BadDates::BadDate

      # Where this frame drew one. A date cut by a line end has one for each part.
      record DrawnBadDate, spot : BadDateSpot, x : Int32, y : Int32, w : Int32

      NO_BAD_DATES = [] of Array(Burl::BadDates::BadDate)

      @drawn_bad_dates = [] of DrawnBadDate
      @edited_bad_dates_memo = RaylibWidgets::BodyMemo(Array(Array(Burl::BadDates::BadDate)), String?).new
      @bad_date_tip = TreeTooltip::Hover(BadDateSpot).new
      @bad_date_changed = false
      @bad_date_ticked = false
      @bad_date_waited = 0.0
      # The sentence in the box this frame drew, for the manifest.
      @bad_date_said : String? = nil

      # `spans`, a todo.txt line's drawn pieces, with each bad date's piece
      # marked. The whole `due:...` piece carries the mark, so the line wraps
      # as it did. The reading view leaves the creation date out.
      private def mark_bad_dates(spans : Array(StyledSpan), todo : Todotxt::TodoLine, line : Int32) : Array(StyledSpan)
        return spans if changes_view?
        Burl::BadDates.of(todo).each do |bad|
          key = bad.key || next
          at = spans.index(&.text.== "#{key}:#{bad.value}") || next
          spans[at] = spans[at].copy_with(bad_date: BadDateSpot.new(line, bad))
        end
        spans
      end

      # The wave under a marked piece's date, which is the end of its text.
      private def draw_bad_date_span(placed : PlacedSpan) : Nil
        span = placed.span
        spot = span.bad_date || return
        lead = measure_text(span.text[0, span.text.size - spot.date.value.size], span.size, span.face)
        draw_bad_date(spot, placed.x + lead, placed.x + span_width(span), placed.y)
      end

      # The editor's bad dates by row, in the columns `layout` shows.
      private def edited_bad_dates(layout : RaylibWidgets::TextEditor) : Array(Array(Burl::BadDates::BadDate))
        return NO_BAD_DATES unless @body_format == "todotxt" && editing_body?
        @edited_bad_dates_memo.get(layout, @body_format) do |lines|
          lines.map { |line| Burl::BadDates.of(Todotxt.parse_line(line)) }
        end
      end

      # The waves of one wrapped row of the editor.
      private def draw_bad_dates_segment(rows : Array(Array(Burl::BadDates::BadDate)),
                                         wl : RaylibWidgets::TextEditor::WrappedLine, y : Int32,
                                         faces : Array({Int32, Int32, Fonts::Face})) : Nil
        rows[wl.logical_row]?.try &.each do |bad|
          from = (bad.start - wl.start_col).clamp(0, wl.text.size)
          to = (bad.stop - wl.start_col).clamp(0, wl.text.size)
          next if to <= from
          draw_bad_date(BadDateSpot.new(wl.logical_row, bad),
            body_text_x + prefix_width(wl.text, faces, from), body_text_x + prefix_width(wl.text, faces, to), y)
        end
      end

      private def draw_bad_date(spot : BadDateSpot, x0 : Int32, x1 : Int32, y : Int32) : Nil
        draw_squiggle(x0, x1, y + {@settings.font_size, ROW_HEIGHT - 3}.min)
        @drawn_bad_dates << DrawnBadDate.new(spot, x0, y, x1 - x0)
      end

      # The date last frame drew at these pixels.
      private def bad_date_at(px : Int32, py : Int32) : BadDateSpot?
        @drawn_bad_dates.find { |d| px >= d.x && px < d.x + d.w && py >= d.y && py < d.y + ROW_HEIGHT }.try(&.spot)
      end

      private def bad_date_tick!(spot : BadDateSpot?, seconds : Float64, dismiss : Bool) : Nil
        @bad_date_changed = @bad_date_tip.tick(spot, seconds, dismiss) || @bad_date_changed
        @bad_date_ticked = true
      end

      # Called beside `#tick_author_card`, in the reading view and the editor.
      private def tick_bad_date : Nil
        spot = author_card_pointer.try do |(x, y)|
          bad_date_at(x, y) if in_body_pane?(x, y) && !link_picker_open?
        end
        bad_date_tick!(spot, frame_seconds, !spot.nil? && tree_tooltip_dismissed?)
        return unless spot && @bad_date_waited > 0
        bad_date_tick!(spot, @bad_date_waited, false)
        @bad_date_waited = 0.0
      end

      private def settle_bad_date : Nil
        bad_date_tick!(nil, 0.0, false) unless @bad_date_ticked
        @bad_date_ticked = false
      end

      private def wait_bad_date(seconds : Float64) : Nil
        @bad_date_waited += seconds if @body_pointer_pinned
      end

      private def bad_date_repaint_hint? : Bool
        changed = @bad_date_changed
        @bad_date_changed = false
        changed
      end

      # The box, 4 px under the date and level with its left edge, in the
      # tree tooltip's colors; over the date when there is no room under it.
      private def draw_bad_date_box : Nil
        @bad_date_said = nil
        spot = @bad_date_tip.shown || return
        at = @drawn_bad_dates.find(&.spot.== spot) || return
        font = @settings.font_size
        lines = TreeTooltip.wrap(spot.date.message, TreeTooltip.max_text_width(@window_w),
          TreeTooltip.max_lines(content_h, ROW_HEIGHT)) { |s| measure_text(s, font) }
        w = lines.max_of { |line| measure_text(line, font) } + 2 * TreeTooltip::PAD_X
        h = lines.size * ROW_HEIGHT + 2 * TreeTooltip::PAD_Y
        gap = TreeTooltip::MARGIN
        y = at.y + ROW_HEIGHT + gap
        y = at.y - gap - h if y + h > content_h - gap
        x = {at.x, @window_w - gap - w}.min
        x, y = {x, gap}.max, {y, gap}.max
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.border)
        lines.each_with_index do |line, k|
          draw_text(line, x + TreeTooltip::PAD_X, y + TreeTooltip.text_inset(ROW_HEIGHT, font) + k * ROW_HEIGHT, font, Chrome.ink)
        end
        @bad_date_said = spot.date.message
      end

      # The manifest's `bad_dates`, each value a wave was drawn under, and
      # `bad_date_box`, the open box's sentence or null.
      private def write_bad_dates_manifest(j : JSON::Builder) : Nil
        j.field "bad_dates" { j.array { @drawn_bad_dates.each { |d| j.string d.spot.date.value } } }
        j.field "bad_date_box", @bad_date_said
      end
    end
  end
end
