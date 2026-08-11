module Burl
  module UI
    # HANDOFF.md's still-open autosave question, resolved.
    #
    # WAL already makes committed SQLite writes continuously crash-safe on
    # their own (ADR-0011's Consequences) -- that part isn't this class's
    # job. What's still a real choice is *when to call the write in the
    # first place* (an in-progress body edit sitting only in
    # `TextEditor`'s in-memory buffer isn't durable at all until
    # `Notes#set_body` runs) and *when to call `Database#save`* (the
    # lean-tail ZIP rebuild -- expensive, O(every note), not O(what
    # changed), so calling it every keystroke would be wasteful even
    # though WAL means it's no longer needed for raw crash safety, only
    # for keeping the derived tail fresh and checkpointing the WAL file
    # so it doesn't grow unboundedly across a long session).
    #
    # One policy, two tiers, same class at different intervals (wired up
    # in `ui.cr`): a short debounce flushes `TextEditor`'s buffer into
    # `Notes#set_body` (a single cheap `UPDATE`) while the user is still
    # typing, and a longer one drives the full `Database#save`.
    #
    # Policy: debounce -- due `idle_seconds` after the *last* edit, so a
    # burst of edits collapses into one save once it pauses -- with a
    # `max_interval_seconds` ceiling so continuous editing (no pause ever
    # long enough to hit the debounce) still saves periodically instead
    # of never. Driven by explicit elapsed-time ticks rather than reading
    # a clock itself, so it's testable with synthetic time instead of
    # real sleeps -- `Time.utc`/`Raylib.get_frame_time` are the caller's
    # job, the same division of responsibility as `TreeView`'s
    # virtualisation and `TextEditor`'s `wrap_width`.
    class Autosaver
      # Settable, and only ever from `App`'s `Settings` wiring: this is
      # the "autosave every N seconds" the user can now actually see and
      # change (`Settings#autosave_interval_seconds`). Changing it takes
      # effect on the *next* `#tick` against the timer already running,
      # rather than resetting it -- turning 60s down to 30s mid-session
      # should bring the pending save forward, not restart the wait, and
      # `#tick` compares the accumulated time against whatever this holds
      # at the moment it is asked.
      #
      # `@idle_seconds` deliberately stays a construction-time constant:
      # the debounce is an implementation detail of "don't write while
      # the user is mid-word", not a preference, and nothing in the
      # settings panel offers it.
      property max_interval_seconds : Float64

      def initialize(@idle_seconds : Float64 = 3.0, max_interval_seconds : Float64 = 30.0)
        @max_interval_seconds = max_interval_seconds
        @dirty = false
        @seconds_since_edit = 0.0
        @seconds_since_save = 0.0
      end

      def edited : Nil
        @dirty = true
        @seconds_since_edit = 0.0
      end

      def dirty? : Bool
        @dirty
      end

      # Advances the clock by `dt` seconds and reports whether a save is
      # due now. Stays `true` on every subsequent tick until the caller
      # actually saves and calls `saved` -- an unacknowledged "due"
      # doesn't get silently dropped.
      def tick(dt : Float64) : Bool
        return false unless @dirty
        @seconds_since_edit += dt
        @seconds_since_save += dt
        @seconds_since_edit >= @idle_seconds || @seconds_since_save >= @max_interval_seconds
      end

      def saved : Nil
        @dirty = false
        @seconds_since_edit = 0.0
        @seconds_since_save = 0.0
      end
    end
  end
end
