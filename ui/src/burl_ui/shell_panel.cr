require "raylib-compose"

module Burl
  module UI
    # A panel Decorate mode froze from its "panels >" list that has nothing
    # to show in this file, drawn as a **shell** (plan 186 slice 9b, Paul
    # 2026-10-07, frame DM10s): the panel's real bounds, border and title,
    # and a grey line saying it is empty. The two offer strips have a shell
    # too, at the rectangle the strip takes, with no title and no border
    # region.
    #
    # A kit panel rather than something drawn beside the kit, and that is
    # the point (seam A, coordinator 2026-10-07): `App#open_kit_panel`
    # answers it while picking, so its region, its overlay and its draw are
    # one declaration's answers (ADR-0048, #514), and its regions are in
    # the frame's layout -- which is what a scripted pick reads, since a
    # script's steps run before any frame is drawn. Its update is never
    # asked: `App#update_mode_answer` dispatches on `@mode`, which is
    # Decorate, so nothing in a frozen panel can act.
    class ShellPanel
      include RaylibCompose::Panel

      module Host
        # The shell's rectangle: the panel's or the strip's own.
        abstract def decorate_shell_rect(name : String) : Tuple(Int32, Int32, Int32, Int32)
        abstract def draw_decorate_shell(name : String, x : Int32, y : Int32, w : Int32, h : Int32) : Nil
      end

      getter name : String

      # `strip`: an untitled shell, which declares as an offer strip does.
      def initialize(@host : Host, @name : String, @strip : Bool)
      end

      def placement(view : RaylibCompose::Viewport) : RaylibCompose::Rect
        x, y, w, h = @host.decorate_shell_rect(@name)
        RaylibCompose::Rect.new(x, y, w, h)
      end

      def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
        @host.draw_decorate_shell(@name, rect.x, rect.y, rect.w, rect.h)
      end

      def update(input : RaylibCompose::Input, rect : RaylibCompose::Rect) : Outcome
        Outcome::Stay
      end

      # A panel's shell declares what the panel declares: its bounds grown
      # by one, as every kit panel's are. A strip's declares the strip's own
      # rectangle, as the strip's surface does (`HostSurface#each_region`).
      def each_region(rect : RaylibCompose::Rect, & : String, RaylibCompose::Rect ->) : Nil
        r = @strip ? rect : rect.grow(1)
        yield @name, r
        yield "panel", r
      end
    end
  end
end
