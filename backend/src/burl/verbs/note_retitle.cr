module Burl
  module Verbs
    # note.retitle: change a note's title (`Notes#rename`).
    class NoteRetitle
      include VerbForward

      SPEC = Spec.new(
        name: "note.retitle",
        pattern: "Rename {id: note} to {title: text}",
        tool: "burl_note_rename",
        title: "Rename a note",
        description: "Change a note's title. [[Wiki links]] elsewhere are re-resolved " \
                     "in both directions, but no other note's text is rewritten.",
        params: [
          Param.new("id", Kind::Note, "Note id"),
          Param.new("title", Kind::Text, "The new title"),
        ],
        writes: true,
        guards: "id",
        result: Kind::Note,
        doc: Doc.new(
          summary: "Changes a note's title. A title that folds to nothing is refused.",
          writes: "The note's title. Notes that link the old or the new title by name " \
                  "gain the target's hidden id inside those links, so the links keep " \
                  "pointing where they pointed; no character a reader sees changes.",
          preview: "The title as it would be stored, and the body each linking note " \
                   "would end up with."),
      )

      def verb_spec : Spec
        SPEC
      end

      def call(notes : Notes, args : Args) : Int64
        id = args.note(notes, "id")
        notes.rename(id, args.text("title"))
        id
      end

      def preview(notes : Notes, args : Args) : Preview
        id = args.note(notes, "id")
        before = notes.find(id).try(&.title)
        title, bodies = notes.rename_preview(id, args.text("title"))
        changes = [] of Change
        changes << Change.new(id, "title", before, title) unless before == title
        bodies.keys.sort!.each do |note_id|
          changes << Change.new(note_id, "body", notes.find(note_id).try(&.body), bodies[note_id])
        end
        Preview.new(changes, ["the links table and each changed note's hash, which follow " \
                              "the bodies", "rich-text span offsets, shifted to match"])
      end
    end
  end
end
