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
# asking session's socket. Until 309's slice 2 lands, `announce` is the
# placeholder `{socket: null, reason: "announcing not built"}`. Its shape
# was agreed with lane-309a on 2026-10-05 so that slice 2 fills it with
# no schema change: always present, exactly one key non-null, `reason`
# a short lowercase phrase. `ask` keys the question by its heading
# line's block stable_id, which survives text inserted above it where a
# line number would not.
require "burl-md"

module Burl
  module MCP
    class Tools
      # 309 slice 2 replaces this with the session socket resolved at ask
      # time.
      ANNOUNCE_NOT_BUILT = "announcing not built"

      private def question_ask(args : JSON::Any) : String
        note_id = arg_i64(args, "note_id")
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

        @notes.append_body(note_id, block)

        note, hash, conflicts = note_snapshot(fetch(note_id))
        question, stable_id = asked_question(note_id, note.body, block)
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
                json.field "socket", nil
                json.field "reason", ANNOUNCE_NOT_BUILT
              end
            end
          end
        end
      end

      private def question_answers(args : JSON::Any) : String
        note_id = arg_i64(args, "note_id")
        note = fetch(note_id)
        # A question is markdown grammar: in any other format the same
        # characters mean something else (a todo.txt line, plain text),
        # so nothing is read as one.
        questions = note.format == "markdown" ? BurlMd.questions(note.body) : [] of BurlMd::Question
        ids = questions.empty? ? [] of String : @notes.blocks.of(note_id).map(&.stable_id)
        JSON.build do |json|
          json.object do
            json.field "note_id", note_id
            json.field "title", note.title
            json.field "format", note.format
            json.field "count", questions.size
            json.field "answered", questions.count(&.answered?)
            json.field "questions" do
              json.array do
                questions.each { |q| json.object { write_question_fields(json, q, ids[q.line]?) } }
              end
            end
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
      # **The last question whose lines are the block's, not simply the
      # last question.** A peer may append after this write and before the
      # read, so the note's final question is not necessarily this one.
      # Two identical asks in a row are indistinguishable by text, and
      # either answer is the same question; the later one is taken,
      # because it is the one this call appended.
      private def asked_question(note_id : Int64, body : String, block : String) : {BurlMd::Question, String}
        lines = body.split('\n')
        block_lines = block.split('\n')
        question = BurlMd.questions(body).reverse.find do |q|
          lines[q.line, block_lines.size]? == block_lines
        end
        raise ToolFailure.new("note #{note_id}: the question was written but could not be read back") unless question
        blocks = @notes.blocks.of(note_id)
        heading = blocks[question.line]?
        unless heading && heading.text == lines[question.line]
          raise ToolFailure.new("note #{note_id}: the question's heading line has no block to name it")
        end
        {question, heading.stable_id}
      end

      private def write_question(json : JSON::Builder, q : BurlMd::Question, stable_id : String?) : Nil
        json.object { write_question_fields(json, q, stable_id) }
      end

      # One question as both tools answer with it. `answers` is the ticked
      # items' text as written; `options` is every item, a field's
      # `label` being the text before its `___` while it is open.
      private def write_question_fields(json : JSON::Builder, q : BurlMd::Question, stable_id : String?) : Nil
        json.field "line", q.line
        json.field "stable_id", stable_id
        json.field "title", q.title
        json.field "kind", q.kind.single? ? "single" : "multi"
        json.field "state", q.state.to_s.downcase
        json.field "answered", q.answered?
        json.field "problem", q.problem
        json.field "answers", q.answers
        json.field "options" do
          json.array do
            q.items.each do |item|
              json.object do
                json.field "line", item.line
                json.field "text", item.text
                json.field "checked", item.checked?
                json.field "field", item.field?
                json.field "label", item.label
              end
            end
          end
        end
      end
    end
  end
end
