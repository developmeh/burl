module Burl
  module Recipe
    module Schedule
      # The run log over `recipe_runs` (v38, ADR-0061). Reads see every
      # machine's rows, because a drain unions them in; a write is this
      # machine's own row, `INSERT OR IGNORE` on (recipe, occurrence, device).
      class TableRunLog < RunLog
        # The `detail` key that says the timer made the run.
        WHILE_CLOSED = "while_closed"

        # `while_closed` marks every row this log writes as made by the
        # timer while burl was closed (plan 430 RECIPE-TIMERS, REVIEW 2188
        # item 6). The mark is a key in `detail`, which is already JSON and
        # travels with the row, so a copy that receives it shows the same
        # words and the notebook's format does not change.
        def initialize(@db : Merkle::Session, @while_closed : Bool = false)
        end

        def recorded?(recipe_stable_id : String, scheduled_for : String) : Bool
          !@db.query_one?("SELECT 1 FROM recipe_runs WHERE recipe_stable_id = ? AND scheduled_for = ? LIMIT 1",
            recipe_stable_id, scheduled_for, as: Int64).nil?
        end

        def recorded_on?(recipe_stable_id : String, date : String) : Bool
          !@db.query_one?("SELECT 1 FROM recipe_runs WHERE recipe_stable_id = ? AND substr(scheduled_for, 1, 10) = ? LIMIT 1",
            recipe_stable_id, date, as: Int64).nil?
        end

        def list(recipe_stable_id : String) : Array(RunRecord)
          @db.query_all(<<-SQL, recipe_stable_id, as: {String, String, String, String, String, String}).map do |row|
            SELECT recipe_stable_id, scheduled_for, device, outcome, ran_at, detail
              FROM recipe_runs WHERE recipe_stable_id = ? ORDER BY scheduled_for DESC, device
            SQL
            RunRecord.new(row[0], row[1], row[2], row[3], row[4], row[5])
          end
        end

        # The detail of a claim (`#claim!`): what the row says until the run
        # finishes, and what it keeps if the run never does. A run that stops
        # part way is a failed run that kept what it wrote, and nothing
        # retries it (ADR-0061), so the claim is already true about that.
        CLAIM_DETAIL = %({"written": 0, "reason": "stopped part way", "claimed": true})

        # Claims an occurrence for this machine before its steps run (plan 430
        # RECIPE-TIMERS, backlog (T1-a)): the row, as a failed run, inserted
        # only if this machine has none for the occurrence. Two runners on one
        # computer (burl-ui and the timer) share a device, so the key lets
        # exactly one of them in, and the other runs nothing. True when this
        # call claimed it.
        def claim!(recipe_stable_id : String, scheduled_for : String, device : String,
                   ran_at : String, recipe_hash : String) : Bool
          record!(RunRecord.new(recipe_stable_id, scheduled_for, device, "failed", ran_at, CLAIM_DETAIL), recipe_hash)
        end

        # Writes this machine's row; false when it already had one for the
        # occurrence (nothing changes). A row that is still this log's own
        # claim is finished instead: its outcome and detail are replaced,
        # and its ran_at (when the run started) kept. Matched on the claim's
        # exact detail, as this log wrote it, so a finished row, or another
        # runner's claim, is never overwritten.
        def record!(record : RunRecord, recipe_hash : String) : Bool
          wrote = false
          WriteTransaction.open(@db) do |conn|
            hash = recipe_hash.empty? ? Bytes.empty : Merkle.bin(recipe_hash)
            wrote = conn.exec("INSERT INTO recipe_runs (recipe_stable_id, scheduled_for, device, outcome, ran_at, recipe_hash, detail) " \
                              "VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT (recipe_stable_id, scheduled_for, device) " \
                              "DO UPDATE SET outcome = excluded.outcome, detail = excluded.detail " \
                              "WHERE recipe_runs.detail = ? AND excluded.detail <> ?", record.recipe_stable_id, record.scheduled_for, record.device,
              record.outcome, record.ran_at, hash, marked(record.detail), marked(CLAIM_DETAIL), marked(CLAIM_DETAIL)).rows_affected > 0
          end
          wrote
        end

        # The detail as written: unchanged, or with `"while_closed": true`
        # added when this log is the timer's. A detail that is not a JSON
        # object is written as it came rather than guessed at.
        private def marked(detail : String) : String
          return detail unless @while_closed
          parsed = JSON.parse(detail).as_h? rescue nil
          return detail unless parsed
          parsed[WHILE_CLOSED] = JSON::Any.new(true)
          parsed.to_json
        end
      end

      # What the due-check did with one pending occurrence.
      record Done, title : String, scheduled_for : String, outcome : String, written : Int32, reason : String?

      # Runs what is due at wall-clock `now` and records it: the body of
      # burl-ui's tick and of `recipes run-due`. A late occurrence of a
      # skip-if-missed recipe is recorded as skipped and not run. A run's
      # `{today}` is the occurrence's own date, so a catch-up fills the day
      # it was for (plan 430, backlog (r)). A recipe that cannot be planned,
      # or a step that fails, is recorded as failed, keeping what it wrote,
      # and is not retried: its occurrence has a record.
      def self.run_due(notes : Notes, acceptance : Acceptance, log : TableRunLog, now : Time,
                       device : String = DeviceId.current) : Array(Done)
        done = [] of Done
        pending(notes, acceptance, log, now).each do |p|
          ran = run_occurrence(notes, acceptance, log, p.note, p.due.scheduled_for, stamp(now), device,
            p.due.action.skip?, p.due.late)
          done << ran if ran
        end
        done
      end

      # A run record's detail: what the run wrote and why it failed, and
      # each item a set step acted on, by its key (ADR-0064, ruling 9; plan
      # 430 RL5, REVIEW 2150 Q3 option A: in this column, no format change).
      # A run that acted on no item lists none, so its detail reads as before.
      #
      # With `notes`, it also lists each change the run made, as the recipe
      # line that made it and a fingerprint of the change (the note's stable
      # id, the field and the value written), so two runs can be compared
      # without keeping what they wrote (plan 430 backlog (h); REVIEW 2195,
      # Paul's answer A). A detail with no `changes` reads as before.
      def self.detail(run : Run, written : Int32, reason : String?, notes : Notes? = nil) : String
        items = run.records.flat_map(&.leaves).flat_map(&.dones).compact_map(&.item).uniq!
        changes = notes ? fingerprints(run, notes) : [] of {Int32, String}
        JSON.build do |json|
          json.object do
            json.field "written", written
            json.field "reason", reason
            json.field "items", items unless items.empty?
            unless changes.empty?
              json.field "changes" do
                json.array { changes.each { |(line, fp)| json.array { json.number line; json.string fp } } }
              end
            end
          end
        end
      end

      # Each change a run made: the recipe line whose step made it, and a
      # fingerprint of the change.
      def self.fingerprints(run : Run, notes : Notes) : Array({Int32, String})
        run.records.select(&.outcome.written?).flat_map do |record|
          record.changes.map do |c|
            stable = notes.find(c.note_id).try(&.stable_id) || c.note_id.to_s
            {record.step.line, Digest::SHA256.hexdigest("#{stable}\n#{c.field}\n#{c.after}")[0, 16]}
          end
        end
      end

      # The prefix of a run by hand's record, where an occurrence has its
      # date: `hand:2026-08-24T09:30`. No due-check reads it as an
      # occurrence (`recorded?` and `recorded_on?` both match a date), so a
      # run by hand never stands in for a scheduled one. A build from before
      # this lists it as an extra row in the history.
      HAND = "hand:"

      # Records a finished run by hand of `note` when it has a `Schedule:`
      # line, so its history can tell two runs in a day apart (REVIEW 2195,
      # A). True when a row was written.
      def self.record_by_hand(notes : Notes, acceptance : Acceptance, log : TableRunLog, note : Note,
                              run : Run, at : Time, device : String = DeviceId.current) : Bool
        # A run stopped part way, or skipped by its condition, is not one that ran.
        return false unless run.status.done? || run.status.failed?
        return false unless BurlRecipe::Schedule.rule_of(BurlRecipe::Parser.note(note.body))
        written = run.records.count(&.outcome.written?)
        failed = run.records.find(&.outcome.failed?)
        reason = failed.try { |r| "line #{r.step.line}: #{r.reason}" }
        # `recipe_runs` takes ran, skipped or failed; the stamp says it ran by hand.
        log.record!(RunRecord.new(note.stable_id, "#{HAND}#{stamp(at)}", device, failed ? "failed" : "ran", stamp(at),
          detail(run, written, reason, notes)), acceptance.hash_of(note.body))
      end

      # One occurrence of `note`, run (or skipped) and recorded as this
      # machine's row: the work `run_due` does for a `Schedule:` line and
      # `TodoSchedule` for a todo.txt line.
      #
      # The recipe's `Skip if` and `Only if` lines are checked before its
      # first step (slice RL6). One that stops the run records the
      # occurrence as skipped, with what was found as its reason ("Inbox
      # had 0 open tasks, not 1"), and the occurrence is not tried again:
      # skipped is final for it, as skip if missed is (REVIEW 2149 item 4).
      # `late` is what `missed` reads.
      def self.run_occurrence(notes : Notes, acceptance : Acceptance, log : TableRunLog, note : Note,
                              scheduled : String, ran_at : String, device : String, skip : Bool,
                              late : Bool = false) : Done?
        hash = acceptance.hash_of(note.body)
        if skip
          log.record!(RunRecord.new(note.stable_id, scheduled, device, "skipped", ran_at, %({"reason": "skip if missed"})), hash)
          return Done.new(note.title, scheduled, "skipped", 0, "skip if missed")
        end
        # Another runner on this computer has it (backlog (T1-a)): run nothing.
        return nil unless log.claim!(note.stable_id, scheduled, device, ran_at, hash)
        vocabulary = Vocabulary.of(notes)
        plan = Run.plan(note.body, FORMAT, vocabulary, note.id)
        if plan.is_a?(String)
          log.record!(RunRecord.new(note.stable_id, scheduled, device, "failed", ran_at, {reason: plan, written: 0}.to_json), hash)
          return Done.new(note.title, scheduled, "failed", 0, plan)
        end
        day = parse_now(scheduled).not_nil!
        run = Run.new(notes, plan, vocabulary, Time.utc(day.year, day.month, day.day))
        run.conditions = Run.conditions(BurlRecipe::Parser.note(note.body))
        run.late = late
        run.run!
        if by = run.skipped_by
          log.record!(RunRecord.new(note.stable_id, scheduled, device, "skipped", ran_at, {reason: by.verdict.past}.to_json), hash)
          return Done.new(note.title, scheduled, "skipped", 0, by.verdict.past)
        end
        written = run.records.count(&.outcome.written?)
        failed = run.records.find(&.outcome.failed?)
        outcome = failed ? "failed" : "ran"
        reason = failed.try { |r| "line #{r.step.line}: #{r.reason}" }
        log.record!(RunRecord.new(note.stable_id, scheduled, device, outcome, ran_at, detail(run, written, reason, notes)), hash)
        Done.new(note.title, scheduled, outcome, written, reason)
      end
    end
  end
end

module Burl
  module Recipe
    module Schedule
      # `recipes run-due` prints one line per occurrence it ran or skipped:
      #
      #     2026-11-26T07:00  ran      Tidy the inbox (2 changes)
      #     2026-11-26T07:00  skipped  Tidy the inbox (skip if missed)
      #     2026-11-26T07:00  failed   Tidy the inbox: 1 problem
      def self.render_done(done : Array(Done)) : String
        return "nothing is due\n" if done.empty?
        String.build do |io|
          done.each do |d|
            io << d.scheduled_for << "  " << d.outcome.ljust(7) << "  " << d.title
            case d.outcome
            when "ran"     then io << " (" << d.written << (d.written == 1 ? " change)" : " changes)")
            when "skipped" then io << " (" << d.reason << ")"
            else                io << ": " << d.reason
            end
            io << '\n'
          end
        end
      end
    end
  end
end
