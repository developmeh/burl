require "../../../recipe"
require "../../../recipe/sent_host"
require "../../../recipe/sent_base"
require "digest/sha256"

module Burl
  module MCP
    # One sent recipe, from its text to its answer.
    class SentRecipe
      # Raised to take back everything the run wrote.
      private class TakenBack < Exception
      end

      alias Run = Burl::Recipe::Run

      # What the run left, for the answer. `before` holds every note's hash
      # as it stood when the run's write window opened.
      class Outcome
        property status = "ran"
        property line : Int32? = nil
        property reason : String? = nil
        property before = {} of Int64 => String
        # Every note there was then, and those of them archived or in Deleted.
        property stood = Set(Int64).new
        property put_away = Set(Int64).new
        property needed = Set(Int64).new
        property missing = [] of Int64
        property changed = [] of Int64
        property written = Set(Int64).new
        property deleted = {} of Int64 => Array(Int64)
        # The titles of the notes the steps changed, read before a preview's
        # window takes back the ones it made.
        property titles = {} of Int64 => String
        property held : Time::Span = Time::Span.zero
        property limit : String? = nil
        # The id to take the run back by.
        property run_id : String? = nil
      end

      def initialize(@tools : Tools, @notes : Notes, @db : Database, @limits : RecipeLimits,
                     @text : String, @preview : Bool, @base : Hash(Int64, String), @author : String)
        @across = false
        # The 2 s run from here, so the lint and the plan count too.
        @began = @limits.clock.call
      end

      # The answer's JSON. A marked or failed one is raised as a
      # `ToolFailure`, so it reaches the agent as an error.
      def answer : String
        Burl::Trace.tracer.span("burl.mcp.recipe") do |span|
          vocabulary = Burl::Recipe::Vocabulary.of(@notes)
          marks = RecipeMarks.of(@text, vocabulary, @limits.names)
          unless marks.empty?
            span.attributes["burl.mcp.recipe.outcome"] = "marked"
            @tools.counting.try(&.marked(vocabulary, @text, marks.map(&.line).to_set))
            raise Tools::ToolFailure.new(RecipeAnswer.marked(marks, @limits.marks))
          end
          planned = Run.plan(@text, Burl::Recipe::FORMAT, vocabulary, nil)
          if planned.is_a?(String)
            span.attributes["burl.mcp.recipe.outcome"] = "marked"
            @tools.counting.try(&.marked(vocabulary, @text, Set{1}))
            raise Tools::ToolFailure.new(RecipeAnswer.marked([RecipeMarks::Mark.new(1, 0, 0, planned)]))
          end
          run = started(vocabulary, planned)
          outcome = Outcome.new
          perform(run, planned, outcome)
          @tools.counting.try(&.ran(run, outcome.status, outcome.line, @preview))
          said(span, run, outcome)
        end
      end

      # The answer of a run that is over. One that committed is answered as
      # written, whatever fails from here on.
      private def said(span : Burl::OTel::Span, run : Run, outcome : Outcome) : String
        wrote = outcome.status == "ran" && !outcome.written.empty?
        outcome.run_id = @tools.recipe_keep(run, outcome.written) if wrote
        report(span, run, outcome)
        @limits.answering.call
        answered = RecipeAnswer.new(@notes, @limits, run, outcome)
        text = shown_already?(outcome, answered) ? answered.brief : answered.text
        raise Tools::ToolFailure.new(text) if outcome.status == "failed"
        text
      rescue ex
        raise ex if outcome.status != "ran" || outcome.written.empty?
        TerminalText::ERROR.puts "burl-mcp: a run was written and its answer failed: #{ex.class}"
        RecipeAnswer.unsaid(outcome.run_id, ex)
      end

      private def started(vocabulary : Burl::Recipe::Vocabulary, planned : Array(Run::Step)) : Run
        host = Burl::Recipe::SentHost.new(@notes, vocabulary, @author,
          ->(id : Int64) { @tools.put_away_words(id) })
        run = Run.new(@notes, planned, vocabulary, Time.local, host: host)
        run.conditions = Run.conditions(BurlRecipe::Parser.note(@text))
        run
      end

      # Keeps what a preview showed, and says whether this run did just that.
      private def shown_already?(outcome : Outcome, answered : RecipeAnswer) : Bool
        recipe = Digest::SHA256.hexdigest(@text)
        case outcome.status
        when "preview", "needs_base"
          @tools.recipe_shown(recipe, answered.shown)
        when "ran"
          seen = @tools.recipe_seen(recipe)
          return !outcome.written.empty? && !seen.nil? && seen == answered.shown
        end
        false
      end

      # Runs it: in one write window when a step writes, and with no lock
      # when none does.
      private def perform(run : Run, planned : Array(Run::Step), outcome : Outcome) : Nil
        @across = BurlRecipe::Find.across?(planned)
        return drive(run, outcome) unless SentRecipe.writes?(planned)
        begin
          @notes.atomically do |conn|
            stand(conn, outcome)
            drive(run, outcome)
            named(run, outcome)
            held_to(conn, run, outcome) unless outcome.status == "failed"
            raise TakenBack.new unless outcome.status == "ran"
          end
          @tools.recipe_committed unless outcome.written.empty?
        rescue TakenBack
          # The window took back what the run wrote.
        rescue ex : NewerFileRefused | UnknownSchemaRefused
          # Refused as the window opened, so nothing was written.
          @tools.recipe_met_newer
          fail(outcome, nil, ex.message || "a newer burl has written this notebook; nothing was written")
        end
      end

      private def named(run : Run, outcome : Outcome) : Nil
        run.records.flat_map(&.leaves).flat_map(&.changes).each do |change|
          @notes.find(change.note_id).try { |note| outcome.titles[note.id] = note.title }
        end
      end

      # The notes as they stand when the window opens.
      private def stand(conn : DB::Connection, outcome : Outcome) : Nil
        outcome.before = hashes(conn)
        conn.query_each("SELECT id, archived, deleted, stable_id FROM notes") do |row|
          id, archived, deleted = row.read(Int64), row.read(Int64), row.read(Int64)
          outcome.stood << id
          next if row.read(String) == Deleted::SECTION_STABLE_ID
          outcome.put_away << id unless archived.zero? && deleted.zero?
        end
      end

      private def hashes(conn : DB::Connection) : Hash(Int64, String)
        Burl::Merkle.settle(conn)
        found = {} of Int64 => String
        conn.query_each("SELECT note_id, hash FROM note_hashes") do |row|
          id = row.read(Int64)
          Merkle.hex?(row.read(Bytes?)).try { |hash| found[id] = hash }
        end
        found
      end

      # Fails a run that wrote a note put away, whatever its verbs let by.
      private def held_to(conn : DB::Connection, run : Run, outcome : Outcome) : Nil
        gave = Set(Int64).new
        run.records.flat_map(&.leaves).each do |leaf|
          next unless leaf.step.signature.name == "attachment.move"
          leaf.dones.each { |done| gave << done.undo["data"]["from"].as_i64 }
        end
        id = Burl::Recipe::SentBase.put_away_written(outcome.put_away, outcome.before, hashes(conn),
          outcome.written, gave) || return
        fail(outcome, nil, @tools.put_away_words(id) || "a note put away would be written")
      end

      private def drive(run : Run, outcome : Outcome) : Nil
        held_from = Time.instant
        over = -> { @limits.clock.call - @began > @limits.hold }
        asked = run.room
        run.room = -> { !over.call && (asked.nil? || asked.call) }
        # Not one step once the time is gone.
        while !over.call && run.step!
          count(run, outcome)
          break if run.finished? || over.call || outcome.written.size > @limits.notes_written
        end
        outcome.held = Time.instant - held_from
        judge(run, outcome, over.call)
      end

      # The notes written so far: each a step wrote, and each under a note
      # a step deleted.
      private def count(run : Run, outcome : Outcome) : Nil
        run.records.flat_map(&.leaves).each do |leaf|
          next unless leaf.outcome.written?
          leaf.dones.each do |done|
            done.wrote.each_key { |id| outcome.written << id }
            outcome.written << done.note unless leaf.changes.empty?
            next unless leaf.step.signature.name == "delete.note"
            under = outcome.deleted[done.note] ||= [done.note] + @notes.subtree(done.note, Tools::UNBOUNDED_DEPTH).map(&.id)
            outcome.written.concat(under)
          end
        end
      end

      private def judge(run : Run, outcome : Outcome, over : Bool) : Nil
        if over
          outcome.limit = "hold"
          fewer = @across ? "; find fewer notes" : ""
          return fail(outcome, nil, "the run took longer than #{@limits.hold.total_seconds} s, so it wrote nothing#{fewer}")
        end
        if outcome.written.size > @limits.notes_written
          outcome.limit = "notes"
          return fail(outcome, nil, "the run would write #{outcome.written.size} notes, and the limit is " \
                                    "#{@limits.notes_written}; it wrote nothing")
        end
        # A recipe that finds across the notebook counts the notes under one
        # it moves or archives too (note 3044).
        if @across && !outcome.written.empty? && (found = found_changed(run, outcome)) > @limits.notes_written
          outcome.limit = "notes"
          return fail(outcome, nil, "the run would change #{found} notes, and the limit is " \
                                    "#{@limits.notes_written}; it wrote nothing")
        end
        if failed = run.records.find(&.outcome.failed?)
          return fail(outcome, failed.step.line, failed.reason || "refused")
        end
        return outcome.status = "skipped" if run.status.skipped?
        based(run, outcome)
      end

      private def found_changed(run : Run, outcome : Outcome) : Int32
        changed = Set(Int64).new
        @notes.atomically { |conn| Burl::Recipe::FoundLimit.changed(conn, run, changed) }
        changed.count { |id| outcome.stood.includes?(id) }
      end

      private def based(run : Run, outcome : Outcome) : Nil
        needed = Burl::Recipe::SentBase.needed(run.records).select { |id| outcome.stood.includes?(id) }.to_set
        if unhashed = needed.find { |id| !outcome.before.has_key?(id) }
          return fail(outcome, nil, "note #{unhashed} has no hash to check a base against, so nothing was written")
        end
        outcome.changed = @base.compact_map { |id, hash| id unless outcome.before[id]? == hash }
        outcome.missing = needed.reject { |id| @base.has_key?(id) }.to_a
        outcome.needed = needed
        if @preview
          outcome.status = "preview"
        elsif !outcome.missing.empty? || !outcome.changed.empty?
          outcome.status = "needs_base"
        end
      end

      private def fail(outcome : Outcome, line : Int32?, reason : String) : Nil
        outcome.status = "failed"
        outcome.line = line
        outcome.reason = reason
      end

      # Whether any step, or any step of a verb it calls, writes.
      def self.writes?(steps : Array(Run::Step)) : Bool
        waiting = steps.dup
        seen = 0
        while step = waiting.pop?
          # No plan is this long; past it, take the lock rather than go on.
          return true if (seen += 1) > BurlRecipe::Run::PLANNED_STEPS
          waiting.concat(step.inner)
          # A list clause is `inner`. Never `list.inner`: its call on the rest
          # carries the same list, so walking it would not end.
          step.list.try { |list| waiting.concat(list.empty) }
          next unless step.signature.origin.built_in?
          return true if Verbs.find(step.signature.name).try(&.verb_spec.writes)
        end
        false
      end

      # Never note text: the outcome, the limit met, the counts and how
      # long the lock was held.
      private def report(span : Burl::OTel::Span, run : Run, outcome : Outcome) : Nil
        span.attributes["burl.mcp.recipe.outcome"] = outcome.status
        outcome.limit.try { |limit| span.attributes["burl.mcp.recipe.limit"] = limit }
        span.attributes["burl.mcp.recipe.steps"] = run.records.size.to_i64
        span.attributes["burl.mcp.recipe.notes_written"] = outcome.written.size.to_i64
        span.attributes["burl.mcp.recipe.held_ms"] = outcome.held.total_milliseconds.to_i64
      end
    end
  end
end
