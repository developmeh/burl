require "burl-md"
require "../markdown_tasks"

module Burl
  module Recipe
    class Run
      class VerbsHost
        # A note's lines, and what is on them, as a search reads it.
        private class Looked
          getter id : Int64
          getter title : String
          getter format : String
          getter ids = [] of String
          getter lines = [] of String

          def initialize(@id : Int64, @title : String, @format : String)
          end

          def markdown? : Bool
            format == Tasks::MARKDOWN_FORMAT
          end

          # What a markdown note holds. Another format holds lines alone.
          getter things : Array(BurlMd::Thing) do
            markdown? ? BurlMd.outline(lines.join('\n')) : bare_lines
          end

          private def bare_lines : Array(BurlMd::Thing)
            lines.each_with_index.reject { |(text, _)| text.blank? }.map do |(text, n)|
              BurlMd::Thing.new(BurlMd::Thing::Kind::Line, n, n, text, [] of BurlMd::Thing)
            end.to_a
          end

          # The tasks by line: a todo.txt note's lines, or a markdown note's
          # checkboxes, each read as the todo.txt line it says.
          getter tasks : Hash(Int32, BurlRecipe::Task) do
            found = {} of Int32 => BurlRecipe::Task
            case format
            when Tasks::FORMAT
              lines.each_with_index { |raw, n| BurlRecipe::TaskSets.task(id, raw, ids[n]).try { |task| found[n] = task } }
            when Tasks::MARKDOWN_FORMAT
              body = lines.join('\n')
              # A question's options are its answer, and no tasks.
              options = Verbs::QuestionsKept.marked?(body) ? Tasks.answer_lines(body) : Set(Int32).new
              MarkdownTasks.scan(body).each do |item|
                next if options.includes?(item.line)
                said = item.after_sentinel.lstrip
                said = "x #{said}" if item.checked && !said.starts_with?("x ")
                depth = item.parent_line.try { |over| found[over]?.try(&.depth.succ) } || 0
                BurlRecipe::TaskSets.checkbox(id, lines[item.line], said, depth, ids[item.line]).try { |task| found[item.line] = task }
              end
            end
            found
          end

          # Each table by the line it starts on.
          getter tables : Hash(Int32, BurlMd::Table) do
            BurlMd.tables(lines.join('\n')).to_h { |table| {table.line, table} }
          end
        end

        # What the words or the query of a place find, in the note's order.
        def find(ask : BurlRecipe::Run::Ask) : Array(BurlRecipe::Run::Spot)
          looked = look(ask.note)
          type, found = matches(looked, ask)
          found.map { |thing| place(looked, thing, type) }
        end

        # What a step can remember of a place: the first line of each table or
        # code block it finds, and the headings its words name, outermost first.
        record Remembers, things : Array(String), headings : Array(String)

        # The same for the place of `ask`, whose names are typed in full. Nil
        # when it finds nothing, when a name is two headings', and in a note
        # that has no headings. Tasks and lines change every day, so for those
        # it is the heading alone, though there is nothing under it.
        def remembers(ask : BurlRecipe::Run::Ask) : Remembers?
          looked = look(ask.note)
          return nil unless looked.markdown?
          type, chains, things = ask.query ? remembered_query(looked, ask) : remembered_words(looked, ask)
          return nil unless chains.uniq!.size == 1
          Remembers.new(type.in?("table", "code") ? things.map { |thing| looked.ids[thing.line] } : [] of String,
            chains[0].map { |line| looked.ids[line] })
        rescue BurlRecipe::Refused
          nil
        end

        private def remembered_words(looked : Looked, ask : BurlRecipe::Run::Ask) : {String, Array(Array(Int32)), Array(BurlMd::Thing)}
          type, found = by_words(looked, ask)
          named = type.in?("table", "code") ? found.compact_map(&.above.first?) : found
          {type, named.map { |heading| [heading.line] }, found}
        end

        private def remembered_query(looked : Looked, ask : BurlRecipe::Run::Ask) : {String, Array(Array(Int32)), Array(BurlMd::Thing)}
          parts = BurlRecipe::Query.read(ask.query.not_nil!)
          raise BurlRecipe::Refused.new(parts) if parts.is_a?(String)
          type = parts.last.type
          parts = parts[0...-1] if type.in?("line", "task")
          raise BurlRecipe::Refused.new(BurlRecipe::Places::NOT_A_PLACE) if parts.empty?
          last = parts.last
          found = candidates(looked, last.type).select { |thing| reads?(looked, last, thing) }
          chains = [] of Array(Int32)
          found.select! do |thing|
            chain = chain(looked, parts[0...-1], thing, last.direct) || next false
            chain << thing.line if thing.kind.heading?
            chains << chain
          end
          {type, chains, found}
        end

        # The headings `parts` name above `thing`, by line, outermost first, as
        # `#under?` finds them. Nil when it is not under them.
        private def chain(looked : Looked, parts : Array(BurlRecipe::Query::Part), thing : BurlMd::Thing, direct : Bool) : Array(Int32)?
          part = parts.last? || return [] of Int32
          (direct ? thing.above.first(1) : thing.above).each do |heading|
            next unless (part.type == "heading" || heading.level == part.type[1].to_i) && reads?(looked, part, heading)
            over = chain(looked, parts[0...-1], heading, part.direct) || next
            return over << heading.line
          end
          nil
        end

        # A heading as a query names it, and the ids of those above it, the
        # nearest first.
        record HeadingAt, level : Int32, words : String, above : Array(String)

        # Each heading of `note`, by its line's id.
        def headings(note : Int64) : Hash(String, HeadingAt)
          looked = look(note)
          looked.things.select(&.kind.heading?).to_h do |thing|
            {looked.ids[thing.line], HeadingAt.new(thing.level, thing.text, thing.above.map { |over| looked.ids[over.line] })}
          end
        end

        # The ids of what the words of `ask` find now, however many headings have
        # the name: each table or code block, and each heading that is named.
        def finds(ask : BurlRecipe::Run::Ask) : Set(String)
          looked = look(ask.note)
          return Set(String).new unless looked.markdown?
          _, chains, things = ask.query ? remembered_query(looked, ask) : remembered_words(looked, ask)
          (things.map(&.line) + chains.compact_map(&.last?)).map { |line| looked.ids[line] }.to_set
        rescue BurlRecipe::Refused
          Set(String).new
        end

        # The words of the heading over line `id` of `note`, or of the heading
        # it is. Empty when no heading is over it, and nil when it is gone.
        def heading_of(note : Int64, id : String) : String?
          looked = look(note)
          line = looked.ids.index(id) || return nil
          thing = looked.things.find { |one| one.line == line && !one.kind.line? } || return nil
          thing.kind.heading? ? thing.text : thing.above.first?.try(&.text) || ""
        end

        # What `Find` gives for each of `notes`, as lists. The notes' lines
        # are one read, however many notes there are.
        def things(notes : Array(Int64), ask : BurlRecipe::Run::Ask) : Hash(Int64, BurlRecipe::Run::Value)
          given = {} of Int64 => BurlRecipe::Run::Value
          look(notes).each do |looked|
            type, found = matches(looked, ask)
            next if found.empty?
            given[looked.id] = items(looked, found, type)
          end
          given
        end

        # The notes that link to `note`, as the backlinks panel has them,
        # without those in Deleted and smart views, which are no notes of a
        # list.
        def linking(note : Int64) : BurlRecipe::Notes
          found = @notes.backlinks(note).reject { |n| n.deleted? || n.format == Note::VIEW_FORMAT }
          BurlRecipe::Notes.new(found.sort_by { |n| {n.title, n.stable_id} }.map do |n|
            BurlRecipe::NoteItem.new(n.id, n.title, n.archived?, n.format, false)
          end)
        end

        # `#children` leaves two notes with one sort_key in row id order,
        # which differs between copies of a notebook.
        def placed(parent : Int64) : BurlRecipe::Notes
          found = @notes.children(parent).sort_by { |n| {n.sort_key, n.stable_id} }
          BurlRecipe::Notes.new(found.map { |n| BurlRecipe::NoteItem.new(n.id, n.title, n.archived?, n.format, n.deleted?) })
        end

        # Each note of `ids`, in their order, by one query.
        def notes(ids : Array(Int64)) : BurlRecipe::Notes
          found = {} of Int64 => BurlRecipe::NoteItem
          @notes.session.query(<<-SQL, ids.to_json) do |rs|
            SELECT id, title, archived, format, deleted FROM notes WHERE id IN (SELECT value FROM json_each(?))
            SQL
            rs.each do
              id, title, archived, format, deleted = rs.read(Int64, String, Int64, String, Int64)
              found[id] = BurlRecipe::NoteItem.new(id, title, archived != 0, format, deleted != 0)
            end
          end
          BurlRecipe::Notes.new(ids.map { |id| found[id]? || raise BurlRecipe::Refused.new("No note with id #{id}") })
        end

        # `found` as the list a name holds: headings, lines, code blocks,
        # tasks, or the rows of every table there, in one list.
        private def items(looked : Looked, found : Array(BurlMd::Thing), type : String) : BurlRecipe::Run::Value
          case type
          when "table"
            rows = [] of BurlRecipe::Run::Value
            found.each { |thing| looked.tables[thing.line]?.try { |table| rows << table_as_rows(table, looked) } }
            BurlRecipe::Run.joined(rows) || BurlRecipe::Run.nothing(BurlRecipe::Kind::Rows)
          when "code"
            BurlRecipe::Codes.new(found.map { |t| BurlRecipe::CodeItem.new(looked.id, looked.ids[t.line], t.language, t.text) })
          when "line"
            BurlRecipe::Lines.new(found.map { |t| BurlRecipe::LineItem.new(looked.id, looked.ids[t.line], t.text) })
          when "task"
            BurlRecipe::Tasks.new(found.map { |t| looked.tasks[t.line] })
          else
            BurlRecipe::Headings.new(found.map { |t| BurlRecipe::HeadingItem.new(looked.id, looked.ids[t.line], t.text, t.level) })
          end
        end

        # The type a place asks for in this note, and the things it finds.
        private def matches(looked : Looked, ask : BurlRecipe::Run::Ask) : {String, Array(BurlMd::Thing)}
          query = ask.query
          query ? by_query(looked, query, ask.days) : by_words(looked, ask)
        end

        # Where the thing a name holds is now, found by its line's id. A
        # task is found by its line as it was read, as the task verbs find
        # one.
        def spot(value : BurlRecipe::Run::Value) : BurlRecipe::Run::Spot
          spots([value])[0]
        end

        # The same for each of `values`, whose notes are read once.
        def spots(values : Array(BurlRecipe::Run::Value)) : Array(BurlRecipe::Run::Spot)
          read = look(values.map { |value| held(value)[0] }.uniq!).to_h { |looked| {looked.id, looked} }
          values.map { |value| spot(value, read[held(value)[0]]) }
        end

        private def spot(value : BurlRecipe::Run::Value, looked : Looked) : BurlRecipe::Run::Spot
          _, type, name = held(value)
          at = if value.is_a?(BurlRecipe::Task)
                 value.id.try { |line_id| looked.ids.index(line_id) } || looked.lines.index(value.line)
               else
                 looked.ids.index(held_line(value))
               end
          kind = thing_kind(type)
          found = at.try { |n| looked.things.find { |thing| thing.line == n && thing.kind == kind } }
          return place(looked, found, type) if found
          raise BurlRecipe::NotThere.new("the #{type == "code" ? "code block" : type} #{name} is no longer in #{looked.title}")
        end

        private def held(value : BurlRecipe::Run::Value) : {Int64, String, String}
          case value
          when BurlRecipe::HeadingItem then {value.note, "heading", value.words}
          when BurlRecipe::LineItem    then {value.note, "line", value.text}
          when BurlRecipe::CodeItem    then {value.note, "code", value.text.each_line.first? || value.language}
          when BurlRecipe::Task        then {value.note, "task", value.text}
          else                              raise BurlRecipe::Refused.new(BurlRecipe::Places::NOT_A_PLACE)
          end
        end

        private def held_line(value : BurlRecipe::Run::Value) : String
          case value
          when BurlRecipe::HeadingItem, BurlRecipe::LineItem, BurlRecipe::CodeItem then value.line
          else                                                                          ""
          end
        end

        private def look(note : Int64) : Looked
          look([note])[0]
        end

        # Each of `notes`, in order, with its lines: two queries for all of
        # them. Raises `Refused` for a note that is gone.
        private def look(notes : Array(Int64)) : Array(Looked)
          wanted = notes
          found = {} of Int64 => Looked
          @notes.session.query(<<-SQL, wanted.to_json) do |rs|
            SELECT id, title, format FROM notes WHERE id IN (SELECT value FROM json_each(?))
            SQL
            rs.each { id = rs.read(Int64); found[id] = Looked.new(id, rs.read(String), rs.read(String)) }
          end
          # A list call's notes are ahead of the file (`Verbs::Pages`).
          @notes.pages.try do |pages|
            notes = notes.reject do |id|
              page = pages.lines?(id) || next false
              looked = found[id]? || next true
              next true unless looked.lines.empty?
              page.each { |(own, text)| looked.ids << (own || ""); looked.lines << text }
              true
            end
          end
          @notes.blocks.of(notes).each do |block|
            looked = found[block.note_id]? || next
            looked.ids << block.stable_id
            looked.lines << block.text
          end
          wanted.map { |id| found[id]? || raise BurlRecipe::Refused.new("No note with id #{id}") }
        end

        # A query as the note's format reads it (SPEC 2): markdown's types and
        # nesting, task search in a todo.txt note, a glob over each line of
        # any other.
        private def by_query(looked : Looked, query : BurlRecipe::Filled, days : Hash(String, String)) : {String, Array(BurlMd::Thing)}
          case looked.format
          when Tasks::FORMAT
            {"task", matched(looked, query, days)}
          when Tasks::MARKDOWN_FORMAT
            parts = BurlRecipe::Query.read(query)
            raise BurlRecipe::Refused.new(parts) if parts.is_a?(String)
            type = parts.last.type
            found = candidates(looked, type).select do |thing|
              reads?(looked, parts.last, thing) && under?(looked, parts[0...-1], thing, parts.last.direct)
            end
            {type, found}
          else
            glob = query.glob
            {"line", looked.things.select { |thing| glob.matches?(thing.text) }}
          end
        end

        private def by_words(looked : Looked, ask : BurlRecipe::Run::Ask) : {String, Array(BurlMd::Thing)}
          type = ask.type || raise BurlRecipe::Refused.new(BurlRecipe::Places::NOT_A_PLACE)
          words = ask.words
          found = if words.nil?
                    candidates(looked, type)
                  elsif ask.how == "matching"
                    # For the reason a note with no tasks gives.
                    candidates(looked, type)
                    matched(looked, words, ask.days)
                  elsif ask.how == "like"
                    glob = words.glob
                    candidates(looked, type).select { |thing| glob.matches?(named_by(looked, type, thing)) }
                  else
                    candidates(looked, type).select { |thing| named_by(looked, type, thing).compare(words.text, case_insensitive: true) == 0 }
                  end
          {type, found}
        end

        # Every thing of `type` in the note. Raises `Refused` for a type the
        # note's format has not got, which is not the same as finding none.
        private def candidates(looked : Looked, type : String) : Array(BurlMd::Thing)
          raise BurlRecipe::Refused.new(BurlRecipe::Places::NOT_A_PLACE) if type.in?("note", "attachment")
          if missing = BurlRecipe::Places.missing(type, looked.format)
            wanted = type == "task" ? "todo.txt or markdown" : "markdown"
            raise BurlRecipe::Refused.new("#{looked.title} is not a #{wanted} note, so it has no #{missing}")
          end
          kind = thing_kind(type)
          level = type.size == 2 ? type[1].to_i? : nil
          looked.things.select do |thing|
            thing.kind == kind && (level.nil? || thing.level == level) && (type != "task" || looked.tasks.has_key?(thing.line))
          end
        end

        private def thing_kind(type : String) : BurlMd::Thing::Kind
          case type
          when "table"        then BurlMd::Thing::Kind::Table
          when "code"         then BurlMd::Thing::Kind::Code
          when "line", "task" then BurlMd::Thing::Kind::Line
          else                     BurlMd::Thing::Kind::Heading
          end
        end

        # The words `named` and `like` read: a table's and a code block's are
        # the heading's above it.
        private def named_by(looked : Looked, type : String, thing : BurlMd::Thing) : String
          case type
          when "table", "code" then thing.above.first?.try(&.text) || ""
          when "task"          then looked.tasks[thing.line]?.try(&.text) || ""
          else                      thing.text
          end
        end

        # Whether a query's part reads `thing`, whose type is already right.
        # Brackets after `code` are its language.
        private def reads?(looked : Looked, part : BurlRecipe::Query::Part, thing : BurlMd::Thing) : Bool
          pattern = part.pattern || return true
          pattern.glob.matches?(part.type == "code" ? thing.language : named_by(looked, part.type, thing))
        end

        # Whether `thing` is under the headings `parts` name, the last of
        # them directly when `direct`: no other heading stands between.
        private def under?(looked : Looked, parts : Array(BurlRecipe::Query::Part), thing : BurlMd::Thing, direct : Bool) : Bool
          part = parts.last? || return true
          above = direct ? thing.above.first(1) : thing.above
          above.any? do |heading|
            (part.type == "heading" || heading.level == part.type[1].to_i) &&
              reads?(looked, part, heading) && under?(looked, parts[0...-1], heading, part.direct)
          end
        end

        # The lines whose task a query matches. A value's words are looked
        # for in the task's text.
        private def matched(looked : Looked, query : BurlRecipe::Filled, days : Hash(String, String)) : Array(BurlMd::Thing)
          typed, words = query.query
          typed = BurlRecipe::TaskSets.dated(typed, days)
          looked.things.select do |thing|
            next false unless thing.kind.line?
            task = looked.tasks[thing.line]? || next false
            next false unless BurlRecipe::TaskSets.says?(task, words)
            typed.empty? || !matching(BurlRecipe::Tasks.new([task]), typed, days["today"]? || "").items.empty?
          end
        end

        # `thing` as a step is given it: its lines, a heading's section
        # among them, less the blank lines at its end, and what is inside.
        private def place(looked : Looked, thing : BurlMd::Thing, type : String) : BurlRecipe::Run::Spot
          last = thing.last
          inside = thing.line..last
          case thing.kind
          in .heading?
            under = looked.things.reverse_each.find(&.above.any?(&.line.== thing.line))
            last = under.last if under
            inside = (thing.last + 1)..last
          in .table?
            inside = (thing.line + 2)..last
          in .code?
            fenced = BurlMd::Outline.fenced?(looked.lines[thing.line])
            closed = fenced && last > thing.line && looked.lines[last].matches?(/\A {0,3}(?:`{3,}|~{3,})\s*\z/)
            inside = (fenced ? thing.line + 1 : thing.line)..(closed ? last - 1 : last)
          in .line?
          end
          BurlRecipe::Run::Spot.new(looked.id, BurlRecipe::Places.kind(type), looked.ids[thing.line],
            looked.ids[thing.line..last], inside.map { |n| looked.ids[n] })
        end

        # The text inside a heading, as `heading.text` gives it.
        private def heading_text(heading : BurlRecipe::HeadingItem) : String
          inside = spot(heading).inside.to_set
          @notes.blocks.of(heading.note).select { |block| inside.includes?(block.stable_id) }.join('\n', &.text)
        end
      end
    end
  end
end
