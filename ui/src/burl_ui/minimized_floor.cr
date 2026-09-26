module Burl
  module UI
    # What one pass of the frame loop does about drawing while the window
    # is minimized (#577). `draw` is `composite.frame`, `poll` is
    # `Raylib.poll_input_events` and `nap` is `sleep NAP`; `ui.cr` passes
    # them in, so this is raylib-free and `minimized_floor_spec.cr` pins it
    # without a display, for the reason `WindowClamp` gives.
    #
    # **Why the loop runs at all while minimized.** burl's handoff listener
    # (a burl:// link arriving from another process) is fibers on the main
    # thread, scheduled only when this loop yields. raylib, left to itself,
    # parks a minimized window's loop inside `glfwWaitEvents`, where nothing
    # yields, so a link to a minimized burl was refused as "not answering"
    # after 2 s + 10 s. `ui.cr` sets `WindowAlwaysRun` to stop that parking.
    #
    # **Why this floor exists.** With the loop running and nothing else
    # changed, a minimized burl cost what a visible idle one does: 10.7 and
    # 13.3% of a core over 60 s on the Xvfb/llvmpipe rig, against 0.15 and
    # 0.23% parked. So a minimized pass draws nothing and naps instead, and
    # the nap is a Crystal `sleep`, which is exactly what lets the listener
    # fiber run. `app.update` still runs every pass, so autosave and the
    # external-change checks keep their clocks.
    #
    # **`poll` is not optional.** raylib polls window events inside
    # `EndDrawing`, the call a skipped draw skips. Without polling here the
    # minimized flag would never clear once the window came back, and burl
    # would nap forever behind a restored window.
    module MinimizedFloor
      # Long enough to take the loop to about four passes a second, short
      # enough that a link waits at most this long before the listener
      # answers, against the sender's 2 s ask.
      NAP = 250.milliseconds

      def self.pass(minimized : Bool, draw : ->, poll : ->, nap : ->) : Nil
        if minimized
          poll.call
          nap.call
        else
          draw.call
        end
      end
    end
  end
end
