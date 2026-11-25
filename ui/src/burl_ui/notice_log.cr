module Burl
  module UI
    # The footer's notices as this session said them, newest first, so one
    # that a later notice replaced can be read again (plan 285 SLICE 4,
    # ruled 2026-11-24 on REVIEW 1751: this session only, the last 50,
    # nothing written to the notebook).
    #
    # Raylib-free and clock-free: the caller hands in the time already
    # spelled, so a spec drives it without a window and a render scenario
    # can pin it to the harness clock.
    class NoticeLog
      CAPACITY = 50

      record Entry, at : String, text : String

      getter entries : Array(Entry)

      def initialize
        @entries = [] of Entry
      end

      # Puts `text` first. The 51st notice drops the oldest.
      def record(text : String, at : String) : Nil
        @entries.unshift(Entry.new(at, text))
        @entries.pop if @entries.size > CAPACITY
      end

      def empty? : Bool
        @entries.empty?
      end
    end
  end
end
