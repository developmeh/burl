require "./run_detail"
require "./due_read"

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
          end.reject { |record| waiting == {record.recipe_stable_id, record.scheduled_for, record.device} }
        end

        # The detail of a claim (`#claim!`): what the row says until the run
        # finishes, and what it keeps if the run never does. A run that stops
        # part way is a failed run that kept what it wrote, and nothing
        # retries it (ADR-0061), so the claim is already true about that:
        # each step that writes counts itself in it (`#step_landed!`).
        CLAIM_DETAIL = claim_detail(0)

        def self.claim_detail(written : Int32) : String
          %({"written": #{written}, "reason": "stopped part way", "claimed": true})
        end

        # An occurrence this machine's window keeps waiting for the write
        # lock with nothing written yet (recipe, occurrence, device): `#list`
        # leaves its claim out, so the schedule reads as it did before the
        # run began, and not as failed (plan 2623 slice 5b, R7).
        property waiting : {String, String, String}? = nil

        # Claims an occurrence for this machine before its steps run (plan 430
        # RECIPE-TIMERS, backlog (T1-a)): the row, as a failed run, inserted
        # only if this machine has none for the occurrence. Two runners on one
        # computer (burl-ui and the timer) share a device, so the key lets
        # exactly one of them in, and the other runs nothing. True when this
        # call claimed it.
        def claim!(recipe_stable_id : String, scheduled_for : String, device : String,
                   ran_at : String, recipe_hash : String) : Bool
          record!(Schedule::RunRecord.new(recipe_stable_id, scheduled_for, device, "failed", ran_at, CLAIM_DETAIL), recipe_hash, finish: false)
        end

        # The claim now says `written` steps wrote, on `conn`, the window of
        # the step that is the last of them: the count lands with the step or
        # not at all, so a run cut short by anything has the true one.
        def step_landed!(conn : DB::Connection, recipe_stable_id : String, scheduled_for : String, device : String,
                         written : Int32) : Nil
          held = detail_of(conn, recipe_stable_id, scheduled_for, device)
          return unless held && own_claim?(held)
          conn.exec("UPDATE recipe_runs SET detail = ? WHERE recipe_stable_id = ? AND scheduled_for = ? AND device = ?",
            marked(TableRunLog.claim_detail(written)), recipe_stable_id, scheduled_for, device)
        end

        # Gives an occurrence back: takes this log's own claim away, so it is
        # due again. A finished record stays.
        def release!(recipe_stable_id : String, scheduled_for : String, device : String) : Nil
          detail = @db.query_one?("SELECT detail FROM recipe_runs WHERE recipe_stable_id = ? AND scheduled_for = ? AND device = ?",
            recipe_stable_id, scheduled_for, device, as: String)
          return unless detail && own_claim?(detail)
          @db.exec("DELETE FROM recipe_runs WHERE recipe_stable_id = ? AND scheduled_for = ? AND device = ?",
            recipe_stable_id, scheduled_for, device)
        end

        # How many steps the claim on an occurrence says wrote, or 0.
        def landed(recipe_stable_id : String, scheduled_for : String, device : String) : Int32
          detail = @db.query_one?("SELECT detail FROM recipe_runs WHERE recipe_stable_id = ? AND scheduled_for = ? AND device = ?",
            recipe_stable_id, scheduled_for, device, as: String)
          return 0 unless detail && own_claim?(detail)
          RunDetail.number(RunDetail.read(detail)["written"]?) || 0
        end

        # Writes this machine's row; false when it already had one for the
        # occurrence (nothing changes). A row that is still this log's own
        # claim is finished instead: its outcome and detail are replaced,
        # and its ran_at (when the run started) kept. A finished row, or a
        # claim of the other kind of runner (the timer's, or not), is never
        # overwritten. With `finish: false`, no claim is: the caller has none,
        # so one it finds is another runner's.
        def record!(record : RunRecord, recipe_hash : String, finish : Bool = true) : Bool
          # A triggered run that changed nothing leaves no row (note 2871),
          # whichever log it is finished with.
          if finish && record.scheduled_for.starts_with?(TRIGGERED) && nothing_changed?(record)
            release!(record.recipe_stable_id, record.scheduled_for, record.device)
            return true
          end
          wrote = false
          WriteTransaction.open(@db) do |conn|
            held = detail_of(conn, record.recipe_stable_id, record.scheduled_for, record.device)
            if held.nil?
              hash = recipe_hash.empty? ? Bytes.empty : Merkle.bin(recipe_hash)
              conn.exec("INSERT INTO recipe_runs (recipe_stable_id, scheduled_for, device, outcome, ran_at, recipe_hash, detail) " \
                        "VALUES (?, ?, ?, ?, ?, ?, ?)", record.recipe_stable_id, record.scheduled_for, record.device,
                record.outcome, record.ran_at, hash, marked(record.detail))
              wrote = true
            elsif finish && own_claim?(held)
              conn.exec("UPDATE recipe_runs SET outcome = ?, detail = ? WHERE recipe_stable_id = ? AND scheduled_for = ? AND device = ?",
                record.outcome, marked(record.detail), record.recipe_stable_id, record.scheduled_for, record.device)
              wrote = true
            end
          end
          wrote
        end

        private def nothing_changed?(record : RunRecord) : Bool
          return true if record.outcome == "skipped"
          record.outcome == "ran" && (RunDetail.number(RunDetail.read(record.detail)["written"]?) || 0).zero?
        end

        private def detail_of(conn : DB::Connection, recipe_stable_id : String, scheduled_for : String, device : String) : String?
          conn.query_one?("SELECT detail FROM recipe_runs WHERE recipe_stable_id = ? AND scheduled_for = ? AND device = ?",
            recipe_stable_id, scheduled_for, device, as: String)
        end

        # Whether `detail` is a claim this kind of log wrote, whatever its
        # count: the timer's say `while_closed`, and the others do not.
        private def own_claim?(detail : String) : Bool
          parsed = JSON.parse(detail).as_h? rescue nil
          return false unless parsed && parsed["claimed"]?.try(&.as_bool?)
          (parsed[WHILE_CLOSED]?.try(&.as_bool?) || false) == @while_closed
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
      # `held` is set when the recipe no longer may run (`DueRead#held`).
      record Done, title : String, scheduled_for : String, outcome : String, written : Int32, reason : String?,
        held : Bool = false, wrote : Array(Int64) = [] of Int64, recipe : String = "",
        kept_ms : Int64 = 0

      # Runs what is due at wall-clock `now` and records it: the body of
      # burl-ui's tick and of `recipes run-due`. A late occurrence of a
      # skip-if-missed recipe is recorded as skipped and not run. A run's
      # `{today}` is the occurrence's own date, so a catch-up fills the day
      # it was for (plan 430, backlog (r)). A recipe that cannot be planned,
      # or a step that fails, is recorded as failed, keeping what it wrote,
      # and is not retried: its occurrence has a record.
      def self.run_due(notes : Notes, acceptance : Acceptance, log : TableRunLog, now : Time,
                       device : String = DeviceId.current, pass : Pass = Pass.new,
                       read : AcceptedRead = AcceptedRead.new(acceptance, notes)) : Array(Done)
        done = [] of Done
        pending(notes, acceptance, log, now, read).each do |p|
          # A list is being worked out: what else is due waits for it.
          break if pass.suspended?
          ran = run_occurrence(notes, acceptance, log, p.note, p.due.scheduled_for, stamp(now), device,
            p.due.action.skip?, p.due.late, pass)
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
            # A body change says its place too: the same line added twice in a
            # day is two changes, and one made again on the same text is one.
            left = c.runs.try(&.join('\n') { |lines| "#{lines.line} -#{lines.went.size}\n#{lines.came.join('\n')}" }) || c.after
            {record.step.line, Digest::SHA256.hexdigest("#{stable}\n#{c.field}\n#{left}")[0, 16]}
          end
        end
      end

      # The prefix of a run by hand's record, where an occurrence has its
      # date: `hand:2026-08-24T09:30`. No due-check reads it as an
      # occurrence (`recorded?` and `recorded_on?` both match a date), so a
      # run by hand never stands in for a scheduled one. A build from before
      # this lists it as an extra row in the history.
      HAND = "hand:"

      # The prefix of a triggered run's occurrence, before the second it
      # started: no due-check reads it as an occurrence, as `HAND`.
      TRIGGERED = "trigger:"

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
      #
      # A due recipe is read once, when it runs (`DueRead`): the text that is
      # checked against what was accepted is the text that is recorded and
      # run. One that was put away or changed since the due list was made is
      # recorded as skipped, saying which. With `record_held` false it leaves
      # no record, so the occurrence is still due once it is accepted again.
      #
      # A run that raises is recorded as failed, saying what it met, and the
      # caller goes on to the next. What is about the notebook and not about
      # this run (`notebook_fault?`) is raised, for the caller to answer.
      #
      # `pass` keeps the run if the write lock stops it part way (`Pass`).
      def self.run_occurrence(notes : Notes, acceptance : Acceptance, log : TableRunLog, due : Note,
                              scheduled : String, ran_at : String, device : String, skip : Bool,
                              late : Bool = false, pass : Pass = Pass.new, record_held : Bool = true,
                              list : Array(Note)? = nil) : Done?
        ready = make_ready(notes, acceptance, log, due, scheduled, ran_at, device, skip, late, pass, record_held, list)
        ready.is_a?(Started) ? pass.finish!(notes, log, ready) : ready
      end

      # The occurrence claimed and its run made, for `Pass#finish!`; or, with
      # nothing to run, what was recorded and told of it, and nil when another
      # runner on this computer has it. All that can raise or say there is
      # nothing to run comes before the claim, so what raises here is
      # recorded in one write, which leaves another runner's claim as it is.
      private def self.make_ready(notes : Notes, acceptance : Acceptance, log : TableRunLog, due : Note, scheduled : String,
                                  ran_at : String, device : String, skip : Bool, late : Bool, pass : Pass,
                                  record_held : Bool, list : Array(Note)?) : Started | Done | Nil
        day = parse_now(scheduled.lchop(TRIGGERED)[0, 16]) || raise ArgumentError.new("#{scheduled} is not a time")
        read = DueRead.new(notes, acceptance, due, list)
        note, hash, vocabulary = read.note, read.hash, read.vocabulary
        if why = read.held
          held = Done.new(note.title, scheduled, "skipped", 0, why, held: true)
          return held.tap { pass.done << held } unless record_held
          return settle!(pass, log, RunRecord.new(note.stable_id, scheduled, device, "skipped", ran_at, {reason: why}.to_json), hash, held)
        end
        if skip
          log.record!(RunRecord.new(note.stable_id, scheduled, device, "skipped", ran_at, %({"reason": "skip if missed"})), hash, finish: false)
          return Done.new(note.title, scheduled, "skipped", 0, "skip if missed").tap { |d| pass.done << d }
        end
        plan = Run.plan(note.body, FORMAT, vocabulary, note.id)
        if plan.is_a?(String)
          return settle!(pass, log, RunRecord.new(note.stable_id, scheduled, device, "failed", ran_at, {reason: plan, written: 0}.to_json), hash,
            Done.new(note.title, scheduled, "failed", 0, plan, recipe: note.stable_id))
        end
        run = Run.new(notes, plan, vocabulary, Time.utc(day.year, day.month, day.day), title: note.title)
        run.conditions = Run.conditions(BurlRecipe::Parser.note(note.body))
        run.late = late
        # Another runner on this computer has it (backlog (T1-a)): run nothing.
        return nil unless log.claim!(note.stable_id, scheduled, device, ran_at, hash)
        Started.new(read, scheduled, device, ran_at, run, acceptance)
      rescue ex
        raise ex if notebook_fault?(ex)
        reason = stopped_by(ex)
        # The table takes no row without a hash. With no reading made, it is
        # that of the text the due list had.
        hash = read.try(&.hash) || Digest::SHA256.hexdigest(due.body)
        settle!(pass, log, RunRecord.new(due.stable_id, scheduled, device, "failed", ran_at, {reason: reason, written: 0}.to_json), hash,
          Done.new(due.title, scheduled, "failed", 0, reason, recipe: due.stable_id))
      end

      # Nothing to run, so nothing to claim: one write records it, and it is
      # told, unless another runner on this computer has the occurrence.
      private def self.settle!(pass : Pass, log : TableRunLog, record : RunRecord, hash : String, done : Done) : Done?
        return nil unless log.record!(record, hash, finish: false)
        pass.done << done
        done
      end

      def self.stopped_by(ex : Exception) : String
        "stopped by an error: #{ex.message.presence || ex.class}"
      end

      # Whether an error is about the notebook and not about one run: a write
      # another program's lock turned away, a file held, replaced or damaged,
      # a disk that failed. SQLite's own errors are these, and burl's
      # refusals, which are subclasses of them; a read-only note is not.
      def self.notebook_fault?(ex : Exception) : Bool
        return false if ex.is_a?(ReadOnly::Refused)
        ex.is_a?(SQLite3::Exception) || ex.is_a?(DB::Error) || ex.is_a?(MainFile::Error)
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
      def self.render_done(done : Array(Done), notes : Notes? = nil) : String
        return "nothing is due\n" if done.empty?
        String.build do |io|
          done.each do |d|
            note = notes.try { |all| all.resolve_stable_id(d.recipe).try { |id| all.find(id) } }
            title = note ? listed_title(note, notes) : d.title
            io << d.scheduled_for << "  " << d.outcome.ljust(7) << "  " << title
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
