require "../table_names"
require "./made_names"

module Burl
  module Recipe
    # The tables a recipe's steps name (plan 430, RL9a; slice 2478): each
    # step with a `tb` slot -- `Find table named ...`, `Add a row to table
    # named ...`, `Add rows to table named ...` -- and the note its `n`
    # link names. `.marks` says what a step's name finds no table for,
    # before anything runs (AC 5); `.bind` pins each name that finds
    # exactly one heading to that heading's line id, as a link is pinned
    # to its note's (`Notes#bind_link_ids!`).
    module TableRefs
      # One step's table name: the step's block and line, the quote's
      # columns (its quotes included), the note, and the name as written.
      record Ref, block : Int32, line : Int32, start : Int32, stop : Int32, note : Int64, text : String, reads : Bool,
        skip : Bool = false

      def self.refs(body : String, format : String, vocabulary : Vocabulary, note_id : Int64? = nil) : Array(Ref)
        refs(Recipe.step_reads(body, format, vocabulary, note_id), vocabulary)
      end

      private def self.refs(reads : Array(BurlRecipe::StepRead), vocabulary : Vocabulary) : Array(Ref)
        reads.compact_map do |read|
          tb_slot, tb = read.slots.find { |each, _| each.name == "tb" } || next
          # A name in braces is known only once the recipe runs.
          next if !tb_slot.literal && BurlRecipe::Braces.of(tb.text).any? { |brace| BurlRecipe::Braces.fill?(brace.word, true) }
          n = read.slots.find { |slot, _| slot.name == "n" }.try(&.[1]) || next
          next unless tb.kind.quoted? && (link = n.ref)
          note = vocabulary.resolve.call(link) || next
          Ref.new(read.block, read.line, tb.start, tb.stop, note, tb.text, read.signature.name == BurlRecipe::TaskSets::FIND_TABLE, read.skip)
        end
      end

      # A table an `Add table` step adds: the block and line of the step, the
      # note and the name. A name with a word in braces is known only once
      # the recipe runs, so it is none of these.
      private record Adds, block : Int32, line : Int32, note : Int64, name : String

      private def self.adds(reads : Array(BurlRecipe::StepRead), vocabulary : Vocabulary) : Array(Adds)
        reads.compact_map do |read|
          next unless read.signature.name == Verbs::TableAdd::NAME
          name = read.slots.find { |slot, _| slot.name == "name" }.try(&.[1]) || next
          link = read.slots.find { |slot, _| slot.name == "n" }.try(&.[1].ref) || next
          note = vocabulary.resolve.call(link) || next
          Adds.new(read.block, read.line, note, name.text) if name.kind.quoted?
        end
      end

      # A mark for each step pinned to a heading that is gone, whose name another
      # table has. The run would take that one, so the step is marked (SPEC 1, *How
      # a table is named*), with the button that takes the id out.
      def self.taken_over(notes : Notes, body : String, reads : Array(BurlRecipe::StepRead), vocabulary : Vocabulary) : Array(Issue)
        refs(reads, vocabulary).compact_map do |ref|
          name, pinned = TableNames.split(ref.text)
          next unless pinned
          found = notes.find(ref.note) || next
          next unless found.format == "markdown"
          lines = TableNames.lines_of(notes, ref.note)
          next if lines.any? { |(id, _)| id == pinned }
          next unless TableNames.find(lines, ref.text).status.found?
          line = body.split('\n')[ref.line - 1]
          fixed = line[0, ref.start + 1] + name + line[(ref.stop - 1)..]
          Issue.new(ref.line, ref.start, ref.stop, "The table #{name} this step used is gone from #{found.title}, and another has its name.",
            fix: BurlRecipe::Edit.new(ref.line, [fixed]), fix_word: PlaceRefs::USE_NOW)
        end
      end

      # A mark for each step whose table name finds no table: AC 5's
      # sentence, naming the recipe by its `Recipe:` line, two tables with
      # the name, or a heading with none under it (REVIEW 2792 Q1, Q2). A
      # table that is not there is not marked when a step above adds it.
      def self.marks(notes : Notes, body : String, reads : Array(BurlRecipe::StepRead), vocabulary : Vocabulary) : Array(Issue)
        recipe = body.each_line.first?.try { |l| l.lstrip.lchop("Recipe:").strip if l.lstrip.starts_with?("Recipe:") }
        added = adds(reads, vocabulary)
        refs(reads, vocabulary).compact_map do |ref|
          found = notes.find(ref.note) || next
          next unless found.format == "markdown"
          lines = TableNames.lines_of(notes, ref.note)
          finding = TableNames.find(lines, ref.text)
          next if (finding.status.gone? || finding.status.empty?) && added.any? { |add| above?(add, ref, finding.name) }
          verb = ref.reads ? "reads" : "adds rows to"
          reason = TableNames.reason(finding, found.title, recipe || "This recipe", verb) || twice(lines, finding, found.title) || next
          skipped = ref.skip && (finding.status.gone? || finding.status.empty?)
          reason = "#{reason} This step is skipped." if skipped
          Issue.new(ref.line, ref.start, ref.stop, reason, info: skipped)
        end
      end

      # The recipes a write takes a table from: each one whose step names a
      # table it finds in note `note` now and would not find in `after`, the
      # note's lines as the write would leave them. The recipe's title, and
      # the table's name as the step writes it. A recipe in a markdown note's
      # fence is said by that note's title.
      #
      # The links say which notes to read, as for `Notes#resync_tables!`.
      def self.losing(notes : Notes, note : Note, after : Array({String?, String})) : Array({String, String})
        lost = [] of {String, String}
        return lost unless note.format == "markdown"
        recipes = [] of {Int64, String, String, String}
        notes.session.query(<<-SQL, note.id, note.id, FORMAT) do |rs|
          SELECT id, title, format, body FROM notes
          WHERE (id = ? OR id IN (SELECT src_id FROM links WHERE dst_id = ? AND kind = 'ref'))
            AND archived = 0 AND format IN (?, 'markdown') AND body LIKE '%table named "%'
          ORDER BY id
          SQL
          rs.each { recipes << {rs.read(Int64), rs.read(String), rs.read(String), rs.read(String)} }
        end
        return lost if recipes.empty?
        # Only now is the note read: a list asks this at every item.
        before = TableNames.lines_of(notes, note.id)
        Verbs::Pages.whole_reads += 1
        return lost if BurlMd.named_tables(before.map(&.[1]).join('\n')).empty?
        vocabulary = Vocabulary.of(notes)
        recipes.each do |id, title, format, body|
          refs(body, format, vocabulary, id).each do |ref|
            next unless ref.note == note.id && TableNames.find(before, ref.text).status.found?
            found = TableNames.find(after, ref.text)
            lost << {title, found.name} if found.status.gone? || found.status.empty?
          end
        end
        lost.uniq!
      end

      private def self.above?(add : Adds, ref : Ref, name : String) : Bool
        add.block == ref.block && add.line < ref.line && add.note == ref.note &&
          add.name.compare(name, case_insensitive: true) == 0
      end

      # Two headings with a pinned step's name, each over a table, mark it
      # too, though its id still finds the one it was pinned to, which it
      # reads (AC 2: "Pasting a second copy ... changes nothing: the id still
      # finds the original. Two tables with one name in a note are marked";
      # RL9b).
      private def self.twice(lines : Array({String?, String}), finding : TableNames::Finding, note : String) : String?
        heading = finding.heading || return nil
        same = TableNames.called(BurlMd.named_tables(lines.map(&.[1]).join('\n')), heading.name)
        same.size > 1 ? %(Two tables in #{note} are named "#{finding.name}". Rename one.) : nil
      end

      # `body` with each step pinned to a heading of note `table_note` kept
      # in step with that heading (RL9b; slice 2478, Ruled), or nil when
      # none changes: a pinned id that finds a heading whose name is no
      # longer the step's takes the heading's text (AC 5a), unless a quote
      # cannot hold it; a pinned id that finds none, where exactly one
      # heading over a table has the step's name, takes that heading's id
      # (AC 2), when it is one of `came_in`, the lines this save put in the note:
      # one that was there before the step's own went is another table (SPEC 1;
      # burl-coordinator, 2026-12-22). Nil takes either. A merge writes its
      # lines itself and names none, so what it brings is not taken. Anything
      # else is left as written, and marked (`.marks`) when
      # it finds no one table. `format` and `note_id` are the note's that
      # holds `body`: a markdown note's recipes are its fences.
      def self.resync(notes : Notes, body : String, table_note : Int64, vocabulary : Vocabulary,
                      format : String = FORMAT, note_id : Int64? = nil, came_in : Set(String)? = nil) : String?
        table_lines = TableNames.lines_of(notes, table_note)
        named = BurlMd.named_tables(table_lines.map(&.[1]).join('\n'))
        lines = body.split('\n')
        changed = false
        refs(body, format, vocabulary, note_id).reverse_each do |ref|
          next unless ref.note == table_note
          name, pinned = TableNames.split(ref.text)
          next unless pinned
          quote = if heading = named.find { |t| table_lines[t.line]?.try(&.[0]) == pinned }
                    next if heading.name.compare(name, case_insensitive: true) == 0
                    next unless TableNames.quotable?(heading.name)
                    "#{heading.name}#{ref.text[name.size..]}"
                  else
                    same = TableNames.called(named, name)
                    next unless same.size == 1
                    id = table_lines[same[0].line]?.try(&.[0]) || next
                    next if came_in && !came_in.includes?(id)
                    "#{name}#{TableNames::SEPARATOR}#{id}"
                  end
          row = ref.line - 1
          line = lines[row]? || next
          # Between the quote's marks: `start` is the opening one, `stop`
          # one past the closing one.
          lines[row] = line[0, ref.start + 1] + quote + line[(ref.stop - 1)..]
          changed = true
        end
        changed ? lines.join('\n') : nil
      end

      # `body` with each step's unpinned table name pinned to the line id
      # of the one heading it finds, or nil when there is none to pin.
      # Invisible and convergent, as link binding is: a pinned name stays.
      #
      # Unless the person retyped it. `saved` is the text the edit began
      # from: a pinned quote that is not in it, and whose name is not its
      # heading's, is pinned again by the name as typed, or loses the id
      # when that name finds no one heading. An id no heading has stays
      # when its name finds nothing either, so that `.resync` can give the
      # step a heading made again under that name (AC 2).
      #
      # A name the recipe makes itself gets no id and keeps none (`MadeNames`).
      def self.bind(notes : Notes, body : String, format : String = FORMAT, note_id : Int64? = nil,
                    saved : String? = nil) : String?
        vocabulary = Vocabulary.of(notes)
        made = MadeNames.of(notes, body, format, vocabulary, note_id)
        lines = body.split('\n')
        changed = false
        refs(body, format, vocabulary, note_id).reverse_each do |ref|
          name, pinned = TableNames.split(ref.text)
          own = MadeNames.includes?(made, ref.note, [name])
          next if pinned && !own && (saved.nil? || saved.includes?(%("#{ref.text}")))
          table_lines = TableNames.lines_of(notes, ref.note)
          # Only a name exactly one heading carries: `heading` is set then.
          heading = TableNames.find(table_lines, name).heading
          id = heading.try { |found| table_lines[found.line]?.try(&.[0]) } unless own
          if pinned && !own
            was = TableNames.find(table_lines, ref.text).heading
            next if was.nil? || (was.name.compare(name, case_insensitive: true) == 0 && table_lines[was.line]?.try(&.[0]) == pinned)
          end
          quote = id ? "#{name}#{TableNames::SEPARATOR}#{id}" : name
          next if quote == ref.text
          row = ref.line - 1
          line = lines[row]? || next
          # Between the quote's marks, as `.resync` writes it.
          lines[row] = line[0, ref.start + 1] + quote + line[(ref.stop - 1)..]
          changed = true
        end
        changed ? lines.join('\n') : nil
      end
    end
  end
end
