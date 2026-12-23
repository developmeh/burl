require "../attachment_transclusion"
require "../note_link"

module Burl
  module Verbs
    # attachment.move: move one attachment, keeping its name and bytes, to
    # another note (`Attachments#move`; plan 430, slice 1a), and keep what
    # the source's body showed of it showing (S1-1; Paul, 2026-11-18:
    # *"make it a transclusion to the note at that line so the image still
    # renders across"*; mechanics approved by burl-coordinator).
    #
    # A body resolves a destination against its own note's attachments, so
    # once the file is on note B, note A's `![](shot.png)` names nothing.
    # The move points it at a line of B that shows the picture: the first
    # line of B already showing it, or, when there is none, a line it
    # appends to B, `![alt](shot.png)` with the alt of A's first picture.
    # Each picture in A becomes an embed of that line, and each link or
    # reference definition a `burl://note/<B>#<line>` link to it
    # (`AttachmentDestinations.transclude`).
    #
    # When B is not markdown its line could not draw the picture, and when
    # A is archived its text cannot be written, so A's text is left as
    # written and each line naming the file is listed in the preview; the
    # move is not refused (burl-coordinator's ruling).
    class AttachmentMove
      include VerbForward

      # The appended line's id in a preview, which is minted only by the
      # run: 32 hex digits, so the embed it stands in parses as one.
      UNMINTED = "0" * 32

      SPEC = Spec.new(
        name: "attachment.move",
        pattern: "Move attachment {file: attachment} of {note: note} to {to: note}",
        tool: "burl_attachment_move",
        title: "Move an attachment to another note",
        description: "Move one attachment, with its name and bytes, from one note to another. " \
                     "file is the filename exactly as burl_attachment_list reports it. A target " \
                     "note that already has an attachment of that name is rejected, and so is an " \
                     "archived target; an archived source may give one up, as it may detach one. " \
                     "A picture in the source's markdown body that showed the file becomes an " \
                     "embed of a line in the target that shows it, appended to the target when " \
                     "no line there does, so it still draws; a link to the file becomes a link " \
                     "to that line. If any of them cannot be rewritten safely the move is " \
                     "rejected, naming them, and nothing is written. When the target is not " \
                     "markdown, or the source is archived, the source's text is left as written.",
        params: [
          Param.new("file", Kind::Attachment, "Filename exactly as burl_attachment_list reports it"),
          Param.new("note", Kind::Note, "Note the attachment belongs to"),
          Param.new("to", Kind::Note, "Note to move it to"),
        ],
        writes: true,
        sent: true,
        result: Kind::Attachment,
        result_slot: "file",
        guards: "to",
        doc: Doc.new(
          summary: "Moves one attachment, with its name and bytes, to another note, and keeps " \
                   "the source's pictures of it drawing as embeds of the target.",
          writes: "Which note the attachment belongs to; in the source's markdown body each " \
                  "picture of it, as `![[Target::<line>]]`, and each link to it, as " \
                  "`burl://note/<target>#<line>`; and in the target, when no line there shows " \
                  "the file, one appended line `![alt](file)` for them to point at. A picture " \
                  "written by reference (`![a][r]`) or inside a link cannot become an embed, " \
                  "so it rejects the move, writing nothing.",
          preview: "The attachment leaving one note and arriving on the other, both bodies " \
                   "before and after, and each changed line, with `<new line>` standing for " \
                   "the id of a line the run appends."),
      )

      def verb_spec : Spec
        SPEC
      end

      # What a move does to the two bodies. `from_body`/`to_body` are nil
      # for a body it leaves alone; `appended` is the line it adds to the
      # target, nil when one there already shows the file; `kept` names the
      # source's lines it leaves as written, and why.
      record Plan, from_body : String?, to_body : String?, appended : String?,
        missed : Array(String), kept : Array(String)

      def run(notes : Notes, args : Args) : Done
        from, attachment, to = read(notes, args)
        done = nil.as(Done?)
        notes.atomically do
          from_rows, to_rows = rows_of(notes, from), rows_of(notes, to)
          plan = plan(notes, from, attachment, to) { |appended| mint(notes, to, to_rows, appended) }
          refuse_missed!(attachment, plan)
          notes.attachments.move(attachment, to)
          if body = plan.from_body
            notes.set_body_lines(from, body.split('\n').zip(from_rows).map { |(text, (id, _))| {id, text} })
          end
          done = Verbs.done(notes, to, [from, to], {"from" => from, "to" => to, "file" => attachment.filename,
                                                    "from_rows" => plan.from_body && pairs(from_rows),
                                                    "to_rows" => plan.appended && pairs(to_rows)})
        end
        done.not_nil!
      rescue ex : Attachments::Refused
        raise Refused.new(ex.message || "cannot move")
      end

      # The attachment moved back to the note it came from, and both
      # bodies' lines back as they were, under their own ids, in one
      # window: the embeds and links in the source, and the line the move
      # appended to the target. A source that was archived gave the file
      # up as a detach may (`ALLOWED_ON_ARCHIVED`), but taking it back is
      # an attach, which an archived note refuses, so that undo is refused
      # by name.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        data = undo["data"]
        from, to, file = data["from"].as_i64, data["to"].as_i64, data["file"].as_s
        if (source = notes.find(from)) && source.read_only?
          raise Refused.new("#{source.title.inspect} is #{source.read_only_word}, so #{file.inspect} cannot go back to it")
        end
        moved = notes.attachments.list(to).find { |a| a.filename == file } ||
                raise Refused.new("#{Verbs.title_for_undo(notes, to)} has no attachment named #{file.inspect} to move back")
        notes.atomically do
          {"from" => from, "to" => to}.each do |side, id|
            rows = data["#{side}_rows"]?.try(&.as_a?) || next
            notes.set_body_lines(id, rows.map { |r| row = r.as_a; {row[0].as_s?, row[1].as_s} })
          end
          notes.attachments.move(moved, from)
        end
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
        plan = plan(notes, from, attachment, to) { UNMINTED }
        refuse_missed!(attachment, plan)
        changes = [Change.new(from, "attachment", attachment.filename, nil),
                   Change.new(to, "attachment", nil, attachment.filename)]
        {from => plan.from_body, to => plan.to_body}.each do |id, after|
          next unless after
          before = notes.find(id).not_nil!.body
          changes << Change.new(id, "body", before, shown(after))
          was, now = before.split('\n'), after.split('\n')
          ({was.size, now.size}.max).times do |i|
            next if was[i]? == now[i]?
            changes << Change.new(id, "line", was[i]?, now[i]?.try { |t| shown(t) }, i)
          end
        end
        unpredicted = plan.appended ? ["the id of the line appended to note #{to}, written <new line> here"] : [] of String
        Preview.new(changes, unpredicted, plan.kept)
      end

      private def read(notes : Notes, args : Args) : {Int64, Attachment, Int64}
        from = args.note(notes, "note")
        attachment = args.attachment(notes, from, "file")
        to = args.note(notes, "to")
        target = notes.find(to).not_nil!
        if target.read_only?
          raise Refused.new("note #{to} (#{target.title.inspect}) is #{target.read_only_word}, so it is read-only; nothing was moved")
        end
        {from, attachment, to}
      end

      # The move's plan. The block is asked for the id of the target line
      # to point at when the move has to append one, with that line's
      # text: the run appends it and answers with the minted id, a preview
      # answers `UNMINTED`.
      private def plan(notes : Notes, from : Int64, attachment : Attachment, to : Int64,
                       & : String -> String) : Plan
        source, target = notes.find(from).not_nil!, notes.find(to).not_nil!
        before = notes.attachments.list(from)
        return Plan.new(nil, nil, nil, [] of String, [] of String) unless source.format == "markdown"
        return Plan.new(nil, nil, nil, [] of String, [] of String) unless AttachmentDestinations.names?(source.body, before, attachment)
        if target.format != "markdown" || source.read_only?
          why = source.read_only? ? "note #{from} is #{source.read_only_word}" : "note #{to} is not markdown, so its line could not draw it"
          kept = AttachmentMove.naming(notes, from, attachment.filename).map { |line| "#{line} (#{why})" }
          return Plan.new(nil, nil, nil, [] of String, kept)
        end
        arrived = Attachment.new(attachment.kind, to, attachment.filename, attachment.mime, attachment.size,
          attachment.created_at, attachment.file_id, attachment.shortcut_id, attachment.external_path, attachment.presence,
          origin: attachment.origin)
        appended = nil.as(String?)
        line = if number = AttachmentDestinations.showing_line(target.body, notes.attachments.list(to) + [arrived], arrived)
                 notes.blocks.of(to)[number].stable_id
               else
                 alt = AttachmentDestinations.transclude(source.body, before, attachment, target.title, UNMINTED, "x:").alt
                 appended = AttachmentDestinations.picture_line(attachment.filename, alt)
                 yield appended
               end
        moved = AttachmentDestinations.transclude(source.body, before, attachment, target.title, line,
          NoteLink.for(target.stable_id, line))
        to_body = appended.try { |text| with_line(target.body, text) }
        Plan.new(moved.body, to_body, appended, moved.missed, [] of String)
      end

      # Appends `text` to note `to` as its own paragraph, inside the run's
      # window, and answers with the id it was given.
      private def mint(notes : Notes, to : Int64, rows : Array({String?, String}), text : String) : String
        kept = rows.all? { |(_, t)| t.empty? } ? [] of {String?, String} : rows.dup
        kept << {nil, ""} unless kept.empty? || kept.last[1].empty?
        kept << {nil, text}
        notes.set_body_lines(to, kept)
        notes.blocks.of(to).last.stable_id
      end

      # `body` with `text` appended as `#mint` appends it.
      private def with_line(body : String, text : String) : String
        return text if body.split('\n').all?(&.empty?)
        body.ends_with?('\n') || body.split('\n').last.empty? ? "#{body}\n#{text}" : "#{body}\n\n#{text}"
      end

      private def shown(text : String) : String
        text.gsub(UNMINTED, "<new line>")
      end

      private def refuse_missed!(attachment : Attachment, plan : Plan) : Nil
        return if plan.missed.empty?
        raise Refused.new("moving #{attachment.filename.inspect} would leave pictures or links to it that the " \
                          "move cannot rewrite safely, so nothing was moved: #{plan.missed.join("; ")}. " \
                          "Change those by hand, then move it again")
      end

      private def rows_of(notes : Notes, id : Int64) : Array({String?, String})
        notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text} }
      end

      private def pairs(rows : Array({String?, String})) : Array(Array(String?))
        rows.map { |(id, text)| [id, text] of String? }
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
