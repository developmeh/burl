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
    end
  end
end
