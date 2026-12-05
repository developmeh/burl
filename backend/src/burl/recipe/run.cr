require "json"

module Burl
  module Recipe
    # Running a recipe (plan 430, slice 3). The interpreter is
    # burl-recipe's `BurlRecipe::Run` since RL3c2: it walks the steps the
    # linter chose and asks a `Host` for every verb call, note and undo.
    # This is the backend's side of it: planning a note's steps, and
    # `VerbsHost`, which answers the host's questions from this notebook's
    # verbs and notes. Its names (`Run::Step`, `Record`, `Foresight`, ...)
    # are the library's.
    class Run < BurlRecipe::Run
      alias Value = BurlRecipe::Run::Value
      alias Attached = BurlRecipe::Run::Attached
      alias Status = BurlRecipe::Run::Status
      alias Outcome = BurlRecipe::Run::Outcome
      alias Step = BurlRecipe::Run::Step
      alias Record = BurlRecipe::Run::Record
      alias Frame = BurlRecipe::Run::Frame
      alias Foresight = BurlRecipe::Run::Foresight
      alias PathMissing = BurlRecipe::Run::PathMissing

      # The steps of `body` (read as `format`), or a reason the recipe
      # cannot run at all. A recipe with any lint mark runs nothing:
      # preview, step-through and run are all off (item 8). A verb note on
      # its own does not run: it runs when a recipe calls it.
      #
      # The steps come from burl-recipe's linter, which chose each step's
      # verb or clause, so the runner runs exactly what the marks read
      # (plan 430, RL2).
      def self.plan(body : String, format : String, vocabulary : Vocabulary, note_id : Int64?) : Array(Step) | String
        issues = Recipe.lint(body, format, vocabulary, note_id)
        return problems(issues.size) unless issues.empty?
        reads = Recipe.step_reads(body, format, vocabulary, note_id)
        library = vocabulary.library
        return planned(reads, reads, library, note_id) unless format == FORMAT
        export = BurlRecipe::Parser.note(body).export
        return "A verb note runs when a recipe calls it." if export.try(&.kind.verb?)
        top = export.try(&.line) || 0
        planned(reads.select(&.block.== top), reads, library, note_id)
      end

      # Verb note `id`'s steps: those of the clause written at `block`, or
      # of its first block.
      def self.verb_steps(vocabulary : Vocabulary, id : Int64, block : Int32? = nil) : Array(Step)
        BurlRecipe::Run.verb_steps(vocabulary.library, id, block)
      end

      def self.problems(count : Int32) : String
        count == 1 ? "1 problem" : "#{count} problems"
      end

      def initialize(notes : Notes, steps : Array(Step), vocabulary : Vocabulary, today : Time)
        super(VerbsHost.new(notes, vocabulary), steps, today)
      end

      # A verb note previewed on its own, its slots given `values` (REVIEW
      # 1528 item 5, Paul: "(b) Preview it with values you give"). There is
      # no run: a verb note runs when a recipe calls it, under that
      # recipe's acceptance. A string, as `.plan`'s, when it cannot be
      # previewed at all.
      def self.preview_verb(notes : Notes, vocabulary : Vocabulary, verb_id : Int64,
                            values : Hash(String, Value), today : Time) : Array(Foresight) | String
        verb = vocabulary.verb_notes[verb_id]? || return "This note is not a verb note."
        count = vocabulary.verb_problems(verb_id)
        return problems(count) if count > 0
        slots = verb.clauses.first?.try(&.slots) || [] of Verbs::Slot
        new(notes, verb_steps(vocabulary, verb_id), vocabulary, today).preview_given(slots, values)
      end

      # The host a run asks: this notebook's built-in verbs, its notes and
      # its write window. A verb's own refusal (`Verbs::Refused`) is the
      # library's `Refused`, so the run catches it as it is raised.
      class VerbsHost < BurlRecipe::Run::Host
        def initialize(@notes : Notes, @vocabulary : Vocabulary)
        end

        def verb?(verb : String) : Bool
          !Verbs.find(verb).nil?
        end

        def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
          forward(verb).preview(@notes, Verbs::Args.new(args))
        end

        def run(verb : String, args : JSON::Any) : BurlRecipe::Done
          forward(verb).run(@notes, Verbs::Args.new(args))
        end

        def undo(verb : String, undo : JSON::Any) : Nil
          forward(verb).undo(@notes, undo)
        end

        def check!(wrote : JSON::Any) : Nil
          Verbs.check!(@notes, wrote)
        end

        def atomically(& : ->) : Nil
          @notes.atomically { yield }
        end

        def result_slot(verb : String) : String?
          Verbs.find(verb).try(&.verb_spec.result_slot)
        end

        def resolve(ref : BurlMd::WikiLinks::Ref) : Int64?
          @vocabulary.resolve.call(ref)
        end

        def title(note : Int64) : String?
          @notes.find(note).try(&.title)
        end

        def child(parent : Int64?, title : String) : Int64?
          @notes.children(parent).find { |n| n.title.compare(title, case_insensitive: true) == 0 }.try(&.id)
        end

        # The attachment verbs: the note the file is on before, and after.
        # Rename leaves it where it was; a move puts it on `to`.
        ATTACHMENT_SLOTS = {"attachment.rename" => {"note", "note"}, "attachment.move" => {"note", "to"}}

        def attachment_slots(verb : String) : {String, String}?
          ATTACHMENT_SLOTS[verb]?
        end

        private def forward(verb : String) : Verbs::VerbForward
          Verbs.find(verb) || raise Verbs::Refused.new("no verb runs this step")
        end
      end
    end
  end
end
