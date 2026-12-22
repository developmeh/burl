require "./whole_note"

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

      # The archive, with what its undo needs: where the note was, every
      # note it flagged and every question it closed as stale.
      def run(notes : Notes, args : Args) : Done
        id = args.note(notes, "id")
        refuse_archived!(notes, id)
        note = notes.find(id).not_nil!
        going(notes, note, args)
        done = nil.as(Done?)
        notes.atomically do
          archived = begin
            Archive.archive!(notes, id)
          rescue ex : Archive::Error
            raise Refused.new(ex.message || "cannot archive note #{id}")
          end
          marks = archived.marked.map { |m| {"note_id" => m.note_id, "line" => m.line, "before" => m.before, "after" => m.after} }
          data = {"id" => id, "parent" => note.parent_id, "sort_key" => note.sort_key,
                  "flagged" => archived.flagged, "marked" => marks}
          # The note it was in no longer has it, and is not above it now.
          done = Verbs.done(notes, id, archived.flagged + archived.marked.map(&.note_id), data, touched: [note.parent_id].compact)
        end
        done.not_nil!
      end

      # The app's own archive undo (`EditController#archive_selected`), as
      # one window: the note moved back where it was, the flag cleared on
      # exactly the notes this archive flagged, and the questions it closed
      # reopened. **What it cannot give back is the collapsed history the
      # archive dropped** (`Merkle#squash_note!`): the notes read as they
      # did, but their older versions are gone, so a checkout to a moment
      # before the archive no longer has them. A section the archive made
      # stays, empty.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        data = undo["data"]
        id = data["id"].as_i64
        # The old parent is not a note the archive wrote, so `check!` cannot
        # see it go (burl-support's F2): refused by name rather than by a
        # foreign key or the archive's read-only wording.
        if parent = data["parent"].as_i64?
          gone = notes.find(parent)
          raise Refused.new("#{Verbs.title_for_undo(notes, id)} cannot go back under the note it was in, which is gone") unless gone
          if gone.archived?
            raise Refused.new("#{Verbs.title_for_undo(notes, id)} cannot go back under #{gone.title.inspect}, which is archived now")
          end
        end
        marks = data["marked"].as_a.map do |m|
          Archive::Marked.new(m["note_id"].as_i64, m["line"].as_s, m["before"].as_s, m["after"].as_s)
        end
        notes.atomically do
          notes.move(id, data["parent"].as_i64?, data["sort_key"].as_s)
          data["flagged"].as_a.each { |f| notes.set_archived(f.as_i64, false) }
          Archive.reopen_marked!(notes, marks)
        end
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
        changes.concat(going(notes, note, args))
        unpredicted = ["how many collapsed versions the history squash drops; " \
                       "it is counted only as it runs"]
        unpredicted << "the new #{Archive::SECTION_TITLE} section note itself" if plan.section.nil?
        unpredicted.concat(plan.unpredicted)
        Preview.new(changes, unpredicted)
      end

      # The open questions that go with the note, for the preview. Raises for
      # a note a recipe leaves (`WholeNote`); outside a recipe it is empty.
      private def going(notes : Notes, note : Note, args : Args) : Array(Change)
        WholeNote.check_guidance!(notes, note, args, "archive")
        WholeNote.open_questions(notes, note, args, "archive")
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
