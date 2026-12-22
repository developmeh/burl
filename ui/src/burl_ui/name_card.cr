require "burl-recipe"

module Burl
  module UI
    # The words of the card a name in a recipe shows (plan 430, slice
    # NAMES; frames names-03 to names-08): what it is and which line sets
    # it, what it holds, and where that was read. It draws nothing.
    # Each of `rows` is its cells, which the drawing lines up in columns.
    record NameCard, name : String, detail : String, rows : Array(Array(String)), footer : Array(String) do
      # Where the values were read, as the card's last line says it.
      record From, text : String do
        def self.preview(time : String) : From
          new("from the preview, #{time}")
        end

        def self.before_change : From
          new("from before your last change")
        end

        def self.run : From
          new("from this run")
        end
      end

      # The most items of a list, or cells of a row in it, a card shows.
      ITEMS = 3

      # A part of a task and its plural. With one project the card shows
      # `project`, with several `projects`.
      PLURALS = {"project" => "projects", "context" => "contexts"}

      # The card for the name at `place`. `known` is what the last pass read
      # for it, nil when it read nothing. `step` is the text of the step
      # that sets it, and `marked` the marked line the pass stopped at, if
      # that is above the step. The block gives a note's title.
      def self.of(place : BurlRecipe::Names::Place, known : BurlRecipe::Run::Known?, from : From,
                  *, step : String, marked : Int32?, &title : Int64 -> String) : NameCard
        value = known.try(&.value)
        if place.slot
          return new(place.name, "#{kind_words(place.kind)}, a slot of this verb", [["given by the step that calls it"]], [] of String)
        end
        if place.bound.zero?
          return new(place.name, "a date word", [[value.is_a?(String) ? value : "counting..."]], [] of String)
        end
        detail = "#{value ? value_words(value, place.kind) : kind_words(place.kind)}, set on line #{place.bound}"
        return new(place.name, detail, value_rows(value, place.bound, step, title), [from.text]) if value
        new(place.name, detail, [[no_value(known, marked)]], [] of String)
      end

      private def self.no_value(known : BurlRecipe::Run::Known?, marked : Int32?) : String
        if known
          return known.reason || "known once line #{known.waits_on || known.line} has run"
        end
        marked ? "not read: line #{marked} has a problem" : "counting..."
      end

      # "3 tasks", "no tasks", or the kind's own words for one thing.
      private def self.value_words(value : BurlRecipe::Run::Value, kind : BurlRecipe::Kind) : String
        return kind_words(kind) unless value.is_a?(BurlRecipe::SetValue)
        value.count.zero? ? "no #{value.item_word}s" : value.noun
      end

      # "a task", "an attachment", "tasks", "text".
      private def self.kind_words(kind : BurlRecipe::Kind) : String
        word = kind.to_s.downcase
        return word if kind.text? || word.ends_with?('s')
        "#{word.starts_with?(/[aeiou]/) ? "an" : "a"} #{word}"
      end

      private def self.value_rows(value : BurlRecipe::Run::Value, line : Int32, step : String, title : Int64 -> String) : Array(Array(String))
        case value
        when BurlRecipe::SetValue
          return [["line #{line} found nothing:"], [step]] if value.count.zero?
          list_rows(value)
        when BurlRecipe::Task
          task_rows(value, title)
        when BurlRecipe::Row
          value.cells.map { |column, cell| [column, or_empty(cell)] }
        when BurlRecipe::Run::Attached
          [["#{value.filename} on #{title.call(value.note)}"]]
        when Int64
          [[title.call(value)]]
        else
          [[or_empty(value.to_s)]]
        end
      end

      private def self.list_rows(value : BurlRecipe::SetValue) : Array(Array(String))
        items = case value
                when BurlRecipe::Tasks then value.items.first(ITEMS).map { |task| task_cells(task) }
                when BurlRecipe::Rows  then value.items.first(ITEMS).map(&.cells.values.first(ITEMS))
                else                        value.labels(ITEMS).map { |label| [label] }
                end
        rows = items.map_with_index(1) { |cells, k| [k.to_s] + cells }
        rows << ["", "and #{value.count - ITEMS} more"] if value.count > ITEMS
        rows
      end

      private def self.task_cells(task : BurlRecipe::Task) : Array(String)
        words = BurlRecipe::TaskSets.part(task, "words")
        due = BurlRecipe::TaskSets.part(task, "due")
        [words.empty? ? task.text : words, due.empty? ? "" : "due #{due}"]
      end

      # A task's parts in the order `TaskSets::PARTS` declares them, then
      # the note it is in. Of a part and its plural, one is shown.
      private def self.task_rows(task : BurlRecipe::Task, title : Int64 -> String) : Array(Array(String))
        left_out = PLURALS.map do |one, several|
          BurlRecipe::TaskSets.part(task, several).includes?(", ") ? one : several
        end
        rows = (BurlRecipe::TaskSets::PARTS - left_out).map { |part| [part, or_empty(BurlRecipe::TaskSets.part(task, part))] }
        rows << ["note", title.call(task.note)]
      end

      private def self.or_empty(text : String) : String
        text.empty? ? "empty" : text
      end
    end
  end
end
