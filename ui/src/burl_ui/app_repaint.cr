require "./app"
# Plan 186: the frame ring and its events, which `ui.cr` ticks once a
# frame. Required from here because `ui.cr` is at its line limit.
require "./app_frame_events"

module Burl
  module UI
    # The one question `Composite` cannot answer from raylib (#324).
    #
    # `Composite#input_active?` models what the *user* did -- keys,
    # pointer, resize -- because that is all raylib knows. Everything
    # else that changes a burl frame originates inside `App`, and this is
    # the narrow accessor for the part of it that must not wait on
    # `Composite::FLOOR_SECONDS`.
    #
    # It is deliberately a *hint* rather than an invalidation record:
    # a false positive costs one redrawn frame, and the floor catches
    # anything missing within a minute. Building the real thing --
    # every mutation marking the frame dirty at the point it happens --
    # is the follow-up, and it is the part that needs an audit rather
    # than a guess.
    @[Part("window")]
    class App
      # True when this frame carries a change no input generated.
      #
      # Two sources, both async with respect to the keyboard:
      #
      # - **An external reload.** `#update`'s `observed_version` poll is how
      #   a write by `burl-mcp`, by a second burl, or by a drain the
      #   Serve panel received, reaches the
      #   window; `@external_change_frame` is when it last landed. The
      #   hint holds for the reload's own frame and the next (plus
      #   `Composite::GRACE_SECONDS`), not for all of
      #   `EXTERNAL_CHANGE_FRAMES`: that is how long the footer notice is
      #   up, nothing animates during it, and its expiry is a
      #   `#redraw_at_frame` deadline (`#external_change_text`). Hinting
      #   all 150 frames also counted as input, so one agent write drew
      #   about 83 frames at 60 fps (plan 1509 IDLEUPDATE).
      #
      # - **A pending save.** An autosaver counting down redraws the
      #   footer's zone every frame it is dirty. Cheap to over-report
      #   (it is only true while there are unsaved edits, which is
      #   already a period of heavy input) and wrong to miss, because
      #   "unsaved" is the one piece of state a person actively watches.
      # - **A save being announced.** `#update`'s autosave performs an
      #   announce-then-write dance on purpose: `@saving` goes up, a
      #   frame is presented showing it, and only then does the
      #   blocking write happen -- so a save nobody asked for is on
      #   screen before the app stalls for it. A composited frame that
      #   does not redraw defeats that exactly: the announcement is
      #   computed, never presented, and the user sees the stall with
      #   no explanation. `footer-writing` is the render scenario that
      #   caught it, photographing frame 2 of that dance, and it is a
      #   real bug rather than a harness artifact.
      # - **A held file's count and its upgrade** (Open 360). "waiting
      #   N s" ticks on a clock, not on input, and R2's "writable now"
      #   arrives the same way. See `#held_repaint_hint?`.
      # - **A notebook replaced on disk** (plan 285, A1): the footer's
      #   line arrives on a stat, not on input. See `#replaced_repaint_hint?`.
      # - **A notebook not at its path** (BUG KEEPEDITS): the same, on the
      #   frame its line appears and the frame it goes. See
      #   `#away_repaint_hint?`.
      # - **The tree tooltip appearing** (plan 285, BUG TOOLTIP): it shows
      #   after a second with no input, on the frame it changes. See
      #   `#tree_tooltip_repaint_hint?`.
      # - **An SVG raster landing off the frame** (lane-svgbudget): it
      #   arrives from the jobs thread, not on input. See
      #   `#svg_repaint_hint?`.
      # - **A result landed off the frame** (plan 1509 IDLECPU): a fiber's
      #   answer or a finished job. See `#async_repaint_hint?`.
      def repaint_hint? : Bool
        return true if saving?
        return true if @frame - @external_change_frame < EXTERNAL_CHANGE_HINT_FRAMES
        return true if @body_autosaver.dirty?
        return true if @tail_autosaver.dirty?
        return true if held_repaint_hint?
        return true if queue_close_repaint_hint?
        return true if replaced_repaint_hint? || damaged_repaint_hint?
        return true if away_repaint_hint?
        return true if tree_tooltip_repaint_hint?
        return true if empty_recent_repaint_hint?
        return true if @tree_bar_reveal.holding? || @body_bar_reveal.holding? || @context_bar_reveal.holding?
        return true if author_card_repaint_hint?
        return true if bad_date_repaint_hint?
        return true if recipe_hover_repaint_hint?
        return true if svg_repaint_hint?
        return true if async_repaint_hint?
        false
      end
    end
  end
end
