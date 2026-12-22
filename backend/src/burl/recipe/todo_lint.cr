require "../bad_dates"

module Burl
  module Recipe
    # Lint mark E (Paul, 2026-10-15, drawn and approved 2026-11-26): a
    # todo.txt line that schedules a recipe, by `due:` or `rec:`, and links
    # a recipe this machine has not accepted, or one in Archive or Deleted,
    # would run nothing. It says so
    # on the line, rather than doing nothing silently. A ticked line is not
    # marked: it ran, and the recipe's acceptance no longer matters to it.
    module TodoLint
      SCHEDULED = /(?:\A|\s)(?:due|rec):\S/

      WAITS = "This computer has no record that you wrote this line, so it waits for you."

      # The marks for todo.txt `body`, as `Recipe::Issue`s on its 1-based
      # lines, each underlining the link.
      def self.check(body : String, notes : Notes, acceptance : Acceptance) : Array(Issue)
        issues = [] of Issue
        body.split('\n').each_with_index do |text, i|
          next if text.starts_with?("x ") || !text.matches?(SCHEDULED)
          WikiLinks.extract(text).each do |ref|
            id = notes.resolve_ref(ref) || next
            note = notes.find(id) || next
            next unless note.format == FORMAT
            why = note.read_only? ? note.read_only_word : "not accepted on this machine"
            next if !note.read_only? && acceptance.accepted?(id)
            issues << Issue.new(i + 1, ref.start, ref.start + ref.size,
              "#{note.title} is #{why}, so this line will not run.")
          end
        end
        issues
      end

      # The marks for the lines of `body` that are due on `today` and wait
      # for a press (Paul, REVIEW 2894, frame due-1). `ids` holds each line's
      # id, and nil for a line that is not saved as it reads now, which gets
      # no mark. A mark has a place and no width: no word of the line is
      # wrong, so none is underlined. A line with a `due:` that is not a date
      # has that date's own mark (`BadDates`) and never this one.
      def self.waiting(body : String, ids : Array(String?), notes : Notes, acceptance : Acceptance,
                       today : String) : Array(Issue)
        body.split('\n').each_with_index.compact_map do |text, i|
          id = ids[i]? || next
          next if text.starts_with?("x ")
          due = text.match(TodoSchedule::DUE).try(&.[1]) || next
          next if due > today || !TodoSchedule.dated?(text, due, today)
          next if BadDates.of(Todotxt.parse_line(text)).any?(&.key.==("due"))
          next if TodoSchedule.recipe_in(notes, acceptance, text).nil? || acceptance.lines.yours?(id, text)
          at = WikiLinks.extract(text).first.start
          Issue.new(i + 1, at, at, WAITS, waits: true)
        end.to_a
      end
    end
  end
end
