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
        description: "Change a note's title. Links elsewhere that name the old or the new title " \
                     "gain the note's hidden id, so they keep pointing at it; no character a reader sees changes.",
        params: [
          Param.new("id", Kind::Note, "Note id"),
          Param.new("title", Kind::Text, "The new title"),
        ],
        writes: true,
        sent: true,
        guards: "id",
        result: Kind::Note,
        doc: Doc.new(
          summary: "Changes a note's title. A title that folds to nothing is rejected.",
          writes: "The note's title. Notes that link the old or the new title by name " \
                  "gain the target's hidden id inside those links, so the links keep " \
                  "pointing where they pointed; no character a reader sees changes.",
          preview: "The title as it would be stored, and the body each linking note " \
                   "would end up with."),
      )

      def verb_spec : Spec
        SPEC
      end

      # The rename, with the links it bound in other notes recorded, as the
      # app's own rename gesture records them (`EditController`), so an
      # undo can take those back too.
      def run(notes : Notes, args : Args) : Done
        id = args.note(notes, "id")
        title = title_for(notes, id, args)
        before = notes.find(id).not_nil!.title
        done = nil.as(Done?)
        begin
          notes.atomically do
            _, bound = notes.recording_bindings { notes.rename(id, title) }
            done = Verbs.done(notes, id, [id] + bound.map(&.note_id),
              {"id" => id, "title" => before, "bindings" => Verbs.bindings_data(bound)})
          end
        rescue ex : NewerFileRefused | UnknownSchemaRefused
          raise ex if ex.is_a?(KeptInLog)
          # A newer burl owns the file (plan 2320 WLOG-6b): the one window
          # above is refused before the rename inside it runs, so the
          # rename is asked alone. `Notes#rename` keeps it in the write log
          # and raises `KeptInLog`, or raises this refusal again when the
          # log cannot take it. No undo record and no binding are written,
          # since nothing landed; replay's rename binds when it lands.
          notes.rename(id, title)
          raise ex
        end
        done.not_nil!
      end

      # The title back, then the links the rename bound unbound, in the
      # order the app's undo uses: renamed back first, so the rename back
      # does not bind the new title's links again while it still resolves.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        data = undo["data"]
        bound = Verbs.bindings_of(data["bindings"]?)
        # One window, so a refusal in either half leaves both undone
        # (burl-support's F3).
        notes.atomically do
          notes.rename(data["id"].as_i64, data["title"].as_s, refuse_empty: false)
          notes.unbind!(bound)
        end
      end

      def preview(notes : Notes, args : Args) : Preview
        id = args.note(notes, "id")
        before = notes.find(id).try(&.title)
        title, bodies = notes.rename_preview(id, title_for(notes, id, args))
        changes = [] of Change
        changes << Change.new(id, "title", before, title) unless before == title
        bodies.keys.sort!.each do |note_id|
          changes << Change.new(note_id, "body", notes.find(note_id).try(&.body), bodies[note_id])
        end
        Preview.new(changes, ["the links table and each changed note's hash, which follow " \
                              "the bodies", "rich-text span offsets, shifted to match"])
      end

      # The new title as it is read. An empty one stops here: `Notes#rename`
      # takes it, since a title already empty may be written back.
      private def title_for(notes : Notes, id : Int64, args : Args) : String
        title = WikiLinks.as_read(args.text("title"))
        return title unless title.empty?
        raise Refused.new("there is no title to give #{notes.find(id).try(&.title)}")
      end
    end
  end
end
