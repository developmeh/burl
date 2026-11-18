require "./app"
require "./frame_stats"

module Burl
  module UI
    # The frame view (plan 186, REVIEW 1532, RV3; Paul: "As drawn, shipped
    # before the flip"): a small readout at the body pane's top right,
    # computed from the frame ring by `FrameStats`.
    #
    # Shown and hidden by the `frame-view-toggle` action, the File menu's
    # "Show frame view" / "Hide frame view" row. It lasts for this session
    # only: it is off at every launch and nothing is saved (the
    # coordinator's ruling, matching Paul's ruling for the composition
    # view's switches). It takes no input. "details", which RV3 draws,
    # joins it when the composition view it opens exists, so that it is
    # never a control that does nothing.
    #
    # It is the region `frame_view`, emitted after the tree tooltip in
    # draw order, because it is drawn there.
    class App
      FRAME_VIEW_W        = 256
      FRAME_VIEW_H        = 118
      FRAME_VIEW_MARGIN   =   4
      FRAME_VIEW_TEXT     =  12
      FRAME_VIEW_LINE     =  17
      FRAME_VIEW_PAD      =   8
      FRAME_VIEW_STRIP_H  =  28
      FRAME_VIEW_BAR_STEP =   2

      getter? frame_view_shown : Bool = false

      def toggle_frame_view! : Nil
        @frame_view_shown = !@frame_view_shown
      end

      # The tree tooltip, then the frame view above every pane and below
      # the floating panels and menus. One call in `#draw`, which is at
      # its line limit, so the view's draw rides on the line that was
      # already there.
      private def draw_tooltip_and_frame_view : Nil
        draw_host_surface(HostSurface::Id::TreeTooltip)
        draw_frame_view if frame_view_drawn?
      end

      # Shown, and the body pane wide enough to hold it. In a narrower body
      # the box would spill over the tree pane, so it is not drawn and its
      # region is not emitted until the window widens (burl-support's break
      # pass).
      #
      # It takes no input: a click inside it reaches whatever is drawn
      # underneath, the body's text or a link. Its right edge stops 4 px
      # inside the body pane, and the body's scrollbar starts 6 px outside it
      # (`BODY_SCROLLBAR_INSET`), so it never covers the scrollbar.
      def frame_view_drawn? : Bool
        @frame_view_shown && @body_pane_width >= FRAME_VIEW_W + 2 * FRAME_VIEW_MARGIN
      end

      # At the body pane's top right, inside its right edge.
      def frame_view_rect : Tuple(Int32, Int32, Int32, Int32)
        x = @body_pane_x + @body_pane_width - FRAME_VIEW_MARGIN - FRAME_VIEW_W
        {x, FRAME_VIEW_MARGIN * 2, FRAME_VIEW_W, FRAME_VIEW_H}
      end

      private def draw_frame_view : Nil
        x, y, w, h = frame_view_rect
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.border)
        unless stats = FrameStats.from(@frame_ring)
          draw_text_at("no frames yet", (x + FRAME_VIEW_PAD).to_f32, y + FRAME_VIEW_PAD,
            FRAME_VIEW_TEXT, Chrome.hint)
          return
        end
        stats.lines.each_with_index do |line, i|
          face = i.zero? ? Fonts::Face::Bold : Fonts::Face::Regular
          draw_text_at(line, (x + FRAME_VIEW_PAD).to_f32, y + FRAME_VIEW_PAD + i * FRAME_VIEW_LINE,
            FRAME_VIEW_TEXT, Chrome.text, face)
        end
        strip_y = y + h - FRAME_VIEW_PAD - FRAME_VIEW_STRIP_H
        strip_w = FrameStats::BARS * FRAME_VIEW_BAR_STEP
        draw_thin_outline(x + FRAME_VIEW_PAD, strip_y, strip_w, FRAME_VIEW_STRIP_H, Chrome.border_quiet)
        # Newest at the right, so a short history leaves the left empty.
        start = x + FRAME_VIEW_PAD + (FrameStats::BARS - stats.bars.size) * FRAME_VIEW_BAR_STEP
        stats.bars.each_with_index do |drawn, i|
          Raylib.draw_rectangle(start + i * FRAME_VIEW_BAR_STEP, strip_y + 4, 1, FRAME_VIEW_STRIP_H - 6,
            drawn ? Chrome.text : Chrome.rule)
        end
      end

      # `frame-view-fixture:<name>`, a script step: loads a recorded
      # history into the frame ring and freezes it, so a render scenario
      # photographs known numbers (`FrameRing#load_fixture!`).
      #
      # - `animating`: RV3's top frame. 15 fps, every frame redrawn and
      #   forced by the animation gate, 4.1 ms draw, 0.66 ms decoration.
      # - `idle`: RV3's inset, and what anyone sees before the flip. 15 fps,
      #   two redraws a second (the composite floor), nothing decorated.
      def load_frame_view_fixture!(name : String) : Nil
        entries = (1..150).map do |i|
          case name
          when "animating"
            interval = i % 20 == 0 ? 71.0 : 66.7
            FrameRing::Entry.new(i.to_i64, i.to_i64 * 67, interval, true, true, 4.1, 4.5, 0.66, nil, nil)
          when "idle"
            drawn = i % 15 == 0 || i % 15 == 8 # twice in 15 frames: the 0.5 s floor
            FrameRing::Entry.new(i.to_i64, i.to_i64 * 67, 66.7, drawn, false,
              drawn ? 3.9 : 0.0, drawn ? 4.3 : 0.4, 0.0, nil, nil)
          else
            raise ArgumentError.new("frame-view-fixture: no fixture named #{name.inspect}")
          end
        end
        @frame_ring.load_fixture!(entries)
      end
    end
  end
end

module Burl
  module UI
    class App
      # What "Show >" opens (Paul, REVIEW 1532 Q6): the view toggles, each
      # named for what a click will do, as the note-ids row was (#354, frames
      # 354-3a and 354-3b on note 892). It reopens the File menu with these
      # rows, as "Open recent >" does, so its keys are the File menu's own.
      private def show_menu_entries : Array(RaylibWidgets::PopupMenu::Entry)
        [
          RaylibWidgets::PopupMenu::Entry.new(
            @settings.show_note_ids ? "Hide note ids" : "Show note ids", "note-ids-toggle"),
          RaylibWidgets::PopupMenu::Entry.new(
            frame_view_shown? ? "Hide frame view" : "Show frame view", "frame-view-toggle"),
        ]
      end
    end
  end
end
