require "../annotations"
require "../attribution"
require "../guidance"
require "./whole_note"

module Burl
  module Verbs
    # remark.add: `Add remark {t: text} to {p: text}` puts a remark on the
    # line a place names, a heading's own line for a section (SPEC 4). As
    # `Add text`, it adds one every time it runs. The note's body does not
    # change.
    #
    # An assistant reads the remarks on a note, so a note that has guidance
    # takes none from a recipe (burl-coordinator, 2026-12-22).
    # `burl_annotation_add` does the same for an agent.
    class RemarkAdd
      include VerbForward

      SPEC = Spec.new(
        name: "remark.add",
        pattern: "Add remark {t: text} to {p: text}",
        tool: "burl_add_remark",
        title: "Add a remark",
        description: "Add a remark to a line of a note.",
        params: [
          Param.new("t", Kind::Text, "What the remark says, in quotes"),
          Param.new("p", Kind::Text, "The place, as heading named \"Log\" in [[Plan]]"),
        ],
        writes: true,
        sent: true,
        result: nil,
        guards: nil,
        guards_reason: "the place says which note, and the step checks that note itself",
        mcp: false,
        shapes: {"p" => BurlRecipe::Shape::Place},
        doc: Doc.new(
          summary: "Adds a remark to the line a place names, every time it runs.",
          writes: "A remark on the line. The note's text stays as it is.",
          preview: "The line, and what the remark would say."),
      )

      def verb_spec : Spec
        SPEC
      end

      def run(notes : Notes, args : Args) : Done
        done = nil.as(Done?)
        notes.atomically do
          note, spot, text = read(notes, args)
          begin
            remark = notes.annotate(note.id, spot.line, text, author(args))
          rescue ex : Annotations::Error
            raise Refused.new(ex.message || "the remark could not be added")
          end
          done = Verbs.done(notes, note.id, [note.id], {"remark" => remark.stable_id})
        end
        done.not_nil!
      end

      # Removes the remark, as the app's own Remove does.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        notes.remove_annotation(undo["data"]["remark"].as_s)
      end

      def preview(notes : Notes, args : Args) : Preview
        note, spot, text = read(notes, args)
        line = notes.blocks.of(note.id).index { |block| block.stable_id == spot.line }
        Preview.new([Change.new(note.id, "remark", nil, text, line: line)], [] of String)
      end

      private def read(notes : Notes, args : Args) : {Note, BurlRecipe::Run::Spot, String}
        spot = args.place("p")
        note = notes.find(spot.note) || raise Refused.new("No note with id #{spot.note}")
        raise Refused.new("#{note.title} is #{note.read_only_word}, so it is read-only") if note.read_only?
        if WholeNote.recipe?(args) && Guidance.new(notes.session).carries?(note)
          raise Refused.new("#{note.title} has guidance, so a recipe cannot add a remark to it")
        end
        # A value may hold a link with its note's id, which a remark would show.
        text = WikiLinks.as_read(args.text("t"))
        raise Refused.new("there is no text to add") if text.blank?
        {note, spot, text}
      end

      # Who the remark is by: the recipe, as `recipe Weekly`, the name its
      # scheduled runs write under. It is never the person who pressed Run,
      # since a remark under a person's name is how that person rules
      # (burl-coordinator, 2026-12-22). A person's remark has their device's
      # id, which has no space in it.
      # A sent recipe's remark is the agent's, as `burl_annotation_add`'s is
      # (note 2955); the MCP gives the name.
      private def author(args : Args) : String
        args.raw["_run_author"]?.try(&.as_s?).try { |name| return name }
        Attribution.recipe(args.raw["_run_recipe"]?.try(&.as_s?) || "").author.rstrip
      end
    end
  end
end
