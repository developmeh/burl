require "./app"

module Burl
  module UI
    # Plan 285 HARNESSPOINTER: raylib's pointer in a harness run.
    #
    # Unpinned, raylib's mouse at screenshot time is wherever Xvfb's
    # screen-centre pointer lands in the window, which depends on the
    # window and screen sizes and on event timing (285 measured it). Most
    # hover reads go straight to raylib (`Raylib.get_mouse_*`, about 45 of
    # them), so only a pin of raylib's own pointer reaches them all. A
    # harness run pins it at the top of every frame, before input is read:
    # at `mouse-at:x:y` when a step set one, else off the window, so no
    # frame hovers anything by accident.
    @[Part("window")]
    class App
      # Off the window: no surface is under it.
      HARNESS_POINTER_OFF = {-1, -1}

      # The step's pointer, window coordinates; nil for the default.
      @harness_pointer : {Int32, Int32}? = nil

      # Raylib's pointer on the photographed frame, for the manifest.
      @photographed_pointer : {Int32, Int32}? = nil

      # Whether this is a render harness run (`BURL_UI_SCREENSHOT` or
      # `BURL_UI_SCRIPT` set), told once by `ui.cr`.
      @harness_run = false

      # The actions that make a state up for a photograph. Only a harness
      # run has them, so nothing else can name one, and none has a key.
      HARNESS_ACTION_NAMES = {"serve-pin-asked", "serve-pin-uses", "serve-pin-uses-fetch", "serve-pin-uses-browsers",
                              "serve-pin-uses-request", "serve-pin-uses-over", "serve-pin-uses-sending", "serve-pin-uses-full"}

      private def harness_actions
        verb_table({"serve-pin-asked"         => -> { pin_serve_asked!; nil },
                    "serve-pin-uses"          => -> { pin_code_uses!; nil },
                    "serve-pin-uses-fetch"    => -> { pin_code_uses!(PIN_DRAWN.first(1), CodeUseWords::Access.new(true)); nil },
                    "serve-pin-uses-browsers" => -> { pin_code_uses!(PIN_BROWSERS, CodeUseWords::Access.new(true, 2)); nil },
                    "serve-pin-uses-request"  => -> { pin_code_uses!(PIN_ASKED, CodeUseWords::Access.new(true, requests: 1)); nil },
                    "serve-pin-uses-over"     => -> { pin_code_uses!(PIN_DRAWN.first(1), CodeUseWords::Access.new); nil },
                    "serve-pin-uses-sending"  => -> { pin_code_uses!(PIN_DRAWN.first(1), CodeUseWords::Access.new(sending: 1)); nil },
                    "serve-pin-uses-full"     => -> { pin_code_uses!(PIN_FULL, CodeUseWords::Access.new(true, 2)); nil }})
      end

      # One setter for the things a harness run changes here, so `ui.cr`,
      # at burl-shape's 500 lines, spends one line on them: the pointer is
      # pinned, the Serve panel's list asks no network, and a recipe's list
      # call runs at once, since a script draws no frame between its steps.
      def harness_run=(on : Bool) : Nil
        @harness_run = on
        @actions.merge!(harness_actions) if on
        self.discovery_live = !on
        self.lists_shown_first = !on
      end

      # Called each frame from `App#update`, in a harness run only, but pins
      # only when the target changes, and never before the 3rd frame.
      #
      # Not every frame: raylib's `SetMousePosition` sets the previous
      # position to the new one, so a frame it runs on has a mouse delta of
      # 0, and burl reads the delta (`Composite`'s repaint decision, the
      # bars' reveal). A pin each frame changed 51 frames whose pointer was
      # exactly where it pinned (plan 285, arm A). Not frame 1: Xvfb's
      # pointer entering the window moves it after a pin made earlier
      # (attempt (b) above). Not frame 2 either: that is the frame the
      # entering motion reaches raylib, and a pin there cancels its delta;
      # pinned from frame 2 at each scenario's own Xvfb point, 124 frames
      # moved (burl-tables, 2026-11-29). So a scenario is photographed at
      # frame 3 or later, or it reads Xvfb's pointer.
      @last_pinned : {Int32, Int32}? = nil

      def pin_harness_pointer! : Nil
        return if @frame < PIN_FROM_FRAME # rule:pinfromframe
        target = @harness_pointer || harness_pointer_default
        return if target == @last_pinned
        Raylib.set_mouse_position(target[0], target[1]) # rule:harnesspointer
        @last_pinned = target
      end

      # `@frame` counts *finished* frames and goes up inside `#update`,
      # after this pin: it reads 0 on the first update, 1 on the second and
      # 2 on the third. So 2 here is the 3rd frame, the first one a pin
      # keeps today's frames on (see above).
      PIN_FROM_FRAME = 2

      def harness_pointer_default : {Int32, Int32}
        HARNESS_POINTER_OFF
      end

      # "mouse-at:x:y", or "mouse-at:off" for the default again.
      def mouse_at_step!(arg : String) : Nil
        if arg == "off"
          @harness_pointer = nil
        else
          x, y = arg.split(':').map(&.to_i)
          @harness_pointer = {x, y}
        end
      end

      # Everything the manifest reports about the photographed frame and
      # records at the screenshot: the body's text, and the pointer.
      def record_photographed! : Nil
        record_photographed_body!
        @photographed_pointer = {Raylib.get_mouse_x, Raylib.get_mouse_y}
      end

      def photographed_pointer : {Int32, Int32}?
        @photographed_pointer
      end
    end
  end
end
