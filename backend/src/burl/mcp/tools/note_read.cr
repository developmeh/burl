# `burl_note_read` and the page cursor it reads with (plan 409,
# PAGESTITCH): a section of its own, because nothing else here pages
# a note by its lines, and `shared.cr` is what more than one section
# needs. Paul, 2026-10-31, by question prompt: "Raise to 14:
# note_read.cr". The page budget, `MAX_PAGE_CHARS`, stays in
# `shared.cr`, because `burl_note_grep` pages by it too, and so does
# `Page`, which `#read_result` writes.
#
# ## The cursor carries the version the read began from
#
# A reader who knows `burl_task_list` will look for a `fingerprint`
# here. `offset` counts **positions**, so it cannot tell a moved
# population from a still one and needs a digest beside it to say.
# `next` is `<line id>@<hash>`: the line to resume after, and the
# version the first page was cut from. Every later page is cut from
# that same version (`Notes#blocks_at`), so the pages of one read
# are one version and stitch into a body its `hash` names (plan 409,
# PAGESTITCH). Cut from the live note instead, a line a person
# inserted in page 1's range between two page reads was in page 2's
# newer `hash` and in no page's text, and a whole-body write with
# that hash as base deleted it.
#
# Pinned rather than refused when the note moves, because a note
# someone is typing in moves between every page, and a read that
# had to start again each time would never finish (burl-coordinator,
# 2026-10-31). The answer's `current_hash` says when the version
# read is no longer the live one, so an agent learns that before it
# writes; a write from the stitched body with `hash` as base merges
# against the live note and keeps the person's line.
#
# Refused, with "read the note again from the start", when the
# version is gone (a compaction freed it) and when `after` is a bare
# line id with no version, since that cannot say which version its
# pages came from. There is no way to continue a read on another
# version without being told.

