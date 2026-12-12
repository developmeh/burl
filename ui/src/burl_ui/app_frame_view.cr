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
    # view's switches). Its one control is "details", which opens the
    # composition view (`app_composition.cr`); the rest takes no input.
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
      # Apart from "details", it takes no input: a click elsewhere inside it
      # reaches whatever is drawn underneath, the body's text or a link. Its right edge stops 4 px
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
        dx, dy, dw, _ = frame_view_details_rect
        tw = measure_text(FRAME_VIEW_DETAILS, FRAME_VIEW_TEXT)
        draw_text_at(FRAME_VIEW_DETAILS, (dx + dw - tw).to_f32, dy + 2, FRAME_VIEW_TEXT, Palette.link)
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

      # What `AnimationGate` did, for the render rules: how many redraws
      # the gate forced that `Composite` would otherwise have skipped. The
      # frame view reads the same number through the ring; this is the
      # counter itself, so a scenario can say "the gate fired" without a
      # picture of it.
      #
      # `animated_rects` are the areas the last redraw painted with
      # something that can animate, running or at rest
      # (`AnimationGate::Draw#painted`), so a golden that
      # moves can be checked against where something animated rather than
      # judged by eye (plan 1509 NOTARGET's mover classifier).
      private def manifest_animation(j : JSON::Builder) : Nil
        j.field "animation" do
          j.object do
            j.field "forced_repaints", @animation_gate.forced_repaints
            j.field "animated_rects" do
              j.array do
                @animation_gate.last_draws.each do |draw|
                  if painted = draw.painted
                    x, y, w, h = painted
                    j.array { j.number x; j.number y; j.number w; j.number h }
                  end
                end
              end
            end
          end
        end
      end

      # `animation-fixture`, a script step: from now on every redraw
      # records one animated draw, as if a bound shader that reads `u_time`
      # had painted it (`#draw_guarded`). The gate then answers `#due?` on a
      # quiet window, and `Composite` redraws instead of reusing the
      # texture. One record at the step would be replaced by the next
      # redraw's empty list, which is what the first attempt measured.
      def load_animation_fixture! : Nil
        animation_fixture!
        @animation_gate.begin_draw!
        @animation_gate.record!("diamond", "tree", 0.3, true)
        @animation_gate.end_draw!(@elapsed)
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
          # Collapse all (DESK-TREENAV, plan 285): a view act, not a toggle,
          # and here and not in the File menu proper because that menu's row
          # count feeds a paging budget (`app_file_menu.cr`) and a row there
          # moves every golden that shows it. Accel+Shift+M does the same.
          RaylibWidgets::PopupMenu::Entry.new("Collapse all", "tree-collapse-all"),
        ]
      end
    end
  end
end

module Burl
  module UI
    class App
      # RV3's link to the composition view (REVIEW 1532 RV4), at the view's
      # top right. The one part of the frame view that takes a click.
      FRAME_VIEW_DETAILS = "details ›"
      # The link's target: a fixed width, right-aligned like the text, a
      # little wider than "details ›" at 12 px, so the target does not
      # depend on a measured font.
      FRAME_VIEW_DETAILS_W = 64

      def frame_view_details_rect : Tuple(Int32, Int32, Int32, Int32)
        x, y, w, _ = frame_view_rect
        {x + w - FRAME_VIEW_PAD - FRAME_VIEW_DETAILS_W, y + FRAME_VIEW_PAD - 2,
         FRAME_VIEW_DETAILS_W, FRAME_VIEW_TEXT + 6}
      end

      # Called first by `#handle_click`: a click on "details" opens the
      # composition view and goes nowhere else.
      def frame_view_details_click?(px : Int32, py : Int32) : Bool
        # Only where the view is the top thing: the tree and the body editor.
        # A dialog over it takes its own clicks.
        return false unless @mode.tree? || @mode.edit_body?
        return false unless frame_view_drawn?
        x, y, w, h = frame_view_details_rect
        return false unless px >= x && px < x + w && py >= y && py < y + h
        # From the editor, leave it first, as any click away from it does:
        # the panel's close returns to the tree, so opening it over the
        # editor would skip the leave's flush and its refusals. Refused
        # (a flush that cannot land yet), the editor stays and nothing opens.
        if @mode.edit_body?
          leave_body_editor_then { @actions["composition-view"].call }
        else
          @actions["composition-view"].call
        end
        true
      end
    end
  end
end
