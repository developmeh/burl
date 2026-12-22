require "burl-md"
require "../markdown_tasks"

module Burl
  module Recipe
    class Run
      class VerbsHost
        # A note's lines, and what is on them, as a search reads it.
        private class Looked
          getter note : Note
          getter ids : Array(String)
          getter lines : Array(String)

          def initialize(@note : Note, blocks : Array(Blocks::Block))
            @ids = blocks.map(&.stable_id)
            @lines = blocks.map(&.text)
          end

          # What a markdown note holds. Another format holds lines alone.
          getter things : Array(BurlMd::Thing) do
            note.format == Tasks::MARKDOWN_FORMAT ? BurlMd.outline(lines.join('\n')) : bare_lines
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
            case note.format
            when Tasks::FORMAT
              lines.each_with_index { |raw, n| BurlRecipe::TaskSets.task(note.id, raw).try { |task| found[n] = task } }
            when Tasks::MARKDOWN_FORMAT
              MarkdownTasks.scan(lines.join('\n')).each do |item|
                said = item.after_sentinel.lstrip
                said = "x #{said}" if item.checked && !said.starts_with?("x ")
                BurlRecipe::TaskSets.task(note.id, said).try { |task| found[item.line] = task }
              end
            end
            found
          end
        end

        # What the words or the query of a place find, in the note's order.
        def find(ask : BurlRecipe::Run::Ask) : Array(BurlRecipe::Run::Spot)
          looked = look(ask.note)
          if query = ask.query
            by_query(looked, query, ask.days)
          else
            by_words(looked, ask)
          end
        end

        # Where the thing a name holds is now, found by its line's id. A
        # task is found by its line as it was read, as the task verbs find
        # one.
        def spot(value : BurlRecipe::Run::Value) : BurlRecipe::Run::Spot
          note, type, name = held(value)
          looked = look(note)
          at = if value.is_a?(BurlRecipe::Task)
                 looked.lines.index(value.line)
               else
                 looked.ids.index(held_line(value))
               end
          kind = thing_kind(type)
          found = at.try { |n| looked.things.find { |thing| thing.line == n && thing.kind == kind } }
          return place(looked, found, type) if found
          raise BurlRecipe::Refused.new("the #{type == "code" ? "code block" : type} #{name} is no longer in #{looked.note.title}")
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
          found = @notes.find(note) || raise BurlRecipe::Refused.new("No note with id #{note}")
          Looked.new(found, @notes.blocks.of(note))
        end

        # A query as the note's format reads it (SPEC 2): markdown's types and
        # nesting, task search in a todo.txt note, a glob over each line of
        # any other.
        private def by_query(looked : Looked, query : BurlRecipe::Filled, days : Hash(String, String)) : Array(BurlRecipe::Run::Spot)
          case looked.note.format
          when Tasks::FORMAT
            matched(looked, query, days).map { |thing| place(looked, thing, "task") }
          when Tasks::MARKDOWN_FORMAT
            parts = BurlRecipe::Query.read(query)
            raise BurlRecipe::Refused.new(parts) if parts.is_a?(String)
            type = parts.last.type
            candidates(looked, type)
              .select { |thing| reads?(looked, parts.last, thing) && under?(looked, parts[0...-1], thing, parts.last.direct) }
              .map { |thing| place(looked, thing, type) }
          else
            glob = query.glob
            looked.things.select { |thing| glob.matches?(thing.text) }.map { |thing| place(looked, thing, "line") }
          end
        end

        private def by_words(looked : Looked, ask : BurlRecipe::Run::Ask) : Array(BurlRecipe::Run::Spot)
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
          found.map { |thing| place(looked, thing, type) }
        end

        # Every thing of `type` in the note. Raises `Refused` for a type the
        # note's format has not got, which is not the same as finding none.
        private def candidates(looked : Looked, type : String) : Array(BurlMd::Thing)
          format = looked.note.format
          markdown = format == Tasks::MARKDOWN_FORMAT
          missing = case type
                    when "line"               then nil
                    when "task"               then markdown || format == Tasks::FORMAT ? nil : "tasks"
                    when "note", "attachment" then raise BurlRecipe::Refused.new(BurlRecipe::Places::NOT_A_PLACE)
                    when "table"              then markdown ? nil : "tables"
                    when "code"               then markdown ? nil : "code blocks"
                    else                           markdown ? nil : "headings"
                    end
          if missing
            wanted = type == "task" ? "todo.txt or markdown" : "markdown"
            raise BurlRecipe::Refused.new("#{looked.note.title} is not a #{wanted} note, so it has no #{missing}")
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
            closed = last > thing.line && looked.lines[last].matches?(/\A {0,3}(?:`{3,}|~{3,})\s*\z/)
            inside = (thing.line + 1)..(closed ? last - 1 : last)
          in .line?
          end
          BurlRecipe::Run::Spot.new(looked.note.id, BurlRecipe::Places.kind(type), looked.ids[thing.line],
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
