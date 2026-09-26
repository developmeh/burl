module RaylibWidgets
  # Does this click complete a double-click?
  #
  # One object for every place that needs the gesture -- in burl, the
  # tree (double-click to rename), the file browser (double-click to
  # enter a directory), the import picker and the body's word selection
  # -- because "was this the second click on the same thing, soon
  # enough" is one question, and two copies of it would be two things to
  # keep in step. Moved here from burl's `App#double_click?` (plan note
  # 251, slice 1); nothing about it was burl's.
  #
  # ## A token, not a position
  #
  # `token` is the identity of what was clicked, not a position:
  # `"row:17"`, `"browse:3"`. That is what makes this correct without a
  # pixel threshold and what keeps two callers from colliding -- a click
  # in a browser cannot arm a rename in a tree behind it, because their
  # tokens differ.
  #
  # There is deliberately no pixel-slop companion to `DEFAULT_WINDOW` the
  # way a drag threshold might suggest: the token keys on *the thing
  # clicked*, so a second click 3px away is already the same click as far
  # as this is concerned, and one that lands on the next row already is
  # not -- which is the question, asked directly.
  #
  # ## A hit clears the token
  #
  # Clearing the token on a hit is what stops a triple click being two
  # double-clicks: the third click starts a fresh pair rather than firing
  # again against the second.
  #
  # ## The clock
  #
  # `Time.instant` (Crystal's monotonic clock -- `Time.monotonic` is the
  # deprecated spelling), not raylib's `GetTime`: this has to give the
  # same answer when a host replays scripted clicks before its first
  # frame exists, and therefore before raylib's clock has meaningfully
  # started. Two scripted clicks land microseconds apart, so the same
  # token clicked twice in a row *is* a double-click, which is why burl's
  # render scenarios need no special primitive for one. A monotonic
  # instant rather than a frame counter, too, so the window is a real
  # 400ms whatever the frame rate. The clock is a constructor argument
  # only so a spec can hold it still.
  class DoubleClick
    # How close together two clicks on the same thing have to be to
    # count as a double-click. 400ms is what desktop toolkits use (GTK
    # and Qt both default to 400, Windows to 500) rather than anything
    # measured here.
    DEFAULT_WINDOW = 0.4.seconds

    @last_token : String?

    # The initial reading is never compared against anything -- the
    # first click pairs with a nil token and loses on that alone -- it
    # just has to be *a* `Time::Instant`, which has no zero value to
    # reach for.
    def initialize(@window : Time::Span = DEFAULT_WINDOW,
                   @clock : Proc(Time::Instant) = -> { Time.instant })
      @last_token = nil
      @last_at = @clock.call
    end

    # Record a click on `token`, and answer whether it completed a
    # double-click: the same token as the previous click, no more than
    # the window after it.
    def click(token : String) : Bool
      now = @clock.call
      hit = @last_token == token && (now - @last_at) <= @window
      @last_token = hit ? nil : token
      @last_at = now
      hit
    end

    # Drop the remembered click, so the next one cannot pair with it --
    # for a click that did something other than what a second click on
    # the same token would complete (burl: a click on a row's expand
    # marker is a toggle, and must not leave a token the next click on
    # the row's label could pair with).
    def forget : Nil
      @last_token = nil
    end
  end
end
