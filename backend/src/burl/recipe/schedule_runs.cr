require "./run_detail"

module Burl
  module Recipe
    module Schedule
      # One run of one occurrence, as `recipe_runs` keeps it (ADR-0061).
      record RunRecord, recipe_stable_id : String, scheduled_for : String, device : String,
        outcome : String, ran_at : String, detail : String = "{}"

      # Where the runs are kept. The in-memory log below stands in until
      # the table exists; the table's log answers the same two questions.
      abstract class RunLog
        # Whether the occurrence has any record, by any machine.
        abstract def recorded?(recipe_stable_id : String, scheduled_for : String) : Bool
        # Whether any occurrence on `date` (YYYY-MM-DD) has a record: a todo.txt
        # line's occurrence is a date, and shares the recipe's run identity with
        # a `Schedule:` occurrence on that date.
        abstract def recorded_on?(recipe_stable_id : String, date : String) : Bool
        # Every record of the recipe, newest occurrence first.
        abstract def list(recipe_stable_id : String) : Array(RunRecord)
      end

      class MemoryRunLog < RunLog
        getter records = [] of RunRecord

        def add(record : RunRecord) : Nil
          @records << record
        end

        def recorded?(recipe_stable_id : String, scheduled_for : String) : Bool
          @records.any? { |r| r.recipe_stable_id == recipe_stable_id && r.scheduled_for == scheduled_for }
        end

        def recorded_on?(recipe_stable_id : String, date : String) : Bool
          @records.any? { |r| r.recipe_stable_id == recipe_stable_id && r.scheduled_for.starts_with?(date) }
        end

        def list(recipe_stable_id : String) : Array(RunRecord)
          @records.select { |r| r.recipe_stable_id == recipe_stable_id }
            .sort_by! { |r| {r.scheduled_for, r.device} }.reverse!
        end
      end

      # A recipe with an occurrence due now.
      record Pending, note : Note, due : Due

      # Every accepted recipe with a `Schedule:` line whose latest occurrence is
      # due at `now` (wall-clock, as `due_occurrence` takes it): the work
      # of burl-ui's tick and of `recipes run-due`. An unaccepted recipe is
      # never due; lint mark E says so on the todo.txt line that links it.
      # Nor is one in Archive or Deleted, accepted or not: `Notes#all` holds
      # both, and putting a recipe away is how a person stops it.
      # Whether each is accepted is asked of `read`, one read of the notebook.
      def self.pending(notes : Notes, acceptance : Acceptance, log : RunLog, now : Time,
                       read : AcceptedRead = AcceptedRead.new(acceptance, notes)) : Array(Pending)
        found = [] of Pending
        read.all.each do |note|
          next if note.format != FORMAT || note.read_only?
          next unless read.accepted?(note.id)
          parsed = BurlRecipe::Parser.note(note.body)
          rule = BurlRecipe::Schedule.rule_of(parsed) || next
          due = due_occurrence(rule, BurlRecipe::Schedule.skip_if_missed?(parsed), now,
            ->(stamp : String) { log.recorded?(note.stable_id, stamp) }, acceptance.accepted_at(note.id))
          found << Pending.new(note, due) if due
        end
        found
      end

      # The recipes that would start by themselves, by a `Schedule:` or a
      # `Trigger:` line, and are not accepted on this machine, so never do:
      # what `recipes due` names beside what is due. One that only runs by
      # hand asks when it is run and is not here, nor is one in Archive or
      # Deleted. Nothing is read of an accept but whether it counts.
      # `read` is the one read of the notebook the answer is made from.
      def self.unaccepted(notes : Notes, acceptance : Acceptance,
                          read : AcceptedRead = AcceptedRead.new(acceptance, notes)) : Array(Note)
        read.all.select do |note|
          next false if note.format != FORMAT || note.read_only? || read.accepted?(note.id)
          parsed = BurlRecipe::Parser.note(note.body)
          !BurlRecipe::Schedule.rule_of(parsed).nil? || !BurlRecipe::Trigger.ref_of(parsed).nil?
        end
      end

      # How a list in a terminal names a recipe's note: its title, or for one
      # with none the titles above it, so that it can be found.
      def self.listed_title(note : Note, notes : Notes?) : String
        return note.title unless notes && ToAccept.title(note.title) == ToAccept::UNTITLED
        # `ancestors` ends with the note itself.
        notes.ancestors(note.id).map { |one| ToAccept.title(one.title) }.join(" > ")
      end

      # How many of them `recipes due` names, and how much of a title.
      UNACCEPTED_LINES     = 20
      UNACCEPTED_TITLE_MAX = 80

      # One line for each, in burl's own sentence around the title, then
      # how many more there are. A title is text from the file: it is cut,
      # then its control, format and line or paragraph separator characters
      # become spaces, so it cannot move the cursor or draw over a line.
      def self.render_unaccepted(list : Array(Note), notes : Notes? = nil) : String
        String.build do |io|
          list.first(UNACCEPTED_LINES).each do |note|
            title = listed_title(note, notes).scrub
            title = title[0, UNACCEPTED_TITLE_MAX - 3] + "..." if title.size > UNACCEPTED_TITLE_MAX
            io << Joiners.tidy(title).gsub(/(?![\x{200C}\x{200D}])[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/, " ").rstrip
            io << " is not accepted on this machine. Open it in burl to accept it.\n"
          end
          more = list.size - UNACCEPTED_LINES
          io << "and " << more << " more are not accepted on this machine.\n" if more > 0
        end
      end
    end
  end
end

module Burl
  module Recipe
    module Schedule
      # `burl-backend recipes due` prints one line per pending occurrence:
      #
      #     2026-11-26T07:00  run   late     Tidy the inbox
      #
      # the occurrence, what would be done (`run` or `skip`), `late` or `on time`, and the title.
      def self.render_pending(list : Array(Pending), notes : Notes? = nil) : String
        return "nothing is due\n" if list.empty?
        String.build do |io|
          list.each do |p|
            io << p.due.scheduled_for << "  " << p.due.action.to_s.downcase.ljust(4) << "  "
            io << (p.due.late ? "late   " : "on time") << "  " << listed_title(p.note, notes) << '\n'
          end
        end
      end
    end
  end
end

module Burl
  module Recipe
    module Schedule
      # What the RUN bar says on the right for a scheduled recipe (the
      # frames of Slice 6 item 4, approved 2026-11-26), at wall-clock
      # `now`:
      #
      #     next Thu 07:00 - not run yet
      #     ran 07:00 - next Fri 07:00
      #     ran 09:12, due 07:00 - next Fri 07:00
      #     missed 07:00, skipped - next Fri 07:00
      #
      # Today's occurrence speaks when it has a record; otherwise the next
      # one does. An occurrence that is due and not recorded says so. A
      # failed run reads "failed 07:00 - see history" until its own frame
      # is drawn (item 4: "the failed status gets drawn later").
      def self.status(rule : Rule, log : RunLog, recipe_stable_id : String, device : String,
                      now : Time, since : Time? = nil) : String
        latest = rule.latest(now)
        upcoming = rule.next_after(now).try { |t| "next #{t.to_s("%a %H:%M")}" }
        later = upcoming ? " - #{upcoming}" : ""
        return "#{upcoming || "no more occurrences"} - not run yet" unless latest
        stamp = stamp(latest)
        records = log.list(recipe_stable_id).select { |r| r.scheduled_for == stamp }
        record = records.find { |r| r.device == device } || records.first?
        unless record
          return "due #{stamp[11, 5]} - not run yet" unless since && latest < since
          return "#{upcoming || "no more occurrences"} - not run yet"
        end
        return "#{upcoming || "no more occurrences"} - not run yet" unless latest.day == now.day && latest.month == now.month
        ran = record.ran_at.size >= 16 ? record.ran_at[11, 5] : "?"
        case record.outcome
        when "skipped"
          # A skip if missed skipped a late occurrence; a condition skips
          # one on time (slice RL6), so nothing was missed.
          reason = (JSON.parse(record.detail)["reason"]?.try(&.as_s?) rescue nil)
          reason.nil? || reason == SKIP_IF_MISSED ? "missed #{stamp[11, 5]}, skipped#{later}" : "skipped #{stamp[11, 5]}#{later}"
        when "failed" then "failed #{ran} - see history"
        else
          at = parse_now(record.ran_at[0, 16])
          late = at && at - latest >= LATE_AFTER
          # A run the timer made while burl was closed says so (REVIEW 2188
          # item 6, frame rt-open-after-closed-runs).
          ran = "#{ran} while burl was closed" if while_closed?(record.detail)
          late ? "ran #{ran}, due #{stamp[11, 5]}#{later}" : "ran #{ran}#{later}"
        end
      end
    end
  end
end

module Burl
  module Recipe
    module Schedule
      # The reason a skip if missed records.
      SKIP_IF_MISSED = "skip if missed"

      # Whether a run record's detail says the timer made it while burl was
      # closed (`TableRunLog::WHILE_CLOSED`).
      def self.while_closed?(detail : String) : Bool
        (JSON.parse(detail)[TableRunLog::WHILE_CLOSED]?.try(&.as_bool?) rescue nil) || false
      end

      # One row of the schedule panel (frame sched-5-history).
      # `day` is the occurrence's date as a note reads it (Wed 25 Nov); `key` is the
      # occurrence itself, so rows of one occurrence can be told; `written` and
      # `reason` are what the record's detail says. `skipped` is a skipped
      # occurrence's, by skip if missed or by a condition.
      # `device`, `ran` (the stamp it ran at) and `changes` (each change's
      # recipe line and fingerprint, `Schedule.fingerprints`) let two runs
      # on one copy in one day be compared; `by_hand` is a run by hand
      # (plan 430 backlog (h), REVIEW 2195 A).
      record HistoryRow, occurrence : String, outcome : String, who : String, note : String,
        day : String = "", key : String = "", written : Int32 = 0, reason : String? = nil, failed : Bool = false,
        skipped : Bool = false, device : String = "", ran : String = "",
        changes : Array({Int32, String}) = [] of {Int32, String}, by_hand : Bool = false,
        because : Trigger::Seen::Because? = nil, count : Int32 = 1,
        recent : Array(Trigger::Seen::Because) = [] of Trigger::Seen::Because,
        again : Array(Int32) = [] of Int32

      # The most of a reason the panel draws.
      REASON_SHOWN = 200

      # The panel's rows for one recipe, newest occurrence first, one per
      # record: a second machine's run of one occurrence is a row of its own
      # beside the first (item 2). `detail` is the record's JSON:
      # `{"written": N}` for what a run wrote, `{"reason": "..."}` for why it
      # skipped or failed.
      #
      # `open` is this computer's groups not yet written. A row's detail may be
      # another file's text: its numbers are read with a bound, its words cleaned
      # and cut.
      def self.history(log : RunLog, recipe_stable_id : String, device : String,
                       open : Array(RunRecord) = [] of RunRecord) : Array(HistoryRow)
        # Newest occurrence first; within one, this machine's row first, then
        # the others by device, so the order is the same on every machine.
        # A run by hand sorts by the time it ran, beside its day's occurrence.
        records = log.list(recipe_stable_id) + open
        ordered = records.sort do |a, b|
          by_day = when_of(b) <=> when_of(a)
          next by_day unless by_day.zero?
          mine = (a.device == device ? 0 : 1) <=> (b.device == device ? 0 : 1)
          mine.zero? ? a.device <=> b.device : mine
        end
        ordered.map do |r|
          hand = r.scheduled_for.starts_with?(HAND)
          at = parse_now(when_of(r)[0, 16])
          ran = parse_now(r.ran_at[0, Math.min(16, r.ran_at.size)])
          clock = r.ran_at.size >= 16 ? r.ran_at[11, 5] : "?"
          late = !hand && at && ran && ran - at >= LATE_AFTER
          detail = JSON::Any.new(RunDetail.read(r.detail))
          written = RunDetail.number(detail["written"]?) || 0
          count = {RunDetail.number(detail["count"]?) || 1, 1}.max
          reason = detail["reason"]?.try(&.as_s?).try { |text| shown(text) }
          outcome = case r.outcome
                    when "skipped" then "skipped"
                    when "failed"  then "failed"
                    else                hand ? "by hand #{clock}" : (late ? "ran late #{clock}" : "ran #{clock}")
                    end
          shown = hand && at ? shown_at(r, at, records) : at
          note = outcome_note(r.outcome, written, reason)
          if count > 1
            outcome = "#{r.outcome == "failed" ? "failed" : "ran"} #{count} times"
            wrote = written.zero? ? "nothing written" : wrote_words(written)
            note = "#{clock_of(detail, "first")} to #{clock_of(detail, "last")}, #{wrote}"
          end
          who = r.device == device ? "this machine" : "another (#{r.device[0, 4]})"
          # Frame rt-history-closed-runs: a run the timer made, on any machine.
          who += ", burl closed" if detail[TableRunLog::WHILE_CLOSED]?.try(&.as_bool?)
          HistoryRow.new(shown ? shown.to_s("%a %Y-%m-%d %H:%M") : r.scheduled_for, outcome, who, note,
            day: at ? at.to_s("%a %-d %b") : r.scheduled_for, key: r.scheduled_for, written: written,
            reason: reason, failed: r.outcome == "failed", skipped: r.outcome == "skipped",
            device: r.device, ran: r.ran_at, changes: changes_of(detail), by_hand: hand,
            because: because_of(detail), count: count, recent: recent_of(detail), again: again_of(detail))
        end
      end

      # What a row says beside its outcome.
      private def self.outcome_note(outcome : String, written : Int32, reason : String?) : String
        case outcome
        when "skipped" then reason || SKIP_IF_MISSED
        when "failed"  then written.zero? ? "nothing written" : "#{changes_words(written)} kept"
        else                written.zero? ? "already done" : wrote_words(written)
        end
      end

      private def self.wrote_words(written : Int32) : String
        "wrote #{changes_words(written)}"
      end

      private def self.changes_words(written : Int32) : String
        "#{written} #{written == 1 ? "change" : "changes"}"
      end

      private def self.shown(text : String) : String
        clean = text.scrub.gsub(/\p{C}/, "")
        clean.size > REASON_SHOWN ? "#{clean[0, REASON_SHOWN]}..." : clean
      end

      # The time of day a group's "first" or "last" says, or "?".
      private def self.clock_of(detail : JSON::Any, key : String) : String
        said = detail[key]?.try(&.as_s?)
        said && said.size >= 16 && parse_now(said[0, 16]) ? said[11, 5] : "?"
      end

      private def self.recent_of(detail : JSON::Any) : Array(Trigger::Seen::Because)
        list = detail["recent"]?.try(&.as_a?) || return [] of Trigger::Seen::Because
        list.first(Trigger::GROUP_RECENT).compact_map do |said|
          Trigger.bounded(Trigger::Seen::Because.from_json(said.to_json))
        rescue JSON::ParseException
          nil
        end
      end

      private def self.again_of(detail : JSON::Any) : Array(Int32)
        list = detail["again"]?.try(&.as_a?) || return [] of Int32
        list.first(Trigger::GROUP_CHANGES).compact_map { |said| RunDetail.number(said) }
      end

      # What a triggered run was started for, when its detail says.
      private def self.because_of(detail : JSON::Any) : Trigger::Seen::Because?
        said = detail["because"]? || return nil
        Trigger.bounded(Trigger::Seen::Because.from_json(said.to_json))
      rescue JSON::ParseException
        nil
      end

      # A record's changes, as its detail lists them; none when it lists none.
      private def self.changes_of(detail : JSON::Any) : Array({Int32, String})
        list = detail["changes"]?.try(&.as_a?) || return [] of {Int32, String}
        list.compact_map { |change| RunDetail.change(change) }
      end

      # Where a run by hand is shown: against its day's occurrence on the
      # same machine, when there is one (frame e2-01), else at its own time.
      private def self.shown_at(r : RunRecord, at : Time, records : Array(RunRecord)) : Time
        day = at.to_s("%F")
        same = records.find { |o| o.device == r.device && !o.scheduled_for.starts_with?(HAND) && o.scheduled_for.starts_with?(day) }
        same.try { |o| parse_now(o.scheduled_for) } || at
      end

      # When a record's run belongs in the list: its occurrence, or for a
      # run by hand or a triggered one, the time it ran.
      private def self.when_of(r : RunRecord) : String
        r.scheduled_for.lchop(HAND).lchop(TRIGGERED)
      end

      # The sentence for one copy that ran a recipe twice in a day, the
      # second run making a change the first had made (REVIEW 2195 A,
      # frame e2-01), or nil. Runs on two machines are never compared: each
      # copy needed the work, so both writing is no sign of anything.
      def self.twice_note(rows : Array(HistoryRow)) : Array(String)
        notes = [] of String
        rows.reject { |r| r.ran.size < 10 }.group_by { |r| {r.device, r.ran[0, 10]} }.each_value do |same|
          runs = same.sort_by(&.ran)
          seen = Set(String).new
          # What a group's own runs made twice, said by its row.
          lines = runs.flat_map(&.again)
          day = runs.find { |r| !r.again.empty? }.try(&.day) || ""
          runs.each do |r|
            again = r.changes.select { |(_, fp)| seen.includes?(fp) }
            unless again.empty?
              lines.concat(again.map(&.[0]))
              day = r.day
            end
            r.changes.each { |(_, fp)| seen << fp }
          end
          next if lines.empty?
          lines = lines.uniq.sort!
          words = lines.size == 1 ? "line #{lines[0]}" : "lines #{lines[0..-2].join(", ")} and #{lines[-1]}"
          notes << "#{day}: run twice, and the second run changed #{words} again, which the first had changed. " \
                   "This recipe is not safe to run twice."
        end
        notes
      end

      # The sentences under the panel's rows: an occurrence two machines ran
      # while apart (item 2: one occurrence, two records), and a failed run
      # (what it wrote is kept, and nothing retries it), newest first. A
      # triggered recipe's next change runs it again, unless it is `held`, so
      # only its newest failure is said.
      def self.history_notes(rows : Array(HistoryRow), held : Bool = false) : Array(String)
        notes = [] of String
        rows.group_by(&.key).each_value do |same|
          first = same[0]
          notes << "#{first.day}: #{same.size == 2 ? "two" : same.size.to_s} machines ran one occurrence while apart: one occurrence, #{same.size == 2 ? "two" : same.size.to_s} records." if same.size > 1
          same.each do |r|
            if r.skipped && (reason = r.reason) && reason != SKIP_IF_MISSED
              # Skipped by a condition (slice RL6, rl6-07): said in plain
              # words, and final for that occurrence (REVIEW 2149 item 4).
              notes << "#{r.day}: skipped at #{r.key[11, 5]? || "?"} because #{reason}. Not run again that day."
            end
            next if !r.failed || triggered?(r)
            notes << "#{r.day} failed#{failed_at(r)}; #{kept_of(r)}; no automatic retry."
          end
        end
        notes + trigger_note(rows, held) + twice_note(rows)
      end

      private def self.triggered?(row : HistoryRow) : Bool
        row.key.starts_with?(TRIGGERED)
      end

      private def self.trigger_note(rows : Array(HistoryRow), held : Bool) : Array(String)
        last = rows.find { |row| row.failed && triggered?(row) } || return [] of String
        said = "Last failed#{failed_at(last)}; #{kept_of(last)}."
        [held ? said : "#{said} The next change runs it again."]
      end

      private def self.failed_at(row : HistoryRow) : String
        row.reason.try { |text| text.starts_with?("line ") ? " at #{text.partition(':')[0]}" : ": #{text}" } || ""
      end

      private def self.kept_of(row : HistoryRow) : String
        row.written.zero? ? "nothing was written" : "what it wrote was kept"
      end
    end
  end
end
