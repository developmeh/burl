module Burl
  module Recipe
    module Schedule
      # One due-check's work, and what it could not finish because another
      # process took the write lock (plan 2623 slice 5b, R7).
      #
      # A step the lock refuses writes nothing and stays the run's next step,
      # so the run goes on from it later: `started` is that run, whose
      # occurrence is claimed, and `TodoSchedule.run_all!` finishes it before
      # it looks at what else is due. That is no retry (ADR-0061): no step
      # runs again. `done` is what finished, over as many tries as it took.
      class Pass
        property started : Started? = nil
        getter done = [] of Done
        # Set by a window that can work a list out off its frame (note 2897
        # unit 10): such a run stops before the list, `#suspended?`, until the
        # window has landed it (`#land!`).
        property? off_window = false
        # Set by a window that can take a run's one write across its frames
        # (note 3044): such a run stops before it, `#whole?`.
        property? off_whole = false
        getter? suspended = false

        # Finishes the run `started` holds, if there is one.
        def resume!(notes : Notes, acceptance : Acceptance, log : TableRunLog) : Nil
          return if @suspended
          run = @started || return
          run.look_again!(notes, acceptance)
          finish!(notes, log, run)
        end

        # Runs `run` to its end and records it. Until that is done, or a
        # refusal leaves here, it is the pass's started run.
        # Nil when the run stops before a list the window has to work out.
        def finish!(notes : Notes, log : TableRunLog, run : Started) : Done?
          @started = run
          unless finished = run.finish!(notes, log, @off_window, @off_whole)
            @suspended = true
            return nil
          end
          @started = nil
          @done << finished
          finished
        end

        # Whether the suspended run stands before its one write.
        def whole? : Bool
          @suspended && (@started.try(&.whole_waits?) || false)
        end

        # The window is done with the suspended run's write: the next
        # `#resume!` records it, or, having written nothing and run no step,
        # stands before it again.
        def whole_over! : Nil
          @started.try(&.whole_over!)
          @suspended = false
        end

        # Writes what the window worked out for the suspended run, which the
        # next `#resume!` takes on from.
        def land!(notes : Notes, log : TableRunLog, held : Verbs::Held) : Nil
          @started.try(&.land!(notes, log, held))
          @suspended = false
        end

        # Whether the run has written to the file, by the claim's count.
        def wrote_file?(log : TableRunLog) : Bool
          @started.try(&.wrote_file?(log)) || false
        end

        # A person stopped the suspended run: the next `#resume!` records it.
        def stop!(log : TableRunLog) : Nil
          @started.try(&.stop_by_person!(log))
          @suspended = false
        end

        # The suspended run, which wrote nothing, is given back: it is due
        # again.
        def release!(log : TableRunLog) : Nil
          @started.try(&.release!(log))
          @started = nil
          @suspended = false
        end

        # Ends the suspended run for `why`: the next `#resume!` records it.
        def give_up!(why : String) : Nil
          @started.try(&.give_up!(why))
          @suspended = false
        end

        # The todo.txt line of an occurrence could not be updated: told in
        # place of that it ran, when this pass ran it.
        def line_failed!(title : String, scheduled : String, ex : Exception) : Nil
          at = @done.rindex { |d| d.title == title && d.scheduled_for == scheduled && d.outcome != "failed" } || return
          @done[at] = @done[at].copy_with(outcome: "failed", reason: "the line could not be updated: #{ex.message}")
        end

        # What finished since the last call.
        def take_done! : Array(Done)
          @done.dup.tap { @done.clear }
        end
      end

      # An occurrence this machine has claimed, and its run.
      class Started
        OVER = "it would change more than %d notes, the limit for a recipe that finds across the notebook, so it wrote nothing"

        # The longest the one write may hold the notebook: the other writers
        # wait 5 s. A spec shortens it.
        class_property held_most : Time::Span = 4.seconds

        SLOW = "it kept the notebook busy for more than %d seconds, so it wrote nothing. Find fewer notes, or press run."

        private class OverTime < Exception
        end

        private class OverLimit < Exception
        end

        # Stands before its one write, for a window to make; and has made it.
        getter? whole_waits : Bool = false
        @whole_done = false

        # Why the run's one write was taken back.
        @taken_back = false

        # How long its one write held the notebook, for a triggered recipe's
        # next start.
        @kept = Time::Span.zero

        getter run : Run

        def note_id : Int64
          @note.id
        end

        # The recipe's text the run was planned from.
        def body : String
          @note.body
        end

        @note : Note
        @hash : String
        # Why the recipe may not go on, when nothing had been written.
        @held : String? = nil
        # What a step or the record raised, when it was this run's own
        # (`Schedule.notebook_fault?`). No step runs after it, though the
        # lock refuses its record and the run is finished again.
        @stopped_by : String? = nil
        # Why a person's stop before any write ends it, skipped.
        @skipped_why : String? = nil

        # `read` is the one reading of the recipe that was compared with what
        # was accepted, and `run` was planned from it; `acceptance` is what it
        # was compared with.
        def initialize(@read : DueRead, @scheduled : String, @device : String, @ran_at : String, @run : Run,
                       @acceptance : Acceptance)
          @note = @read.note
          @hash = @read.hash
        end

        # Reads the recipe again after its run waited for the lock. The run
        # goes on from the texts it started with, as long as those are still
        # what is accepted; put away, or changed with its verb notes, it does
        # not go on, as a paused run by hand does not, and one accepted
        # meanwhile is another text. It is skipped with the reason when
        # nothing was written, and else stops where it is. A run that has
        # ended needs only its record.
        def look_again!(notes : Notes, acceptance : Acceptance) : Nil
          return if @run.finished? || @stopped_by || @whole_done
          now = DueRead.new(notes, acceptance, @note)
          return if now.held.nil? && now.accepted == @read.accepted
          @run.stop!
          @held = now.held unless @run.wrote?
        end

        # The recipe, occurrence and device, while no step has written: what
        # `TableRunLog#waiting` leaves out. Nil once one has.
        def waiting_key : {String, String, String}?
          {@note.stable_id, @scheduled, @device} unless @run.wrote?
        end

        # Runs the steps left, none when the run has ended, and records the
        # occurrence. An error that is this run's own is its end, and is
        # recorded; one that is the notebook's, the lock's included, is raised.
        # A list's lines, and the claim's count of steps written, in one write.
        def land!(notes : Notes, log : TableRunLog, held : Verbs::Held) : Nil
          notes.written_by(Attribution.recipe(@note.title)) do
            notes.atomically do |conn|
              held.land(notes)
              log.step_landed!(conn, @note.stable_id, @scheduled, @device, @run.steps_written)
            end
          end
        end

        def wrote_file?(log : TableRunLog) : Bool
          log.landed(@note.stable_id, @scheduled, @device) > 0
        end

        def release!(log : TableRunLog) : Nil
          log.release!(@note.stable_id, @scheduled, @device)
        end

        # A person's stop: final for this occurrence either way.
        def stop_by_person!(log : TableRunLog) : Nil
          @run.stop!
          if wrote_file?(log)
            @stopped_by = "stopped part way"
          else
            @skipped_why = "stopped before it wrote anything"
          end
        end

        # The run ends here for `why`, keeping what it has written.
        def give_up!(why : String) : Nil
          @run.stop!
          @stopped_by = why
        end

        def finish!(notes : Notes, log : TableRunLog, off_window : Bool = false, off_whole : Bool = false) : Done?
          if why = @held || @skipped_why
            return record!(log, "skipped", 0, why, {reason: why}.to_json)
          end
          @stopped_by ? record_stopped!(log) : run_and_record!(notes, log, off_window, off_whole)
        rescue ex
          raise ex if Schedule.notebook_fault?(ex) || @stopped_by
          @stopped_by = Schedule.stopped_by(ex)
          record_stopped!(log)
        end

        # The record of a run that raised: failed, with what it wrote. A step
        # that raised after its write landed is counted by the claim alone.
        private def record_stopped!(log : TableRunLog) : Done
          written = @taken_back ? 0 : Math.max(@run.steps_written, log.landed(@note.stable_id, @scheduled, @device))
          record!(log, "failed", written, @stopped_by, {reason: @stopped_by, written: written}.to_json)
        end

        private def run_and_record!(notes : Notes, log : TableRunLog, off_window : Bool, off_whole : Bool) : Done?
          if step = BurlRecipe::Find.not_by_itself(@run.records.map(&.step))
            reason = "line #{step.line}: #{BurlRecipe::Find::PRESS_RUN}"
            return record!(log, "failed", 0, reason, {reason: reason, written: 0}.to_json)
          end
          count_landings(log)
          # In the recipe's own name, a run that goes on after a lock too.
          waits = notes.written_by(Attribution.recipe(@note.title)) do
            if BurlRecipe::Find.across?(@run.records.map(&.step))
              next false if @whole_done
              next @whole_waits = true if off_whole
              next run_whole!(notes)
            end
            next run_to_list! if off_window
            @run.run!
            false
          end
          return nil if waits
          # Put away or changed before the one write began.
          if why = @held
            return record!(log, "skipped", 0, why, {reason: why}.to_json)
          end
          return record!(log, "failed", 0, @stopped_by, {reason: @stopped_by, written: 0}.to_json) if @taken_back
          if by = @run.skipped_by
            return record!(log, "skipped", 0, by.verdict.past, {reason: by.verdict.past}.to_json)
          end
          written = @run.steps_written
          failed = @run.records.find(&.outcome.failed?)
          reason = failed.try { |r| "line #{r.step.line}: #{r.reason}" }
          reason ||= "stopped part way" if @run.status.stopped?
          record!(log, reason ? "failed" : "ran", written, reason, Schedule.detail(@run, written, reason, notes))
        end

        private def count_landings(log : TableRunLog) : Nil
          @run.landing = ->(conn : DB::Connection) do
            log.step_landed!(conn, @note.stable_id, @scheduled, @device, @run.steps_written(landing: true))
          end
        end

        # The run planned again on `notes`, a handle of its own, whose one
        # write is then the only thing that sees what the steps did. Nil, the
        # run ended, when it cannot be planned any more.
        def replan!(notes : Notes, log : TableRunLog) : Run?
          vocabulary = DueRead.new(notes, @acceptance, @note).vocabulary
          plan = Run.plan(@note.body, FORMAT, vocabulary, @note.id)
          if plan.is_a?(String)
            give_up!(plan)
            return nil
          end
          run = Run.new(notes, plan, vocabulary, @run.today, title: @note.title)
          run.conditions = Run.conditions(BurlRecipe::Parser.note(@note.body))
          run.late = @run.late?
          @run = run
          count_landings(log)
          run
        end

        # The one write of a run `#replan!` planned, on a fiber that hands the
        # thread back in `pause`, called after each step. `began` is called
        # once the write holds the notebook.
        def work_whole!(notes : Notes, pause : Proc(Nil), began : Proc(Nil)) : Nil
          notes.written_by(Attribution.recipe(@note.title)) do
            run_whole!(notes, pause, began)
          end
          @whole_done = true
        end

        def whole_over! : Nil
          @whole_waits = false
        end

        # A recipe that finds across the notebook writes all of it or nothing
        # (note 3044): its steps run in one write, taken back when they change
        # more notes than its limit. A note the run makes is not counted.
        # False: there is no list it stops before.
        private def run_whole!(notes : Notes, pause : Proc(Nil)? = nil, began_write : Proc(Nil)? = nil) : Bool
          keeping = nil.as(Time::Instant?)
          limit = BurlRecipe::Trigger.found_of(BurlRecipe::Parser.note(@note.body)) || BurlRecipe::Trigger::FOUND_NOTES
          began = false
          notes.atomically do |conn|
            began = true
            began_write.try(&.call)
            held_from = Time.instant
            keeping = held_from
            over = -> { Time.instant - held_from > Started.held_most }
            # Read again under the lock: what runs is still what was accepted.
            look_again!(notes, @acceptance.on(conn))
            next if @run.finished?
            stood = Set(Int64).new
            conn.query_each("SELECT id FROM notes") { |row| stood << row.read(Int64) }
            changed = Set(Int64).new
            asked = @run.room
            @run.room = -> { !over.call && (asked.nil? || asked.call) }
            while @run.step!
              FoundLimit.changed(conn, @run, changed)
              raise OverLimit.new if (changed & stood).size > limit
              pause.try(&.call)
              break if @run.finished? || over.call
            end
            raise OverTime.new if over.call
          end
          false
        rescue OverTime
          @taken_back = true
          @stopped_by = SLOW % Started.held_most.total_seconds.to_i
          false
        rescue OverLimit
          @taken_back = true
          @stopped_by = OVER % limit
          false
        rescue ex
          # The window took back the steps that ran, so this run cannot go on.
          if began
            @taken_back = true
            @stopped_by = Schedule.stopped_by(ex)
          end
          raise ex
        ensure
          @kept = Time.instant - keeping if keeping
        end

        # Runs on the window up to a list it can work out off it. True when it
        # stands before one.
        private def run_to_list! : Bool
          @run.plans_lists_late = true
          return false unless @run.gate!
          until @run.finished?
            return true if @run.off_window?(@note.id, @note.body)
            break unless @run.step!
          end
          false
        end

        private def record!(log : TableRunLog, outcome : String, written : Int32, reason : String?, detail : String) : Done
          log.record!(RunRecord.new(@note.stable_id, @scheduled, @device, outcome, @ran_at, detail), @hash)
          wrote = @run.records.flat_map(&.leaves).flat_map(&.dones).flat_map(&.wrote.keys).uniq!
          Done.new(@note.title, @scheduled, outcome, written, reason, held: !@held.nil?, wrote: wrote, recipe: @note.stable_id,
            kept_ms: @kept.total_milliseconds.ceil.to_i64)
        end
      end
    end
  end
end
