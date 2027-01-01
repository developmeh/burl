require "raylib-cr"
require "./app"
require "./app_stamps"
require "./stamp_drop"
require "./stamp_page"

module Burl
  module UI
    # Dragging a sticker (plan 1857, ADR-0062 design F; Paul, 2026-11-27,
    # items 1 A and 2 A, and the coordinator's rulings a to d on the states
    # the frames did not draw).
    #
    # Two drags, one state: a **placing** drag starts on a tile of the stamp
    # panel, and a **moving** drag starts on a pinned sticker. Either way the
    # sticker follows the pointer, held where it was grabbed, in a dashed
    # amber outline, and letting go decides (`StampDrop.pins?`):
    #
    # - on the note's page, not on the panel and not on the RUN bar or its
    #   panel: a placing drag pins a new sticker there and the panel closes; a
    #   moving drag writes the move (a new row for the lineage);
    # - anywhere else: nothing is written; a placing drag leaves the panel
    #   open, and a moving drag leaves the sticker where it was (ruling a).
    #
    # A recipe's run is not asked (ruling b). Place, and Enter, pin the chosen
    # sticker in the middle of the visible page (ruling d).
    @[Part("window")]
    class App
      STAMP_DASH = 5

      record StampDragState, shader : String, starter : Bool, animation : String, size_cells : Int32,
        lineage : String?, grab_x : Int32, grab_y : Int32, image_hash : String? = nil, caption : String? = nil

      @stamp_drag : StampDragState? = nil
      # A drag a scenario started is held until its `stamp-release`: the
      # harness has no button to hold down.
      @stamp_drag_scripted = false
      # A scenario cannot move the mouse: `stamp-pointer:x:y` (and
      # `stamp-hover:N`) rest the pointer there for every frame after.
      @stamp_pointer_pinned : {Int32, Int32}? = nil
      # The ghost this frame, for the render rules (`stamp_ghost`): "<shader>
      # drawn", "<shader> waiting", or nil with no drag.
      @stamp_ghost_drawn : String? = nil

      # A new frame's draw: no ghost has drawn yet. This file is the ivar's
      # one writer (burl-seams); `#draw_page_stamps` calls it, so a frame
      # that never reaches `#draw_stamp_ghost` reports none.
      protected def forget_stamp_ghost_drawn! : Nil
        @stamp_ghost_drawn = nil
      end

      # Rests a scenario's pointer at (`x`, `y`) for every frame after.
      def pin_stamp_pointer!(x : Int32, y : Int32) : Nil
        @stamp_pointer_pinned = {x, y}
      end

      private def stamp_pointer : {Int32, Int32}
        @stamp_pointer_pinned || {Raylib.get_mouse_x, Raylib.get_mouse_y}
      end

      private def stamp_being_moved?(lineage : String) : Bool
        @stamp_drag.try(&.lineage) == lineage
      end

      # What a drop may not land on: the panel while it is open, and a
      # recipe's RUN bar and RUN panel from its top to the content's bottom.
      private def stamp_blocked : Array(StampDrop::Rect)
        blocked = [] of StampDrop::Rect
        if @stamp_panel
          px, py = stamp_panel_origin
          blocked << {px, py, StampPanelLayout::W, StampPanelLayout::H}
        end
        if top = recipe_run_top
          blocked << {@body_pane_x - 1, top, @body_pane_width + 1, content_h - top}
        end
        blocked
      end

      # A placing drag from the panel's chosen tile, held by its middle.
      # Marks the drag in progress as a scenario's, held until released.
      def hold_stamp_drag_for_scenario! : Nil
        @stamp_drag_scripted = true if @stamp_drag
      end

      def begin_stamp_place_drag! : Nil
        panel = @stamp_panel || return
        chosen = panel.chosen || return
        half = panel.size_cells * ROW_HEIGHT // 2
        @stamp_drag = StampDragState.new(chosen.shader, chosen.starter, panel.animation, panel.size_cells,
          nil, half, half, chosen.image_hash, stamp_caption_text || chosen.default_caption)
      end

      # A moving drag of `stamp`, held where the pointer is on it.
      def begin_stamp_move_drag!(stamp : Burl::Stamps::Stamp, mx : Int32, my : Int32) : Nil
        x, y, _ = stamp_screen_rect(stamp)
        @stamp_drag = StampDragState.new(stamp.shader, false, stamp.animation, stamp.size_cells,
          stamp.lineage, mx - x, my - y, stamp.image_hash, stamp.caption)
      end

      # Letting go at (`mx`, `my`).
      def finish_stamp_drag!(mx : Int32, my : Int32) : Nil
        drag = @stamp_drag || return
        @stamp_drag = nil
        @stamp_drag_scripted = false
        return unless StampDrop.pins?(mx, my, stamp_page_rect, stamp_blocked)
        x8, y8 = StampPage.spot(mx - drag.grab_x, my - drag.grab_y, @body_pane_x, body_text_top,
          stamp_scroll_px, ROW_HEIGHT)
        if lineage = drag.lineage
          Burl::Stamps.new(@db.db).move(lineage, x8, y8)
        elsif stamp_pin!(drag.shader, drag.starter, drag.animation, drag.size_cells, x8, y8, drag.image_hash, drag.caption)
          close_stamp_panel!
        end
      rescue Burl::Stamps::Error
      end

      # Place and Enter (ruling d): the chosen sticker in the middle of the
      # visible page, and the panel closes, as after a drop. With "+ picture"
      # chosen there is no sticker, so Place does nothing (frame
      # pics-keys-a). `at` pins the sticker's time, for a scenario.
      def stamp_place!(at : String? = nil) : Nil
        panel = @stamp_panel || return
        chosen = panel.chosen || return
        side = panel.size_cells * ROW_HEIGHT
        sx, sy = StampDrop.middle(stamp_page_rect, side)
        x8, y8 = StampPage.spot(sx, sy, @body_pane_x, body_text_top, stamp_scroll_px, ROW_HEIGHT)
        close_stamp_panel! if stamp_pin!(chosen.shader, chosen.starter, panel.animation, panel.size_cells, x8, y8,
                                chosen.image_hash, stamp_caption_text || chosen.default_caption, at)
      end

      # Enter: Place, or the browser when the arrow keys rest on "+ picture"
      # (PICTURE-KEYS, frame pics-keys-a). The Place button is not Enter:
      # it stays grey and does nothing there.
      def stamp_enter! : Nil
        if @stamp_panel.try(&.add_tile_chosen?)
          open_picture_browser!
        else
          stamp_place!
        end
      end

      # Writes a new sticker at (`x8`, `y8`). A starter is copied into the
      # file first, with no trust granted, unless the file already holds it
      # as burl's own source; the stamp then draws once the person has
      # pressed Enable shaders. False when nothing was written.
      # A picture sticker carries its picture's hash and installs nothing;
      # any sticker carries the caption typed in the panel.
      private def stamp_pin!(shader : String, starter : Bool, animation : String, size : Int32,
                             x8 : Int32, y8 : Int32, image_hash : String? = nil, caption : String? = nil,
                             at : String? = nil) : Bool
        note = @body_note_id || return false
        if image_hash
          if starter && (sticker = StickerPictures.for_hash(image_hash))
            store_stamp_picture!(note, sticker.file, sticker.bytes, image_hash)
          end
        elsif starter && !sticker_in_file?(shader) && !install_starter!(shader)
          return false
        end
        Burl::Stamps.new(@db.db).place(note, shader, x8, y8, animation, size, image_hash: image_hash, caption: caption, at: at)
        true
      rescue Burl::Stamps::Error
        false
      end

      # Each frame of a drag: the pointer is followed by the draw, and
      # letting go finishes it. True: the drag has the frame.
      def update_stamp_drag : Bool
        return false unless @stamp_drag
        unless @stamp_drag_scripted || Raylib::MouseButton::Left.down?
          mx, my = stamp_pointer
          finish_stamp_drag!(mx, my)
        end
        true
      end

      # The sticker following the pointer, over everything in the body.
      # Its amber dashes go with it: a sticker whose shader is not enabled
      # draws nothing, so its ghost draws nothing either (review 2045 item
      # 1 A). A drag can outlive the trust it started under.
      private def draw_stamp_ghost : Nil
        @stamp_ghost_drawn = nil
        drag = @stamp_drag || return
        mx, my = stamp_pointer
        side = drag.size_cells * ROW_HEIGHT
        x, y = mx - drag.grab_x, my - drag.grab_y
        drew = paint_stamp(drag.shader, drag.image_hash, drag.caption, "drag:#{drag.shader}:#{drag.image_hash}:#{drag.animation}",
          drag.animation, x, y, side, drag.starter)
        @stamp_ghost_drawn = "#{drag.shader} #{drew ? "drawn" : "waiting"}"
        draw_stamp_dashes(x, y, side) if drew
      end

      private def draw_stamp_dashes(x : Int32, y : Int32, side : Int32) : Nil
        (0...side).step(STAMP_DASH * 2) do |d|
          len = {STAMP_DASH, side - d}.min
          Raylib.draw_rectangle(x + d, y, len, 2, STAMP_AMBER)
          Raylib.draw_rectangle(x + d, y + side - 2, len, 2, STAMP_AMBER)
          Raylib.draw_rectangle(x, y + d, 2, len, STAMP_AMBER)
          Raylib.draw_rectangle(x + side - 2, y + d, 2, len, STAMP_AMBER)
        end
      end
    end
  end
end
