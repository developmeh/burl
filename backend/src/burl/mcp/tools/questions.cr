# The question tools (plan 308, slice 4): an agent asks Paul a question
# by writing one into a note, and reads the answer back.
#
# A question is markdown, not a table: a `## Title {single}` or
# `{multi}` heading over a checkbox list, answered by ticking a box or
# filling a `___` in burl. So both tools are adapters over `burl-md`,
# which owns that grammar; nothing here parses a heading or a box.
#
# `burl_question_ask` appends through `Notes#append_body`, the atomic
# append behind `burl_note_append` (#315): nothing above the block is
# read or rewritten, so a person typing in the same note loses nothing.
# The layout -- an `##` heading, a blank line, the boxes, one blank line
# before it -- is the coordinator's ruling of 2026-10-05.
#
# ## The `announce` and `ask` fields, and who fills them
#
# Plan 309 has the burl-mcp that took an ask announce its answer to the
# asking session's socket (`Announcer`). `announce` is that socket,
# resolved at ask time, or null and why: always present, exactly one key
# non-null, `reason` a short lowercase phrase (the shape agreed with
# lane-309a on 2026-10-05). Only an ask with a socket is held, so a
# burl-mcp no session launched holds nothing and never polls. `ask`
# keys the question by its heading line's block stable_id, which
# survives text inserted above it where a line number would not.
require "burl-md"

