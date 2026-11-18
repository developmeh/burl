module Burl
  module Verbs
    # attachment.rename: give one attachment of a note a new filename
    # (`Attachments#rename`; plan 430, slice 1a).
    #
    # What happens to body text that names the old filename is Paul's
    # question S1-1 on plan 430. Until he answers, the text is left as
    # written and the preview lists each line that names the file.
    class AttachmentRename
      include VerbForward

      SPEC = Spec.new(
        name: "attachment.rename",
        pattern: "Rename attachment {file: attachment} of {note: note} to {name: text}",
        tool: "burl_attachment_rename",
        title: "Rename an attachment",
        description: "Give one attachment of a note a new filename, keeping its bytes. file is " \
                     "the filename exactly as burl_attachment_list reports it. A name the note " \
                     "already uses for another attachment is refused, and so is a large file " \
                     "another note attaches too, whose one stored name they share. Body text " \
                     "naming the old filename is left as written, so a picture or chip that " \
                     "named it stops resolving until its text is changed.",
        params: [
          Param.new("file", Kind::Attachment, "Filename exactly as burl_attachment_list reports it"),
          Param.new("note", Kind::Note, "Note the attachment belongs to"),
          Param.new("name", Kind::Text, "The new filename"),
        ],
        writes: true,
        result: Kind::Attachment,
        guards: "note",
        doc: Doc.new(
          summary: "Renames one attachment of a note, keeping its bytes.",
          writes: "The attachment's stored filename. Body text that names it is left as " \
                  "written (plan 430, question S1-1).",
          preview: "The old and new filename, and each body line that names the file and " \
                   "would no longer resolve."),
      )

      def verb_spec : Spec
        SPEC
      end

      def run(notes : Notes, args : Args) : Done
        note, attachment, name = read(notes, args)
        done = nil.as(Done?)
        notes.atomically do
          notes.attachments.rename(attachment, name)
          done = Verbs.done(notes, note, [note], {"note" => note, "old" => attachment.filename, "new" => name})
        end
        done.not_nil!
      rescue ex : Attachments::Refused
        raise Refused.new(ex.message || "cannot rename")
      end

      # The new name back to the old one, through the same rename.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        data = undo["data"]
        note = data["note"].as_i64
        renamed = notes.attachments.list(note).find { |a| a.filename == data["new"].as_s } ||
                  raise Refused.new("note #{note} has no attachment named #{data["new"].as_s.inspect} to rename back")
        notes.attachments.rename(renamed, data["old"].as_s)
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
        Preview.new([Change.new(note, "attachment", attachment.filename, name)], [] of String,
          AttachmentRename.naming(notes, note, attachment.filename))
      end

      private def read(notes : Notes, args : Args) : {Int64, Attachment, String}
        note = args.note(notes, "note")
        archived = notes.find(note).not_nil!
        if archived.archived?
          raise Refused.new("note #{note} (#{archived.title.inspect}) is archived, so it is read-only; nothing was renamed")
        end
        {note, args.attachment(notes, note, "file"), args.text("name")}
      end

      # Each line of note `note_id`'s body that names `filename`, as the
      # preview reports it: text a rename or move leaves as written
      # (plan 430, S1-1). A line naming the file by its basename, as
      # `img/shot.png` names `shot.png`, counts, since that is how a body
      # resolves it.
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
