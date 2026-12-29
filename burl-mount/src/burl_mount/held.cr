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
      record Result, lines : Array(Given::Line), waiting : Array(Waiting), restored : Int32,
        options : Int32 = 0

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
        answered = answers_of(note)
        homes = homes(note)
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
        restored += put_back(lines, note)
        options = put_out(lines, note)

        empty_new_ticks(lines, now, read, homes, waiting, new_id)
        Result.new(lines, waiting, restored, options)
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
          put_back(lines, base)
          put_out(lines, base)
        end
        # A question answered since the file was read takes in nothing either.
        put_out(lines, note)
        under_own(lines, base, note)
        untick_all(lines, base, note)
        was = saved.compact_map { |(id, text)| id.try { |known| {known, text} } }.to_h
        now = lines.compact_map { |(id, text)| id.try { |known| {known, text} } }.to_h
        dropped = was.count { |id, text| ticked?(text) && now[id]? != text }
        Kept.new(lines, dropped)
      end

      private def self.untick_all(lines : Array(Given::Line), base : Array(SaveBase::Line)?,
                                  note : Array(SaveBase::Line)) : Nil
        given = base.try(&.to_h) || {} of String => String
        current = note.to_h
        homes = homes(base || note)
        answered = (homes.values + homes(note).values).compact_map(&.[0]).to_set
        BurlMd.questions(lines.map(&.[1]).join('\n')).each do |question|
          question.items.select(&.checked?).each do |item|
            id, text = lines[item.line]
            home = !id.nil? && homes[id]? == lines[question.marker_line]
            next if base && home
            if id && base && given[id]?.try { |was| ticked?(was) } &&
               !answered.includes?(lines[question.marker_line][0])
              # A ticked line that was no option when it was read: it keeps
              # its tick, and the heading does not make it an answer.
              heading, marked = lines[question.marker_line]
              lines[question.marker_line] = {heading, (heading.try { |h| given[h]? } || marked).sub(MARKER, "")}
              break
            end
            # With nothing known of what was read, a line the note has ticked,
            # alike but for the box, goes in as the note has it.
            now = id ? current[id]? : nil
            lines[item.line] = if !base && home && now && untick(now) == untick(text)
                                 {id, now}
                               else
                                 {id, untick(text)}
                               end
          end
        end
      end

      # Whether the line's own box is ticked, as burl's parser reads it.
      private def self.ticked?(text : String) : Bool
        BurlMd::Doc.checked?(text)
      end

      private def self.untick(text : String) : String
        return text unless cell = BurlMd::Reader::CHECKBOX.match(text)
        at = cell[1].size
        "#{text[0, at]} #{text[(at + 1)..]}"
      end

      # For each ticked option of `note`, the heading line of its question.
      private def self.homes(note : Array(SaveBase::Line)) : Hash(String, Given::Line)
        homes = {} of String => Given::Line
        BurlMd.questions(note.map(&.[1]).join('\n')).each do |question|
          id, heading = note[question.marker_line]
          question.items.select(&.checked?).each do |item|
            homes[note[item.line][0]] = {id, heading}
          end
        end
        homes
      end

      # An answered question whose ticked option no longer stands under its
      # heading is put back together there, from its heading to its last
      # option as `note` has them. Whatever was written between them follows.
      # Answers how many options were put back.
      private def self.put_back(lines : Array(Given::Line), note : Array(SaveBase::Line)) : Int32
        homes = homes(note)
        count = 0
        BurlMd.questions(note.map(&.[1]).join('\n')).each do |question|
          chosen = question.items.select(&.checked?).map { |item| note[item.line][0] }
          next if chosen.empty?
          block = block_of(question, note)
          heading = note[question.marker_line][0]
          next unless lines.any? { |line| line[0] == heading }

          under = under_headings(lines)
          astray = chosen.count do |id|
            i = lines.index { |line| line[0] == id }
            !i.nil? && under[i]? != homes[id]
          end
          next if astray == 0

          next unless at = lines.index { |line| line[0] == block.first[0] }
          gather(lines, block.map { |(id, text)| {id.as(String?), text} }, at)
          count += astray
        end
        count
      end

      # For each line that is an option, the heading line of its question.
      private def self.under_headings(lines : Array(Given::Line)) : Hash(Int32, Given::Line)
        under = {} of Int32 => Given::Line
        BurlMd.questions(lines.map(&.[1]).join('\n')).each do |question|
          question.items.each { |item| under[item.line] = lines[question.marker_line] }
        end
        under
      end

      # Puts the lines of `block` together where line `at` stands, in their own
      # order. Whatever stood between them follows.
      private def self.gather(lines : Array(Given::Line), block : Array(Given::Line),
                              at : Int32) : Nil
        ids = block.compact_map(&.[0]).to_set
        before = lines.first(at).count { |(id, _)| !id || !ids.includes?(id) }
        lines.reject! { |(id, _)| !id.nil? && ids.includes?(id) }
        block.each_with_index { |line, n| lines.insert(before + n, line) }
      end

      # For the write log, where the lines take the saver's order: an option
      # ticked in the note now goes under the heading it has there, in the words
      # that were read, so a tick the saver never saw stays with its question.
      private def self.under_own(lines : Array(Given::Line), base : Array(SaveBase::Line)?,
                                 note : Array(SaveBase::Line)) : Nil
        given = base.try(&.to_h) || {} of String => String
        BurlMd.questions(note.map(&.[1]).join('\n')).each do |question|
          chosen = question.items.select(&.checked?).map { |item| note[item.line][0] }
          next if chosen.empty?
          heading = note[question.marker_line][0]
          under = under_headings(lines)
          astray = chosen.any? do |id|
            i = lines.index { |line| line[0] == id }
            !i.nil? && under[i]?.try(&.[0]) != heading
          end
          next unless astray

          block = block_of(question, note).map do |(id, text)|
            {id.as(String?), given[id]? || untick(text)}
          end
          ids = block.compact_map(&.[0]).to_set
          at = lines.index { |line| line[0] == heading } ||
               lines.index { |(id, _)| !id.nil? && ids.includes?(id) }
          gather(lines, block, at) if at
        end
      end

      # A line written inside an answered question goes above its heading, so the
      # answer reads against the text it was given for. A line after the list
      # would join the last option, and so would a task the note has ticked that
      # the file moved there. A new option stays in the list, since a card
      # needs a line the note has; answers how many there are.
      private def self.put_out(lines : Array(Given::Line), note : Array(SaveBase::Line)) : Int32
        now = note.to_h
        options = 0
        BurlMd.questions(note.map(&.[1]).join('\n')).each do |question|
          next unless question.items.any?(&.checked?)
          ids = block_of(question, note).map(&.[0]).to_set
          heading = note[question.marker_line][0]
          saved = BurlMd.questions(lines.map(&.[1]).join('\n'))
            .find { |found| lines[found.marker_line][0] == heading }
          next if saved.nil? || saved.items.empty?

          added = Set(Int32).new
          saved.items.each do |item|
            id = lines[item.line][0]
            next if id && ids.includes?(id)
            # A done task is no option; it goes above with the rest, tick and all.
            next if id && now[id]?.try { |was| ticked?(was) }
            options += 1
            (item.line..item.last_line).each { |i| added << i }
          end
          inside = (saved.line..saved.items.last.last_line).select do |i|
            id, text = lines[i]
            !(id && ids.includes?(id)) && !added.includes?(i) && !text.blank?
          end
          next if inside.empty?

          moved = inside.map { |i| lines[i] }
          inside.reverse_each { |i| lines.delete_at(i) }
          # A heading underlined rather than marked with `#` would take them in.
          # The blank the note already has there is used if the file lacks it, so
          # saving the same file again adds no second one.
          unless lines[saved.line][1].lstrip.starts_with?('#')
            moved << (blank_above(question, note, lines) || {nil.as(String?), ""})
          end
          moved.each_with_index { |line, n| lines.insert(saved.line + n, line) }
        end
        options
      end

      # The note's blank line above `question`, when `lines` have no such id.
      private def self.blank_above(question : BurlMd::Question, note : Array(SaveBase::Line),
                                   lines : Array(Given::Line)) : Given::Line?
        return nil if question.line == 0
        id, text = note[question.line - 1]
        return nil unless text.blank? && lines.none? { |line| line[0] == id }
        {id, text}
      end

      # A question's lines as the note has them, from its heading to the end of
      # its last option.
      private def self.block_of(question : BurlMd::Question,
                                note : Array(SaveBase::Line)) : Array(SaveBase::Line)
        last = question.items.last?.try(&.last_line) || question.marker_line
        note[question.line..{last, question.marker_line}.max]
      end

      private def self.lines_of_question(question : BurlMd::Question,
                                         note : Array(SaveBase::Line)) : Array(String)
        block_of(question, note).map(&.[0])
      end

      private def self.answers_of(note : Array(SaveBase::Line)) : Array(Answered)
        answered = [] of Answered
        BurlMd.questions(note.map(&.[1]).join('\n')).each do |question|
          chosen = question.items.select(&.checked?)
          next if chosen.empty?
          answered << Answered.new(lines_of_question(question, note))
        end
        answered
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
                                       read : Hash(String, String), homes : Hash(String, Given::Line),
                                       waiting : Array(Waiting), new_id : -> String) : Nil
        BurlMd.questions(lines.map(&.[1]).join('\n')).each do |question|
          question.items.select(&.checked?).each do |item|
            id, text = lines[item.line]
            next if id && homes[id]? == lines[question.marker_line]
            was = id ? now[id]? : nil
            if id && was && ticked?(was)
              next if homes.values.any? { |home| home[0] == lines[question.marker_line][0] }
              # A ticked line of the note that the file turns into an option:
              # the note's line keeps its tick, so the heading is what waits.
              unmark(lines, question.marker_line, now, read, waiting, new_id)
              break
            end
            id ||= new_id.call
            lines[item.line] = {id, was || untick(text)}
            waiting << Waiting.new(id, read[id]?, text)
          end
        end
      end

      private def self.unmark(lines : Array(Given::Line), at : Int32, now : Hash(String, String),
                              read : Hash(String, String), waiting : Array(Waiting),
                              new_id : -> String) : Nil
        id, text = lines[at]
        id ||= new_id.call
        lines[at] = {id, (now[id]? || text).sub(MARKER, "")}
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
