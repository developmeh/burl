require "../verbs"
require "../recipe"

module Burl
  module Recipe
    # The host of a recipe an agent sends (`burl_recipe_run`, note 2955).
    # **A sent recipe can do no more than the same agent can by calling
    # tools.** It is `VerbsHost` for a run nobody pressed, so it keeps a
    # scheduled run's stops, and then:
    #
    # - a verb without `Spec#sent` is refused, written in the recipe or in
    #   a verb note it calls;
    # - a step that would change a note that is archived or in Deleted is
    #   refused in the tools' words (`put_away`), whatever the verb itself
    #   would have said;
    # - what it signs, it signs as the agent (`author`);
    # - a reason carries no question's text.
    class SentHost < Run::VerbsHost
      # When taking a run back must be done by, or nil.
      property until : Time::Instant? = nil

      # `put_away` gives the words a tool refuses a write to a note with,
      # or nil for a note it may write (`MCP::Tools#put_away_words`).
      def initialize(notes : Notes, vocabulary : Vocabulary, @author : String,
                     @put_away : Int64 -> String?)
        super(notes, vocabulary, pressed: false)
      end

      def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
        offered!(verb)
        preview = guarded(args) { super }
        # A step with nothing to do is refused as the tool would be, such
        # as a Delete of a note already in Deleted.
        preview.changes.empty? ? refuse_named(args) : refuse_put_away(preview)
        preview
      end

      def run(verb : String, args : JSON::Any) : BurlRecipe::Done
        offered!(verb)
        guarded(args) { super }
      end

      def undo(verb : String, undo : JSON::Any) : Nil
        if @until.try { |at| Time.instant > at }
          raise Verbs::Refused.new("taking the run back took too long")
        end
        super
      end

      private def offered!(verb : String) : Nil
        spec = Verbs.find(verb).try(&.verb_spec)
        return if spec && spec.sent
        step = spec ? "\"#{spec.pattern}\"" : "this"
        raise Verbs::Refused.new("#{step} is not a step a sent recipe has")
      end

      # A step's refusal, said in the tools' words when it names a note
      # that is put away, and never with a question's text.
      private def guarded(args : JSON::Any, &)
        yield
      rescue ex : Verbs::Refused | ReadOnly::Refused
        refuse_named(args)
        said = ex.message || "refused"
        # The storage layer's own refusal is a step's too.
        raise ex.is_a?(ReadOnly::Refused) ? Verbs::Refused.new(said) : ex unless said.includes?("the question \"")
        raise Verbs::Refused.new(said.gsub(/the question ".*"/m, "a question"))
      end

      private def refuse_named(args : JSON::Any) : Nil
        named(args).each { |id| @put_away.call(id).try { |words| raise Verbs::Refused.new(words) } }
      end

      # The notes a preview would change. A file leaving a note is let by,
      # since an archived note may give one up (`burl_attachment_move`).
      private def refuse_put_away(preview : BurlRecipe::Preview) : Nil
        preview.changes.each do |change|
          next if change.field == "attachment" && change.after.nil?
          @put_away.call(change.note_id).try { |words| raise Verbs::Refused.new(words) }
        end
      end

      # Each note a step's arguments name: a note slot's, and the note of a
      # place, task or row.
      private def named(args : JSON::Any) : Array(Int64)
        found = [] of Int64
        args.as_h.each do |_, value|
          value.as_i64?.try { |id| found << id }
          (value.as_a? || [value]).each do |each|
            note = each.as_h?.try(&.["note"]?) || next
            (note.as_i64? || note.as_s?.try(&.to_i64?)).try { |id| found << id }
          end
        end
        found
      end

      private def given(args : JSON::Any) : Verbs::Args
        hidden = super.raw.as_h.merge({"_run_author" => JSON::Any.new(@author)})
        Verbs::Args.new(JSON::Any.new(hidden))
      end
    end
  end
end
