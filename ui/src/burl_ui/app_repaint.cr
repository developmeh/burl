require "./app"

module Burl
  module UI
    # The one question `Composite` cannot answer from raylib (#324).
    #
    # `Composite#dirty?` models what the *user* did -- keys, pointer,
    # resize -- because that is all raylib knows. Everything else that
    # changes a burl frame originates inside `App`, and this is the
    # narrow accessor for the part of it that must not wait on
    # `Composite::FLOOR_FRAMES`.
    #
    # It is deliberately a *hint* rather than an invalidation record:
    # a false positive costs one redrawn frame, and the floor catches
    # anything missing within half a second. Building the real thing --
    # every mutation marking the frame dirty at the point it happens --
    # is the follow-up, and it is the part that needs an audit rather
    # than a guess.
    class App
      # True when this frame carries a change no input generated.
      #
      # Two sources, both async with respect to the keyboard:
      #
      # - **An external reload.** `#update`'s `data_version` poll is how
      #   a write by `burl-mcp`, or by a second burl, reaches the
      #   window; `@external_change_frame` is when it last landed and
      #   `EXTERNAL_CHANGE_FRAMES` is how long the footer advertises it.
      #   The whole reason this app may not block on X11 events lives
      #   here, so it would be perverse to then let the floor delay it.
      #
      # - **A pending save.** An autosaver counting down redraws the
      #   footer's zone every frame it is dirty. Cheap to over-report
      #   (it is only true while there are unsaved edits, which is
      #   already a period of heavy input) and wrong to miss, because
      #   "unsaved" is the one piece of state a person actively watches.
      def repaint_hint? : Bool
        return true if @frame - @external_change_frame < EXTERNAL_CHANGE_FRAMES
        return true if @body_autosaver.dirty?
        return true if @tail_autosaver.dirty?
        false
      end
    end
  end
end
