require "../task_write"
require "digest/sha256"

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
    # not get a second. Two copies that each write one while apart give it
    # the same line id (`.next_line_id`), so a drain sees one line: the
    # "deterministic next-line identity" of the plan's Desync section.
    module TodoSchedule
      DUE = /(?:\A|\s)due:(\d{4}-\d{2}-\d{2})(?=\s|\z)/
      REC = /(?:\A|\s)rec:(\+?)(\d+)([dbwmy])(?=\s|\z)/

      # The largest `rec:` count that is read: 27 years of days.
      REC_MOST = 9999

      # One due line: where it is, what it links, and the line's id (nil in
      # a note with no block rows).
      record Entry, note : Note, line : Int32, text : String, recipe : Note, due : String, id : String? = nil

      # The due lines that start their recipe by themselves: the ones a
      # person wrote on this computer (`TodoLines#yours?`). Any other waits
      # for a press (`.press!`), and is not work a check has to do.
      def self.entries(notes : Notes, acceptance : Acceptance, today : String,
                       read : AcceptedRead = AcceptedRead.new(acceptance, notes)) : Array(Entry)
        due_lines(notes, acceptance, today, read).select { |entry| acceptance.lines.yours?(entry.id, entry.text) }
      end

      # The unticked todo.txt lines due on or before `today` (YYYY-MM-DD)
      # that link a recipe accepted on this machine. A line whose date does not
      # exist, or whose `rec:` leads to no date, is not due (`.dated?`).
      #
      # With `read`, the notes and each recipe's answer are that one read's
      # (`AcceptedRead`). A run made from the list reads its recipe again
      # (`DueRead`). Without `read`, each recipe is asked of the notebook as
      # it is, once a pass.
      def self.due_lines(notes : Notes, acceptance : Acceptance, today : String,
                         read : AcceptedRead? = nil) : Array(Entry)
        found = [] of Entry
        known = {} of Int64 => Bool
        (read.try(&.all) || notes.all).each do |note|
          next if note.format != "todotxt" || note.read_only?
          ids = nil.as(Array(Blocks::Block)?)
          Blocks.split(note.body).each_with_index do |text, i|
            next if text.starts_with?("x ")
            due = text.match(DUE).try(&.[1]) || next
            next if due > today || !dated?(text, due, today)
            recipe = recipe_in(notes, acceptance, text, known, read) || next
            ids ||= notes.blocks.of(note.id)
            block = ids[i]?
            found << Entry.new(note, i, text, recipe, due, block.try { |b| b.stable_id if b.text == text })
          end
        end
        found
      end

      # A person pressed run on line `id`, which asked for `shown` when it
      # was drawn (`TodoLines::Parts#digest`): the line is theirs from now
      # on, and the next due check starts it. False, and nothing recorded,
      # when it is gone, ticked, or asks for something else by now. The check
      # and the record are one write, so nothing lands between them.
      def self.press!(notes : Notes, acceptance : Acceptance, id : String, shown : Bytes) : Bool
        pressed = false
        notes.atomically do
          block = notes.blocks.find(id) || next
          note = notes.find(block.note_id) || next
          next if note.format != "todotxt" || note.read_only? || block.text.starts_with?("x ")
          next unless acceptance.lines.parts(block.text).try(&.digest) == shown
          acceptance.lines.record!(id, block.text, TodoLines::Made::Press)
          pressed = true
        end
        pressed
      end

      # Whether `due` is a day of the calendar, and `text`'s `rec:`, if it has
      # one, leads to another. Asked before anything is claimed or run.
      def self.dated?(text : String, due : String, today : String) : Bool
        return false unless Todotxt.parse_date(due)
        !text.matches?(REC) || !next_due(text, due, today).nil?
      end

      # The first accepted recipe `text` links, or nil. One in Archive or
      # Deleted runs nothing (`Schedule.pending`).
      #
      # `known` keeps each recipe's answer for one pass over many lines:
      # whether a recipe is accepted is the same for every line of a pass,
      # and asking costs a signature check and a read of what it reaches.
      def self.recipe_in(notes : Notes, acceptance : Acceptance, text : String,
                         known : Hash(Int64, Bool)? = nil, read : AcceptedRead? = nil) : Note?
        WikiLinks.extract(text).each do |ref|
          id = notes.resolve_ref(ref) || next
          note = notes.find(id) || next
          next if note.format != FORMAT || note.read_only?
          accepted = if read
                       read.accepted?(id)
                     elsif known
                       known.put_if_absent(id) { acceptance.accepted?(id) }
                     else
                       acceptance.accepted?(id)
                     end
          return note if accepted
        end
        nil
      end

      # Whether an unticked todo.txt line schedules recipe `id` (`TodoLint`),
      # accepted or not.
      def self.scheduled?(notes : Notes, id : Int64) : Bool
        notes.backlinks(id).any? do |note|
          next false if note.format != "todotxt" || note.read_only?
          note.body.each_line.any? do |text|
            !text.starts_with?("x ") && text.matches?(TodoLint::SCHEDULED) &&
              WikiLinks.extract(text).any? { |ref| notes.resolve_ref(ref) == id }
          end
        end
      end

      # The next due date for a line that carries `rec:`, or nil: `+N` counts
      # from the due date, plain `N` from the day it was done (`today`).
      # d, b (business days), w, m and y, as todo.txt writes them. Nil too for
      # a count over `REC_MOST`, or one that ends past the last year there is.
      def self.next_due(text : String, due : String, today : String) : String?
        m = text.match(REC) || return nil
        base = Todotxt.parse_date(m[1].empty? ? today : due) || return nil
        n = m[2].to_i? || return nil
        return nil if n > REC_MOST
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
      rescue ArgumentError
        nil
      end

      # Whether `note` already has a line linking `recipe` and due on `date`.
      def self.line_for?(notes : Notes, note : Note, recipe : Note, date : String) : Bool
        Blocks.split(note.body).any? do |text|
          text.match(DUE).try(&.[1]) == date &&
            WikiLinks.extract(text).any? { |ref| notes.resolve_ref(ref) == recipe.id }
        end
      end

      # The line id of the next line written after the occurrence `due` of
      # `recipe`, ticked on the line whose id is `source`. Every copy that
      # ticks that occurrence derives the same id, so two copies that each
      # wrote the next line while apart hold one line after a drain (plan
      # 430 backlog from slice 6). It is shaped as the UUIDv7 ids
      # `Blocks.new_stable_id` mints: its time is noon UTC on `due`, which
      # is that date in every zone within 11 hours of UTC, so the creation
      # date ADR-0031 reads off a line's id (`TaskDates.minted_on?`) is the
      # occurrence's date. A date before 1970 has no such time, and gets the
      # earliest one. The rest is a hash of the three inputs.
      def self.next_line_id(recipe : Note, due : String, source : String) : String
        noon = Time.parse("#{due} 12:00", "%F %H:%M", Time::Location::UTC)
        hash = Digest::SHA256.hexdigest("#{recipe.stable_id}\n#{due}\n#{source}")
        variant = "89ab"[hash[3].to_i(16) % 4]
        "#{Math.max(noon.to_unix_ms, 0_i64).to_s(16).rjust(12, '0')}7#{hash[0, 3]}#{variant}#{hash[4, 15]}"
      end

      # `recipes due`: the todo.txt lines that would run, one per line,
      # `2099-01-05  run   todo.txt  Tidy`, or "" when none.
      def self.render_due(notes : Notes, acceptance : Acceptance, log : Schedule::RunLog, today : String) : String
        String.build do |io|
          entries(notes, acceptance, today).each do |e|
            io << e.due << "T00:00  " << (log.recorded_on?(e.recipe.stable_id, e.due) ? "tick " : "run  ") << "  todo.txt  " << Schedule.listed_title(e.recipe, notes) << '\n'
          end
        end
      end

      # How many more times a caller with no `pass` of its own goes back to a
      # run the write lock stopped part way, each waiting out the busy
      # timeout: about a minute, for the timer and `recipes run-due`.
      LOCK_TRIES = 12

      # Everything due, both forms: the `Schedule:` lines and the todo.txt lines.
      #
      # A run the write lock stops after its occurrence was claimed is
      # finished here, from the step it stopped at (`Schedule::Pass`). The
      # window passes the `pass` it keeps between frames, so the refusal
      # leaves here and its next call goes on.
      def self.run_all!(notes : Notes, acceptance : Acceptance, log : Schedule::TableRunLog, now : Time,
                        device : String = DeviceId.current, pass : Schedule::Pass? = nil) : Array(Schedule::Done)
        tries = pass ? 0 : LOCK_TRIES
        pass ||= Schedule::Pass.new
        loop do
          begin
            pass.resume!(notes, acceptance, log)
            read = AcceptedRead.new(acceptance, notes)
            ran = Schedule.run_due(notes, acceptance, log, now, device, pass, read)
            # A run may have written the todo lines: they are read again.
            run_due!(notes, acceptance, log, now, device, pass, ran.empty? ? read : nil)
            return pass.take_done!
          rescue ex
            # Any other error that leaves here is the notebook's
            # (`Schedule.notebook_fault?`): it ends the run, and its claim
            # stays as it is.
            pass.started = nil unless WriteQueue.lock?(ex)
            raise ex if pass.started.nil? || tries.zero?
            tries -= 1
          end
        end
      end

      # Runs what is due and keeps the lines: for each entry, the recipe for
      # its date (unless a record of that date exists, by any machine), the
      # line ticked, and the next line written, both recorded as the recipe's
      # own writes. `now` is the wall clock.
      #
      # Each line is read again when its turn comes: one that an earlier run
      # ticked, moved or changed starts nothing, and the next check reads the
      # list anew. A recipe that no longer may run leaves its line unticked
      # and no record, as one that was never accepted does, so the line runs
      # once the recipe is accepted again. Until then `entries` leaves it out.
      # A line whose tick raises is told as failed in the check that ran its
      # recipe, and not again: it stays due, so each check tries it. The rest
      # go on.
      def self.run_due!(notes : Notes, acceptance : Acceptance, log : Schedule::TableRunLog, now : Time,
                        device : String = DeviceId.current, pass : Schedule::Pass = Schedule::Pass.new,
                        read : AcceptedRead? = nil) : Array(Schedule::Done)
        today = now.to_s("%F")
        told = pass.done.size
        held = Set(Int64).new
        acceptance.lines.settle!
        entries(notes, acceptance, today, read || AcceptedRead.new(acceptance, notes)).each do |entry|
          break if pass.suspended?
          next if held.includes?(entry.recipe.id)
          run_entry!(notes, acceptance, log, entry, now, device, pass, held)
        end
        pass.done[told..]
      end

      # One due line's turn: its recipe runs for its date unless that date
      # has a record, and the line is ticked. Nothing for a line that no
      # longer stands as it was listed. `held` takes the recipe that may no
      # longer run. `list` is `DueRead`'s.
      def self.run_entry!(notes : Notes, acceptance : Acceptance, log : Schedule::TableRunLog, entry : Entry,
                          now : Time, device : String, pass : Schedule::Pass, held : Set(Int64),
                          list : Array(Note)? = nil) : Nil
        return unless unchanged?(notes, entry)
        unless log.recorded_on?(entry.recipe.stable_id, entry.due)
          ran = Schedule.run_occurrence(notes, acceptance, log, entry.recipe, "#{entry.due}T00:00",
            Schedule.stamp(now), device, false, pass: pass, record_held: false, list: list)
          # Its line is ticked once it has run and been recorded.
          return if pass.suspended?
          if ran.try(&.held)
            held << entry.recipe.id
            return
          end
        end
        # Both lines or neither: a ticked line is no entry, so a next line
        # the lock refused after the tick would never be written.
        begin
          notes.written_by(Attribution.recipe(entry.recipe.title)) do
            notes.atomically { tick!(notes, acceptance.lines, entry, now.to_s("%F")) }
          end
        rescue ex
          raise ex if Schedule.notebook_fault?(ex)
          pass.line_failed!(entry.recipe.title, "#{entry.due}T00:00", ex)
        end
      end

      # Ticks the entry's line, which uses its record up, and writes the
      # next one.
      private def self.tick!(notes : Notes, lines : TodoLines, entry : Entry, today : String) : Nil
        writer = TaskWrite.new(notes)
        made = entry.id.try { |id| lines.stored(id) }.try(&.made)
        ticked = writer.complete(LineAddress.new(entry.note.id, entry.line, entry.text), true, today)
        return unless ticked.status.written?
        entry.id.try { |id| lines.ticked!(id) }
        due = next_due(entry.text, entry.due, today) || return
        current = notes.find(entry.note.id) || return
        return if line_for?(notes, current, entry.recipe, due)
        source = notes.blocks.of(entry.note.id)[entry.line]?.try(&.stable_id) || "#{entry.note.stable_id}:#{entry.text}"
        id = next_line_id(entry.recipe, entry.due, source)
        text = entry.text.sub(DUE) { |m| m.sub(entry.due, due) }
        writer.append(entry.note.id, text, id)
        return if made.try(&.press?) && due <= today
        # A line that already had this id kept it, with its own words, and the
        # new line got a fresh one: neither is recorded.
        lines.record!(id, text, TodoLines::Made::Run) if notes.blocks.find(id).try(&.text) == text
      end

      # Whether the entry's line still stands where it was, word for word,
      # and still links its recipe.
      private def self.unchanged?(notes : Notes, entry : Entry) : Bool
        note = notes.find(entry.note.id) || return false
        return false if note.format != "todotxt" || note.read_only?
        return false unless Blocks.split(note.body)[entry.line]? == entry.text
        WikiLinks.extract(entry.text).any? { |ref| notes.resolve_ref(ref) == entry.recipe.id }
      end
    end
  end
end
