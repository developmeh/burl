require "./save_base"

module Burl
  module Mount
    # What a save through a file does not change by itself (ADR-0078): a tick
    # in a question is never an answer, an answered question stays as it is,
    # and a move made elsewhere stays when the saver moved nothing.
    module Held
      # A line of the file that waits on a card of line `id`.
      record Waiting, id : String, base : String?, text : String

      # `restored` counts lines of an answered question the file left out.
      record Result, lines : Array(Given::Line), waiting : Array(Waiting), restored : Int32

      TICK   = /\[[xX]\]/
      MARKER = /\s*\{(single|multi)[^}]*\}/

      # An answered question of the note: its heading line and option lines.
      private record Answered, ids : Array(String)

      # `saved` are the lines about to be merged and `note` the note's lines
      # now. `base` holds what the saver started from, nil when it is not
      # known. `new_id` names a line that has to carry a card.
      def self.questions(saved : Array(Given::Line), note : Array(SaveBase::Line),
                         base : Array(SaveBase::Line)?, new_id : -> String) : Result
        now = note.to_h
        read = base.try(&.to_h) || {} of String => String
        answered, ticked = answers_of(note)
        lines = saved.dup
        waiting = [] of Waiting
        restored = 0

        answered.each do |question|
          present = lines.compact_map(&.[0]).to_set
          # Every line of it gone is the question deleted, not its answer.
          next if question.ids.none? { |id| present.includes?(id) }
          lines.each_with_index do |(id, text), i|
            next unless id && question.ids.includes?(id)
            was = now[id]
            next if text == was
            lines[i] = {id, was}
            waiting << Waiting.new(id, read[id]?, text) unless text == read[id]?
          end
          restored += restore(lines, question.ids, note)
        end

        empty_new_ticks(lines, now, read, ticked, waiting, new_id)
        Result.new(lines, waiting, restored)
      end

      # What the write log gets in place of `saved`. A replay runs in a burl
      # that knows nothing of files, so the lines themselves carry no tick the
      # note did not have, and with a known `base` every line of a question the
      # saver was given goes in as it was given. `dropped` counts the lines
      # whose ticks in the file are not kept.
      record Kept, lines : Array(Given::Line), dropped : Int32

      def self.kept(saved : Array(Given::Line), base : Array(SaveBase::Line)?,
                    note : Array(SaveBase::Line)) : Kept
        lines = saved.dup
        if base
          given = base.to_h
          BurlMd.questions(base.map(&.[1]).join('\n')).each do |question|
            ids = lines_of_question(question, base)
            lines.each_with_index do |(id, _), i|
              lines[i] = {id, given[id]} if id && ids.includes?(id)
            end
            restore(lines, ids, base)
          end
        end
        untick_all(lines, base, note)
        was = saved.compact_map { |(id, text)| id.try { |known| {known, text} } }.to_h
        now = lines.compact_map { |(id, text)| id.try { |known| {known, text} } }.to_h
        dropped = was.count { |id, text| text.matches?(TICK) && now[id]? != text }
        Kept.new(lines, dropped)
      end

      private def self.untick_all(lines : Array(Given::Line), base : Array(SaveBase::Line)?,
                                  note : Array(SaveBase::Line)) : Nil
        given = base.try(&.to_h) || {} of String => String
        current = note.to_h
        ticked = base ? ticked_in(base) : Set(String).new
        BurlMd.questions(lines.map(&.[1]).join('\n')).each do |question|
          question.items.select(&.checked?).each do |item|
            id, text = lines[item.line]
            next if id && ticked.includes?(id)
            if id && base && given[id]?.try(&.matches?(TICK))
              # A ticked line that was no option when it was read: it keeps
              # its tick, and the heading does not make it an answer.
              heading, marked = lines[question.marker_line]
              lines[question.marker_line] = {heading, heading.try { |h| given[h]? } || marked.sub(MARKER, "")}
              break
            end
            # With nothing known of what was read, a line the note has ticked,
            # alike but for the box, goes in as the note has it.
            now = id ? current[id]? : nil
            lines[item.line] = if !base && now && now.sub(TICK, "[ ]") == text.sub(TICK, "[ ]")
                                 {id, now}
                               else
                                 {id, text.sub(TICK, "[ ]")}
                               end
          end
        end
      end

      private def self.ticked_in(note : Array(SaveBase::Line)) : Set(String)
        answers_of(note)[1]
      end

      private def self.lines_of_question(question : BurlMd::Question,
                                         note : Array(SaveBase::Line)) : Array(String)
        ids = [note[question.line][0]]
        question.items.each do |item|
          (item.line..item.last_line).each { |at| ids << note[at][0] }
        end
        ids.uniq
      end

      private def self.answers_of(note : Array(SaveBase::Line)) : {Array(Answered), Set(String)}
        answered = [] of Answered
        ticked = Set(String).new
        BurlMd.questions(note.map(&.[1]).join('\n')).each do |question|
          chosen = question.items.select(&.checked?)
          next if chosen.empty?
          chosen.each { |item| ticked << note[item.line][0] }
          answered << Answered.new(lines_of_question(question, note))
        end
        {answered, ticked}
      end

      # Puts back the lines of `ids` that `lines` left out, each after the line
      # that comes before it in the note.
      private def self.restore(lines : Array(Given::Line), ids : Array(String),
                               note : Array(SaveBase::Line)) : Int32
        count = 0
        note.each_with_index do |(id, text), at|
          next unless ids.includes?(id)
          next if lines.any? { |line| line[0] == id }
          after = (0...at).reverse_each.compact_map do |before|
            lines.index { |line| line[0] == note[before][0] }
          end.first?
          lines.insert(after ? after + 1 : 0, {id, text})
          count += 1
        end
        count
      end

      # A tick that no question of the note had is taken out, and the line as
      # the file has it waits.
      private def self.empty_new_ticks(lines : Array(Given::Line), now : Hash(String, String),
                                       read : Hash(String, String), ticked : Set(String),
                                       waiting : Array(Waiting), new_id : -> String) : Nil
        BurlMd.questions(lines.map(&.[1]).join('\n')).each do |question|
          question.items.select(&.checked?).each do |item|
            id, text = lines[item.line]
            next if id && ticked.includes?(id)
            was = id ? now[id]? : nil
            if id && was && was.matches?(TICK)
              # A ticked line of the note that the file turns into an option:
              # the note's line keeps its tick, so the heading is what waits.
              unmark(lines, question.marker_line, now, read, waiting, new_id)
              break
            end
            id ||= new_id.call
            lines[item.line] = {id, was || text.sub(TICK, "[ ]")}
            waiting << Waiting.new(id, read[id]?, text)
          end
        end
      end

      private def self.unmark(lines : Array(Given::Line), at : Int32, now : Hash(String, String),
                              read : Hash(String, String), waiting : Array(Waiting),
                              new_id : -> String) : Nil
        id, text = lines[at]
        id ||= new_id.call
        lines[at] = {id, now[id]? || text.sub(MARKER, "")}
        waiting << Waiting.new(id, read[id]?, text)
      end

      # `lines` in the note's order, when the saver left the lines it was given
      # in the order it was given them. A new line stays after the line it was
      # written after.
      def self.keep_moves(lines : Array(Given::Line), base : Array(SaveBase::Line),
                          note : Array(SaveBase::Line)) : Array(Given::Line)
        was = {} of String => Int32
        base.each_with_index { |(id, _), i| was[id] = i }
        order = lines.compact_map { |(id, _)| id.try { |known| was[known]? } }
        return lines unless order.each_cons_pair.all? { |a, b| a < b }

        at = {} of String => Int32
        note.each_with_index { |(id, _), i| at[id] = i }
        head = [] of Given::Line
        runs = [] of {Int32, Array(Given::Line)}
        lines.each do |line|
          if (id = line[0]) && was.has_key?(id) && (place = at[id]?)
            runs << {place, [line]}
          elsif run = runs.last?
            run[1] << line
          else
            head << line
          end
        end
        runs.sort_by!(&.[0]).each { |(_, run)| head.concat(run) }
        head
      end
    end
  end
end
