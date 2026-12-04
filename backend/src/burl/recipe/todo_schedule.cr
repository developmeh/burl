require "../task_write"

module Burl
  module Recipe
    # The todo.txt form of a schedule (plan 430 slice 6, ADR-0061): an
    # unticked line with `due:` that links an accepted recipe. When its
    # date has come, the recipe runs once for that date, the line is
    # ticked, and a line with `rec:` gets exactly one next line.
    #
    # The occurrence is the date. It shares the recipe's run identity with
    # a `Schedule:` occurrence on that date: a recipe scheduled both ways on one
    # day runs once, and two copies that both ran it leave two rows and one
    # occurrence (item 2). A tick writes a next line only when the note has
    # none for that recipe and date, so a copy that already wrote it does
    # not get a second; two copies that each wrote one while apart still
    # merge into two lines, which is the duplication risk the plan's
    # Desync section named and this form does not close.
    module TodoSchedule
      DUE = /(?:\A|\s)due:(\d{4}-\d{2}-\d{2})(?=\s|\z)/
      REC = /(?:\A|\s)rec:(\+?)(\d+)([dbwmy])(?=\s|\z)/

      # One due line: where it is and what it links.
      record Entry, note : Note, line : Int32, text : String, recipe : Note, due : String

      # The unticked todo.txt lines due on or before `today` (YYYY-MM-DD)
      # that link a recipe accepted on this machine.
      def self.entries(notes : Notes, acceptance : Acceptance, today : String) : Array(Entry)
        found = [] of Entry
        notes.all.each do |note|
          next if note.format != "todotxt" || note.read_only?
          Blocks.split(note.body).each_with_index do |text, i|
            next if text.starts_with?("x ")
            due = text.match(DUE).try(&.[1]) || next
            next if due > today
            recipe = recipe_in(notes, acceptance, text) || next
            found << Entry.new(note, i, text, recipe, due)
          end
        end
        found
      end

      # The first accepted recipe `text` links, or nil.
      def self.recipe_in(notes : Notes, acceptance : Acceptance, text : String) : Note?
        WikiLinks.extract(text).each do |ref|
          id = notes.resolve_ref(ref) || next
          note = notes.find(id) || next
          return note if note.format == FORMAT && acceptance.accepted?(id)
        end
        nil
      end

      # The next due date for a line that carries `rec:`, or nil: `+N` counts
      # from the due date, plain `N` from the day it was done (`today`).
      # d, b (business days), w, m and y, as todo.txt writes them.
      def self.next_due(text : String, due : String, today : String) : String?
        m = text.match(REC) || return nil
        base = Time.parse(m[1].empty? ? today : due, "%F", Time::Location::UTC)
        n = m[2].to_i
        nxt = case m[3]
              when "d" then base + n.days
              when "w" then base + (7 * n).days
              when "m" then base.shift(months: n)
              when "y" then base.shift(years: n)
              else
                left = n
                day = base
                while left > 0
                  day += 1.day
                  left -= 1 unless day.saturday? || day.sunday?
                end
                day
              end
        nxt.to_s("%F")
      end

      # Whether `note` already has a line linking `recipe` and due on `date`.
      def self.line_for?(notes : Notes, note : Note, recipe : Note, date : String) : Bool
        Blocks.split(note.body).any? do |text|
          text.match(DUE).try(&.[1]) == date &&
            WikiLinks.extract(text).any? { |ref| notes.resolve_ref(ref) == recipe.id }
        end
      end

      # `recipes due`: the todo.txt lines that would run, one per line,
      # `2099-01-05  run   todo.txt  Tidy`, or "" when none.
      def self.render_due(notes : Notes, acceptance : Acceptance, log : Schedule::RunLog, today : String) : String
        String.build do |io|
          entries(notes, acceptance, today).each do |e|
            io << e.due << "T00:00  " << (log.recorded_on?(e.recipe.stable_id, e.due) ? "tick " : "run  ") << "  todo.txt  " << e.recipe.title << '\n'
          end
        end
      end

      # Everything due, both forms: the `Schedule:` lines and the todo.txt lines.
      def self.run_all!(notes : Notes, acceptance : Acceptance, log : Schedule::TableRunLog, now : Time,
                        device : String = DeviceId.current) : Array(Schedule::Done)
        Schedule.run_due(notes, acceptance, log, now, device) + run_due!(notes, acceptance, log, now, device)
      end

      # Runs what is due and keeps the lines: for each entry, the recipe for
      # its date (unless a record of that date exists, by any machine), the
      # line ticked, and the next line written. `now` is the wall clock.
      def self.run_due!(notes : Notes, acceptance : Acceptance, log : Schedule::TableRunLog, now : Time,
                        device : String = DeviceId.current) : Array(Schedule::Done)
        today = now.to_s("%F")
        writer = TaskWrite.new(notes)
        done = [] of Schedule::Done
        entries(notes, acceptance, today).each do |entry|
          unless log.recorded_on?(entry.recipe.stable_id, entry.due)
            done << Schedule.run_occurrence(notes, acceptance, log, entry.recipe, "#{entry.due}T00:00",
              Schedule.stamp(now), device, false)
          end
          ticked = writer.complete(LineAddress.new(entry.note.id, entry.line, entry.text), true, today)
          next unless ticked.status.written?
          due = next_due(entry.text, entry.due, today) || next
          current = notes.find(entry.note.id) || next
          next if line_for?(notes, current, entry.recipe, due)
          writer.append(entry.note.id, entry.text.sub(DUE) { |m| m.sub(entry.due, due) })
        end
        done
      end
    end
  end
end
