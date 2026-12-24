module Burl
  module RecipeTimer
    # The words a person reads about a check, and the desktop notification
    # when a run fails or a notebook can't be written (REVIEW 2188 item 6,
    # Paul: notify-send on Linux, osascript on macOS, rate-limited).
    module Notice
      # The same notebook and reason notify again only after this long, and
      # only once a good check has cleared it in between. So a notebook that
      # stays newer notifies once, and one that keeps flickering busy at
      # most hourly instead of every 5 minutes.
      AGAIN_AFTER = 1.hour

      # `timer status`'s words for a check, after "last check HH:MM: ".
      def self.status_words(entry : Checks::Entry) : String
        case entry.outcome
        when "nothing" then "nothing due"
        when "skipped" then "open in burl, so burl runs it"
        when "ran"     then ran_words(entry)
        else                "not run, " + short_reason(entry.reason, entry.detail)
        end
      end

      private def self.ran_words(entry : Checks::Entry) : String
        parts = [] of String
        unless entry.ran.empty?
          parts << (entry.ran.size > 2 ? "ran #{entry.ran.size} recipes" : "ran #{entry.ran.join(" and ")}")
        end
        entry.failed.each { |failure| parts << failure }
        parts.empty? ? "nothing due" : parts.join("; ")
      end

      def self.short_reason(reason : String?, detail : String? = nil) : String
        case reason
        when Reason::MISSING       then "burl couldn't find it"
        when Reason::OLDER         then "older format; run burl-backend upgrade"
        when Reason::NEWER         then "newer format; update burl"
        when Reason::BUSY          then "busy; tries again in #{INTERVAL_MINUTES} minutes"
        when Reason::DAMAGED       then "damaged"
        when Reason::UNADDRESSABLE then "its path is too long to tell whether burl has it open"
        else                            detail || "something went wrong"
        end
      end

      # The notification's text for a notebook the timer couldn't write.
      def self.not_run_text(name : String, reason : String?, detail : String?) : String
        why = case reason
              when Reason::MISSING       then "burl couldn't find the notebook."
              when Reason::OLDER         then "the notebook is an older format. Run burl-backend upgrade on it once."
              when Reason::NEWER         then "the notebook is a newer format. Update burl."
              when Reason::BUSY          then "the notebook was busy. burl tries again in #{INTERVAL_MINUTES} minutes."
              when Reason::DAMAGED       then "the notebook is damaged."
              when Reason::UNADDRESSABLE then "its path is too long for burl to tell whether it is open."
              else                            detail || "something went wrong."
              end
        "Recipes in #{name} didn't run: #{why}"
      end

      def self.failed_text(name : String, failure : Recipe::Schedule::Done) : String
        "#{failure.title} failed in #{name}: #{failure.reason}"
      end

      # What to send for one check, given the notebook's entry before it,
      # and the entry's notification fields brought up to date. Answers the
      # texts to send and, for the span, why a standing reason was not sent.
      def self.decide(name : String, result : Result, entry : Checks::Entry,
                      previous : Checks::Entry?, now : Time) : {Array(String), String?}
        entry.notified_at = previous.try(&.notified_at.dup) || {} of String => String
        texts = result.failed.map { |failure| failed_text(name, failure) }
        unless result.outcome == "not_run"
          entry.standing = nil
          return {texts, nil}
        end
        reason = result.reason || Reason::ERROR
        held = nil
        if previous.try(&.standing) == reason
          entry.standing = reason
          held = "already notified, not cleared since"
        elsif (last = entry.notified_at[reason]?.try { |at| Time.parse_iso8601(at) rescue nil }) && now - last < AGAIN_AFTER
          held = "notified within #{AGAIN_AFTER.total_minutes.to_i} minutes"
        else
          texts << not_run_text(name, reason, result.detail)
          entry.standing = reason
          entry.notified_at[reason] = now.to_rfc3339
        end
        {texts, held}
      end

      # --- burl-ui's footer when a notebook opens (REVIEW 2188 items 5, 6) ---

      # Why the last check couldn't run, said in error ink when the
      # notebook next opens (frame rt-open-could-not-run).
      def self.opened_not_run_text(reason : String?, detail : String? = nil) : String
        why = case reason
              when Reason::NEWER   then "this notebook is a newer format. Update burl."
              when Reason::OLDER   then "this notebook was an older format. burl has updated it, so they run now."
              when Reason::DAMAGED then "this notebook is damaged."
              when Reason::MISSING then "burl couldn't find the notebook."
              else                      short_reason(reason, detail) + "."
              end
        "Recipes didn't run while burl was closed: #{why}"
      end

      # What the timer ran since burl last opened the notebook, in the order
      # it ran: each `{title, occurrence HH:MM, failed}` (frame
      # rt-open-after-closed-runs).
      #
      #     While burl was closed: ran Tidy the inbox at 07:00.
      #     While burl was closed: ran Daily journal at 00:00 and Tidy the inbox at 07:00.
      #     While burl was closed: ran 5 recipes. See each recipe's history.
      def self.closed_runs_text(runs : Array({String, String, Bool}), counts : Array(Int32) = [] of Int32) : String?
        return nil if runs.empty?
        if runs.size > 2
          failed = runs.count(&.[2])
          tail = failed.zero? ? "" : ", #{failed} failed"
          return "While burl was closed: ran #{runs.size} recipes#{tail}. See each recipe's history."
        end
        # "ran" once, before the first run that ran: "ran A at 00:00 and B at
        # 07:00", as the frame words it.
        verb = "ran "
        said = runs.map_with_index do |(title, at, failed), i|
          count = counts[i]? || 1
          when_said = count > 1 ? " #{count} times, last at #{at}" : " at #{at}"
          next "#{title} failed#{when_said}" if failed
          prefix, verb = verb, ""
          "#{prefix}#{title}#{when_said}"
        end
        "While burl was closed: #{said.join(" and ")}."
      end

      # burl ran, on opening, what a busy check left due (frame
      # rt-open-busy-then-ran).
      def self.busy_then_ran_text(at : String, titles : Array(String)) : String
        what = titles.size == 1 ? "#{titles[0]} ran" : "#{titles.size} scheduled recipes ran"
        "At #{at} this notebook was busy, so #{what} when you opened burl."
      end

      # What burl-ui's own due-check did, for its footer: how one recipe
      # ended, or, of several, the ones that failed by name and how many
      # others ran or were skipped.
      #
      #     Ran Tidy the inbox (07:00)
      #     Tidy the inbox failed at 07:00
      #     Tidy the inbox skipped 07:00: skip if missed
      #     Tidy the inbox failed at 07:00. 2 others ran, 1 was skipped
      #
      # `timed: false` leaves the times out, for a check a person started by a
      # press on a todo.txt line: its date has no time of day.
      def self.due_check_text(done : Array(Recipe::Schedule::Done), timed : Bool = true) : String
        failed = done.select(&.outcome.==("failed"))
        skipped = done.select(&.outcome.==("skipped"))
        ran = done - failed - skipped
        if done.size == 1 && (only = skipped.first?)
          return ["#{only.title} skipped#{timed ? " #{at(only)}" : ""}", only.reason].compact.join(": ")
        end
        return "#{skipped.size} scheduled recipes were skipped" if skipped.size == done.size
        rest = [] of String
        if failed.empty?
          rest << (ran.size == 1 ? "Ran #{ran[0].title}#{timed ? " (#{at(ran[0])})" : ""}" : "Ran #{ran.size} scheduled recipes")
        elsif !ran.empty?
          rest << "#{ran.size} #{ran.size == 1 ? "other" : "others"} ran"
        end
        rest << "#{skipped.size} #{skipped.size == 1 ? "was" : "were"} skipped" unless skipped.empty?
        [failures(failed, timed), rest.join(", ")].compact.reject(&.empty?).join(". ")
      end

      # The first `NAMED` that failed, by name, and how many more did.
      private def self.failures(failed : Array(Recipe::Schedule::Done), timed : Bool) : String?
        return nil if failed.empty?
        said = failed.first(NAMED).map { |failure| "#{failure.title} failed#{timed ? " at #{at(failure)}" : ""}" }
        said << "#{failed.size - NAMED} more failed" if failed.size > NAMED
        last = said.pop
        said.empty? ? last : "#{said.join(", ")} and #{last}"
      end

      # How many failed recipes the footer has room to name.
      NAMED = 2

      # The occurrence's HH:MM.
      private def self.at(done : Recipe::Schedule::Done) : String
        done.scheduled_for.lchop(Recipe::Schedule::TRIGGERED)[11, 5]
      end

      # Shows one notification. Answers what happened, for the span:
      # `shown`, `no notifier` or `failed (...)`. Never raises: a missed
      # notification must not stop the check.
      alias Desktop = Proc(String, String)

      DESKTOP = ->(text : String) do
        begin
          status, output = REAL_RUNNER.call(*Notice.command(text))
          case status
          when   0 then "shown"
          when 127 then "no notifier"
          else          "failed (#{output.lines.first? || status})"
          end
        rescue ex
          "failed (#{ex.message})"
        end
      end

      # The notifier and its arguments for this platform.
      def self.command(text : String) : {String, Array(String)}
        {% if flag?(:darwin) %}
          {"osascript", ["-e", %(display notification "#{escape(text)}" with title "burl")]}
        {% else %}
          {"notify-send", ["--app-name=burl", "burl", text]}
        {% end %}
      end

      # AppleScript's string quoting: `\` and `"` escaped.
      def self.escape(text : String) : String
        text.gsub('\\', "\\\\").gsub('"', "\\\"")
      end
    end
  end
end
