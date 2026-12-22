require "todotxt"

module Burl
  # The dates of a todo.txt line that are not dates (plan 2875, slice
  # BADDATE; Paul, 2026-12-22, note 2910). What a recipe makes of the line
  # does not matter here. Whether a value is a date is
  # `Todotxt.parse_date`'s answer, as everywhere else in burl.
  module BadDates
    # `value` is the text as written, at columns `start...stop` of its line.
    # `key` is the pair it is the value of, or nil for the creation date.
    record BadDate, key : String?, value : String, start : Int32, stop : Int32 do
      # What is said of it. A word may well be a date to the person who
      # wrote it, so of a word it says only that burl cannot read it.
      def message : String
        Todotxt.date_shaped?(value) ? "#{value} is not a date." : "#{value} is not a date burl can read."
      end
    end

    # The line's bad dates, left to right. A ticked line has none: it is
    # finished.
    def self.of(todo : Todotxt::TodoLine) : Array(BadDate)
      bad = [] of BadDate
      return bad if todo.done
      layout = todo.layout
      at = layout.indent.size
      at += "(A)".size + layout.after_priority.size if todo.priority
      if created = todo.creation_date
        bad << BadDate.new(nil, created, at, at + created.size) unless Todotxt.parse_date(created)
        at += created.size + layout.after_creation_date.size
      end
      pairs = {"due", "t"}.compact_map { |key| bad_pair(todo, key, at) }
      bad.concat(pairs.to_a.sort_by!(&.start))
    end

    # burl reads nothing but a date after `due:`. It does nothing with `t:`,
    # which is a start date to some todo.txt programs and anything at all to
    # others, so that one counts only when it looks like a date.
    private def self.bad_pair(todo : Todotxt::TodoLine, key : String, at : Int32) : BadDate?
      value = todo.pairs[key]? || return nil
      return nil if Todotxt.parse_date(value) || (key == "t" && !Todotxt.date_shaped?(value))
      match = todo.text.match(Todotxt.key_pattern(key, todo.reading)) || return nil
      BadDate.new(key, value, at + match.begin(1), at + match.end(1))
    end
  end
end
