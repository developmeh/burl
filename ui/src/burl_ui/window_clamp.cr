require "./settings"

module Burl
  module UI
    # #331's monitor clamp, as arithmetic: the size to ask for when the
    # stored window does not fit the monitor it opened on, or `nil` when
    # nothing should change.
    #
    # Out of `ui.cr` and raylib-free for one reason (#463): the render
    # suite cannot reach the clamp at all. `harness.sh` sets
    # `BURL_UI_WINDOW` on every scenario and `ui.cr` skips the clamp when
    # it is present, so no golden can ever witness it -- and since #461
    # made 1440x900 the first-run default, these lines decide whether
    # burl opens larger than a small screen. `window_clamp_spec.cr` pins
    # them, without a display. The condition and both clamp lines are
    # moved verbatim; only `Raylib.set_window_size` became a return value,
    # and `ui.cr` still makes that call, and every other one: which
    # monitor, and whether to clamp at all.
    #
    # What this cannot cover, and a spec over it never will: that `ui.cr`
    # calls it, that raylib names the right monitor, and that the X server
    # honours the resize. #463's by-hand pass drove the real binary for
    # that, and nothing automated has since.
    module WindowClamp
      def self.clamp(window_w : Int32, window_h : Int32, monitor_w : Int32, monitor_h : Int32) : {Int32, Int32}?
        # A zero from either is raylib saying it could not identify a monitor
        # rather than saying the monitor is zero pixels wide; clamping to it
        # would be worse than not clamping at all.
        if monitor_w > 0 && monitor_h > 0 && (window_w > monitor_w || window_h > monitor_h)
          clamped_w = Math.max(Math.min(window_w, monitor_w), Burl::UI::Settings::MIN_WINDOW_WIDTH)
          clamped_h = Math.max(Math.min(window_h, monitor_h), Burl::UI::Settings::MIN_WINDOW_HEIGHT)
          {clamped_w, clamped_h}
        end
      end
    end
  end
end
