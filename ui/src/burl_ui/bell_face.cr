require "burl-backend/burl/identity_trust_changes"
require "./to_accept_face"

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
        # A row's remark news, in the remark colour (REVIEW 1522, 369-R2).
        Remark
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

      # A changed-note row's time with its separator, as the row's meta line
      # starts: "05Nov2026 14:31 EST · ". Nothing at all when the stamp cannot
      # be read, so the line starts at what changed rather than at a stray
      # " · " (plan 369 backlog, burl-support).
      def self.when_prefix(updated_at : String, clock : String?, today : String?) : String
        label = when_label(updated_at, clock, today)
        label.empty? ? "" : "#{label}#{SEP}"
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

      # The popup's tabs (BELLTABS, REVIEW 1165), with Remarks between
      # Changes and Questions (plan 369, REVIEW 1522 item 1, frame 369-R1),
      # in the footer's order of its numbers.
      enum Tab
        Changes
        Remarks
        Questions
        # What waits for an accept on this computer (REVIEW 3022). The
        # footer has no number for it: it is reached from inside the popup.
        ToAccept
      end

      # A tab's label, carrying the bell's number for it; with tracking off
      # Changes has no number to carry (item 3, option B). Remarks carries
      # how many remarks are new.
      def self.tab_label(tab : Tab, tracking : Bool, changed : Int32, open : Int32, remarks : Int32 = 0,
                         waiting : Int32? = 0) : String
        case tab
        in .changes?   then tracking ? "Changes #{changed}" : "Changes"
        in .remarks?   then "Remarks #{remarks}"
        in .questions? then "Questions #{open}"
        in .to_accept? then ToAcceptFace.label(waiting)
        end
      end

      # The line under the tabs, the lit tab's own (item 2): BT1's "2 notes
      # changed since you looked", BT2's "1 open question in 1 note", R1's
      # "2 lines with new remarks since you looked".
      def self.tab_line(tab : Tab, changed : Int32, open : Int32, notes : Int32, remarked : Int32 = 0,
                        waiting : Int32 = 0) : String
        case tab
        in .changes?   then "#{plural(changed, "note")} changed since you looked"
        in .remarks?   then "#{plural(remarked, "line")} with new remarks since you looked"
        in .questions? then "#{plural(open, "open question")} in #{plural(notes, "note")}"
        in .to_accept?
          ToAcceptFace.line(waiting)
        end
      end

      # A Remarks row's meta line, in R1's two inks: who and when, muted,
      # then the newest remark's first words quoted, and how many replies
      # are new under it, in the remark colour. `room` is what the quoted
      # part may take, measured by `measure`; the words are cut with "…"
      # inside the quotes to fit it. An empty `author` is a person's remark,
      # shown with its time alone as its card shows it (REVIEW 1328 item 1).
      def self.remark_meta(author : String, when_label : String, words : String, new_count : Int32,
                           room : Int32, & : String -> Int32) : {String, String}
        head = [author, when_label].reject(&.empty?).map { |part| "#{part}#{SEP}" }.join
        replies = new_count > 1 ? "#{SEP}+#{new_count - 1} #{new_count == 2 ? "reply" : "replies"}" : ""
        flat = words.gsub(/\s+/, " ").strip
        quoted = "“#{flat}”#{replies}"
        if (yield quoted) > room
          cut = flat
          while !cut.empty? && (yield "“#{cut}…”#{replies}") > room
            cut = cut[0, cut.size - 1].rstrip
          end
          quoted = "“#{cut}…”#{replies}"
        end
        {head, quoted}
      end

      private def self.plural(n : Int32, word : String) : String
        "#{n} #{word}#{n == 1 ? "" : "s"}"
      end

      # The Changes tab's row for trust levels changed since Identity was
      # last opened (REVIEW 3080), nil for none. One change is named in the
      # footer's words, fitted to `room` so that a long name gives way
      # and the level stays; more are counted, as changes when an agent is
      # among them.
      def self.trust_row(changes : Array(Burl::Identity::TrustChanges::Change), room : Int32, & : String -> Int32) : String?
        case changes.size
        when 0 then nil
        when 1 then changes[0].fitted(room, "Trust: ") { |text| yield text }
        else
          counted = changes.any?(&.agent) ? "#{changes.size} changes" : "#{changes.size} people changed"
          "Trust: #{counted} since you last looked"
        end
      end

      # "+1 added", "~1 changed", "-1 removed", each only when it happened.
      def self.what_parts(added : Int32, changed : Int32, removed : Int32) : Array({String, Part})
        parts = [] of {String, Part}
        parts << {"+#{added} added", Part::Added} if added > 0
        parts << {"~#{changed} changed", Part::Changed} if changed > 0
        parts << {"-#{removed} removed", Part::Removed} if removed > 0
        parts
      end

      # Where each of a row's parts is drawn, from `x`, before `limit`. A part
      # is drawn only if it ends at or before `limit`; the first that would
      # not is not drawn, and `cut` is where ".." goes in its place. Each part
      # is drawn with a space after it, so the next starts after "part ".
      # `width` measures text as the caller draws it.
      def self.fit_parts(parts : Array({String, Part}), x : Int32, limit : Int32,
                         &width : String -> Int32) : {Array({String, Part, Int32}), Int32?}
        placed = [] of {String, Part, Int32}
        parts.each do |(part, kind)|
          return {placed, x} if x + width.call(part) > limit
          placed << {part, kind, x}
          x += width.call("#{part} ")
        end
        {placed, nil}
      end

      # U4's marker on a note holding an unanswered question.
      def self.open_marker(open : Int32) : String?
        open > 0 ? "? #{open} open" : nil
      end

      # 369-R2's marker on a note with remarks new to you.
      def self.remark_marker(remarks : Int32) : String?
        remarks > 0 ? "✎ #{remarks} new" : nil
      end
    end
  end
end
