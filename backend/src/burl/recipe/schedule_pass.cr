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

        # Finishes the run `started` holds, if there is one.
        def resume!(notes : Notes, acceptance : Acceptance, log : TableRunLog) : Nil
          run = @started || return
          run.look_again!(notes, acceptance)
          finish!(notes, log, run)
        end

        # Runs `run` to its end and records it. Until that is done, or a
        # refusal leaves here, it is the pass's started run.
        def finish!(notes : Notes, log : TableRunLog, run : Started) : Done
          @started = run
          finished = run.finish!(notes, log)
          @started = nil
          @done << finished
          finished
        end

        # What finished since the last call.
        def take_done! : Array(Done)
          @done.dup.tap { @done.clear }
        end
      end

      # An occurrence this machine has claimed, and its run.
      class Started
        @note : Note
        @hash : String
        # Why the recipe may not go on, when nothing had been written.
        @held : String? = nil

        # `read` is the one reading of the recipe that was compared with what
        # was accepted, and `run` was planned from it.
        def initialize(@read : DueRead, @scheduled : String, @device : String, @ran_at : String, @run : Run)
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
          return if @run.finished?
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
        # occurrence. Raises what a step or the record raises.
        def finish!(notes : Notes, log : TableRunLog) : Done
          if why = @held
            return record!(log, "skipped", 0, why, {reason: why}.to_json)
          end
          @run.landing = ->(conn : DB::Connection) do
            log.step_landed!(conn, @note.stable_id, @scheduled, @device, @run.steps_written(landing: true))
          end
          @run.run!
          if by = @run.skipped_by
            return record!(log, "skipped", 0, by.verdict.past, {reason: by.verdict.past}.to_json)
          end
          written = @run.steps_written
          failed = @run.records.find(&.outcome.failed?)
          reason = failed.try { |r| "line #{r.step.line}: #{r.reason}" }
          reason ||= "stopped part way" if @run.status.stopped?
          record!(log, reason ? "failed" : "ran", written, reason, Schedule.detail(@run, written, reason, notes))
        end

        private def record!(log : TableRunLog, outcome : String, written : Int32, reason : String?, detail : String) : Done
          log.record!(RunRecord.new(@note.stable_id, @scheduled, @device, outcome, @ran_at, detail), @hash)
          Done.new(@note.title, @scheduled, outcome, written, reason, held: !@held.nil?)
        end
      end
    end
  end
end
