require "./schedule_pass"
require "./trigger_limits"
require "./trigger_watch"

module Burl
  module Recipe
    # The recipes a `Trigger:` line starts (note 2871): which have a change
    # under the note they watch, and their runs, each at most once a floor
    # and a ceiling of writing runs a day (note 2976). A run goes the way a
    # due run does (`Schedule.run_occurrence`), so what may run is what was
    # accepted here.
    module Trigger
      # The run log of triggered runs: a run that changed nothing leaves no
      # row, and the rows it has tell how many of a day's runs wrote.
      class RunLog < Schedule::TableRunLog
        def record!(record : Schedule::RunRecord, recipe_hash : String, finish : Bool = true) : Bool
          return super unless finish && nothing_changed?(record)
          release!(record.recipe_stable_id, record.scheduled_for, record.device)
          true
        end

        # How many triggered runs of the recipe on `date` wrote.
        def wrote_on(recipe_stable_id : String, date : String, device : String) : Int32
          prefix = "#{Schedule::TRIGGERED}#{date}"
          details = @db.query_all("SELECT detail FROM recipe_runs WHERE recipe_stable_id = ? AND device = ? " \
                                  "AND substr(scheduled_for, 1, ?) = ?", recipe_stable_id, device, prefix.size, prefix, as: String)
          details.count { |detail| written_of(detail) > 0 }
        end

        private def nothing_changed?(record : Schedule::RunRecord) : Bool
          case record.outcome
          when "skipped" then true
          when "ran"     then written_of(record.detail).zero?
          else                false
          end
        end

        private def written_of(detail : String) : Int32
          JSON.parse(detail)["written"]?.try(&.as_i?) || 0
        end
      end

      # A recipe with a change to run for: what was seen of it, and what that
      # takes to be seen once it starts.
      private class Pending
        getter recipe : Note
        getter entry : Seen::Entry
        getter found : Hash(String, Seen::Child?)

        def initialize(@recipe : Note, @entry : Seen::Entry, @found : Hash(String, Seen::Child?))
        end
      end

      # Called when a person accepts `recipe`: what is under its watched note
      # now is seen, so no change made before starts a run, and a held recipe
      # is let go on. Nothing is kept for a recipe with no `Trigger:` line.
      def self.accepted!(notes : Notes, seen : Seen, recipe : Note) : Nil
        current = notes.find(recipe.id) || return
        parent = watched_by(notes, current)
        seen.locked do
          entries = seen.read
          if parent
            entries[current.stable_id] = look(notes, parent)
          elsif !entries.delete(current.stable_id)
            next
          end
          seen.write(entries)
        end
      end

      # How many recipes have a change to run for and may start now. It
      # writes nothing, so a quiet check stays a read.
      def self.due_count(notes : Notes, acceptance : Acceptance, log : RunLog, seen : Seen, now : Time,
                         device : String = DeviceId.current, floor : Int32 = FLOOR_SECONDS,
                         ceiling : Int32 = DAY_CEILING) : Int32
        pending(notes, acceptance, seen.read).values.count { |due| may_start?(log, due, now, device, floor, ceiling) }
      end

      # Runs each accepted recipe that has a change under its watched note
      # and may start now, and keeps what was seen. All of it under the seen
      # file's lock, so a window and the timer start one run for a change.
      #
      # The file is written before a run starts and after it. When it cannot
      # be written nothing starts, so no change can start a run again and
      # again.
      def self.run_due!(notes : Notes, acceptance : Acceptance, log : RunLog, seen : Seen, now : Time,
                        device : String = DeviceId.current, floor : Int32 = FLOOR_SECONDS,
                        ceiling : Int32 = DAY_CEILING) : Array(Schedule::Done)
        done = [] of Schedule::Done
        seen.locked do
          entries = seen.read
          before = entries.to_json
          waiting = pending(notes, acceptance, entries)
          waiting.keys.each do |id|
            due = waiting[id]
            next unless may_start?(log, due, now, device, floor, ceiling)
            waiting.delete(id)
            apply!(due.entry, due.found)
            due.entry.last_run = now.to_unix
            entries[id] = due.entry
            seen.write(entries)
            ran = run_to_end(notes, acceptance, log, due.recipe, now, device) || next
            done << ran
            entries.each { |other, entry| take!(notes, entry, ran.wrote, waiting[other]?.try(&.found)) }
            # Held from the run that reaches the ceiling, so it stays held
            # the next day though no check came in between.
            due.entry.held_on = now.to_s("%F") if log.wrote_on(due.recipe.stable_id, now.to_s("%F"), device) >= ceiling
            seen.write(entries)
          end
          seen.write(entries) unless entries.to_json == before
        rescue ex : File::Error
          Log.warn(exception: ex) { "what was seen under watched notes cannot be written: #{seen.path}" }
        end
        done
      end

      private Log = ::Log.for("burl.recipes.trigger")

      # The note `recipe`'s `Trigger:` line names, when it has one.
      private def self.watched_by(notes : Notes, recipe : Note) : Note?
        return nil if recipe.format != FORMAT || recipe.read_only?
        ref = BurlRecipe::Trigger.ref_of(BurlRecipe::Parser.note(recipe.body)) || return nil
        notes.resolve_ref(ref).try { |id| notes.find(id) }
      end

      # By recipe stable id, the accepted recipes with a change to run for.
      # One with nothing seen, its file lost or its line naming another note,
      # runs once.
      private def self.pending(notes : Notes, acceptance : Acceptance,
                               entries : Hash(String, Seen::Entry)) : Hash(String, Pending)
        waiting = {} of String => Pending
        acceptance.accepted_ids.each do |id|
          recipe = notes.find(id) || next
          parent = watched_by(notes, recipe) || next
          next unless acceptance.accepted?(id)
          entry = entries[recipe.stable_id]?
          if entry && entry.parent == parent.stable_id
            found = changes(notes, entry)
            next if found.empty?
          else
            entry = look(notes, parent)
            found = {} of String => Seen::Child?
          end
          waiting[recipe.stable_id] = Pending.new(recipe, entry, found)
        end
        waiting
      end

      # Whether the floor and the ceiling let it start. A recipe that reaches
      # the ceiling is held from then, whatever the day.
      private def self.may_start?(log : RunLog, due : Pending, now : Time, device : String,
                                  floor : Int32, ceiling : Int32) : Bool
        entry = due.entry
        return false if entry.held_on
        if last = entry.last_run
          return false if (now.to_unix - last).abs < floor
        end
        date = now.to_s("%F")
        return true if log.wrote_on(due.recipe.stable_id, date, device) < ceiling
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
              Schedule.run_occurrence(notes, acceptance, log, recipe, "#{Schedule::TRIGGERED}#{now.to_s("%FT%T")}",
                Schedule.stamp(now), device, false, pass: pass, record_held: false)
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
