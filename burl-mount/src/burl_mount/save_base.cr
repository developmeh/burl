require "burl-backend/burl"
require "./given"

module Burl
  module Mount
    # What a save through a file is compared with (ADR-0078). A file has no
    # line ids, so this chooses the version the writer started from and says
    # which of the note's lines each saved line is.
    module SaveBase
      # One line of a version of the note.
      alias Line = {String, String}

      # How many versions are lined up in full. A program that reads often is
      # given many, and one save must not hold the folder up.
      TRIED = 8

      # A version somebody in the save was given. A higher `seq` was given
      # later.
      record Candidate, lines : Array(Line), seq : Int64

      # What one process of the save was given of the note. The opener of the
      # file and every writer to it are each one.
      alias Reading = Array(Candidate) | Given::Nothing | Given::Unknown

      # Nobody was given anything and the file was emptied first: the note's
      # text becomes the saved text.
      record Replace, lines : Array(Given::Line)
      # What somebody was given cannot be known: the note keeps its lines and
      # the saved ones wait on a card, as a forced write does.
      record Card, lines : Array(Given::Line)
      # A three-way merge against `base`. The lines in `asked` have a blank
      # there, so the merge files them on a card. `read` is `base` as the writer
      # was given it, without the blanks.
      record Merge, lines : Array(Given::Line), base : Array(Line), asked : Set(String),
        read : Array(Line)

      alias Decision = Replace | Card | Merge

      # The saved bytes as lines. A newline an editor adds at the end is not a
      # line when the text it is compared with ends without one.
      def self.split(text : String, against : Array(String)) : Array(String)
        lines = text.split('\n')
        lines.pop if lines.size > 1 && lines.last.empty? && !against.last?.try(&.empty?)
        lines
      end

      # What a process was given, as candidates. `version` reads a version's
      # lines from the notebook. A version that is gone, or whose text is not
      # the text that was given, makes the whole reading unknown.
      def self.reading(seen : Given::Seen | Given::Nothing | Given::Unknown,
                       version : String -> Array(Line)?) : Reading
        return seen unless seen.is_a?(Given::Seen)
        return Given::Unknown.new if seen.lost
        found = seen.versions.map do |given|
          lines = version.call(given.hash)
          return Given::Unknown.new unless lines && Given.digest(lines.join('\n', &.[1])) == given.digest
          Candidate.new(lines, given.seq)
        end
        if apart = seen.apart
          lines = apart.lines.map_with_index { |(id, text), i| {id || "new-#{i}", text} }
          found << Candidate.new(lines, apart.seq)
        end
        found.sort_by!(&.seq)
      end

      # `text` is what was saved and `note` the note's lines now. `at_open` is
      # the version the file held when it was opened for writing, nil when the
      # open emptied it. `readings` has one entry for each process of the save.
      def self.choose(text : String, note : Array(Line), at_open : Array(Line)?,
                      readings : Array(Reading)) : Decision
        unknown = readings.empty? || readings.any?(Given::Unknown)
        candidates = readings.flat_map { |r| r.is_a?(Array(Candidate)) ? r : [] of Candidate }
        candidates.sort_by!(&.seq)
        if at_open
          candidates << Candidate.new(at_open, (candidates.last?.try(&.seq) || 0_i64) + 1)
        end
        if unknown || candidates.empty?
          old = note.map(&.[1])
          saved = split(text, old)
          paired = pair(old, saved)
          return Card.new(label(saved, paired, note)) if unknown
          # A replace keeps an id, and what hangs on it, only where the line
          # is the same one.
          paired = paired.map_with_index { |at, j| at if at && alike?(old[at], saved[j]) }
          return Replace.new(label(saved, paired, note))
        end
        merge(text, note, candidates)
      end

      # The candidate closest to the saved text; of two as close, the older,
      # which keeps more of what others changed.
      private def self.merge(text : String, note : Array(Line), candidates : Array(Candidate)) : Merge
        candidates = candidates.map { |c| follow(c, note) }
        chosen = closest(text, candidates)
        texts = chosen.lines.map(&.[1])
        saved = split(text, texts)
        paired = pair(texts, saved)
        lines = without_standing(label(saved, paired, chosen.lines), saved, paired, chosen.lines)
        lines = without_deleted(lines, chosen, candidates)
        asked = undone(lines, note, candidates)
        later = added_later(lines, chosen, candidates)
        read = chosen.lines.reject { |(id, _)| id.starts_with?("new-") || later.includes?(id) }
        base = read.map { |(id, old)| {id, asked.includes?(id) ? "" : old} }
        Merge.new(lines, base, asked, read)
      end

      # A version's lines under the ids the note has them by now. A whole-body
      # write gives a line that changed place a new id, and the merge must not
      # take the one line for a deleted one and an added one.
      private def self.follow(candidate : Candidate, note : Array(Line)) : Candidate
        held = Set(String).new(candidate.lines.map(&.[0]))
        here = Set(String).new(note.map(&.[0]))
        renamed = {} of String => Deque(String)
        note.each do |(id, text)|
          (renamed[text] ||= Deque(String).new) << id unless held.includes?(id) || text.blank?
        end
        lines = candidate.lines.map do |(id, text)|
          next {id, text} if here.includes?(id) || id.starts_with?("new-")
          {renamed[text]?.try(&.shift?) || id, text}
        end
        Candidate.new(lines, candidate.seq)
      end

      private def self.closest(text : String, candidates : Array(Candidate)) : Candidate
        if candidates.size > TRIED
          candidates = candidates.sort_by { |c| {unlike(c, text), c.seq} }.first(TRIED)
        end
        candidates.min_by do |candidate|
          texts = candidate.lines.map(&.[1])
          {distance(texts, split(text, texts)), candidate.seq}
        end
      end

      # The distance with the order of the lines not looked at, which is cheap.
      private def self.unlike(candidate : Candidate, text : String) : Int32
        texts = candidate.lines.map(&.[1])
        saved = split(text, texts)
        left = texts.tally
        same = saved.count do |line|
          next false unless (n = left[line]?) && n > 0
          left[line] = n - 1
          true
        end
        texts.size + saved.size - 2 * same
      end

      # A saved line that is a line no id is known for, unchanged, is left out:
      # the note took it when it was saved, and may have dropped it since.
      private def self.without_standing(lines : Array(Given::Line), saved : Array(String),
                                        paired : Array(Int32?), old : Array(Line)) : Array(Given::Line)
        kept = [] of Given::Line
        lines.each_with_index do |line, j|
          at = paired[j]
          kept << line unless at && old[at][0].starts_with?("new-") && old[at][1] == saved[j]
        end
        kept
      end

      # A saved line that only an older version has, and that was since
      # deleted, stays deleted: there is no line left to hang a card on. Only
      # where the old one stood, once for each, and never a blank line, which
      # the person is as likely to have typed.
      private def self.without_deleted(lines : Array(Given::Line), chosen : Candidate,
                                       candidates : Array(Candidate)) : Array(Given::Line)
        kept = Set(String).new(candidates.last.lines.map(&.[0]))
        held = Set(String).new(chosen.lines.map(&.[0]))
        # A deleted line's id, the line of `chosen` it stood after, its text.
        gone = {} of String => {String?, String}
        candidates.each do |candidate|
          after = nil.as(String?)
          said = candidate.lines
          said.each do |(id, old)|
            if held.includes?(id)
              after = id
            elsif !kept.includes?(id) && !old.blank?
              gone[id] ||= {after, old}
            end
          end
        end
        left = gone.values.tally
        after = nil.as(String?)
        lines.reject do |(id, saved)|
          if id
            after = id
            next false
          end
          next false unless (n = left[{after, saved}]?) && n > 0
          left[{after, saved}] = n - 1
          true
        end
      end

      # The lines of `chosen` that the save lacks and an older version that was
      # also given lacks too. Somebody added them, and the writer's screen may
      # be from before that, so their absence deletes nothing.
      private def self.added_later(lines : Array(Given::Line), chosen : Candidate,
                                   candidates : Array(Candidate)) : Set(String)
        named = Set(String).new(lines.compact_map(&.[0]))
        older = candidates.select { |c| c.seq < chosen.seq }.map { |c| Set(String).new(c.lines.map(&.[0])) }
        later = Set(String).new
        said = chosen.lines
        said.each do |(id, _)|
          later << id if !named.includes?(id) && older.any? { |ids| !ids.includes?(id) }
        end
        later
      end

      # The lines that put back what an older version said where the writer
      # was also given a newer one: an undo and a screen that is behind look
      # alike, so they are asked about.
      private def self.undone(lines : Array(Given::Line), note : Array(Line),
                              candidates : Array(Candidate)) : Set(String)
        history = {} of String => Array(String)
        candidates.each do |candidate|
          said = candidate.lines
          said.each { |(id, old)| (history[id] ||= [] of String) << old }
        end
        current = note.to_h
        asked = Set(String).new
        lines.each do |(id, saved)|
          next unless id && (told = history[id]?)
          next if told.last == saved || !told.includes?(saved)
          asked << id if current[id]?.try { |now| now != saved }
        end
        asked
      end

      # For each saved line, the index of the line of `old` it is. Lines keep
      # their order (`ForceAlign`); a line that moved is then found by its
      # text, so that it keeps its id.
      def self.pair(old : Array(String), saved : Array(String)) : Array(Int32?)
        paired = ForceAlign.pair(old, saved)
        taken = Set(Int32).new
        paired.each { |at| taken << at if at }
        free = {} of String => Deque(Int32)
        old.each_with_index do |text, i|
          (free[text] ||= Deque(Int32).new) << i unless taken.includes?(i) || text.blank?
        end
        saved.each_with_index do |text, j|
          next if paired[j]
          paired[j] = free[text]?.try(&.shift?)
        end
        paired
      end

      private def self.alike?(old : String, saved : String) : Bool
        return true if old == saved
        a, b = words(old), words(saved)
        shared = (a & b).size
        shared > 1 || shared * 2 > {a.size, b.size}.max
      end

      private def self.words(line : String) : Set(String)
        line.sub(/\[[ xX]?\]/, "").scan(/[\p{L}\p{N}]+/).map(&.[0].downcase).to_set
      end

      private def self.distance(old : Array(String), saved : Array(String)) : Int32
        same = 0
        pair(old, saved).each_with_index { |at, j| same += 1 if at && old[at] == saved[j] }
        old.size + saved.size - 2 * same
      end

      private def self.label(saved : Array(String), paired : Array(Int32?), old : Array(Line)) : Array(Given::Line)
        saved.map_with_index do |text, j|
          id = paired[j].try { |at| old[at][0] }
          # A stand-in id for a line of saved text that no version holds.
          {id && !id.starts_with?("new-") ? id : nil, text}
        end
      end
    end
  end
end
