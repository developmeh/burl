require "../recipe/counts"

module Burl
  module MCP
    # `--count-recipes`: what one burl-mcp has still to add to the counts.
    #
    # A call only notes what happened. `#flush` works it out and writes it
    # after the answer has gone, outside the write and its limit, and drops
    # whatever fails: no answer, log or span says a word of it.
    class RecipeCounting
      alias Counts = Burl::Recipe::Counts

      @pending = [] of -> Nil
      # The keys this process has counted its one session for. In memory
      # only: nothing about who ran what is written.
      @counted = Set(String).new

      def initialize(@db : Database, @counts : Counts = Counts.new)
      end

      # A recipe that was run or previewed. `line` is the failed step's, or
      # nil when the whole run failed.
      def ran(run : Burl::Recipe::Run, status : String, line : Int32?, preview : Bool) : Nil
        @pending << -> do
          tokens = tokens_of(run)
          lines = run.records.map(&.step.line)
          previewed = preview || status == "needs_base"
          failed = !previewed && status == "failed"
          held = failed && line ? Set{line} : nil
          add(Counts.keys(tokens, lines, held)) do |holds|
            Counts::Delta.new(runs: previewed ? 0 : 1, previews: previewed ? 1 : 0,
              failed: failed && holds ? 1 : 0)
          end
        end
      end

      # A recipe the lint marked at `marked`, so that nothing ran.
      def marked(vocabulary : Burl::Recipe::Vocabulary, text : String, marked : Set(Int32)) : Nil
        @pending << -> do
          block = BurlRecipe::Parser.note(text).export
          steps = block ? block.lines.compact_map(&.as?(BurlRecipe::Step)) : [] of BurlRecipe::Step
          reads = Burl::Recipe.step_reads(text, Burl::Recipe::FORMAT, vocabulary, nil)
          names = reads.to_h { |read| {read.line, Counts.token(read.signature)} }
          keys = Counts.keys(steps.map { |step| names[step.line]? || Counts::UNREAD }, steps.map(&.line), marked)
          # A mark on no step, such as a `Schedule:` line, is the recipe's.
          hit = keys.select(&.[1])
          hit = keys.select(&.[0].starts_with?(Counts::WHOLE)) if hit.empty?
          add(hit) { Counts::Delta.new(marked: 1) }
        end
      end

      # The names of a run's steps, kept with it for `#undone`.
      def tokens_of(run : Burl::Recipe::Run) : Array(String)
        run.records.map { |record| Counts.token(record.step.signature) }
      end

      # A run of these steps that was taken back.
      def undone(tokens : Array(String)) : Nil
        @pending << -> do
          keys = Counts.keys(tokens, Array.new(tokens.size, 0), nil)
          add(keys) { Counts::Delta.new(undone: 1) }
        end
      end

      def flush : Nil
        while work = @pending.shift?
          begin
            work.call
          rescue
            # A count may be lost.
          end
        end
      end

      private def add(keys : Array({String, Bool}), & : Bool -> Counts::Delta) : Nil
        return if keys.empty?
        deltas = keys.to_h do |key, holds|
          delta = yield holds
          {key, @counted.includes?(key) ? delta : delta.copy_with(sessions: 1)}
        end
        day = Time.utc.to_s("%F")
        @counted.concat(deltas.keys) if @counts.add(@db.notebook_id, deltas, day)
      end
    end
  end
end
