# `burl_recipe_run` (note 2955, slice 1): a recipe an agent sends, linted
# and run once, in one write. Offered only with `--recipes`.
module Burl
  module MCP
    # What one sent run may do before it writes nothing (note 2955, *The
    # limits*; to be measured before they are final).
    record RecipeLimits,
      notes_written : Int32 = 100,
      hold : Time::Span = 2.seconds,
      text_bytes : Int32 = 65_536,
      lines : Int32 = 50,
      # What bounds the work done before a step runs: the lint, the plan
      # and the marks, each at most this many lines.
      text_lines : Int32 = 500,
      marks : Int32 = 20,
      names : Int32 = 30,
      # Reading a line for its links takes time that grows with the square
      # of the `[[` in it that nothing closes.
      links : Int32 = 100,
      # What the hold is measured by; a spec gives its own.
      clock : Proc(Time::Instant) = -> { Time.instant },
      # The runs that can still be taken back, and their records.
      runs_kept : Int32 = 20,
      kept_bytes : Int32 = 8_388_608,
      # Called as an answer is made: where a spec plants a failure.
      answering : Proc(Nil) = -> { }

    class Tools
      RECIPE_TOOL = "burl_recipe_run"

      RECIPE_RUN_DEFINITION = Definition.new(
        name: RECIPE_TOOL,
        title: "Run a recipe",
        description: "Run a recipe you send, once, as one write: a `Recipe: <name>` line, then one " \
                     "indented step a line. It is linted first and runs nothing with a problem. A " \
                     "failed step writes nothing. `preview` only shows the changes. A run that " \
                     "changes or removes text (archive and renames aside) needs `base`, each " \
                     "note's hash by id: without it you get the preview and the base to send. A " \
                     "run matching its preview answers counts and links.",
        input_schema: <<-JSON)
          {"type":"object","properties":{
            "recipe":{"type":"string","description":"The recipe's text, at most 64 KiB and 500 lines"},
            "preview":{"type":"boolean","description":"Show the changes and write nothing"},
            "base":{"type":"object","additionalProperties":{"type":"string"},
              "description":"Note id to the hash burl_note_read or a preview gave"}},
           "required":["recipe"]}
          JSON

      # Whether the call now being answered committed a sent run.
      @recipe_committed = false

      private def dispatch_recipe(name : String, arguments : JSON::Any) : String?
        case name
        when RECIPE_UNDO_TOOL  then return recipe_undo(arguments)
        when RECIPE_STEPS_TOOL then return recipe_steps(arguments)
        when RECIPE_TOOL
        else
          return
        end
        text = arguments["recipe"]?.try(&.as_s?) || raise ToolFailure.new("Missing required argument: recipe")
        if text.bytesize > @recipe_limits.text_bytes
          raise ToolFailure.new("a recipe is at most #{@recipe_limits.text_bytes // 1024} KiB")
        end
        if text.count('\n') >= @recipe_limits.text_lines
          raise ToolFailure.new("a recipe is at most #{@recipe_limits.text_lines} lines")
        end
        if text.each_line.any? { |line| line.scan("[[").size > @recipe_limits.links }
          raise ToolFailure.new("a line of a recipe holds at most #{@recipe_limits.links} [[")
        end
        SentRecipe.new(self, @notes, @db, @recipe_limits, text,
          preview: arguments["preview"]?.try(&.as_bool?) || false,
          base: recipe_base(arguments), author: agent_author).answer
      end

      private def recipe_base(arguments : JSON::Any) : Hash(Int64, String)
        given = arguments["base"]?
        return {} of Int64 => String if given.nil? || given.raw.nil?
        wrong = "base is an object of note id to that note's hash"
        object = given.as_h? || raise ToolFailure.new(wrong)
        object.to_h do |id, hash|
          {id.to_i64? || raise(ToolFailure.new(wrong)), hash.as_s? || raise(ToolFailure.new(wrong))}
        end
      end

      # The previews kept to answer their runs briefly, the oldest out first.
      PREVIEWS_KEPT = 8

      @previews = {} of String => String

      def recipe_shown(recipe : String, shown : String?) : Nil
        @previews.delete(recipe)
        return unless shown
        @previews[recipe] = shown
        @previews.shift if @previews.size > PREVIEWS_KEPT
      end

      # What the preview of this recipe showed, once.
      def recipe_seen(recipe : String) : String?
        @previews.delete(recipe)
      end

      # Called once a sent run has committed: the save and the announcement
      # any write owes.
      def recipe_committed : Nil
        @recipe_committed = true
      end

      # A sent run met a notebook moved past this build, having written
      # nothing: a newer build may run it.
      def recipe_met_newer : Nil
        @newer_outcome = NewerOutcome::Clean
      end
    end
  end
end

require "../recipe_runs"
require "../recipe_counting"
require "../../recipe/complete"
require "./recipe_run/sent_recipe"
require "./recipe_run/steps"
require "./recipe_run/undo"
require "./recipe_run/answer"
require "./recipe_run/marks"
