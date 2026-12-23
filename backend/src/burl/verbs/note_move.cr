require "../archive"
require "../deleted"
require "../guidance"
require "./whole_note"

module Burl
  module Verbs
    # note.move: `Move {x: note} under {parent: note}` (SPEC 4; Paul, SPEC 7
    # question 5: "As proposed"). The note goes last among the parent's, with
    # every note under it. One that is there already is left where it stands.
    #
    # It takes what `burl_note_move` takes, and refuses what that refuses: a
    # note in the Archive or in Deleted, at either end. The way into those is
    # `Archive` and `Delete`.
    # It moves no guidance either (burl-coordinator, 2026-12-22).
    class NoteMove
      include VerbForward

      SPEC = Spec.new(
        name: "note.move",
        pattern: "Move {x: note} under {parent: note}",
        tool: "burl_move_note_under",
        title: "Move a note under another",
        description: "Move a note, with every note under it, to the end of another note's.",
        params: [
          Param.new("x", Kind::Note, "The note to move"),
          Param.new("parent", Kind::Note, "The note it goes under"),
        ],
        writes: true,
        sent: true,
        result: nil,
        guards: "x",
        mcp: false,
        doc: Doc.new(
          summary: "Moves a note, with every note under it, to the end of the notes under another.",
          writes: "The note's place in the outline.",
          preview: "The note's new parent, and whose guidance it leaves or comes under; nothing when it is there already."),
      )

      def verb_spec : Spec
        SPEC
      end

      def run(notes : Notes, args : Args) : Done
        done = nil.as(Done?)
        notes.atomically do
          note, parent = read(notes, args)
          if note.parent_id == parent.id
            done = Verbs.done(notes, note.id, [] of Int64, {"id" => note.id, "parent" => nil, "sort_key" => nil})
          else
            guidance(notes, note, parent, args)
            notes.move(note.id, parent.id, notes.next_sort_key(parent.id))
            # The note it was under is not above it now.
            done = Verbs.done(notes, note.id, [note.id], {"id" => note.id, "parent" => note.parent_id, "sort_key" => note.sort_key},
              touched: [note.parent_id].compact)
          end
        end
        done.not_nil!
      end

      # The note back where it was.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        data = undo["data"]
        sort_key = data["sort_key"].as_s? || return
        id = data["id"].as_i64
        parent = data["parent"].as_i64?
        if parent && (notes.find(parent).nil? || notes.find(parent).try(&.read_only?))
          title = notes.find(id).try(&.title)
          raise Refused.new("the note #{title} was under is gone, so #{title} stays where it is; nothing was undone")
        end
        notes.move(id, parent, sort_key)
      end

      def preview(notes : Notes, args : Args) : Preview
        note, parent = read(notes, args)
        if note.parent_id == parent.id
          return Preview.new([] of Change, [] of String, ["#{note.title}: already under #{parent.title}"])
        end
        moved = Change.new(note.id, "parent", note.parent_id.try(&.to_s), parent.id.to_s)
        Preview.new([moved] + guidance(notes, note, parent, args), [] of String)
      end

      # A change for each note whose guidance covers `note` today and would
      # not under `parent`, then for each whose would. On a schedule it
      # raises `Refused` for the first kind, since nobody reads the preview.
      # Whether this machine accepts the guidance is not asked, so a recipe
      # does the same on each machine.
      private def guidance(notes : Notes, note : Note, parent : Note, args : Args) : Array(Change)
        guidance = Guidance.new(notes.session)
        now = guidance.carriers_above(note.id)
        after = guidance.carriers_above(note.id, under: parent.id)
        left = now.reject { |carrier| after.any?(&.id.== carrier.id) }
        come = after.reject { |carrier| now.any?(&.id.== carrier.id) }
        if WholeNote.unwatched?(args) && !left.empty?
          raise Refused.new("#{note.title} is under the guidance of #{left.join(" and ", &.title)}, " \
                            "and a scheduled recipe does not take a note out of guidance")
        end
        left.map { |carrier| Change.new(note.id, "guidance", carrier.title, nil) } +
          come.map { |carrier| Change.new(note.id, "guidance", nil, carrier.title) }
      end

      # The note and its new parent, both checked.
      private def read(notes : Notes, args : Args) : {Note, Note}
        note = found(notes, args.note(notes, "x"))
        parent = found(notes, args.note(notes, "parent"))
        raise Refused.new("#{note.title} is burl's own, so it cannot be moved") if Archive.section?(note) || Deleted.section?(note)
        raise Refused.new("#{note.title} is #{note.read_only_word}, so it cannot be moved") if note.read_only?
        raise Refused.new("Write Archive to archive a note") if Archive.section?(parent)
        raise Refused.new("Write Delete to move a note to Deleted") if Deleted.section?(parent)
        raise Refused.new("#{parent.title} is #{parent.read_only_word}, so no note can go under it") if parent.read_only?
        raise Refused.new("#{note.title} cannot go under itself") if note.id == parent.id
        if notes.ancestors(parent.id).any?(&.id.== note.id)
          raise Refused.new("#{note.title} cannot go under #{parent.title}, which is under it")
        end
        WholeNote.check_guidance!(notes, note, args, "move")
        {note, parent}
      end

      private def found(notes : Notes, id : Int64) : Note
        notes.find(id) || raise Refused.new("No note with id #{id}")
      end
    end
  end
end
