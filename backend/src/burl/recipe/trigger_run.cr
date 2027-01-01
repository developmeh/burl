require "./schedule_pass"
require "./trigger_limits"
require "./trigger_group"
require "./trigger_watch"

module Burl
  module Recipe
    # The recipes a `Trigger:` line starts (note 2871): which have a change
    # under the note they watch, and their runs, each at most once a floor
    # and a ceiling of writing runs a day (note 2976). A run goes the way a
    # due run does (`Schedule.run_occurrence`), so what may run is what was
    # accepted here.
    module Trigger
      # The run log of triggered runs: its rows tell how many of a day's
      # runs count toward the ceiling.
      class RunLog < Schedule::TableRunLog
        # A finished row: when it ran, its recipe's hash in hex, its detail.
        def row(recipe_stable_id : String, scheduled_for : String, device : String) : {String, String, String}?
          @db.query_one?("SELECT ran_at, lower(hex(recipe_hash)), detail FROM recipe_runs " \
                         "WHERE recipe_stable_id = ? AND scheduled_for = ? AND device = ?",
            recipe_stable_id, scheduled_for, device, as: {String, String, String})
        end

        # Deletes a run's own row, once a group counts it. A group's row,
        # which has a count, stays. False where the write is refused: the
        # row is left for a later check, and the caller's goes on.
        def counted!(recipe_stable_id : String, scheduled_for : String, device : String) : Bool
          held = row(recipe_stable_id, scheduled_for, device)
          return true if !held || RunDetail.read(held[2]).has_key?("count")
          WriteTransaction.open(@db) do |conn|
            conn.exec("DELETE FROM recipe_runs WHERE recipe_stable_id = ? AND scheduled_for = ? AND device = ?",
              recipe_stable_id, scheduled_for, device)
          end
          true
        rescue ex : SQLite3::Exception
          Log.warn(exception: ex) { "a grouped run's own row is left for a later check" }
          false
        end

        # Writes a group's row. False where the write is refused, so the
        # caller keeps the group.
        def group!(recipe_stable_id : String, scheduled_for : String, device : String, outcome : String,
                   ran_at : String, hash : String, detail : String) : Bool
          WriteTransaction.open(@db) do |conn|
            conn.exec("INSERT OR IGNORE INTO recipe_runs (recipe_stable_id, scheduled_for, device, outcome, ran_at, recipe_hash, detail) " \
                      "VALUES (?, ?, ?, ?, ?, ?, ?)", recipe_stable_id, scheduled_for, device, outcome, ran_at,
              hash.empty? ? Bytes.empty : Merkle.bin(hash), detail)
          end
          true
        rescue ex : SQLite3::Exception
          Log.warn(exception: ex) { "a group of runs is not yet written" }
          false
        end

        # Adds to a finished row what its run was started for.
        def because!(recipe_stable_id : String, scheduled_for : String, device : String,
                     because : Seen::Because) : Nil
          WriteTransaction.open(@db) do |conn|
            detail = detail_of(conn, recipe_stable_id, scheduled_for, device) || next
            said = JSON.parse(detail).as_h? || next
            said["because"] = JSON.parse(because.to_json)
            conn.exec("UPDATE recipe_runs SET detail = ? WHERE recipe_stable_id = ? AND scheduled_for = ? AND device = ?",
              said.to_json, recipe_stable_id, scheduled_for, device)
          end
        end
      end

      # A recipe with a change to run for: what was seen of it, and what that
      # takes to be seen once it starts.
      private class Pending
        getter recipe : Note
        getter entry : Seen::Entry
        getter found : Hash(String, Seen::Child?)
        getter limits : BurlRecipe::Trigger::Limits
        # When its wait is over, in milliseconds; 0 with no change to wait on.
        property ready_ms = 0_i64

        def initialize(@recipe : Note, @entry : Seen::Entry, @found : Hash(String, Seen::Child?),
                       @limits : BurlRecipe::Trigger::Limits)
        end
      end

      # Called when a person accepts `recipe`: what is under its watched note
      # now is seen, so no change made before starts a run. Its floor and hold
      # stay. Nothing is kept for a recipe with no `Trigger:` line.
      def self.accepted!(notes : Notes, seen : Seen, recipe : Note) : Nil
        current = notes.find(recipe.id) || return
        parent = watched_by(notes, current)
        return if parent.nil? && !File.exists?(seen.path)
        seen.locked do
          entries = seen.read
          if parent
            # Put away, it is not read: what was kept stays.
            next if parent.read_only?
            entries[current.stable_id] = anew(notes, parent, entries[current.stable_id]?)
          elsif entries[current.stable_id]?.try { |was| was.groups.empty? && !was.stopped? } != true
            # Its open groups are still to be written, or its stop kept.
            next
          else
            entries.delete(current.stable_id)
          end
          seen.write(entries)
        end
      end

      # The day a recipe was held on and the runs counted on it, or nil when
      # it is not held.
      # Called after a person's save in the window, which can be what accepts
      # `recipe`. With nothing kept yet, or no `Trigger:` line left, it is
      # taken as `accepted!` takes it. What is already kept stays, so a change
      # still to run for is not lost to the next save.
      def self.saved!(notes : Notes, seen : Seen, recipe : Note) : Nil
        current = notes.find(recipe.id) || return
        return if watched_by(notes, current) && seen.read.has_key?(current.stable_id)
        accepted!(notes, seen, current)
      end

      def self.held(seen : Seen, recipe_stable_id : String) : {String, Int32}?
        entry = seen.read[recipe_stable_id]? || return nil
        day = entry.held_on || return nil
        {day, entry.counted(day)}
      end

      # What a person's "go on" does to a held recipe. What it means is the
      # person's to rule (REVIEW 2982) and is decided here alone: the hold
      # ends, the day's count starts again, and the changes that waited run at
      # the next check.
      def self.go_on!(seen : Seen, recipe : Note) : Nil
        seen.locked do
          entries = seen.read
          entry = entries[recipe.stable_id]? || next
          next unless entry.held_on || entry.stopped?
          # A stop alone does not start the day's count again.
          entry.today = 0 if entry.held_on
          entry.held_on = nil
          entry.failures = 0
          entry.stopped = false
          seen.write(entries)
        end
      end

      # A person's stop: no run of `recipe` starts by itself until go on.
      # False when another program holds the file, and nothing changed.
      def self.stop!(seen : Seen, recipe : Note) : Bool
        done = false
        seen.locked do
          entries = seen.read
          entry = entries[recipe.stable_id]? || next
          entry.stopped = true
          seen.write(entries)
          done = true
        end
        done
      end

      # How many runs of a recipe have failed in a row.
      def self.failures(seen : Seen, recipe_stable_id : String) : Int32
        seen.read[recipe_stable_id]?.try(&.failures) || 0
      end

      def self.stopped?(seen : Seen, recipe_stable_id : String) : Bool
        seen.read[recipe_stable_id]?.try(&.stopped?) || false
      end

      # Whether it is running by itself: a change waits, or it ran within the
      # last minute. Stop is offered then.
      def self.active?(seen : Seen, recipe_stable_id : String, now : Time) : Bool
        entry = seen.read[recipe_stable_id]? || return false
        return false if entry.stopped? || entry.held_on
        return true unless entry.met.empty?
        last = entry.last_run_ms || return false
        now.to_unix_ms - last < GROUP_QUIET.total_milliseconds
      end

      # For a run handed back with nothing written: the change it was started
      # for was taken as seen before it, so the recipe is marked to run again.
      def self.again!(seen : Seen, recipe_stable_id : String) : Nil
        seen.locked do
          entries = seen.read
          entry = entries[recipe_stable_id]? || next
          entry.again = true
          seen.write(entries)
        rescue ex : File::Error
          Log.warn(exception: ex) { "what was seen under watched notes cannot be written: #{seen.path}" }
        end
      end

      # How many recipes have a change to run for and may start now. It
      # writes nothing, so a quiet check stays a read.
      def self.due_count(notes : Notes, acceptance : Acceptance, log : RunLog, seen : Seen, now : Time,
                         device : String = DeviceId.current, floor : Int32 = FLOOR_SECONDS,
                         ceiling : Int32 = DAY_CEILING) : Int32
        entries = seen.read
        over = entries.values.any? { |entry| entry.groups.values.any?(&.over?(now.to_unix_ms)) }
        waiting, keeps = pending(notes, acceptance, entries)
        may = waiting.values.count do |due|
          unmet = met!(notes, due, now)
          may_start?(due, now, floor, ceiling) || unmet
        end
        # A line that names another note has that note to take as seen.
        may += 1 if keeps
        over ? may + 1 : may
      end

      # When the window is next to look, in milliseconds: the soonest a
      # change that waits may start a run.
      def self.next_ms(seen : Seen) : Int64?
        entries = seen.read.values
        starts = entries.compact_map { |entry| entry.ready_ms unless entry.held_on || entry.stopped? }
        (starts + entries.flat_map(&.groups.values.map(&.closes_ms))).min?
      end

      # Keeps in the entry when each change of `due` was made, as the note
      # says, or when it was first seen for one with no time or a time still
      # to come, and sets when the wait is over. True when a change was not
      # yet kept.
      private def self.met!(notes : Notes, due : Pending, now : Time) : Bool
        entry = due.entry
        return false if due.found.empty?
        now_ms = now.to_unix_ms
        new = false
        entry.met.select!(due.found.keys)
        due.found.each do |id, child|
          was = child ? "#{child.body} #{child.place}" : "gone"
          next if entry.met[id]?.try(&.was) == was
          new = true
          made = child && notes.resolve_stable_id(id).try { |note| notes.find(note) }.try { |note| time_of(note) }
          entry.met[id] = Seen::Met.new(was, made && made <= now_ms ? made : now_ms)
        end
        times = entry.met.values.map(&.at_ms)
        since = entry.since_ms ||= times.min
        wait = due.limits.wait || BurlRecipe::Trigger::DEFAULT_WAIT
        cap = {BurlRecipe::Trigger::WAIT_CAP, wait}.max
        due.ready_ms = {times.max + wait.total_milliseconds.to_i64, since + cap.total_milliseconds.to_i64}.min
        new
      end

      # On the clock a check is given: this computer's wall time, counted as
      # if it were UTC. A note keeps its time in UTC.
      private def self.time_of(note : Note) : Int64?
        made = Time.parse_rfc3339(note.updated_at)
        made.to_unix_ms + made.to_local.offset * 1000_i64
      rescue Time::Format::Error
        nil
      end

      # Runs each accepted recipe that has a change under its watched note
      # and may start now, and keeps what was seen. All of it under the seen
      # file's lock, so a window and the timer start one run for a change.
      #
      # The file is written before a run starts and after it. When it cannot
      # be written nothing starts, so no change can start a run again and
      # again.
      #
      # With `one`, as the window asks, at most one run starts.
      #
      # With a `pass`, a window's, the runs go through it: one it has to work
      # a list out for stays its started run, and `.settle` is told of it
      # when it ends. Without one each run is brought to its end here.
      def self.run_due!(notes : Notes, acceptance : Acceptance, log : RunLog, seen : Seen, now : Time,
                        device : String = DeviceId.current, floor : Int32 = FLOOR_SECONDS,
                        ceiling : Int32 = DAY_CEILING, pass : Schedule::Pass? = nil,
                        one : Bool = false) : Array(Schedule::Done)
        done = [] of Schedule::Done
        # Nothing watched and nothing kept: leave the state folder alone.
        return done if !File.exists?(seen.path) && watches_none?(notes, acceptance)
        seen.locked do
          entries = seen.read
          before = entries.to_json
          close_over(log, entries, now, device)
          waiting, _ = pending(notes, acceptance, entries)
          # One that no longer waits has no time for the window to wake at.
          entries.each { |id, entry| entry.ready_ms = nil unless waiting.has_key?(id) }
          # A change not yet run for stays new, though a run writes its note.
          # One that was put back is owed nothing.
          entries.each_value { |entry| entry.owed = [] of String }
          waiting.each_value { |due| due.entry.owed = due.found.keys }
          waiting.keys.each do |id|
            break if pass.try(&.suspended?)
            due = waiting[id]
            met!(notes, due, now)
            if (one && !done.empty?) || !may_start?(due, now, floor, ceiling)
              due.entry.ready_ms = next_start_ms(due, floor)
              entries[id] = due.entry if due.entry.held_on || entries.has_key?(id)
              next
            end
            waiting.delete(id)
            due.entry.because = because(notes, due.entry, due.found) unless due.found.empty?
            due.entry.because_for = occurrence_of(now)
            mark!(notes, due.entry)
            apply!(due.entry, due.found)
            due.entry.again = false
            due.entry.owed = [] of String
            due.entry.last_run_ms = now.to_unix_ms
            due.entry.met.clear
            due.entry.since_ms = due.entry.ready_ms = nil
            entries[id] = due.entry
            seen.write(entries)
            ran = start(notes, acceptance, log, due.recipe, now, device, pass) || next
            done << ran
            counted = take_in(notes, log, entries, ran, now, device, ceiling)
            seen.write(entries)
            counted.try { |key| log.counted!(ran.recipe, key, device) }
            # Nor does its write start another in this check: what one owed
            # a run for is taken as it is now, with the write on it.
            waiting.each do |other, due_too|
              take!(notes, due_too.entry, ran.wrote, due_too.found.keys) unless entries.has_key?(other)
              refresh!(notes, due_too.entry, due_too.found, ran.wrote)
            end
          end
          seen.write(entries) unless entries.to_json == before
        rescue ex : File::Error
          Log.warn(exception: ex) { "what was seen under watched notes cannot be written: #{seen.path}" }
        end
        done
      end

      # Told of the runs a pass finished: what each triggered one wrote is
      # seen, for every recipe here.
      def self.settle(notes : Notes, log : Schedule::TableRunLog, seen : Seen, done : Array(Schedule::Done),
                      now : Time, device : String = DeviceId.current, ceiling : Int32 = DAY_CEILING) : Nil
        triggered = done.select(&.scheduled_for.starts_with?(Schedule::TRIGGERED))
        return if triggered.empty?
        seen.locked do
          entries = seen.read
          log = RunLog.new(notes.session)
          counted = triggered.compact_map { |ran| take_in(notes, log, entries, ran, now, device, ceiling).try { |key| {ran.recipe, key} } }
          seen.write(entries)
          counted.each { |(recipe, key)| log.counted!(recipe, key, device) }
        rescue ex : File::Error
          Log.warn(exception: ex) { "what was seen under watched notes cannot be written: #{seen.path}" }
        end
      end

      # A recipe is held from the run that reaches its ceiling, so it stays
      # held the next day though no check came in between. Returns the key of
      # a row its group now stands for.
      private def self.take_in(notes : Notes, log : RunLog, entries : Hash(String, Seen::Entry),
                               ran : Schedule::Done, now : Time, device : String, ceiling : Int32) : String?
        entries.each do |id, entry|
          take!(notes, entry, ran.wrote, entry.owed)
          if (why = entry.because) && entry.because_for == ran.scheduled_for
            say_why(log, id, ran.scheduled_for, device, why)
            entry.because = nil
          end
        end
        entry = entries[ran.recipe]? || return nil
        counted = tally(log, ran.recipe, entry, ran, now, device)
        own = notes.resolve_stable_id(ran.recipe).try { |note| notes.find(note) }
        limits = own.try { |recipe| BurlRecipe::Trigger.limits_of(BurlRecipe::Parser.note(recipe.body)) }
        date = now.to_s("%F")
        entry.count_failures(ran.outcome)
        entry.kept_ms = ran.kept_ms unless ran.outcome == "skipped"
        entry.held_on ||= date if entry.counted(date) >= (limits.try(&.per_day) || ceiling) || entry.failures >= FAILURES_HELD
        counted
      end

      # A row that cannot take its reason goes without one: what is seen is
      # kept all the same, or the run's own writes would start another.
      private def self.say_why(log : RunLog, recipe_stable_id : String, scheduled_for : String,
                               device : String, why : Seen::Because) : Nil
        log.because!(recipe_stable_id, scheduled_for, device, why)
      rescue ex
        Log.warn(exception: ex) { "a triggered run's reason was not written" }
      end

      # One run: through `pass`, taking it from the pass's finished ones, or
      # else brought to its end here. Nil when it did not run or is not over.
      private def self.start(notes : Notes, acceptance : Acceptance, log : RunLog, recipe : Note, now : Time,
                             device : String, pass : Schedule::Pass?) : Schedule::Done?
        return run_to_end(notes, acceptance, log, recipe, now, device) unless pass
        ran = occurrence(notes, acceptance, log, recipe, now, device, pass)
        return nil unless ran
        pass.done.delete(ran)
        ran unless ran.held
      end

      private def self.occurrence(notes : Notes, acceptance : Acceptance, log : RunLog, recipe : Note, now : Time,
                                  device : String, pass : Schedule::Pass) : Schedule::Done?
        Schedule.run_occurrence(notes, acceptance, log, recipe, occurrence_of(now), Schedule.stamp(now), device, false, pass: pass, record_held: false)
      end

      private def self.occurrence_of(now : Time) : String
        "#{Schedule::TRIGGERED}#{now.to_s("%FT%T.%3N")}"
      end

      private Log = ::Log.for("burl.recipes.trigger")

      # The note `recipe`'s `Trigger:` line names, when it has one.
      def self.watched_by(notes : Notes, recipe : Note) : Note?
        return nil if recipe.format != FORMAT || recipe.read_only?
        ref = BurlRecipe::Trigger.ref_of(BurlRecipe::Parser.note(recipe.body)) || return nil
        notes.resolve_ref(ref).try { |id| notes.find(id) }
      end

      private def self.watches_none?(notes : Notes, acceptance : Acceptance) : Bool
        acceptance.accepted_ids.none? { |id| notes.find(id).try { |recipe| watched_by(notes, recipe) } }
      end

      # By recipe stable id, the accepted recipes with a change to run for.
      # One with nothing seen, its file lost, runs once. One whose line has
      # come to name another note takes what is there as seen, in `entries`,
      # and the flag says there was such a one.
      private def self.pending(notes : Notes, acceptance : Acceptance,
                               entries : Hash(String, Seen::Entry)) : {Hash(String, Pending), Bool}
        waiting = {} of String => Pending
        moved = false
        # Read when the first recipe has to be asked about, and then once.
        read = nil.as(AcceptedRead?)
        acceptance.accepted_ids.each do |id|
          recipe = notes.find(id) || next
          parent = watched_by(notes, recipe) || next
          # A wrong `Wait:` or `Limit:` line starts nothing.
          limits = BurlRecipe::Trigger.limits_of(BurlRecipe::Parser.note(recipe.body)) || next
          # A watched note in Archive or Deleted starts nothing, and what was
          # seen under it waits for it to come back.
          next if parent.read_only?
          next unless (read ||= AcceptedRead.new(acceptance, notes)).accepted?(id)
          entry = entries[recipe.stable_id]?
          if entry.nil?
            entry = look(notes, parent)
            found = {} of String => Seen::Child?
          elsif entry.parent != parent.stable_id
            entries[recipe.stable_id] = anew(notes, parent, entry)
            moved = true
            next
          else
            found = changes(notes, entry)
            if found.empty?
              # A change put back is waited for no more.
              entry.met.clear
              entry.since_ms = entry.ready_ms = nil
              next unless entry.again?
            end
          end
          waiting[recipe.stable_id] = Pending.new(recipe, entry, found, limits)
        end
        {waiting, moved}
      end

      # What is under `parent` now, with the floor and the hold `was` had:
      # they are the recipe's, whatever note its line names.
      private def self.anew(notes : Notes, parent : Note, was : Seen::Entry?) : Seen::Entry
        entry = look(notes, parent)
        was.try do |old|
          entry.last_run_ms = old.last_run_ms
          entry.kept_ms = old.kept_ms
          entry.held_on = old.held_on
          entry.stopped = old.stopped?
          entry.day, entry.today, entry.failures = old.day, old.today, old.failures
          entry.groups, entry.ended = old.groups, old.ended
        end
        entry
      end

      # How many times what a run held the notebook the next one waits, so
      # the other writers have most of the time between.
      KEPT_TIMES = 5

      private def self.spacing_of(due : Pending, floor : Int32) : Time::Span
        {due.limits.spacing || floor.seconds, (due.entry.kept_ms * KEPT_TIMES).milliseconds}.max
      end

      # The soonest `due` could start: its wait over, and its spacing since
      # the last run.
      private def self.next_start_ms(due : Pending, floor : Int32) : Int64
        spacing = spacing_of(due, floor)
        spaced = due.entry.last_run_ms.try { |last| last + spacing.total_milliseconds.to_i64 }
        {due.ready_ms, spaced || 0_i64}.max
      end

      # Whether its wait, spacing and daily count let it start: the recipe's
      # own where it says them, else `floor` seconds and `ceiling`. A recipe
      # that reaches the count is held from then, whatever the day.
      private def self.may_start?(due : Pending, now : Time, floor : Int32, ceiling : Int32) : Bool
        entry = due.entry
        return false if entry.held_on || entry.stopped? || now.to_unix_ms < due.ready_ms
        if last = entry.last_run_ms
          spacing = spacing_of(due, floor)
          return false if (now.to_unix_ms - last).abs < spacing.total_milliseconds
        end
        date = now.to_s("%F")
        return true if entry.counted(date) < (due.limits.per_day || ceiling)
        entry.held_on = date
        false
      end

      # One run to its end, going back to it while another program holds the
      # write lock (`TodoSchedule::LOCK_TRIES`).
      private def self.run_to_end(notes : Notes, acceptance : Acceptance, log : RunLog, recipe : Note,
                                  now : Time, device : String) : Schedule::Done?
        pass = Schedule::Pass.new
        tries = TodoSchedule::LOCK_TRIES
        loop do
          begin
            if pass.started
              pass.resume!(notes, acceptance, log)
            else
              occurrence(notes, acceptance, log, recipe, now, device, pass)
            end
            break
          rescue ex
            raise ex unless WriteQueue.lock?(ex) && pass.started && tries > 0
            tries -= 1
          end
        end
        pass.done.last?.try { |ran| ran unless ran.held }
      end
    end
  end
end
