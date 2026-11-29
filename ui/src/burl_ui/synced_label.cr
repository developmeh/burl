module Burl
  module UI
    # When a linked machine last synced by signature, as Serve's
    # "Admitted without a code" row says it (plan 411 backlog, PAIR). The
    # row used to print "HH:MM today" whatever day the sync was on, so a
    # sync at 23:50 still read "today" at 00:10 (burl-support2, 2026-11-20).
    #
    # The words are burl-coordinator's ruling of 2026-11-29, applying an
    # option the backlog's AC already offered: "HH:MM today" on the same
    # day, "yesterday HH:MM" on the day before, and "Nov 27 HH:MM" further
    # back. Days are local calendar days, so the day before is "yesterday"
    # across a year boundary too. A sync in an earlier year carries its
    # year, since "Nov 27" alone would name the wrong one; so does one
    # dated after `now` (a clock set wrong on either machine), which no
    # relative word fits.
    module SyncedLabel
      def self.text(seen : Time, now : Time, location : Time::Location = Time::Location.local) : String
        local = seen.in(location)
        today = now.in(location)
        clock = local.to_s("%H:%M")
        days = (today.at_beginning_of_day - local.at_beginning_of_day).total_days.round.to_i
        if days == 0
          "#{clock} today"
        elsif days == 1
          "yesterday #{clock}"
        elsif days > 1 && local.year == today.year
          "#{local.to_s("%b %-d")} #{clock}"
        else
          "#{local.to_s("%b %-d %Y")} #{clock}"
        end
      end
    end
  end
end
