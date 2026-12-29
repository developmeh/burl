require "json"

module BurlRecipe
  # The IR of a recipe as JSON (REVIEW 3150): the parsed form, which is what
  # the parser read, and the resolved form, which is a compile's plan. Read
  # only: nothing runs from it.
  #
  # Every case over the IR's kinds is `case ... in`, so a kind added to the
  # language does not compile until it is written here.
  module IrWrite
    # Written in every output as "ir". The shape may change until the recipe
    # language is final, and each change raises it.
    VERSION = 1

    # What the resolved form asks of the notebook: a note's title, and the
    # note a link names.
    record Refs, title : Proc(Int64, String?), resolve : Proc(BurlMd::WikiLinks::Ref, Int64?)

    def self.parsed(io : IO, mod : NoteModule, note : Int64, title : String) : Nil
      JSON.build(io) do |json|
        json.object do
          head(json, "parsed", note, title)
          json.field("blocks") do
            json.array { mod.blocks.each { |block| block(json, block) } }
          end
          json.field("problems") do
            json.array { mod.problems.each { |problem| problem(json, problem) } }
          end
        end
      end
    end

    # `conditions` are the recipe's, as checked; one that stops the run
    # leaves `nodes` empty, as a preview lists no steps then.
    def self.resolved(io : IO, nodes : Array(Run::Plan::Node), note : Int64, title : String,
                      date : String, conditions : Array(Run::Checked), refs : Refs) : Nil
      JSON.build(io) do |json|
        json.object do
          head(json, "resolved", note, title)
          json.field "date", date
          unless conditions.empty?
            json.field("conditions") do
              json.array do
                conditions.each do |checked|
                  json.object do
                    json.field "line", checked.condition.line
                    json.field "stops", checked.stops?
                  end
                end
              end
            end
          end
          json.field("steps") { nodes(json, nodes, refs) }
        end
      end
    end

    private def self.head(json : JSON::Builder, form : String, note : Int64, title : String) : Nil
      json.field "ir", VERSION
      json.field "form", form
      json.field("note") do
        json.object do
          json.field "id", note
          json.field "title", title
        end
      end
    end

    private def self.block(json : JSON::Builder, block : Block) : Nil
      json.object do
        json.field "kind", block.kind.to_s.downcase
        json.field "line", block.line
        json.field "head", block.head
        json.field("lines") do
          written = block.lines
          json.array { written.each { |line| line(json, line) } }
        end
      end
    end

    private def self.line(json : JSON::Builder, line : Line) : Nil
      json.object do
        case line
        in Step
          json.field("step") { step(json, line) }
        in Meta
          json.field("meta") do
            json.object do
              json.field "line", line.line
              json.field "key", line.key
              json.field "value", line.value
              json.field "start", line.at
              json.field "value_start", line.value_at
            end
          end
        in Sample
          json.field("sample") do
            json.object do
              json.field "line", line.line
              line.target.try { |target| json.field("target") { token(json, target) } }
              line.text.try { |text| json.field("text") { doc_string(json, text) } }
            end
          end
        in RunLine
          json.field("run") do
            json.object do
              json.field "line", line.line
              line.call.try { |call| json.field("call") { step(json, call) } }
            end
          end
        in Expect
          json.field("expect") do
            json.object do
              json.field "line", line.line
              json.field("tokens") { tokens(json, line.tokens) }
            end
          end
        end
      end
    end

    private def self.step(json : JSON::Builder, step : Step) : Nil
      json.object do
        json.field "line", step.line
        json.field "indent", step.indent
        step.keyword.try { |word| json.field("keyword") { token(json, word) } }
        json.field("tokens") { tokens(json, step.tokens) }
        json.field("names") { tokens(json, step.names) }
        step.skip.try { |word| json.field("or_skip") { token(json, word) } }
        case attached = step.attached
        in DataTable
          json.field("table") do
            json.object do
              json.field "line", attached.line
              json.field "fields", attached.fields
              json.field "rows", attached.rows
            end
          end
        in DocString
          json.field("text") { doc_string(json, attached) }
        in Nil
        end
      end
    end

    private def self.doc_string(json : JSON::Builder, text : DocString) : Nil
      json.object do
        json.field "line", text.line
        text.format.try { |format| json.field "format", format }
        text.fence.try { |fence| json.field "fence", fence }
        json.field "text", text.text
      end
    end

    private def self.tokens(json : JSON::Builder, tokens : Array(Token)) : Nil
      json.array { tokens.each { |token| token(json, token) } }
    end

    # `start` and `stop` are characters from the start of the line.
    private def self.token(json : JSON::Builder, token : Token) : Nil
      json.object do
        json.field "kind", token.kind.to_s.downcase
        json.field "text", token.text
        json.field "start", token.start
        json.field "stop", token.stop
        json.field "closed", false unless token.closed
      end
    end

    private def self.problem(json : JSON::Builder, problem : Problem) : Nil
      json.object do
        json.field "line", problem.line
        json.field "start", problem.start
        json.field "stop", problem.stop
        json.field "message", problem.message
        json.field "info", true if problem.info
      end
    end

    private def self.nodes(json : JSON::Builder, nodes : Array(Run::Plan::Node), refs : Refs) : Nil
      json.array { nodes.each { |node| node(json, node, refs) } }
    end

    private def self.node(json : JSON::Builder, node : Run::Plan::Node, refs : Refs) : Nil
      case node
      in Run::Plan::Write
        object(json, "write", node.step, refs) do
          changes(json, "changes", node.changes, refs)
          json.field "unpredicted", node.unpredicted unless node.unpredicted.empty?
          items(json, node.items, refs)
          node.skipped.try { |why| json.field "skipped", why }
          if (name = node.binds) && !(bound = node.bound).nil?
            json.field("binds") { json.object { json.field(name) { value(json, bound, refs) } } }
          end
        end
      in Run::Plan::Read
        object(json, "read", node.step, refs) do
          if name = node.step.bind
            json.field("binds") { json.object { json.field(name) { value(json, node.value, refs) } } }
          else
            json.field("value") { value(json, node.value, refs) }
            json.field "splits", node.step.split unless node.step.split.empty?
          end
        end
      in Run::Plan::Call
        object(json, "call", node.step, refs) do
          json.field "empty", true if node.empty
          json.field("steps") { nodes(json, node.plan, refs) }
        end
      in Run::Plan::Unrolled
        object(json, "list", node.call.step, refs) do
          json.field "items", node.passes.size
          json.field("passes") do
            json.array do
              node.passes.each do |pass|
                json.object do
                  pass.label.try { |label| json.field "item", label }
                  json.field("steps") { nodes(json, IrWrite.own(pass), refs) }
                end
              end
            end
          end
          if node.done.empty
            json.field("empty") { nodes(json, node.done.plan, refs) }
          end
        end
      in Run::Plan::Deferred
        object(json, "deferred", node.step, refs) do
          json.field "waits_on", node.waits_on
          node.name.try { |name| json.field "name", name }
        end
      in Run::Plan::Refused
        object(json, "refused", node.step, refs) do
          json.field "reason", node.reason
          items(json, node.items, refs)
          node.failed_item.try { |item| json.field "failed_item", item }
        end
      end
    end

    # One pass of a list call without the call on the rest, which the next
    # pass is. Each pass holds the next, so writing them nested would go as
    # deep as the list is long.
    def self.own(pass : Run::Plan::Call) : Array(Run::Plan::Node)
      pass.plan.reject { |node| node.is_a?(Run::Plan::Call) && node.step.rest }
    end

    private def self.object(json : JSON::Builder, kind : String, step : Run::Step, refs : Refs, &) : Nil
      json.object do
        json.field "line", step.line
        json.field "node", kind
        if note = step.verb_note
          json.field("verb") { note(json, note, refs) }
          json.field "clause", step.signature.pattern
        else
          json.field "step", step.signature.name
          json.field "pattern", IrWrite.pattern(step)
        end
        json.field("slots") do
          json.object { step.slots.each { |slot, token| json.field(slot.name) { slot(json, slot, token, refs) } } }
        end
        yield
      end
    end

    # A slot as the step writes it; a link also names its note.
    private def self.slot(json : JSON::Builder, slot : Slot, token : Token, refs : Refs) : Nil
      json.object do
        json.field "kind", slot.kind.to_s.downcase
        json.field "written", IrWrite.written(token)
        if (ref = token.ref) && (id = refs.resolve.call(ref))
          json.field("note") { note(json, id, refs) }
        end
      end
    end

    # The step's own words with each slot's name where its value stands:
    # "Tasks of {x} with project {p}".
    def self.pattern(step : Run::Step) : String
      named = step.slots.to_h { |slot, token| {token.start, slot.name} }
      step.tokens.map { |token| named[token.start]?.try { |name| "{#{name}}" } || written(token) }.join(' ')
    end

    # What stands from the step's first slot to its last, as the line has
    # it: its values and the words between them.
    def self.said(step : Run::Step) : Array(Token)
      starts = step.slots.map { |_, token| token.start }
      return [] of Token if starts.empty?
      step.tokens.select { |token| starts.min <= token.start <= starts.max }
    end

    # A token as the recipe writes it.
    def self.written(token : Token) : String
      case token.kind
      in TokenKind::Quoted                                                   then %("#{token.text}")
      in TokenKind::Word, TokenKind::Link, TokenKind::Json, TokenKind::Block then token.text
      end
    end

    private def self.note(json : JSON::Builder, id : Int64, refs : Refs) : Nil
      json.object do
        json.field "id", id
        json.field "title", refs.title.call(id)
      end
    end

    private def self.items(json : JSON::Builder, items : Array(Run::Item), refs : Refs) : Nil
      return if items.empty?
      json.field("items") do
        json.array do
          items.each do |item|
            json.object do
              json.field "item", item.label
              changes(json, "changes", item.changes, refs)
            end
          end
        end
      end
    end

    # The lines each change adds and takes out, never a whole body.
    private def self.changes(json : JSON::Builder, key : String, changes : Array(Change), refs : Refs) : Nil
      json.field(key) do
        json.array do
          changes.each do |change|
            added, removed = change.differing
            json.object do
              json.field("note") { note(json, change.note_id, refs) }
              json.field "field", change.field
              json.field "added", added
              json.field "removed", removed
            end
          end
        end
      end
    end

    private def self.value(json : JSON::Builder, value : Run::Value, refs : Refs) : Nil
      json.object do
        case value
        in Int64
          json.field "kind", "note"
          json.field("note") { note(json, value, refs) }
        in String
          json.field "kind", "text"
          json.field "value", value
        in Run::Attached
          json.field "kind", "attachment"
          json.field("note") { note(json, value.note, refs) }
          json.field "filename", value.filename
        in Attachments
          list(json, "attachments", value.items) do |file|
            json.object do
              json.field("note") { note(json, file.note, refs) }
              json.field "filename", file.filename
            end
          end
        in Notes
          list(json, "notes", value.items) { |item| note(json, item.id, refs) }
        in Task
          json.field "kind", "task"
          json.field("task") { task(json, value, refs) }
        in Tasks
          list(json, "tasks", value.items) { |item| task(json, item, refs) }
        in Row
          json.field "kind", "row"
          json.field "cells", value.cells
        in Rows
          json.field "columns", value.columns
          list(json, "rows", value.items) { |row| row.cells.to_json(json) }
        in HeadingItem
          json.field "kind", "heading"
          json.field("heading") { place(json, value.note, value.line, refs) }
        in LineItem
          json.field "kind", "line"
          json.field("line") { place(json, value.note, value.line, refs) }
        in CodeItem
          json.field "kind", "code"
          json.field("code") { place(json, value.note, value.line, refs) }
        in Headings
          list(json, "headings", value.items) { |item| place(json, item.note, item.line, refs) }
        in Lines
          list(json, "lines", value.items) { |item| place(json, item.note, item.line, refs) }
        in Codes
          list(json, "codes", value.items) { |item| place(json, item.note, item.line, refs) }
        end
      end
    end

    private def self.list(json : JSON::Builder, kind : String, items : Array(T), &block : T ->) : Nil forall T
      json.field "kind", kind
      json.field("items") do
        json.array { items.each { |item| block.call(item) } }
      end
    end

    private def self.task(json : JSON::Builder, task : Task, refs : Refs) : Nil
      json.object do
        json.field "text", task.text
        json.field("note") { note(json, task.note, refs) }
        json.field "done", task.done
      end
    end

    private def self.place(json : JSON::Builder, note : Int64, line : String, refs : Refs) : Nil
      json.object do
        json.field("note") { note(json, note, refs) }
        json.field "text", line
      end
    end
  end
end
