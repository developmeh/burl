module Burl
  module Verbs
    # note.archive: move a note and everything under it into the Archive
    # section, read-only (`Archive.archive!`).
    class NoteArchive
      include VerbForward

      SPEC = Spec.new(
        name: "note.archive",
        pattern: "Archive {id: note}",
        tool: "burl_note_archive",
        title: "Archive a note",
        description: "Archive a note AND EVERY NOTE UNDER IT: the note moves into the root " \
                     "Archive section with its descendants still under it, all of them " \
                     "become READ-ONLY to every other tool here, and each one's collapsed " \
                     "version history is dropped except for versions another file still " \
                     "needs. IT IS ONE-WAY FROM HERE. There is no tool that un-archives -- a " \
                     "person moves the note back out of the Archive section in burl " \
                     "itself, and what they get back is the note and everything under it, " \
                     "editable, with the collapsed history GONE and not restored. Archiving is for a note " \
                     "somebody has finished with; ask before archiving anything you " \
                     "were not asked to archive. The note stays searchable, and " \
                     "burl_note_read still reads it.",
        params: [Param.new("id", Kind::Note, "The note to archive")],
        writes: true,
        guards: nil,
        guards_reason: "archiving is the transition into the archived state, so it " \
                       "answers an already-archived note itself",
        result: Kind::Note,
        doc: Doc.new(
          summary: "Archives a note and every note under it. It is one-way: only a " \
                   "person moves a note back out of the Archive section.",
          writes: "The note's parent (the Archive section, made if there is none), the " \
                  "archived flag on it and on every note under it that is not archived " \
                  "yet, each unanswered question in them closed as stale, and their " \
                  "collapsed version history, which is dropped.",
          preview: "The note's new parent, each note that would be flagged, and the body " \
                   "of each note whose questions would be closed as stale."),
      )

      def verb_spec : Spec
        SPEC
      end

      def call(notes : Notes, args : Args) : Int64
        id = args.note(notes, "id")
        refuse_archived!(notes, id)
        begin
          Archive.archive!(notes, id)
        rescue ex : Archive::Error
          raise Refused.new(ex.message || "cannot archive note #{id}")
        end
        id
      end

      def preview(notes : Notes, args : Args) : Preview
        id = args.note(notes, "id")
        refuse_archived!(notes, id)
        plan = begin
          Archive.plan(notes, id)
        rescue ex : Archive::Error
          raise Refused.new(ex.message || "cannot archive note #{id}")
        end
        note = notes.find(id).not_nil!
        changes = [Change.new(id, "parent", note.parent_id.try(&.to_s),
          plan.section.try(&.to_s) || "a new #{Archive::SECTION_TITLE} section")]
        plan.flagged.each { |f| changes << Change.new(f, "archived", "false", "true") }
        plan.bodies.keys.sort!.each do |note_id|
          changes << Change.new(note_id, "body", notes.find(note_id).try(&.body), plan.bodies[note_id])
        end
        unpredicted = ["how many collapsed versions the history squash drops; " \
                       "it is counted only as it runs"]
        unpredicted << "the new #{Archive::SECTION_TITLE} section note itself" if plan.section.nil?
        unpredicted.concat(plan.unpredicted)
        Preview.new(changes, unpredicted)
      end

      # The MCP's answer for an already-archived note, kept as it was: a
      # message about that, rather than the read-only refusal, which would
      # be true and would read as a bug.
      private def refuse_archived!(notes : Notes, id : Int64) : Nil
        note = notes.find(id).not_nil!
        return unless note.archived?
        raise Refused.new("note #{id} (#{note.title.inspect}) is already archived")
      end
    end
  end
end