module Burl
  module MCP
    class Tools
      private def note_read(args : JSON::Any) : String
        note = fetch(arg_i64(args, "id"))
        # The hash first, then every line from the version it names, so
        # the answer's `hash` is the version its text and ids came from.
        # Taken the other way round (plan 409's backlog, measured by
        # lane-readrace), a person's line written between the two reads
        # was in `hash`'s version but not in the text, and a whole-body
        # write from this read, with that hash as base, deleted it.
        # A later page comes from the version the first page did, named by
        # its cursor, so the pages stitch into one version (PAGESTITCH,
        # this file's header, "The cursor carries the version").
        snapshot, blocks, current, after = read_version(note, args)
        # `section` (plan 409 slice 3): one markdown heading's lines only.
        section = arg_s?(args, "section").try { |name| resolve_section(note, blocks, name, "section") }
        # Through `#read_result`, so the answer carries `hash` -- the
        # version this read saw, and the string a later
        # `burl_note_set_body` hands back as its `base` (#297). A read
        # that did not report it would leave the merge with no way to be
        # asked for.
        memo = after ? nil : note_memo(snapshot[0], blocks)
        read_result(note, block_projection(args), page_of(note.id, args, section, blocks, after), section, snapshot, current,
          memo, first_page: after.nil?)
      end

      # SLICE MEMO's counts (burl-coordinator's ruling, 2026-11-16).
      private record NoteMemo, remarks : Int32, new_remarks : Int32, open_questions : Int32,
        new_answers : Int32

      # What this session has not seen of the note, or nil when all four
      # counts are 0. Only on a first page, because it is about the note
      # and not the page. The questions are read from `blocks`, the
      # version this read answers with, so a question's line and its
      # heading's id agree. The remarks are the live ones.
      #
      # Open is `Unanswered`. A question closed as stale (plan 1303) is
      # neither open nor a new answer: unticked, it is in neither count,
      # and ticked it reads as answered.
      private def note_memo(note : Note, blocks : Array(Blocks::Block)) : NoteMemo?
        remarks = Annotations.new(@db.db).of(note.id).map(&.stable_id)
        questions =
          if note.format == Tasks::MARKDOWN_FORMAT
            BurlMd.questions(Blocks.join(blocks.map(&.text)))
          else
            [] of BurlMd::Question
          end
        answered = answer_marks(questions, blocks.map(&.stable_id))
        open = questions.count(&.state.unanswered?)
        held = seen_marks.marks(remarks + answered.map(&.[0]))
        new_answers = answered.count { |(id, digest)| held[id]? != digest }
        return nil if remarks.empty? && open.zero? && new_answers.zero?
        NoteMemo.new(remarks.size, remarks.count { |id| !held.has_key?(id) }, open, new_answers)
      end

      # Lines per page when the caller does not say. Large enough that
      # `MAX_PAGE_CHARS` is what actually bounds an ordinary note, so
      # the byte budget is the rule and the line count is the cap.
      DEFAULT_PAGE_LINES = 2_000

      # The slice this read answers with, cut from the note's blocks -- or
      # from one markdown section of them (`section`, plan 409 slice 3),
      # in which case the page starts at the heading and `next` is null at
      # the section's last line. `from` and `line_count` stay the whole
      # note's, so a line number means the same in either read.
      private def page_of(note_id : Int64, args : JSON::Any, section : Section? = nil,
                          lines : Array(Blocks::Block)? = nil, after : String? = nil) : Page
        blocks = lines || @notes.blocks.of(note_id)
        wanted = change_limit(args, DEFAULT_PAGE_LINES)
        stop = section ? section.last + 1 : blocks.size

        start = section ? section.first : 0
        if after
          index = blocks.index { |block| block.stable_id == after }
          unless index
            raise ToolFailure.new(
              "after names no line of note #{note_id} in the version it carries: " \
              "#{after.inspect}, so there is no place to resume from -- read the note " \
              "again from the start. (A cursor names a line rather than a position " \
              "precisely so that this is a rejection and not a wrong page.)")
          end
          if section && !(section.first..section.last).includes?(index)
            raise ToolFailure.new(
              "after (#{after}) is not a line of the section you asked for -- a cursor resumes " \
              "the read it came from. Read the section again from its heading, without after.")
          end
          start = index + 1
        end

        taken = [] of Blocks::Block
        chars = 0
        blocks[start...stop]?.try &.each do |block|
          # At least one, whatever it costs: an empty page with a cursor
          # pointing at its own input is an infinite loop.
          cost = block.text.size + block.stable_id.size + 8
          break if !taken.empty? && chars + cost > MAX_PAGE_CHARS
          break if taken.size >= wanted
          taken << block
          chars += cost
        end

        last = start + taken.size
        Page.new(lines: taken, from: start, total: blocks.size,
          next_id: last < stop ? taken.last?.try(&.stable_id) : nil)
      end

      # A note's lines as of the version `hash` names, so a read can answer
      # with text, ids and a hash that agree. The live lines when there is
      # no such version to read: the hash is nil, its object was freed by
      # a compaction, or it does not parse (`Notes::BaseUnreadable`, a
      # `BaseMismatch`), whose rows are intact and are what a read answers
      # from (plan 280, lane-unreadname).
      private def version_blocks(note_id : Int64, hash : String?) : Array(Blocks::Block)
        begin
          hash.try { |h| @notes.blocks_at(note_id, h) }
        rescue Notes::BaseMismatch
          nil
        end || @notes.blocks.of(note_id)
      end

      # A note's snapshot and its lines from the one version the snapshot's
      # hash names, taken in that order (`#version_blocks`).
      private def versioned(note : Note) : { {Note, String?, Int32}, Array(Blocks::Block) }
        snapshot = note_snapshot(note)
        {snapshot, version_blocks(note.id, snapshot[1])}
      end

      # What `burl_note_read` cuts its page from: the live version for a
      # first page, the version the read began from for a later one,
      # beside the live hash (nil on a first page, where it is `hash`)
      # and the line to resume after.
      private def read_version(note : Note, args : JSON::Any) : { {Note, String?, Int32}, Array(Blocks::Block), String?, String? }
        cursor = read_cursor(args) || return versioned(note) + {nil.as(String?), nil.as(String?)}
        pinned(note, cursor[1]) + {cursor[0].as(String?)}
      end

      # A later page's cursor, as `next` gave it: the line to resume after
      # and the version the read began from (`<line id>@<hash>`; the hash
      # is empty for a note that had none). Nil for a first page.
      #
      # A refusal's first sentence is what to send instead (plan 2270,
      # MCP-SHAPES-1): agents sent line ids, line numbers, "null" and cut-off
      # cursors (fleet-post: 36 in 29 sessions). A number is refused in the
      # same words as a string, and so is a cursor whose hash is not hex in
      # whole bytes (`@0` from a cut-off copy),
      # which reached the caller as SQLite's "is not a hexstring".
      private def read_cursor(args : JSON::Any) : {String, String?}?
        raw = args["after"]?
        return nil if raw.nil? || raw.raw.nil?
        after = raw.as_s? || raw.raw.to_s
        line, at, hash = after.partition('@')
        if !raw.as_s? || at.empty? || line.empty? || !hash.matches?(/\A(?:[0-9a-f]{2})*\z/)
          raise ToolFailure.new(
            "Pass after exactly as the previous page's next gave it, unchanged, or leave it out to read from the start. " \
            "after (#{after.inspect}) is not a cursor next gave: a cursor is <line id>@<hash>, " \
            "the line to resume after and the version the read began from, so that every " \
            "page of one read is that version. A line id or a line number cannot say which version its " \
            "pages came from -- read the note again from the start, and pass each page's next " \
            "back unchanged.")
        end
        {line, hash.empty? ? nil : hash}
      end

      # The snapshot and lines a later page is cut from: the version the
      # read began from, beside the note's live hash. A note that has not
      # moved since the first page is cut exactly as that page was
      # (`#versioned`), so one whose live object is damaged reads on from
      # its intact rows rather than being refused on every page after the
      # first (burl-support's PAGESTITCH break pass). Refused when the
      # version a moved note began from can no longer be read, because
      # cutting the page from any other version is how two versions get
      # stitched into one body.
      private def pinned(note : Note, hash : String?) : { {Note, String?, Int32}, Array(Blocks::Block), String? }
        live, current, conflicts = note_snapshot(note)
        return { {live, current, conflicts}, version_blocks(note.id, current), current } if hash == current
        unless hash
          raise ToolFailure.new(
            "the note had no version when this read began and has one now, so the next page " \
            "cannot be cut from the version the pages before it were. Read the note again from " \
            "the start, without after.")
        end
        blocks =
          begin
            @notes.blocks_at(note.id, hash)
          rescue ex : Notes::BaseMismatch
            raise ToolFailure.new("the version this read began from cannot be read (#{ex.message}), " \
                                  "so the next page cannot come from it -- read the note again from the start.")
          end
        unless blocks
          raise ToolFailure.new(
            "the version this read began from (#{hash}) is no longer held -- a compaction freed " \
            "it -- so the next page cannot be cut from the version the pages before it were. " \
            "Read the note again from the start, without after.")
        end
        { {live, hash, conflicts}, blocks, current }
      end
    end
  end
end
