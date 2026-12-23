require "./body_write"
require "./task_set"

module Burl
  module Verbs
    # delete.tasks, delete.headings, delete.lines and delete.codes: `Delete`
    # of a list, as `Delete {p: text}` takes one away (SPEC 4). The step gets
    # the whole list, so a note is written once, and the list is deleted or
    # none of it is. A list of notes is burl's own verb instead
    # (`BurlRecipe::Stdlib::DELETES`): each note moves by itself.
    class DeleteList < BodyWrite
      KINDS = {Kind::Codes => "code block", Kind::Headings => "heading with its section",
               Kind::Lines => "line", Kind::Tasks => "task with its subtasks"}

      # One thing that goes: its lines, and what the preview calls it.
      private record Gone, lines : Range(Int32, Int32), words : String

      getter verb_spec : Spec

      def self.all : Array(VerbForward)
        KINDS.keys.map { |kind| new(kind).as(VerbForward) }
      end

      def initialize(@kind : Kind)
        word = @kind.to_s.downcase
        things = @kind.codes? ? "code blocks" : word
        @verb_spec = Spec.new(
          name: "delete.#{word}",
          pattern: "Delete {t: #{word}}",
          tool: "burl_delete_#{word}",
          title: "Delete #{things}",
          description: "Takes each #{KINDS[@kind]} of a list out of its note.",
          params: [Param.new("t", @kind, "The #{things} to delete")],
          writes: true,
          sent: true,
          result: nil,
          guards: nil,
          guards_reason: "the list says which notes, and the step checks each itself",
          mcp: false,
          doc: Doc.new(
            summary: "Takes each #{KINDS[@kind]} of a list out of its note, all of them or none.",
            writes: "The body of each note they stand in, without those lines.",
            preview: "Each thing that would go, and the bodies as the step would leave them."),
        )
      end

      # An empty list has no note to say anything of.
      def preview(notes : Notes, args : Args) : Preview
        given(args).empty? ? Preview.new([] of Change, [] of String) : super
      end

      def plan(notes : Notes, args : Args) : Plan
        given = given(args)
        raise Refused.new("there is nothing to delete") if given.empty?
        named = [] of Change
        left = by_note(given).map do |id, own|
          note = writable(notes, id)
          check_format!(note)
          lines = lines_of(notes, id)
          gone = outermost(@kind.tasks? ? tasks(note, lines, own) : places(note, lines, own), &.lines)
          gone.each { |thing| named << Change.new(id, "deleted", thing.words, nil) }
          {id, without(note, lines, gone)}
        end
        Plan.new(left[0][0], left[0][1], named, left[1..])
      end

      private def given(args : Args) : Array(JSON::Any)
        args.raw["t"]?.try(&.as_a?) || raise Refused.new("Delete takes its list from a recipe step")
      end

      # The things by the note they are in, a task's written as text.
      private def by_note(given : Array(JSON::Any)) : Hash(Int64, Array(JSON::Any))
        given.group_by do |item|
          note = item["note"]?
          note.try(&.as_i64?) || note.try(&.as_s?).try(&.to_i64?) || raise Refused.new("Delete was given something that is in no note")
        end
      end

      private def tasks(note : Note, lines : Array(Line), own : Array(JSON::Any)) : Array(Gone)
        tasks = own.map { |item| BurlRecipe::Task.from_json_any(item) || raise Refused.new("Delete was given something that is not a task") }
        TaskLines.places(note, lines, tasks).map { |line, task| Gone.new(line...indented_end(lines, line), task.text) }
      end

      private def places(note : Note, lines : Array(Line), own : Array(JSON::Any)) : Array(Gone)
        at = {} of String => Int32
        lines.each_with_index { |(id, _), i| id.try { |line_id| at[line_id] = i } }
        own.map do |item|
          spot = BurlRecipe::Run::Spot.from_json_any(item) || raise Refused.new("Delete was given something that is no place in a note")
          first, last = at[spot.line]?, at[spot.lines.last? || spot.line]?
          raise Refused.new("#{note.title} changed while the run was going, so the place to write is gone") unless first && last
          text = lines[first][1].strip
          Gone.new(first...(last + 1), spot.kind.heading? ? text.lstrip('#').strip : text)
        end
      end

      # `lines` once `gone`, in their order, are out of it. The last goes
      # first, so each finds the lines above it where they were.
      private def without(note : Note, lines : Array(Line), gone : Array(Gone)) : Array(Line)
        kept = lines.dup
        gone.reverse_each do |thing|
          range = @kind.tasks? ? thing.lines : with_blank(note, kept, thing.lines)
          kept.delete_at(range)
        end
        kept.empty? ? [{nil.as(String?), ""}] : kept
      end
    end
  end
end
