require "json"
require "./app"

module Burl
  module UI
    # Clear all (plan 369, REVIEW 1522 items 4 and 5; Paul, 2026-11-18;
    # frames 369-R3 to R4b). Each list that counts what is new has its
    # own Clear all, which clears only what that list shows: the bell's
    # Changes tab the changed notes, its Remarks tab the new remarks, and
    # the Updates view's "you looked" line both. It clears at once, with no
    # question, and a "Cleared N ... · Undo" strip offers it back until the
    # popup closes or you leave the view: reopening either starts without
    # one.
    #
    # The clear is the `seen.clear_all` verb (burl-coordinator's mechanics
    # ruling), and its undo the verb's, kept here in memory only (the same
    # ruling): every mark the clear replaced goes back, even over a look
    # taken since (Paul, 2026-11-18).
    @[Part("window")]
    class App
      enum ClearPlace
        BellChanges
        BellRemarks
        Updates
      end

      # What the strip says, and what Undo gives to the verb.
      record Cleared, place : ClearPlace, label : String, done : Burl::Verbs::Done

      @cleared : Cleared? = nil

      CLEAR_ALL = "Clear all"
      UNDO      = "Undo"

      # The strip offered at `place` now, or nil.
      def cleared_at(place : ClearPlace) : Cleared?
        @cleared.try { |c| c.place == place ? c : nil }
      end

      # Clears what the list at `place` shows, `count` being what it showed,
      # for the strip's words (369-R4: "Cleared 2 notes").
      def clear_all!(place : ClearPlace, count : Int32) : Nil
        list = case place
               in .bell_changes? then "changes"
               in .bell_remarks? then "remarks"
               in .updates?      then "both"
               end
        verb = Burl::Verbs.find("seen.clear_all").not_nil!
        flush_body!
        done = verb.run(@notes, Burl::Verbs::Args.new(JSON.parse(%({"list": "#{list}"}))))
        word = place.bell_remarks? ? "remark" : "note"
        @cleared = Cleared.new(place, "Cleared #{count} #{word}#{count == 1 ? "" : "s"}", done)
        refresh_seen!
      rescue ex : Burl::Verbs::Refused | SQLite3::Exception
        say_status!("could not clear: #{ex.message}")
      end

      # The strip's Undo: every mark back, and the strip gone.
      def undo_clear_all! : Nil
        cleared = @cleared || return
        @cleared = nil
        Burl::Verbs.find("seen.clear_all").not_nil!.undo(@notes, cleared.done.undo)
        refresh_seen!
      rescue ex : Burl::Verbs::Refused | SQLite3::Exception
        say_status!("could not undo the clear: #{ex.message}")
      end

      # A fresh popup or view offers no strip (item 4: it stays until the
      # popup closes or you leave the view).
      private def forget_cleared! : Nil
        @cleared = nil
      end

      # 369-R4's strip: the page moved toward the remark colour, mixed here
      # so it follows the theme.
      private def cleared_band : Raylib::Color
        bg = Palette.background
        ink = Palette.remark
        mix = ->(a : UInt8, b : UInt8) { (a.to_i + (b.to_i - a.to_i) * 12 // 100).to_u8 }
        Raylib::Color.new(r: mix.call(bg.r, ink.r), g: mix.call(bg.g, ink.g), b: mix.call(bg.b, ink.b), a: 255)
      end

      private def manifest_cleared(j : JSON::Builder) : Nil
        j.field "cleared", @cleared.try { |c| "#{c.place.to_s.underscore}: #{c.label}" }
      end
    end
  end
end
