require "raylib-compose"
require "raylib-compose/raylib_adapter"
require "./app"

module Burl
  module UI
    # `App`'s side of the composition kit (#571): the four calls a kit
    # panel is reached through -- drawn, declared as regions, reported as
    # the frame's overlay, and updated -- plus the viewport and canvas
    # they share.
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

      # Built per call rather than kept, so the font and the scheme it
      # resolves are this frame's: a font reload or a theme edit shows on
      # the next frame the way it did when the panel drew itself.
      private def kit_canvas : RaylibCompose::RaylibCanvas
        RaylibCompose::RaylibCanvas.new(face_font(Fonts::Face::Regular), Fonts::TEXT_SPACING,
          ->kit_colour(RaylibCompose::Role),
          ->(name : String, r : RaylibCompose::Rect) { record_region(name, r.x, r.y, r.w, r.h) })
      end

      # What each kit role is in burl's scheme. The same reads the panel
      # made itself before the move: `Palette.background` for its fill,
      # `Palette.text` for its lines, `Chrome.border` for its outline.
      private def kit_colour(role : RaylibCompose::Role) : Raylib::Color
        case role
        in .background? then Palette.background
        in .text?       then Palette.text
        in .border?     then Chrome.border
        end
      end

      private def draw_kit_panel(panel : RaylibCompose::Panel) : Nil
        panel.draw(kit_canvas, panel.placement(kit_viewport))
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
