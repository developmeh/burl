require "raylib-compose"
require "raylib-compose/raylib_adapter"
require "./app"

module Burl
  module UI
    # `App`'s side of the composition kit (#571): the four calls a kit
    # panel is reached through -- drawn, declared as regions, reported as
    # the frame's overlay, and updated -- the two a surface is reached
    # through (drawn, declared), and the viewport and canvas they share.
    #
    # Dispatch stays `App`'s (ADR-0047): each call site is gated on the
    # panel's own `Mode` exactly where the per-panel call it replaced
    # was, so the draw order, the region order and the exhaustive
    # `case @mode` arms are unchanged. What moved is that the four
    # answers now come from one declaration, the panel.
    class App
      # The space a panel is placed in: the window's width and
      # `content_h`, which is what `help_panel_bounds` measured against
      # before the move.
      private def kit_viewport : RaylibCompose::Viewport
        RaylibCompose::Viewport.new(@window_w, content_h)
      end

      # `App` is the canvas's host: every question the adapter asks is
      # answered by the method burl's own drawing already calls, so the
      # kit draws through burl's font path and burl's region list rather
      # than a second copy of either. Asked on every call, so a font
      # reload or a theme edit shows on the next frame, and the canvas
      # itself holds nothing that could go stale.
      include RaylibCompose::RaylibCanvas::Host

      @kit_canvas : RaylibCompose::RaylibCanvas? = nil

      private def kit_canvas : RaylibCompose::RaylibCanvas
        @kit_canvas ||= RaylibCompose::RaylibCanvas.new(self)
      end

      def kit_font : Raylib::Font
        face_font(Fonts::Face::Regular)
      end

      def kit_text_spacing : Float32
        Fonts::TEXT_SPACING
      end

      # The regular face through `Fonts::MeasureCache`, which is what
      # `#measure_text` is, so a width the kit lays out with is the width
      # burl would have measured.
      def kit_measure(text : String, size : Int32) : Int32
        measure_text(text, size)
      end

      def kit_record(name : String, rect : RaylibCompose::Rect) : Nil
        record_region(name, rect.x, rect.y, rect.w, rect.h)
      end

      # What each kit role is in burl's scheme: the reads each surface
      # made itself before it moved. The help panel's fill, lines and
      # outline (`Palette.background`, `Palette.text`, `Chrome.border`);
      # the footer's rule, text, chips and lit band (`Chrome.rule`,
      # `Chrome.text`, `Chrome.hint`, `Chrome.ink`, `HIGHLIGHT`).
      def kit_colour(role : RaylibCompose::Role) : Raylib::Color
        case role
        in .background? then Palette.background
        in .text?       then Palette.text
        in .border?     then Chrome.border
        in .rule?       then Chrome.rule
        in .label?      then Chrome.text
        in .hint?       then Chrome.hint
        in .ink?        then Chrome.ink
        in .highlight?  then HIGHLIGHT
        end
      end

      private def draw_kit_panel(panel : RaylibCompose::Panel) : Nil
        panel.draw(kit_canvas, panel.placement(kit_viewport))
      end

      # A pane's draw. The host computes `rect`, every frame, and hands
      # the same rectangle to `#each_kit_surface_region`.
      private def draw_kit_surface(surface : RaylibCompose::Surface, rect : RaylibCompose::Rect) : Nil
        surface.draw(kit_canvas, rect)
      end

      private def each_kit_surface_region(surface : RaylibCompose::Surface, rect : RaylibCompose::Rect,
                                          & : String, Int32, Int32, Int32, Int32 ->) : Nil
        surface.each_region(rect) { |name, r| yield name, r.x, r.y, r.w, r.h }
      end

      # A kit panel's regions, in the order `#layout_regions` emitted
      # them by hand: `panel.<name>`, then `panel`.
      private def each_kit_panel_region(panel : RaylibCompose::Panel, & : String, Int32, Int32, Int32, Int32 ->) : Nil
        panel.each_region(panel.placement(kit_viewport)) do |name, r|
          yield name, r.x, r.y, r.w, r.h
        end
      end

      private def kit_panel_overlay(panel : RaylibCompose::Panel) : Tuple(String, Tuple(Int32, Int32, Int32, Int32))
        name, r = panel.overlay(panel.placement(kit_viewport))
        {name, r.to_tuple}
      end

      # A panel's dismissal is the `"escape"` verb, the one every modal
      # here leaves by, so a key, a click away and a script close it the
      # same way.
      private def update_kit_panel(panel : RaylibCompose::Panel) : Nil
        outcome = panel.update(RaylibCompose::RaylibInput.poll, panel.placement(kit_viewport))
        @actions["escape"].call if outcome.dismiss?
      end
    end
  end
end
