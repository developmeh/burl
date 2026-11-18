require "../attachment_destinations"

module Burl
  module Verbs
    # attachment.rename: give one attachment of a note a new filename
    # (`Attachments#rename`; plan 430, slice 1a), and point every body
    # destination naming it at the new name (S1-1; Paul, 2026-11-18:
    # *"Rewrite the references"*).
    #
    # Only the note's own body can name it, because a body resolves a
    # destination against its own note's attachments, and only a markdown
    # body draws one. The rewrite is `AttachmentDestinations.rewrite`.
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
                     "another note attaches too, whose one stored name they share. Every link " \
                     "or picture in the note's markdown body that names the file is pointed " \
                     "at the new name, so it keeps drawing; only those destinations change. " \
                     "If any link cannot be rewritten safely, or would come to name the " \
                     "renamed file when it named nothing before, the rename is refused, " \
                     "naming the links, and nothing is written: change them by hand first. " \
                     "Renaming a large file that the note's text links to is held, and refused, " \
                     "until its new name can reach your other copies.",
        params: [
          Param.new("file", Kind::Attachment, "Filename exactly as burl_attachment_list reports it"),
          Param.new("note", Kind::Note, "Note the attachment belongs to"),
          Param.new("name", Kind::Text, "The new filename"),
        ],
        writes: true,
        result: Kind::Attachment,
        result_slot: "name",
        guards: "note",
        doc: Doc.new(
          summary: "Renames one attachment of a note, keeping its bytes, and the body's " \
                   "references to it.",
          writes: "The attachment's stored filename, and in a markdown note each link or " \
                  "picture destination that names it: `![](shot.png)` becomes " \
                  "`![](beach.png)`, and `img/shot.png` keeps its folder as `img/beach.png`. " \
                  "It refuses, writing nothing, rather than guess: a link the reparse finds " \
                  "unrewritten, or newly naming the renamed file. Three shapes are known to " \
                  "refuse: a link whose label spans two lines (the parser places it on its " \
                  "second), a definition whose destination is entity-escaped " \
                  "(`[r]: shot&#46;png`), and a link right after a bracketed word on an " \
                  "indented continuation line (`para\\n   [q][a](shot.png)`).",
          preview: "The old and new filename, the body before and after, and each line the " \
                   "rewrite changes, before and after."),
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
          rows = rows_of(notes, note)
          rewrite = rewrite(notes, note, attachment, name)
          refuse_missed!(note, attachment, rewrite)
          notes.attachments.rename(attachment, name)
          rewritten = nil.as(Array(Array(String?))?)
          if rewrite && !rewrite.edits.empty?
            changed = rewrite.edits.to_h { |l| {l.number, l.after} }
            notes.set_body_lines(note, rows.each_with_index.map { |(id, text), i| {id, changed[i]? || text} }.to_a)
            rewritten = rows.map { |(id, text)| [id, text] of String? }
          end
          done = Verbs.done(notes, note, [note], {"note" => note, "old" => attachment.filename, "new" => name,
                                                  "rows" => rewritten})
        end
        done.not_nil!
      rescue ex : Attachments::Refused
        raise Refused.new(ex.message || "cannot rename")
      end

      # The new name back to the old one, through the same rename, and the
      # body's lines back as they were, under their own ids, in one window.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        data = undo["data"]
        note = data["note"].as_i64
        renamed = notes.attachments.list(note).find { |a| a.filename == data["new"].as_s } ||
                  raise Refused.new("note #{note} has no attachment named #{data["new"].as_s.inspect} to rename back")
        notes.atomically do
          notes.attachments.rename(renamed, data["old"].as_s)
          if rows = data["rows"]?.try(&.as_a?)
            notes.set_body_lines(note, rows.map { |r| row = r.as_a; {row[0].as_s?, row[1].as_s} })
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
        changes = [Change.new(note, "attachment", attachment.filename, name)]
        rewrite = rewrite(notes, note, attachment, name)
        refuse_missed!(note, attachment, rewrite)
        if rewrite && !rewrite.edits.empty?
          changes << Change.new(note, "body", notes.find(note).try(&.body), rewrite.body)
          rewrite.edits.each { |l| changes << Change.new(note, "line", l.before, l.after, l.number) }
        end
        Preview.new(changes, unseen(notes, note, attachment))
      end

      private def read(notes : Notes, args : Args) : {Int64, Attachment, String}
        note = args.note(notes, "note")
        archived = notes.find(note).not_nil!
        if archived.archived?
          raise Refused.new("note #{note} (#{archived.title.inspect}) is archived, so it is read-only; nothing was renamed")
        end
        {note, args.attachment(notes, note, "file"), args.text("name")}
      end

      # Refuses the rename when the rewrite found a link it cannot rewrite
      # safely: the rename would leave it broken, or change what another
      # link shows (burl-support's F1 to F4). Nothing is guessed at, and
      # the refusal says which links, so they can be fixed by hand first.
      private def refuse_missed!(note : Int64, attachment : Attachment, rewrite : AttachmentDestinations::Rewrite?) : Nil
        return if rewrite.nil?
        refuse_large_with_links!(note, attachment, rewrite)
        return if rewrite.missed.empty?
        raise Refused.new("renaming #{attachment.filename.inspect} would leave links in note #{note} that its " \
                          "rewrite cannot rewrite safely, so nothing was renamed: #{rewrite.missed.join("; ")}. " \
                          "Change those links by hand, then rename again")
      end

      # Refuses renaming a large file that a body names (burl-support's D1,
      # measured 2026-11-18; option (B), ruled by burl-coordinator). A
      # large file's name is not in any note's hash (`Merkle#attached_of`
      # hashes its content, role and mime), so a drain never carries the
      # rename to another copy, while it does carry the rewritten body:
      # there the body would name a file that is not called that. A large
      # file no body names is renamed as before. Lifted once the name is
      # hashed (plan 430, question for Paul).
      private def refuse_large_with_links!(note : Int64, attachment : Attachment,
                                           rewrite : AttachmentDestinations::Rewrite) : Nil
        return unless attachment.kind.chunked?
        return if rewrite.edits.empty? && rewrite.missed.empty?
        raise Refused.new("#{attachment.filename.inspect} is a large file that note #{note}'s text links to. " \
                          "Renaming a large file is held until its new name can reach your other " \
                          "copies (plan 430); nothing was renamed. Leave the name as it is for now")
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
