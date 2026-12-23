require "../attachment_destinations"

module Burl
  module Verbs
    # attachment.rename: give one attachment of a note a new filename
    # (`Attachments#rename`; plan 430, slice 1a), and point every body
    # destination naming it at the new name (S1-1; Paul, 2026-11-18:
    # *"Rewrite the references"*).
    #
    # A body resolves a destination against its own note's attachments,
    # and only a markdown body draws one, so the bodies rewritten are
    # those of the notes holding the file. That is the note itself, and
    # for a large file every other note attaching the same bytes, which
    # share its one stored name and are renamed with it (S1-2; Paul,
    # 2026-11-18: *"Rename it everywhere"*). The rewrite is
    # `AttachmentDestinations.rewrite`.
    class AttachmentRename
      include VerbForward

      SPEC = Spec.new(
        name: "attachment.rename",
        pattern: "Rename attachment {file: attachment} of {note: note} to {name: text}",
        tool: "burl_attachment_rename",
        title: "Rename an attachment",
        description: "Give one attachment of a note a new filename, keeping its bytes. file is " \
                     "the filename exactly as burl_attachment_list reports it. A name the note " \
                     "already uses for another attachment is rejected. A large file other notes " \
                     "attach too shares one stored name with them, so it is renamed for every " \
                     "one of them, and rejected if any of them is archived or already uses the " \
                     "name. Every link or picture in those notes' markdown bodies that names " \
                     "the file is pointed at the new name, so it keeps drawing; only those " \
                     "destinations change. If any link cannot be rewritten safely, or would " \
                     "come to name the renamed file when it named nothing before, the rename " \
                     "is rejected, naming the links, and nothing is written: change them by " \
                     "hand first.",
        params: [
          Param.new("file", Kind::Attachment, "Filename exactly as burl_attachment_list reports it"),
          Param.new("note", Kind::Note, "Note the attachment belongs to"),
          Param.new("name", Kind::Text, "The new filename"),
        ],
        writes: true,
        sent: true,
        result: Kind::Attachment,
        result_slot: "name",
        guards: "note",
        doc: Doc.new(
          summary: "Renames one attachment of a note, keeping its bytes, and the body's " \
                   "references to it; a large file other notes share is renamed for each.",
          writes: "The attachment's stored filename, and in each markdown note holding it " \
                  "every link or picture destination that names it: `![](shot.png)` becomes " \
                  "`![](beach.png)`, and `img/shot.png` keeps its folder as `img/beach.png`. " \
                  "It rejects, writing nothing, rather than guess: a link the reparse finds " \
                  "unrewritten, or newly naming the renamed file. Three shapes are known to " \
                  "reject: a link whose label spans two lines (the parser places it on its " \
                  "second), a definition whose destination is entity-escaped " \
                  "(`[r]: shot&#46;png`), and a link right after a bracketed word on an " \
                  "indented continuation line (`para\\n   [q][a](shot.png)`).",
          preview: "The old and new filename on each note holding it, each body before and " \
                   "after, and each line the rewrite changes, before and after."),
      )

      def verb_spec : Spec
        SPEC
      end

      def run(notes : Notes, args : Args) : Done
        note, attachment, name = read(notes, args)
        done = nil.as(Done?)
        notes.atomically do
          # Read inside the window, so the rows the undo restores are the
          # ones this rewrite replaced.
          plans = holders(notes, note, attachment).map do |(id, held)|
            {id, rows_of(notes, id), rewrite(notes, id, held, name)}
          end
          plans.each { |(id, _, rewrite)| refuse_missed!(id, attachment, rewrite) }
          notes.attachments.rename(attachment, name)
          bodies = {} of String => Array(Array(String?))
          plans.each do |(id, rows, rewrite)|
            next if rewrite.nil? || rewrite.edits.empty?
            changed = rewrite.edits.to_h { |l| {l.number, l.after} }
            notes.set_body_lines(id, rows.each_with_index.map { |(sid, text), i| {sid, changed[i]? || text} }.to_a)
            bodies[id.to_s] = rows.map { |(sid, text)| [sid, text] of String? }
          end
          done = Verbs.done(notes, note, plans.map(&.[0]), {"note" => note, "old" => attachment.filename,
                                                            "new" => name, "bodies" => bodies,
                                                            "sharers" => plans.map(&.[0]).reject(note).sort!})
        end
        done.not_nil!
      rescue ex : Attachments::Refused
        raise Refused.new(ex.message || "cannot rename")
      end

      # The new name back to the old one, through the same rename, and
      # each rewritten body's lines back as they were, under their own
      # ids, in one window.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        data = undo["data"]
        note = data["note"].as_i64
        renamed = notes.attachments.list(note).find { |a| a.filename == data["new"].as_s } ||
                  raise Refused.new("#{Verbs.title_for_undo(notes, note)} has no attachment named #{data["new"].as_s.inspect} to rename back")
        refuse_sharers_changed!(notes, renamed, data)
        notes.atomically do
          notes.attachments.rename(renamed, data["old"].as_s, restoring: true)
          data["bodies"].as_h.each do |id, rows|
            notes.set_body_lines(id.to_i64, rows.as_a.map { |r| row = r.as_a; {row[0].as_s?, row[1].as_s} })
          end
        end
      rescue ex : Attachments::Refused
        raise Refused.new(ex.message || "cannot rename back")
      end

      def preview(notes : Notes, args : Args) : Preview
        note, attachment, name = read(notes, args)
        begin
          notes.attachments.check_rename!(attachment, name)
        rescue ex : Attachments::Refused
          raise Refused.new(ex.message || "cannot rename")
        end
        changes = [] of Change
        hidden = [] of String
        holders(notes, note, attachment).each do |(id, held)|
          changes << Change.new(id, "attachment", held.filename, name)
          rewrite = rewrite(notes, id, held, name)
          refuse_missed!(id, held, rewrite)
          hidden.concat(unseen(notes, id, held))
          next if rewrite.nil? || rewrite.edits.empty?
          changes << Change.new(id, "body", notes.find(id).try(&.body), rewrite.body)
          rewrite.edits.each { |l| changes << Change.new(id, "line", l.before, l.after, l.number) }
        end
        Preview.new(changes, hidden)
      end

      private def read(notes : Notes, args : Args) : {Int64, Attachment, String}
        note = args.note(notes, "note")
        archived = notes.find(note).not_nil!
        if archived.read_only?
          raise Refused.new("note #{note} (#{archived.title.inspect}) is #{archived.read_only_word}, so it is read-only; nothing was renamed")
        end
        {note, args.attachment(notes, note, "file"), WikiLinks.as_read(args.text("name"))}
      end

      # Each note holding the file, with the file as that note lists it:
      # the note itself first, then any note sharing a large file's bytes.
      private def holders(notes : Notes, note : Int64, attachment : Attachment) : Array({Int64, Attachment})
        found = [{note, attachment}]
        notes.attachments.sharers(attachment).each do |id|
          held = notes.attachments.list(id).find { |a| a.kind.chunked? && a.file_id == attachment.file_id }
          found << {id, held} if held
        end
        found
      end

      # Refuses an undo when the notes sharing a large file are not the
      # ones the run renamed it for (burl-support's P1): a rename back
      # renames it for every note sharing it now, so a note that began
      # sharing it since would be renamed too, with its links left alone,
      # and one that stopped would keep the new name. One that stopped has
      # changed itself, so `Verbs.check!` names it before this is asked.
      private def refuse_sharers_changed!(notes : Notes, renamed : Attachment, data : JSON::Any) : Nil
        was = data["sharers"].as_a.map(&.as_i64)
        now = notes.attachments.sharers(renamed).sort
        return if now == was
        file = renamed.filename.inspect
        added = (now - was).map { |id| Verbs.title_for_undo(notes, id) }
        raise Refused.new("#{file} is shared by other notes now than when it was renamed") if added.empty?
        raise Refused.new("#{file} is now shared with #{added.join(", ")} too, so renaming it back would rename it there")
      end

      # Refuses the rename when the rewrite found a link it cannot rewrite
      # safely: the rename would leave it broken, or change what another
      # link shows (burl-support's F1 to F4). Nothing is guessed at, and
      # the refusal says which links, so they can be fixed by hand first.
      private def refuse_missed!(note : Int64, attachment : Attachment, rewrite : AttachmentDestinations::Rewrite?) : Nil
        return if rewrite.nil?
        return if rewrite.missed.empty?
        raise Refused.new("renaming #{attachment.filename.inspect} would leave links in note #{note} that its " \
                          "rewrite cannot rewrite safely, so nothing was renamed: #{rewrite.missed.join("; ")}. " \
                          "Change those links by hand, then rename again")
      end

      # What the rename changes that the preview cannot show: an SVG
      # attachment of the note naming the file by `href` draws it, and is
      # not rewritten (burl-support, plan 418's `svg_picture_data`).
      private def unseen(notes : Notes, note : Int64, attachment : Attachment) : Array(String)
        svgs = notes.attachments.list(note).select do |a|
          a != attachment && a.filename.downcase.ends_with?(".svg")
        end
        svgs.map do |a|
          "#{a.filename.inspect}, an SVG, is not rewritten: if it names #{attachment.filename.inspect} " \
          "by href, that picture inside it stops drawing"
        end
      end

      # The rewrite of note `note`'s body, or nil for a note whose format
      # draws no attachment references.
      private def rewrite(notes : Notes, note : Int64, attachment : Attachment, name : String) : AttachmentDestinations::Rewrite?
        found = notes.find(note).not_nil!
        return nil unless found.format == "markdown"
        AttachmentDestinations.rewrite(found.body, notes.attachments.list(note), attachment, name)
      end

      private def rows_of(notes : Notes, id : Int64) : Array({String?, String})
        notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text} }
      end
    end
  end
end
