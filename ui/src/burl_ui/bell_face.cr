module Burl
  module UI
    # The footer bell's words and times (plan 369 slice 2): what the bell's
    # popup prints, kept apart from the drawing so `bell_face_spec.cr` can
    # read them without raylib. The numbers come from `Burl::Bell`.
    #
    # "·" and "→" are drawn as the frames draw them: U+00B7 is in the
    # atlas's Latin-1 range and U+2192 is listed (`fonts_charset.cr`).
    module BellFace
      SEP = " · "

      # How a change is coloured: the changes view's own bar colours (U4).
      enum Part
        Added
        Changed
        Removed
      end

      # Every time the popup prints, in one place: `05Nov2026 14:31 EST`, a
      # two-digit day, the English month abbreviation, a four-digit year,
      # 24-hour time and the zone's abbreviation, whatever the day (Paul,
      # 2026-11-05: *"I want day month year DDMMMYYYY so 02Oct2026 and the
      # time with zone later we can make this configurable"*). A setting
      # for it is on plan 369's backlog, and changes only this.
      def self.stamp(at : Time, location : Time::Location = Time::Location.local) : String
        local = at.in(location)
        # `%Z` prints the location ("America/New_York"); the zone in force
        # at that moment names itself by its abbreviation ("EST", "EDT").
        "#{local.to_s("%d%b%Y %H:%M")} #{local.zone.name}"
      end

      # When a row's note changed. `clock` and `today` are `BURL_UI_CLOCK`
      # and `BURL_UI_TODAY`, which pin what is printed, as they pin the
      # footer's saved time and the calendar's today: a wall clock would
      # expire every golden. The render harness also pins the zone
      # (`TZ=UTC`). A stamp that cannot be read prints nothing rather than
      # a guess.
      def self.when_label(updated_at : String, clock : String?, today : String?) : String
        return pinned(clock, today) if clock
        at = begin
          Time.parse_rfc3339(updated_at)
        rescue Time::Format::Error
          return ""
        end
        stamp(at)
      end

      # A question's asked time, from its heading line's UUIDv7 (U12c's
      # "asked ..."); nothing for a line whose id carries no time.
      def self.asked_label(ms : Int64?, clock : String?, today : String?) : String
        return "" unless ms
        "asked #{clock ? pinned(clock, today) : stamp(Time.unix_ms(ms))}"
      end

      # The pinned clock on the pinned day, or on today when only the clock
      # is pinned.
      private def self.pinned(clock : String, today : String?) : String
        day = today || Time.local.to_s("%Y-%m-%d")
        at = Time.parse("#{day} #{clock}", "%Y-%m-%d %H:%M", Time::Location.local)
        stamp(at)
      rescue Time::Format::Error
        clock
      end

      # The popup's count line: U4's "2 notes changed · 1 open question",
      # and with tracking off U12c's "1 open question" alone.
      def self.count_line(tracking : Bool, changed : Int32, open : Int32) : String
        questions = "#{open} open question#{open == 1 ? "" : "s"}"
        return questions unless tracking
        "#{changed} note#{changed == 1 ? "" : "s"} changed#{SEP}#{questions}"
      end

      # "+1 added", "~1 changed", "-1 removed", each only when it happened.
      def self.what_parts(added : Int32, changed : Int32, removed : Int32) : Array({String, Part})
        parts = [] of {String, Part}
        parts << {"+#{added} added", Part::Added} if added > 0
        parts << {"~#{changed} changed", Part::Changed} if changed > 0
        parts << {"-#{removed} removed", Part::Removed} if removed > 0
        parts
      end

      # U4's marker on a note holding an unanswered question.
      def self.open_marker(open : Int32) : String?
        open > 0 ? "? #{open} open" : nil
      end
    end
  end
end
