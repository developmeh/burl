require "../table_names"

module Burl
  module Recipe
    # The tables a recipe's steps name (plan 430, RL9a; slice 2478): each
    # step with a `tb` slot -- `Rows of ... with table`, `Add a row to ...
    # with table`, `Add rows to ... with table` -- and the note its `n`
    # link names. `.marks` says what a step's name finds no table for,
    # before anything runs (AC 5); `.bind` pins each name that finds
    # exactly one heading to that heading's line id, as a link is pinned
    # to its note's (`Notes#bind_link_ids!`).
    module TableRefs
      # One step's table name: the step's line, the quote's columns (its
      # quotes included), the note, and the name as written.
      record Ref, line : Int32, start : Int32, stop : Int32, note : Int64, text : String, reads : Bool

      def self.refs(body : String, format : String, vocabulary : Vocabulary, note_id : Int64? = nil) : Array(Ref)
        Recipe.step_reads(body, format, vocabulary, note_id).compact_map do |read|
          tb = read.slots.find { |slot, _| slot.name == "tb" }.try(&.[1]) || next
          n = read.slots.find { |slot, _| slot.name == "n" }.try(&.[1]) || next
          next unless tb.kind.quoted? && (link = n.ref)
          note = vocabulary.resolve.call(link) || next
          Ref.new(read.line, tb.start, tb.stop, note, tb.text, read.signature.name == BurlRecipe::TaskSets::ROWS)
        end
      end

      # A mark for each step whose table name finds no table: AC 5's
      # sentence, naming the recipe by its `Recipe:` line, two tables with
      # the name, or a heading with none under it (REVIEW 2792 Q1, Q2).
      def self.marks(notes : Notes, body : String, format : String, vocabulary : Vocabulary,
                     note_id : Int64? = nil) : Array(Issue)
        recipe = body.each_line.first?.try { |l| l.lstrip.lchop("Recipe:").strip if l.lstrip.starts_with?("Recipe:") }
        refs(body, format, vocabulary, note_id).compact_map do |ref|
          found = notes.find(ref.note) || next
          next unless found.format == "markdown"
          finding = TableNames.find(TableNames.lines_of(notes, ref.note), ref.text)
          verb = ref.reads ? "reads" : "adds rows to"
          reason = TableNames.reason(finding, found.title, recipe || "This recipe", verb) || next
          Issue.new(ref.line, ref.start, ref.stop, reason)
        end
      end

      # `body` with each step's unpinned table name pinned to the line id
      # of the one heading it finds, or nil when there is none to pin.
      # Invisible and convergent, as link binding is: a pinned name stays.
      def self.bind(notes : Notes, body : String, format : String = FORMAT, note_id : Int64? = nil) : String?
        vocabulary = Vocabulary.of(notes)
        lines = body.split('\n')
        changed = false
        refs(body, format, vocabulary, note_id).reverse_each do |ref|
          name, pinned = TableNames.split(ref.text)
          next if pinned
          table_lines = TableNames.lines_of(notes, ref.note)
          # Only a name exactly one heading carries: `heading` is set then.
          heading = TableNames.find(table_lines, name).heading || next
          id = table_lines[heading.line]?.try(&.[0]) || next
          row = ref.line - 1
          line = lines[row]? || next
          # Before the closing quote: the quote's last column.
          lines[row] = line[0, ref.stop - 1] + TableNames::SEPARATOR + id + line[(ref.stop - 1)..]
          changed = true
        end
        changed ? lines.join('\n') : nil
      end
    end
  end
end
