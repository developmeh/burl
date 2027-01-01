require "raylib-cr"
require "./app"
require "./app_stamps"
require "./stamp_panel_layout"

module Burl
  module UI
    # A pinned sticker under the pointer (plan 1857, ADR-0062 design F; Paul,
    # 2026-11-27, item 2 A, frame "stamp-free-hover"): it is outlined and shows
    # a small x at its top right corner; a press on the x removes it (a
    # tombstone, so it stays gone and the removal travels), and a press
    # anywhere else on it starts a drag that moves it (`app_stamp_drag.cr`).
    #
    # The hover is the topmost sticker (the one drawn last) under the pointer,
    # the x counted as part of it so the pointer can travel to it. Nothing
    # shows while the panel is open, while a drag is going, or for a sticker
    # off the page.
    @[Part("window")]
    class App
      STAMP_X_SIZE  = 14
      STAMP_HOVER   = Raylib::Color.new(r: 0x2F, g: 0x7F, b: 0xE8, a: 0xFF)
      STAMP_X_FILL  = Raylib::Color.new(r: 0xC9, g: 0xC9, b: 0xC9, a: 0xFF)
      STAMP_X_LINE  = Raylib::Color.new(r: 0x83, g: 0x83, b: 0x83, a: 0xFF)
      STAMP_X_LABEL = Raylib::Color.new(r: 0x68, g: 0x68, b: 0x68, a: 0xFF)

      # The hovered sticker's shader when its outline and x drew this frame,
      # for the render rules (`stamp_hover`); nil when none did.
      @stamp_hover_drawn : String? = nil

      # A new frame's draw: no hover has drawn yet. This file is the
      # ivar's one writer (burl-seams); `#draw_page_stamps` calls it.
      protected def forget_stamp_hover_drawn! : Nil
        @stamp_hover_drawn = nil
      end

      # The x's rectangle for a sticker drawn at (`x`, `y`) with side `side`.
      private def stamp_x_rect(x : Int32, y : Int32, side : Int32) : {Int32, Int32, Int32, Int32}
        {x + side - STAMP_X_SIZE // 2, y - STAMP_X_SIZE // 2, STAMP_X_SIZE, STAMP_X_SIZE}
      end

      # The sticker the pointer is on, with its rectangle, or nil. Only a
      # sticker that drew counts: one waiting for Enable shaders is not on
      # screen, so it is never hovered, pressed or grabbed (review 2045
      # item 1 A).
      private def hovered_stamp : {Burl::Stamps::Stamp, Int32, Int32, Int32}?
        return unless page_stamps_shown? && @stamp_panel.nil? && @stamp_drag.nil?
        mx, my = stamp_pointer
        return unless StampDrop.in?(stamp_page_rect, mx, my)
        found = nil.as({Burl::Stamps::Stamp, Int32, Int32, Int32}?)
        live_stamps.each do |stamp|
          next unless @stamp_lineages_drawn.includes?(stamp.lineage)
          x, y, side = stamp_screen_rect(stamp)
          over = mx >= x && mx < x + side && my >= y && my < y + side
          over ||= StampPanelLayout.in?(stamp_x_rect(x, y, side), mx, my)
          found = {stamp, x, y, side} if over
        end
        found
      end

      private def draw_stamp_hover : Nil
        stamp, x, y, side = hovered_stamp || return
        @stamp_hover_drawn = stamp.shader
        draw_thin_outline(x - 1, y - 1, side + 2, side + 2, STAMP_HOVER)
        draw_thin_outline(x, y, side, side, STAMP_HOVER)
        rx, ry, w, h = stamp_x_rect(x, y, side)
        Raylib.draw_rectangle(rx, ry, w, h, STAMP_X_FILL)
        draw_thin_outline(rx, ry, w, h, STAMP_X_LINE)
        draw_text("x", rx + (w - measure_text("x", 12)) // 2, ry + (h - 12) // 2, 12, STAMP_X_LABEL)
      end

      # A press on a hovered sticker, before the note sees it: the x removes,
      # the rest of it starts a move. True: the press was the sticker's.
      def update_stamp_hover_press : Bool
        return false unless Raylib::MouseButton::Left.pressed?
        stamp, x, y, side = hovered_stamp || return false
        mx, my = stamp_pointer
        if StampPanelLayout.in?(stamp_x_rect(x, y, side), mx, my)
          Burl::Stamps.new(@db.db).remove(stamp.lineage)
        else
          begin_stamp_move_drag!(stamp, mx, my)
        end
        true
      end

      # The scenario steps for the pointer and the hover:
      # `stamp-hover:N` rests the pointer on the middle of the Nth live
      # sticker; `stamp-remove` presses the hovered one's x; `stamp-grab`
      # presses on the hovered one, starting a move.
      def script_stamp_hover!(step : String) : Nil
        case step
        when "stamp-remove"
          stamp, _, _, _ = hovered_stamp || raise "stamp-remove: no sticker is hovered"
          Burl::Stamps.new(@db.db).remove(stamp.lineage)
        when "stamp-grab"
          stamp, _, _, _ = hovered_stamp || raise "stamp-grab: no sticker is hovered"
          mx, my = stamp_pointer
          begin_stamp_move_drag!(stamp, mx, my)
          hold_stamp_drag_for_scenario!
        else
          n = step[12..].to_i
          stamp = live_stamps[n]? || raise "stamp-hover: there is no sticker #{n}"
          x, y, side = stamp_screen_rect(stamp)
          pin_stamp_pointer!(x + side // 2, y + side // 2)
        end
      end
    end
  end
end
