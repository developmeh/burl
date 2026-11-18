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

      def call(notes : Notes, args : Args) : Int64
        _, attachment, to = read(notes, args)
        notes.attachments.move(attachment, to)
        to
      rescue ex : Attachments::Refused
        raise Refused.new(ex.message || "cannot move")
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
        Preview.new(changes, [] of String, AttachmentRename.naming(notes, from, attachment.filename))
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
    end
  end
end
