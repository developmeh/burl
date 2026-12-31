# `burl_annotation_list`: the remarks a person wrote against lines, read
# by a model (ADR-0052, plan 185 slice 1).
#
# Paul, 2026-09-13: *"the mcp should be able to read annotations as this
# is a good way to provide feedback to the model"*. A remark is addressed
# to a reader who has no gutter, so each row carries what locates it --
# the line as it reads now, its heading, and the snapshot of the line as
# it read when the remark was written.
#
# **The read writes nothing.** Whether a remark is retired was settled by
# the triggers on `blocks` when its line went, so there is no sweep to
# run here and no reason for a read to open a transaction.
#
# `burl_annotation_add`: an agent's answer in the margin, stored under
# this process's writer name and not signed (plan 185 slice 5; REVIEW
# 1097 item 2: *"Client + machine, unsigned"*). A reply is a later remark
# on the same line, because replies are flat.
#
# `burl_annotation_remove`: an agent takes a remark out of the margin,
# any remark, a person's included (Paul, 2026-11-16, REVIEW 1328 item 2:
# *"An agent may remove any remark"*). A remark has no resolved state,
# so this is how an agent closes the loop. It is the act burl's own
# remove is, so it travels to every copy the same way.
#
# `burl_annotation_restore` undoes one (Paul, 2026-11-16, relayed by
# burl-coordinator: *"Yes, add restore"*): the next act on the same
# counter, as burl's undo is.
module Burl
  module MCP
    class Tools
      # The annotation family, or nil when `name` is not one of it. A
      # dispatcher of its own because `#dispatch_write` sits at ameba's
      # complexity limit of 30 arms.
      private def dispatch_annotations(name : String, arguments : JSON::Any) : String?
        case name
        when "burl_annotation_list"    then annotation_list(arguments)
        when "burl_annotation_add"     then annotation_add(arguments)
        when "burl_annotation_remove"  then annotation_act(arguments, removed: true)
        when "burl_annotation_restore" then annotation_act(arguments, removed: false)
        end
      end

      private def annotation_add(args : JSON::Any) : String
        note_id = written_note("burl_annotation_add", args)
        line = arg_s(args, "line_stable_id")
        text = arg_s(args, "text")
        fetch(note_id)
        row = begin
          @notes.annotate(note_id, line, text, agent_author)
        rescue ex : Annotations::Error
          raise ToolFailure.new("#{ex.message}. Nothing was written.")
        end
        # An agent is not told about its own reply as a new remark.
        mark_seen!([{row.stable_id, SeenMarks::REMARK}])
        JSON.build { |json| write_annotation(json, row, AnnotationLocator.new(@notes)) }
      end

      # Remove (`removed` true) or restore one remark. There is no author
      # check, by Paul's ruling. A remark already in the state asked for
      # is answered unchanged and nothing is written (`Annotations#act`).
      # The archived refusal ran before dispatch, by the remark's note
      # (`#written_notes`); the one in `#act` is the backstop.
      private def annotation_act(args : JSON::Any, removed : Bool) : String
        stable_id = remark_arg(args) || raise ToolFailure.new("Missing required argument: stable_id")
        row = begin
          removed ? @notes.remove_annotation(stable_id) : @notes.restore_annotation(stable_id)
        rescue ex : Annotations::Error
          raise ToolFailure.new("#{ex.message}. Nothing was written.")
        end
        JSON.build { |json| write_annotation(json, row, AnnotationLocator.new(@notes)) }
      end

      private def annotation_list(args : JSON::Any) : String
        note_id = arg_i64?(args, "id")
        include_retired = arg_b?(args, "include_retired")
        include_retired = true if include_retired.nil?
        # ADR-0052's amendment: removing is somebody's act of taking a
        # remark back, so a removed remark is left out unless asked --
        # the opposite default to `include_retired`, whose remarks the
        # snapshot exists for.
        include_removed = arg_b?(args, "include_removed") || false
        offset = arg_i32?(args, "offset") || 0
        raise ToolFailure.new("offset must be 0 or greater, got #{offset}") if offset < 0
        limit = change_limit(args)

        annotations = Annotations.new(@db.db)
        rows =
          if note_id
            fetch(note_id)
            annotations.of(note_id, include_removed: true)
          else
            annotations.all(include_removed: true)
          end
        retired_count = rows.count(&.retired?)
        removed_count = rows.count(&.removed?)
        rows = rows.reject(&.retired?) unless include_retired
        rows = rows.reject(&.removed?) unless include_removed
        page = rows[offset, limit]? || [] of Annotations::Annotation
        # SLICE MEMO: the remarks this page returned are seen by this
        # session. This page only: a remark past `limit` stays new.
        marked = mark_seen!(page.map { |row| {row.stable_id, SeenMarks::REMARK} })

        located = AnnotationLocator.new(@notes)
        JSON.build do |json|
          json.object do
            json.field "count", rows.size
            json.field "marked_seen", marked
            json.field "offset", offset
            json.field "truncated", offset + page.size < rows.size
            json.field "include_retired", include_retired
            # Over the whole answer rather than the page, for
            # `burl_search`'s `archived_count` reason: a caller should not
            # have to page to the end to learn the margin holds orphans.
            json.field "retired_count", retired_count
            json.field "include_removed", include_removed
            json.field "removed_count", removed_count
            json.field "annotations" do
              json.array { page.each { |row| write_annotation(json, row, located) } }
            end
            json.field "note", "A person writes these in burl, from the gutter. Answer one with " \
                               "burl_annotation_add on the same line_stable_id. " \
                               "burl_annotation_remove takes one out on every copy."
          end
        end
      end

      private def write_annotation(json : JSON::Builder, row : Annotations::Annotation,
                                   located : AnnotationLocator) : Nil
        note = located.locate_note(row.note_stable_id)
        line = row.retired? ? nil : located.locate_line(note, row.line_stable_id)
        heading = line.try { |(index, _)| located.locate_heading(note, index) }
        json.object do
          json.field "stable_id", row.stable_id
          # Null when the note itself is gone for good: the row outlives
          # it (ADR-0052 decision 4) and is still somebody's words.
          json.field "note_id", note.try(&.id)
          json.field "note_title", note.try(&.title)
          # #558's rule, held by `archive_mcp_spec`'s registry walk: a row
          # naming a note says whether that note is archived, so an agent
          # answering this remark by editing its note learns the write
          # would be refused before it tries. Null when the note is gone.
          json.field "archived", note.try(&.archived?)
          json.field "line_stable_id", row.line_stable_id
          # The line NOW -- every task tool's `line`, an index into the
          # note's lines -- and null, never omitted, once it is retired:
          # a caller branching on presence would read "retired" and "this
          # build cannot say" as one thing.
          json.field "line", line.try(&.[0])
          json.field "line_text", line.try(&.[1])
          json.field "heading", heading.try(&.text)
          json.field "heading_level", heading.try(&.level)
          # The line as it read when the remark was written, always.
          json.field "line_snapshot", row.line_text
          json.field "text", row.text
          json.field "author", row.author
          json.field "at", row.at
          json.field "retired_at", row.retired_at
          # ADR-0052's amendment: removed by a person or an agent, on
          # this copy or one it drained. Always present, so a caller asking with
          # include_removed can tell the two kinds of row apart.
          json.field "removed", row.removed?
          json.field "removed_seq", row.removed_seq
          json.field "removed_at", row.removed_at
        end
      end

      # Per-call lookups, each note read once however many remarks it
      # carries.
      private class AnnotationLocator
        @notes_by_sid = {} of String => Note?
        @blocks = {} of Int64 => Array(Blocks::Block)
        @headings = {} of Int64 => Array(MarkdownHeadings::Heading)

        def initialize(@notes : Notes)
        end

        def locate_note(stable_id : String) : Note?
          return @notes_by_sid[stable_id] if @notes_by_sid.has_key?(stable_id)
          @notes_by_sid[stable_id] = @notes.resolve_stable_id(stable_id).try { |id| @notes.find(id) }
        end

        def locate_line(note : Note?, line_stable_id : String) : {Int32, String}?
          note || return nil
          blocks = @blocks[note.id] ||= @notes.blocks.of(note.id)
          index = blocks.index { |block| block.stable_id == line_stable_id } || return nil
          {index, blocks[index].text}
        end

        def locate_heading(note : Note?, index : Int32) : MarkdownHeadings::Heading?
          note || return nil
          headings = @headings[note.id] ||=
            if note.format == Tasks::MARKDOWN_FORMAT
              MarkdownHeadings.scan(note.body)
            else
              [] of MarkdownHeadings::Heading
            end
          MarkdownHeadings.enclosing(headings, index)
        end
      end
    end
  end
end
