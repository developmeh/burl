module Burl
  module MCP
    # `burl_recipe_undo`: one kept run taken back, all of it or nothing.
    class Tools
      RECIPE_UNDO_TOOL = "burl_recipe_undo"

      RECIPE_UNDO_DEFINITION = Definition.new(
        name: RECIPE_UNDO_TOOL,
        title: "Take back a recipe's run",
        description: "Take back one `burl_recipe_run` of this session, by the id it answered: all of it, " \
                     "or nothing when a note it wrote has changed since. The last 20 runs are kept.",
        input_schema: <<-JSON)
          {"type":"object","properties":{"run":{"type":"string","description":"The run's id"}},"required":["run"]}
          JSON

      getter recipe_runs : RecipeRuns { RecipeRuns.new(@recipe_limits.runs_kept, @recipe_limits.kept_bytes) }

      # Keeps what taking `run` back needs, and returns its id.
      def recipe_keep(run : Burl::Recipe::Run, written : Set(Int64)) : String?
        steps = run.taken.map do |taken|
          dones = taken.dones.map { |done| RecipeRuns::Done.new(done.note, done.undo) }
          RecipeRuns::Step.new(taken.line, taken.verb, dones)
        end
        left = written.select { |id| put_away_words(id) }.map { |id| RecipeRuns::Left.new(id, note_stamp(id)) }
        recipe_runs.keep(steps, left, @counting.try(&.tokens_of(run)) || [] of String)
      end

      private def note_stamp(id : Int64) : String
        @db.db.scalar("SELECT updated_at FROM notes WHERE id = ?", id).as(String)
      end

      private def recipe_undo(arguments : JSON::Any) : String
        id = arguments["run"]?.try(&.as_s?) || raise ToolFailure.new("Missing required argument: run")
        raise ToolFailure.new("run is the id a run answered with") if id.bytesize > 32
        kept = recipe_runs.find(id) || raise ToolFailure.new("there is no run #{id} in this session")
        written = take_back(kept)
        recipe_runs.forget(id)
        recipe_committed
        @counting.try(&.undone(kept.kinds))
        undone(id, written)
      rescue ex : Verbs::Refused | ReadOnly::Refused
        raise ToolFailure.new("#{ex.message}; nothing was written")
      rescue ex : NewerFileRefused | UnknownSchemaRefused
        recipe_met_newer
        raise ToolFailure.new(ex.message || "a newer burl has written this notebook; nothing was written")
      end

      # The answer of an undo that committed, which stays one if it cannot
      # be made in full.
      private def undone(id : String, written : Array(Int64)) : String
        @recipe_limits.answering.call
        JSON.build do |json|
          json.object do
            json.field "status", "undone"
            json.field "run", id
            json.field "notes" do
              json.array do
                written.each do |note|
                  hash = @notes.merkle.hash_of(note) || next
                  json.object do
                    json.field "id", note
                    json.field "hash", hash
                  end
                end
              end
            end
          end
        end
      rescue ex
        TerminalText::ERROR.puts "burl-mcp: a run was taken back and its answer failed: #{ex.class}"
        JSON.build do |json|
          json.object do
            json.field "status", "undone"
            json.field "run", id
            json.field "answer_failed", "the run was taken back, but its answer could not be made " \
                                        "(#{ex.class}); read the notes to see them."
          end
        end
      end

      # The notes taking `kept` back wrote.
      private def take_back(kept : RecipeRuns::Kept) : Array(Int64)
        host = Burl::Recipe::SentHost.new(@notes, Burl::Recipe::Vocabulary.of(@notes), agent_author,
          ->(note : Int64) { put_away_words(note).as(String?) })
        host.until = Time.instant + @recipe_limits.hold
        written = kept.steps.flat_map(&.dones).flat_map { |done| done.undo["wrote"].as_h.keys.map(&.to_i64) }.uniq!
        taken = kept.steps.map do |step|
          dones = step.dones.map { |done| BurlRecipe::Done.new(done.note, done.undo) }
          BurlRecipe::Run::Taken.new(step.line, step.verb, dones)
        end
        @notes.atomically do
          # A note a person has put away since the run is theirs.
          # The stamp rests on the schema's trigger, which moves `updated_at` on
          # every archive and move to Deleted. burl's own rewrites of a body
          # (link binding, a recipe's step) put back the stamp read just before.
          written.each do |note|
            words = put_away_words(note) || next
            mine = kept.put_away.find(&.id.== note)
            raise Verbs::Refused.new(words) unless mine && mine.stamp == note_stamp(note)
          end
          BurlRecipe::Run.take_back(host, taken)
        end
        written
      end
    end
  end
end
