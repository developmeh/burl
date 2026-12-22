require "./body_write"
require "../deleted"
require "./whole_note"

module Burl
  module Verbs
    # delete.place and delete.text: `Delete {p: text}` and `Delete text of`
    # a place or a note (SPEC 4; note 2877). The first takes the thing away,
    # a heading with its section and a task with the lines indented under it,
    # as `Move` takes them. The second leaves the thing and empties it.
    #
    # They are no MCP tools: `burl_note_replace_lines` and
    # `burl_task_delete` take lines away for an agent.
    class DeleteText < BodyWrite
      enum What
        # The thing itself.
        Place
        # What is inside it.
        Inside
        # A whole note's text.
        Body
      end

      getter verb_spec : Spec

      def self.all : Array(VerbForward)
        What.values.map { |what| new(what).as(VerbForward) }
      end

      def initialize(@what : What)
        name, pattern, title, does, writes = case @what
                                             in What::Place
                                               {"delete.place", "Delete {p: text}", "Delete from a note",
                                                "Takes away a line, a heading with its section, a table, a code block or a task with its subtasks.",
                                                "The note's body, without those lines."}
                                             in What::Inside
                                               {"delete.text", "Delete text of {p: text}", "Delete the text of a place",
                                                "Takes away what is under a heading, in a code block or in a table, and leaves the heading, the fence or the columns.",
                                                "The note's body, without those lines."}
                                             in What::Body
                                               {"delete.text_note", "Delete text of {n: note}", "Delete the text of a note",
                                                "Takes away all of a note's text, and leaves the note and its title.",
                                                "The note's body, now empty."}
                                             end
        param = @what.body? ? Param.new("n", Kind::Note, "The note to empty") : Param.new("p", Kind::Text, "The place, as heading named \"Log\" in [[Plan]]")
        @verb_spec = Spec.new(
          name: name,
          pattern: pattern,
          tool: "burl_#{name.gsub('.', '_')}",
          title: title,
          description: does,
          params: [param],
          writes: true,
          result: nil,
          guards: @what.body? ? "n" : nil,
          guards_reason: @what.body? ? nil : "the place says which note, and the step checks that note itself",
          mcp: false,
          shapes: @what.body? ? {} of String => BurlRecipe::Shape : {"p" => BurlRecipe::Shape::Place},
          doc: Doc.new(summary: does, writes: writes, preview: "The body as the step would leave it."),
        )
      end

      def plan(notes : Notes, args : Args) : Plan
        spot = args.place("p") unless @what.body?
        note = writable(notes, spot ? spot.note : args.note(notes, "n"))
        unless TextAdd::FORMATS.includes?(note.format)
          raise Refused.new("#{note.title} is a #{Verbs.format_word(note.format)} note; " \
                            "text is deleted from a markdown, todo.txt, plain or code note")
        end
        lines = lines_of(notes, note.id)
        gone = spot ? taken(lines, spot, note) : (0...lines.size)
        return Plan.new(note.id, "there is no text to delete") if gone.all? { |i| lines[i][1].empty? } && !@what.place?
        kept = lines[0, gone.begin] + lines[gone.end..]
        kept = [{nil.as(String?), ""}] if kept.empty?
        Plan.new(note.id, kept)
      end

      # The lines that go, as the range of their places in `lines`.
      private def taken(lines : Array(Line), spot : BurlRecipe::Run::Spot, note : Note) : Range(Int32, Int32)
        own = index_of(lines, spot.line, note)
        if @what.inside?
          if spot.kind.line? || spot.kind.task?
            word = spot.kind.to_s.downcase
            raise Refused.new("A #{word} is its text; write Delete #{word}, without text of, to take it away")
          end
          return own...own if spot.inside.empty?
          return index_of(lines, spot.inside.first, note)...(index_of(lines, spot.inside.last, note) + 1)
        end
        stop = spot.kind.task? ? indented_end(lines, own) : index_of(lines, spot.lines.last? || spot.line, note) + 1
        # The blank line after it goes too when there is one before it, or
        # the two would stand together.
        apart = own == 0 || lines[own - 1][1].blank?
        stop += 1 if note.format == "markdown" && !spot.kind.task? && apart && lines[stop]?.try(&.[1].blank?)
        own...stop
      end
    end

    # delete.note: `Delete {n: note}` moves a note and every note under it to
    # Deleted, as the app's Delete does. A note already there is left where
    # it is, so a list with a note and one under it deletes each once.
    # `burl_note_delete` does the same for an agent.
    class NoteDelete
      include VerbForward

      SPEC = Spec.new(
        name: "delete.note",
        pattern: "Delete {n: note}",
        tool: "burl_delete_note",
        title: "Delete a note",
        description: "Move a note and every note under it to Deleted.",
        params: [Param.new("n", Kind::Note, "The note to delete")],
        writes: true,
        result: nil,
        guards: nil,
        guards_reason: "an archived note may be deleted, as in the app, and comes back archived",
        mcp: false,
        doc: Doc.new(
          summary: "Moves a note and all under it to Deleted.",
          writes: "The note's place in the outline.",
          preview: "The note's new place, or nothing when it is in Deleted."),
      )

      def verb_spec : Spec
        SPEC
      end

      def run(notes : Notes, args : Args) : Done
        id = checked(notes, args)
        return Verbs.done(notes, id, [] of Int64, {"id" => id, "parent" => nil, "sort_key" => nil, "flagged" => nil}) if Deleted.deleted?(notes, id)
        going(notes, id, args)
        done = nil.as(Done?)
        notes.atomically do
          trashed = begin
            Deleted.trash!(notes, id)
          rescue ex : Deleted::Error
            raise Refused.new(ex.message || "the note could not be deleted")
          end
          done = Verbs.done(notes, id, trashed.flagged, {"id" => id, "parent" => trashed.parent_id,
                                                         "sort_key" => trashed.sort_key, "flagged" => trashed.flagged})
        end
        done.not_nil!
      end

      # The note back where it was, with what is under it.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        data = undo["data"]
        flagged = data["flagged"].as_a? || return
        parent = data["parent"].as_i64?
        if parent && (notes.find(parent).nil? || Deleted.deleted?(notes, parent))
          raise Refused.new("the note this one was under is gone, so it stays in Deleted; nothing was undone")
        end
        Deleted.untrash!(notes, Deleted::Trashed.new(data["id"].as_i64, parent, data["sort_key"].as_s, flagged.map(&.as_i64)))
      end

      def preview(notes : Notes, args : Args) : Preview
        id = checked(notes, args)
        note = notes.find(id).not_nil!
        return Preview.new([] of Change, [] of String, ["#{note.title}: already in Deleted"]) if Deleted.deleted?(notes, id)
        moved = Change.new(id, "parent", note.parent_id.try(&.to_s), Deleted::SECTION_TITLE)
        Preview.new([moved] + going(notes, id, args), [] of String)
      end

      # What goes with the note that the preview names. Raises for a note a
      # recipe leaves (`WholeNote`).
      private def going(notes : Notes, id : Int64, args : Args) : Array(Change)
        note = notes.find(id).not_nil!
        WholeNote.check_guidance!(notes, note, args, "delete")
        WholeNote.open_questions(notes, note, args, "delete")
      end

      private def checked(notes : Notes, args : Args) : Int64
        id = args.note(notes, "n")
        note = notes.find(id) || raise Refused.new("No note with id #{id}")
        raise Refused.new("Deleted is where deleted notes go, so it cannot be deleted") if Deleted.section?(note)
        id
      end
    end
  end
end
