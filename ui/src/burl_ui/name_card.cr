require "burl-recipe"

module Burl
  module UI
    # The words of the card a name in a recipe shows (plan 430, slice
    # NAMES; frames names-03 to names-08): what it is and which line sets
    # it, what it holds, and where that was read. It draws nothing.
    # Each of `rows` is its cells, which the drawing lines up in columns.
    struct NameCard
      getter name : String
      getter detail : String
      getter rows : Array(Array(String))
      getter footer : Array(String)

      def initialize(@name : String, @detail : String, @rows : Array(Array(String)), @footer : Array(String))
      end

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

        def self.read(time : String) : From
          new("read just now, #{time}")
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
      # that is above the step. `failed` is whether that pass could not run,
      # `paused` whether a run is paused, when no pass starts, and `read`
      # whether a pass has read the note as it is.
      def self.of(place : BurlRecipe::Names::Place, known : BurlRecipe::Run::Known?, from : From,
                  *, step : String, marked : Int32?, failed : Bool = false,
                  paused : Bool = false, read : Bool = false,
                  call : BurlRecipe::Run::FirstCall? = nil) : NameCard
        value = known.try(&.value)
        if place.slot
          return new(place.name, "#{BurlRecipe::Linter.a(place.kind)}, a slot of this verb", [["given by the step that calls it"]], [] of String)
        end
        if place.column
          return new(place.name, "a column, named on line #{place.bound}", [["filled in from each row"]], [] of String)
        end
        if place.verb && !place.bound.zero? && known.nil?
          return new(place.name, "#{BurlRecipe::Linter.a(place.kind)}, set on line #{place.bound}", [["known when a step calls this verb"]], [] of String)
        end
        if place.bound.zero?
          return new(place.name, "a date word", [[value.is_a?(String) ? value : no_value(known, nil, failed, paused, read)]], [] of String)
        end
        detail = "#{value ? value_words(value, place.kind) : BurlRecipe::Linter.a(place.kind)}, set on line #{place.bound}"
        return new(place.name, detail, value_rows(value, known.try(&.fields) || [] of {String, String}, place.bound, step), footer(from, call)) if value
        new(place.name, detail, [[no_value(known, marked, failed, paused, read)]], [] of String)
      end

      # Which call of a verb the value is from, when more than one sets the
      # name or how many do is not counted (0), above where it was read.
      private def self.footer(from : From, call : BurlRecipe::Run::FirstCall?) : Array(String)
        return [from.text] unless call && call.calls != 1
        which = call.calls.zero? ? "the first call" : "call #{call.call} of #{call.calls}"
        given = call.given.try { |name, label| ", where #{name} is #{label}" }
        ["#{which}#{given}", from.text]
      end

      # `counting...` only while a pass is due or running: nothing else would
      # ever take those words away.
      private def self.no_value(known : BurlRecipe::Run::Known?, marked : Int32?, failed : Bool,
                                paused : Bool, read : Bool) : String
        if known
          return known.reason || "known once line #{known.waits_on || known.line} has run"
        end
        return "the preview could not run" if failed
        return "not read: line #{marked} has a problem" if marked
        return "the preview did not read it" if read
        paused ? "not read while a run is paused" : "counting..."
      end

      # "3 tasks", "no tasks", or the kind's own words for one thing.
      private def self.value_words(value : BurlRecipe::Run::Value, kind : BurlRecipe::Kind) : String
        return BurlRecipe::Linter.a(kind) unless value.is_a?(BurlRecipe::SetValue)
        value.count.zero? ? "no #{value.item_word}s" : value.noun
      end

      private def self.value_rows(value : BurlRecipe::Run::Value, fields : Array({String, String}), line : Int32, step : String) : Array(Array(String))
        case value
        when BurlRecipe::SetValue
          value.count.zero? ? [["line #{line} found nothing:"], [step]] : list_rows(value)
        when String
          [[or_empty(value)]]
        else
          field_rows(fields)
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

      # One item's fields, each once: of a field and its plural, the one
      # that says it all. A text of several lines, as a code block's, shows
      # its first.
      private def self.field_rows(fields : Array({String, String})) : Array(Array(String))
        named = fields.to_h
        left_out = PLURALS.compact_map do |one, several|
          next unless named.has_key?(one) && (all = named[several]?)
          all.includes?(", ") ? one : several
        end
        fields.reject { |field, _| left_out.includes?(field) }.map { |field, text| [field, or_empty(first_line(text))] }
      end

      private def self.first_line(text : String) : String
        text.includes?('\n') ? "#{text.each_line.first} ..." : text
      end

      private def self.or_empty(text : String) : String
        text.empty? ? "empty" : text
      end
    end
  end
end
