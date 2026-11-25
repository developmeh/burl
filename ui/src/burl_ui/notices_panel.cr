require "raylib-compose"
require "raylib-widgets/scrollbar"
require "./footer"
require "./notice_log"

module Burl
  module UI
    # The History of notices, opened from the File menu's "Notices" row
    # (plan 285 SLICE 4, REVIEW 1751 frames notices-2-history and
    # notices-3-empty): the session's footer notices, newest first, each
    # with the time it was said. A panel of the composition kit, shaped
    # like `HelpPanel`, and raylib-free so `notices_panel_spec.cr` drives
    # it headless.
    #
    # It shows the entries it was opened with. A notice said while it is
    # open is read the next time it opens, on `HelpPanel`'s rule that
    # nothing here is a place to resume.
    class NoticesPanel
      include RaylibCompose::Panel

      MAX_W   = 700
      MAX_H   = 440
      MARGIN  =  16
      PAD     =  16
      RULE_Y  =  38
      FIRST_Y =  52
      ROW_H   =  28
      TEXT_X  =  90
      TITLE   = "NOTICES"
      CLOSE   = "esc  close"
      EMPTY   = "No notices yet"

      PLACEMENT = RaylibCompose::Placement::Centred.new(MAX_W, MAX_H, MARGIN)

      def initialize(@entries : Array(NoticeLog::Entry), @text_size : Int32)
        @scroll = RaylibWidgets::Scrollbar.new
      end

      def name : String
        "panel.notices"
      end

      def placement(view : RaylibCompose::Viewport) : RaylibCompose::Rect
        PLACEMENT.place(view)
      end

      def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
        canvas.fill(rect, RaylibCompose::Role::Background)
        canvas.outline("panel.notices.border", rect, RaylibCompose::Role::Border)
        canvas.text(TITLE, rect.x + PAD, rect.y + PAD - 2, @text_size, RaylibCompose::Role::Text)
        close_x = rect.x + rect.w - PAD - canvas.measure(CLOSE, @text_size)
        canvas.text(CLOSE, close_x, rect.y + PAD - 2, @text_size, RaylibCompose::Role::Hint)
        canvas.hrule("panel.notices.rule", rect.x, rect.y + RULE_Y, rect.w, RaylibCompose::Role::Rule)

        if @entries.empty?
          canvas.text(EMPTY, rect.x + PAD, rect.y + FIRST_Y + 4, @text_size, RaylibCompose::Role::Hint)
          return
        end

        rows = visible_rows(rect.h)
        @scroll.update(@entries.size, rows)
        first = @scroll.offset
        avail = rect.w - TEXT_X - PAD
        (first...{first + rows, @entries.size}.min).each_with_index do |i, slot|
          y = rect.y + FIRST_Y + slot * ROW_H
          entry = @entries[i]
          canvas.text(entry.at, rect.x + PAD, y, @text_size, RaylibCompose::Role::Hint)
          shown = Footer.truncate(entry.text, avail) { |s| canvas.measure(s, @text_size) }
          canvas.text(shown, rect.x + TEXT_X, y, @text_size, RaylibCompose::Role::Text)
        end
      end

      def update(input : RaylibCompose::Input, rect : RaylibCompose::Rect) : Outcome
        return Outcome::Dismiss if input.escape_pressed
        @scroll.update(@entries.size, visible_rows(rect.h))
        wheel = input.wheel
        @scroll.scroll(-(wheel * 3).to_i) unless wheel == 0

        return Outcome::Stay unless input.left_pressed
        return Outcome::Stay if rect.contains?(input.mouse_x, input.mouse_y)
        Outcome::Dismiss
      end

      def clicks_away? : Bool
        true
      end

      # The newest notice still drawn first: 0 until the wheel moves it.
      def scroll_offset : Int32
        @scroll.offset
      end

      private def visible_rows(h : Int32) : Int32
        {(h - FIRST_Y - PAD) // ROW_H, 1}.max
      end
    end
  end
end