module Burl
  module MCP
    class Tools
      private def question_ask(args : JSON::Any) : String
        note_id = written_note("burl_question_ask", args)
        note = fetch(note_id)
        unless note.format == "markdown"
          raise ToolFailure.new("note #{note_id} is a #{note.format} note: a question is markdown, " \
                                "so it can only be asked in a markdown note")
        end
        title = arg_s(args, "title")
        kind = question_kind(arg_s(args, "kind"))
        options = arg_strings?(args, "options") || [] of String
        other = arg_b?(args, "other") || false
        block = begin
          BurlMd.compose(title, kind, options, other)
        rescue ex : BurlMd::Error
          raise ToolFailure.new(ex.message || "the question could not be written")
        end

        written = @notes.append_body(note_id, block)

        note, hash, conflicts = note_snapshot(fetch(note_id))
        question, stable_id = asked_question(note_id, note.body, written)
        # Resolved now, not taken from the startup line: what the agent
        # is told is what holds at the moment it asks.
        session = @announcer.resolve
        @announcer.register(note_id, stable_id) if session.path
        JSON.build do |json|
          json.object do
            write_note_fields(json, note, body: false)
            json.field "hash", hash
            json.field "write_conflicts", conflicts
            json.field "question" { write_question(json, question, stable_id) }
            json.field "ask" do
              json.object do
                json.field "note_id", note_id
                json.field "stable_id", stable_id
                json.field "line", question.line
              end
            end
            json.field "announce" do
              json.object do
                json.field "socket", session.path
                json.field "reason", session.reason
              end
            end
          end
        end
      end

      private def question_answers(args : JSON::Any) : String
        note_id = note_arg(args)
        note = fetch(note_id)
        # A question is markdown grammar: in any other format the same
        # characters mean something else (a todo.txt line, plain text),
        # so nothing is read as one.
        #
        # The questions and their heading ids come from one read of the
        # lines, so a write between two reads cannot file an answer's
        # seen mark under another line (burl-support, F3).
        blocks = note.format == "markdown" ? @notes.blocks.of(note_id) : [] of Blocks::Block
        questions = blocks.empty? ? [] of BurlMd::Question : BurlMd.questions(Blocks.join(blocks.map(&.text)))
        ids = blocks.map(&.stable_id)
        # SLICE MEMO: every answer returned is seen by this session, under
        # a digest of its text, so a changed answer is new again.
        marked = mark_seen!(answer_marks(questions, ids))
        JSON.build do |json|
          json.object do
            json.field "note_id", note_id
            json.field "marked_seen", marked
            json.field "title", note.title
            json.field "format", note.format
            json.field "count", questions.size
            json.field "answered", questions.count(&.answered?)
            json.field "stale", questions.count(&.state.stale?)
            json.field "questions" do
              json.array do
                questions.each { |q| json.object { write_question_fields(json, q, ids[q.line]?) } }
              end
            end
          end
        end
      end

      # Plan 1303, slice 2: one question closed as stale, or reopened.
      #
      # Read and written as `burl_task_complete` is: the note and its hash
      # in one read, the edit computed against that version's lines, and
      # the write merged against it (`#merge_task_body`), so a line a
      # person typed in between survives. The edit is burl-md's
      # (`BurlMd.mark_stale`), one line, spliced at the marker.
      #
      # Only an unanswered question can be closed (Paul, 2026-11-16).
      # Reopening is allowed wherever the word is, answered questions
      # included, so a heading where an answer and the word met in a drain
      # can be cleaned up (coordinator, ruling (c)).
      private def question_stale(args : JSON::Any) : String
        note_id = written_note("burl_question_stale", args)
        stable_id = arg_s(args, "stable_id")
        stale = arg_b?(args, "stale")
        stale = true if stale.nil?
        note, base = fetch_with_hash(note_id)
        unless note.format == "markdown"
          raise ToolFailure.new("note #{note_id} is a #{note.format} note: a question is markdown, " \
                                "so there is none here to close")
        end
        blocks = task_base_blocks(note_id, base) || @notes.blocks.of(note_id)
        body = Blocks.join(blocks.map(&.text))
        line = blocks.index { |b| b.stable_id == stable_id } ||
               raise ToolFailure.new("#{stable_id} is not a line of note #{note_id}. Pass the stable_id " \
                                     "burl_question_ask returned as ask.stable_id, or a question's " \
                                     "from burl_question_answers.")
        question = BurlMd.questions(body).find { |q| q.line == line } ||
                   raise ToolFailure.new("line #{line} of note #{note_id} (#{stable_id}) is not a question's " \
                                         "heading. burl_question_answers lists the note's questions " \
                                         "with their stable_ids.")
        if stale && !question.stale_marked? && !question.state.unanswered?
          raise ToolFailure.new("the question #{question.title.inspect} is #{question.state.to_s.downcase}, " \
                                "and only an unanswered question can be closed as stale.")
        end
        edits = begin
          BurlMd.mark_stale(body, question, stale)
        rescue ex : BurlMd::Error
          raise ToolFailure.new(ex.message || "the question's marker could not be rewritten")
        end
        merge = edits.empty? ? nil : merge_task_body(note_id, base, BurlMd.apply(body, edits))
        read = fetch(note_id)
        now = BurlMd.questions(read.body)
        ids = @notes.blocks.of(note_id).map(&.stable_id)
        after = ids.index(stable_id).try { |at| now.find { |q| q.line == at } } || question
        JSON.build do |json|
          json.object do
            json.field "changed", !edits.empty?
            json.field "note_id", note_id
            json.field "question" { write_question(json, after, stable_id) }
            write_merge_field(json, base, merge)
          end
        end
      end

      private def question_kind(kind : String) : BurlMd::Kind
        case kind
        when "single" then BurlMd::Kind::Single
        when "multi"  then BurlMd::Kind::Multi
        else
          raise ToolFailure.new("kind must be \"single\" or \"multi\", not #{kind.inspect}")
        end
      end

      # The question just appended, read back off the stored body, and its
      # heading line's stable_id.
      #
      # **Found by the heading row this call wrote, never by matching
      # text.** A peer may append after this write and before the read, so
      # the note's last question is not necessarily this one, and two
      # identical asks are indistinguishable by text: matching the block's
      # lines took the later of two, so the first asker was keyed on the
      # second's heading, never announced, and the second's answer went to
      # both (burl-ff, 2026-10-05). `Notes#append_body` hands back the ids
      # it minted, and the block's first line is its heading.
      private def asked_question(note_id : Int64, body : String, written : Array(String)) : {BurlMd::Question, String}
        stable_id = written.first? ||
                    raise ToolFailure.new("note #{note_id}: the question was written but no line came back")
        line = @notes.blocks.of(note_id).index { |b| b.stable_id == stable_id }
        question = line && BurlMd.questions(body).find { |q| q.line == line }
        raise ToolFailure.new("note #{note_id}: the question was written but could not be read back") unless question
        {question, stable_id}
      end

      private def write_question(json : JSON::Builder, q : BurlMd::Question, stable_id : String?) : Nil
        json.object { write_question_fields(json, q, stable_id) }
      end

      # One question as both tools answer with it. `answers` is the ticked
      # items' text as written; `options` is every item. `field` and
      # `label` read a field open or filled -- the text before its `___`
      # while it is open, and R1's `""` or R2's `Other: ` once it is
      # filled (`Item#filled_label`) -- which is how the reading view
      # draws it, so the two cannot disagree about whether
      # `Other: Juniper` is a field (burl-ff's break 5, ruled
      # 2026-10-05). `filled` says which of the two it is.
      private def write_question_fields(json : JSON::Builder, q : BurlMd::Question, stable_id : String?) : Nil
        json.field "line", q.line
        json.field "stable_id", stable_id
        json.field "title", q.title
        json.field "kind", q.kind.single? ? "single" : "multi"
        json.field "state", q.state.to_s.downcase
        json.field "answered", q.answered?
        json.field "stale_marked", q.stale_marked?
        json.field "problem", q.problem
        json.field "answers", q.answers
        json.field "options" do
          json.array do
            q.items.each do |item|
              json.object do
                json.field "line", item.line
                json.field "text", item.text
                json.field "checked", item.checked?
                json.field "field", item.field? || item.filled?
                json.field "label", item.label || item.filled_label
                json.field "filled", item.filled?
              end
            end
          end
        end
      end
    end
  end
end
