module Burl
  module UI
    # Whether leaving a note counts as having looked at it (plan 409 slice
    # 4, F7 as amended by Paul, 2026-10-14): only if it was the open note
    # for `SECONDS` before the leave. Without this, arrowing down the tree
    # through a dozen bold notes recorded every one of them as seen, none
    # of them read -- burl-ff's question, and Paul's answer.
    #
    # Driven by explicit elapsed-time ticks rather than reading a clock,
    # `Autosaver`'s design and for its reason: the app ticks it with each
    # frame's `dt`, a script's `wait:` ticks it with synthetic seconds, and
    # a spec pins it to exact ones. Raylib-free, so `seen_dwell_spec.cr`
    # drives it headless.
    class SeenDwell
      # Paul's "about 2 s".
      SECONDS = 2.0

      getter note_id : Int64? = nil
      @held = 0.0

      # `note_id` became the open note. The same note again -- a reload
      # after an outside write, a flush -- keeps the time it has: it never
      # stopped being open.
      def arrive(note_id : Int64?) : Nil
        return if note_id == @note_id
        @note_id = note_id
        @held = 0.0
      end

      def tick(seconds : Float64) : Nil
        @held += seconds
      end

      # Nothing is open: a file switch (burl-ff). Ids are per file, so a note
      # with the same id in the new file is a different note, and must not
      # inherit the time the old one had.
      def reset! : Nil
        @note_id = nil
        @held = 0.0
      end

      # Whether leaving `note_id` now counts as a look: it is the note that
      # has been open, and for long enough.
      def looked?(note_id : Int64) : Bool
        note_id == @note_id && @held >= SECONDS
      end
    end
  end
end
