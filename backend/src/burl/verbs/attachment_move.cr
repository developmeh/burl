module Burl
  module Verbs
    # attachment.move: move one attachment, keeping its name and bytes, to
    # another note (`Attachments#move`; plan 430, slice 1a).
    #
    # A note's body resolves a filename against its own attachments, so
    # text in the source note naming the file stops resolving. Whether a
    # move rewrites that text is Paul's question S1-1 on plan 430; until
    # he answers it is left as written and listed in the preview.
    class AttachmentMove
      include VerbForward

      SPEC = Spec.new(
        name: "attachment.move",
        pattern: "Move attachment {file: attachment} of {note: note} to {to: note}",
        tool: "burl_attachment_move",
        title: "Move an attachment to another note",
        description: "Move one attachment, with its name and bytes, from one note to another. " \
                     "file is the filename exactly as burl_attachment_list reports it. A target " \
                     "note that already has an attachment of that name is refused, and so is an " \
                     "archived target; an archived source may give one up, as it may detach one. " \
                     "Body text in the source note naming the file is left as written, so a " \
                     "picture or chip that named it stops resolving there.",
        params: [
          Param.new("file", Kind::Attachment, "Filename exactly as burl_attachment_list reports it"),
          Param.new("note", Kind::Note, "Note the attachment belongs to"),
          Param.new("to", Kind::Note, "Note to move it to"),
        ],
        writes: true,
        result: Kind::Attachment,
        guards: "to",
        doc: Doc.new(
          summary: "Moves one attachment, with its name and bytes, to another note.",
          writes: "Which note the attachment belongs to. Body text in the source naming it is " \
                  "left as written (plan 430, question S1-1).",
          preview: "The attachment leaving one note and arriving on the other, and each line " \
                   "of the source's body that names it."),
      )

      def verb_spec : Spec
        SPEC
      end

      def run(notes : Notes, args : Args) : Done
        from, attachment, to = read(notes, args)
        done = nil.as(Done?)
        notes.atomically do
          notes.attachments.move(attachment, to)
          done = Verbs.done(notes, to, [from, to], {"from" => from, "to" => to, "file" => attachment.filename})
        end
        done.not_nil!
      rescue ex : Attachments::Refused
        raise Refused.new(ex.message || "cannot move")
      end

      # The attachment moved back to the note it came from. A source that
      # was archived gave the file up as a detach may (`ALLOWED_ON_ARCHIVED`),
      # but taking it back is an attach, which an archived note refuses,
      # so that undo is refused by name.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        data = undo["data"]
        from, to, file = data["from"].as_i64, data["to"].as_i64, data["file"].as_s
        if notes.find(from).try(&.archived?)
          raise Refused.new("note #{from} is archived, so the attachment cannot go back to it; nothing was undone")
        end
        moved = notes.attachments.list(to).find { |a| a.filename == file } ||
                raise Refused.new("note #{to} has no attachment named #{file.inspect} to move back")
        notes.attachments.move(moved, from)
      rescue ex : Attachments::Refused
        raise Refused.new(ex.message || "cannot move back")
      end

      def preview(notes : Notes, args : Args) : Preview
        from, attachment, to = read(notes, args)
        begin
          notes.attachments.check_move!(attachment, to)
        rescue ex : Attachments::Refused
          raise Refused.new(ex.message || "cannot move")
        end
        changes = [Change.new(from, "attachment", attachment.filename, nil),
                   Change.new(to, "attachment", nil, attachment.filename)]
        Preview.new(changes, [] of String, AttachmentMove.naming(notes, from, attachment.filename))
      end

      private def read(notes : Notes, args : Args) : {Int64, Attachment, Int64}
        from = args.note(notes, "note")
        attachment = args.attachment(notes, from, "file")
        to = args.note(notes, "to")
        target = notes.find(to).not_nil!
        if target.archived?
          raise Refused.new("note #{to} (#{target.title.inspect}) is archived, so it is read-only; nothing was moved")
        end
        {from, attachment, to}
      end

      # Each line of note `note_id`'s body that names `filename`, as the
      # preview reports it: text a move leaves as written (plan 430,
      # S1-1). A line naming the file by its basename, as `img/shot.png`
      # names `shot.png`, counts, since that is how a body resolves it.
      def self.naming(notes : Notes, note_id : Int64, filename : String) : Array(String)
        body = notes.find(note_id).try(&.body) || return [] of String
        body.split('\n').each_with_index.compact_map do |line, i|
          next unless line.includes?(filename)
          "line #{i} of note #{note_id} names #{filename.inspect} and is left as written: #{line.strip.inspect}"
        end.to_a
      end
    end
  end
end
