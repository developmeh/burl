require "./body_write"
require "../table_names"

module Burl
  module Verbs
    # table.add: `Add table {name: text} to {n: note} with columns {c: text}
    # and ...` (epic RECIPES 2, slice 2; Paul, 2026-12-21, REVIEW 2859 Q6).
    # The heading is the table's name, by which `TableNames` finds it, so a
    # note that has a table of that name is left as it is, whatever its
    # columns are.
    #
    # It is no MCP tool: an agent writes a heading and a table with
    # `burl_note_append`.
    class TableAdd < BodyWrite
      NAME = "table.add"

      SPEC = Spec.new(
        name: NAME,
        pattern: "Add table {name: text} to {n: note} with columns {c: text}",
        tool: "burl_table_add",
        title: "Add table",
        description: "Add a heading and an empty table under it to the end of a markdown note.",
        params: [
          Param.new("name", Kind::Text, "The table's name, which is its heading"),
          Param.new("n", Kind::Note, "The markdown note the table goes into"),
          Param.new("c", Kind::Text, "The columns' names, joined by and"),
        ],
        writes: true,
        sent: true,
        result: nil,
        guards: "n",
        mcp: false,
        shapes: {"c" => BurlRecipe::Shape::Each},
        doc: Doc.new(
          summary: "Adds a heading with that name and an empty table under it to the end of a " \
                   "markdown note, unless the note has a table of that name.",
          writes: "The note's body: the heading, a blank line and the table's first two lines.",
          preview: "The body with the table added, or nothing when the note has it."),
      )

      def verb_spec : Spec
        SPEC
      end

      def plan(notes : Notes, args : Args) : Plan
        note = writable(notes, args.note(notes, "n"))
        unless note.format == "markdown"
          raise Refused.new("#{note.title} is a #{Verbs.format_word(note.format)} note; a table goes into a markdown note")
        end
        name = one_line(args.text("name"))
        raise Refused.new("a table needs a name") if name.empty?
        columns = args.texts("c").map { |column| one_line(column) }
        raise Refused.new("each column needs a name") if columns.any?(&.empty?)
        if twice = columns.find { |column| columns.count { |other| same?(column, other) } > 1 }
          raise Refused.new("two columns are named #{twice}")
        end
        lines = lines_of(notes, note.id)
        unless TableNames.called(BurlMd.named_tables(Blocks.join(lines.map(&.[1]))), name).empty?
          return Plan.new(note.id, "it has a table named #{name}")
        end
        lines.pop if lines.last?.try(&.[1].empty?)
        added = ["## #{name}", "", row(columns.map { |column| BurlMd::TableSource.escape(column) }), row(columns.map { "---" })]
        added.unshift("") unless lines.empty? || lines.last[1].blank?
        Plan.new(note.id, lines + added.map { |line| {nil.as(String?), line} })
      end

      private def one_line(text : String) : String
        text.split.join(' ')
      end

      private def same?(one : String, other : String) : Bool
        one.compare(other, case_insensitive: true) == 0
      end

      private def row(cells : Array(String)) : String
        "| #{cells.join(" | ")} |"
      end
    end
  end
end
