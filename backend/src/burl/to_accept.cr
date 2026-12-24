require "./notes"
require "./recipe"

module Burl
  # What waits for an accept on this machine, for the bell to list: notes
  # whose guidance is not accepted here, recipes that would start by
  # themselves and are not accepted here, and due todo.txt lines that wait
  # for a press. It decides nothing about what counts: the guidance set is
  # the tree's, a recipe is asked through `Recipe::Acceptance#accepted?`
  # and a line through `Recipe::TodoLines#yours?`. It writes nothing.
  #
  # A row is a note's title and one word of burl's. The title is text from
  # the file, so it is cut, and its control, format and line or paragraph
  # separator characters become spaces.
  module ToAccept
    TITLE_MAX = 60
    UNTITLED  = "(untitled)"

    # `open` is the note a press on the row shows: the note itself, or for
    # dated lines the first note that holds one.
    record Row, note : Int64, stable_id : String, title : String, word : String, open : Int64

    record List, guidance : Array(Row), recipes : Array(Row), lines : Array(Row) do
      # How many rows wait; the lines that wait under one recipe are one.
      def count : Int32
        guidance.size + recipes.size + lines.size
      end
    end

    # `guided` is the notes whose own guidance is not accepted here, as
    # the tree marks them. A note in Archive or Deleted is on no list, and
    # nor is a recipe that only runs by hand: it asks when it is run.
    def self.read(notes : Notes, guided : Set(Int64), acceptance : Recipe::Acceptance, today : String) : List
      all = notes.all
      place = Place.new(all)
      guidance = all.select { |note| guided.includes?(note.id) && !note.read_only? }
      recipes = Recipe::Schedule.unaccepted(notes, acceptance)
      List.new(
        place.sorted(guidance).map { |note| row(note, "", note.id) },
        place.sorted(recipes).map { |note| row(note, scheduled?(note) ? "schedule" : "trigger", note.id) },
        waiting_lines(notes, acceptance, today, place))
    end

    def self.title(text : String) : String
      text = text.scrub
      text = text[0, TITLE_MAX - 3] + "..." if text.size > TITLE_MAX
      text = text.gsub(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/, " ").strip
      text.empty? ? UNTITLED : text
    end

    private def self.row(note : Note, word : String, open : Int64) : Row
      Row.new(note.id, note.stable_id, title(note.title), word, open)
    end

    private def self.scheduled?(note : Note) : Bool
      !BurlRecipe::Schedule.rule_of(BurlRecipe::Parser.note(note.body)).nil?
    end

    # The due lines no person here wrote, counted under the recipe each
    # links; only an accepted recipe has any (`TodoSchedule.due_lines`).
    private def self.waiting_lines(notes : Notes, acceptance : Recipe::Acceptance, today : String, place : Place) : Array(Row)
      held = {} of Int64 => {Note, Int32, Note}
      Recipe::TodoSchedule.due_lines(notes, acceptance, today).each do |entry|
        next if acceptance.lines.yours?(entry.id, entry.text)
        was = held[entry.recipe.id]?
        held[entry.recipe.id] = {entry.recipe, (was ? was[1] : 0) + 1, was ? was[2] : entry.note}
      end
      place.sorted(held.values.map(&.[0])).map do |recipe|
        _, count, first = held[recipe.id]
        row(recipe, count == 1 ? "1 line waits" : "#{count} lines wait", first.id)
      end
    end

    # The tree's order from one read of the notes: a note's place is the
    # sort keys from its root down to it.
    private class Place
      def initialize(notes : Array(Note))
        @by_id = {} of Int64 => Note
        notes.each { |note| @by_id[note.id] = note }
        @paths = {} of Int64 => Array(String)
      end

      def sorted(notes : Array(Note)) : Array(Note)
        notes.sort_by { |note| path(note.id, 0) }
      end

      private def path(id : Int64, depth : Int32) : Array(String)
        @paths[id]? || begin
          note = @by_id[id]?
          found = if note.nil? || depth > 512
                    [] of String
                  elsif parent = note.parent_id
                    path(parent, depth + 1) + [note.sort_key]
                  else
                    [note.sort_key]
                  end
          @paths[id] = found
        end
      end
    end
  end
end
