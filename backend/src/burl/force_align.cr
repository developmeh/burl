module Burl
  # Which of a note's lines each line of a forced whole body is meant to
  # replace (plan 2052, FORCEALIGN; Paul, 2026-12-05: "line it up by
  # text; only lines that really differ are filed").
  #
  # A forced `burl_note_set_body` with `body` names no line ids, so
  # something has to guess. It used to guess by position: sent line i was
  # the note's line i. One line added at the top then put every later
  # line on its neighbor, and each was filed as a conflict. On burl.burl,
  # note 1750 got 8 such conflicts (rows 3-10, 2026-11-24), and answering
  # them "theirs" wrote each line over its neighbor.
  #
  # This lines the two lists up instead, as one alignment that keeps
  # both orders:
  #
  # - a sent line equal to a note line pairs with it, and wins over
  #   anything else (`EQUAL`);
  # - two lines that differ can pair, scoring how many words they share
  #   (`.similarity`), so a shifted region pairs each line with its
  #   look-alike rather than its neighbor;
  # - a line left unpaired scores nothing: a sent one is added as new,
  #   and a note one is not named, so a forced write keeps it.
  #
  # A tie goes to the pair. That is why one changed line with no word in
  # common still pairs with the line it replaced, and is filed, rather
  # than being added beside it: the pair scores 0, the same as two gaps.
  # A bonus per pair was tried and measured to change no spec; where it
  # would differ, it pairs unrelated lines over lines that share words.
  #
  # The table is `current.size * sent.size` cells after the common start
  # and end are trimmed. Past `MAX_CELLS` the middle pairs by position,
  # as before, which is what a rewrite of most of a long note would get
  # from any guess.
  module ForceAlign
    EQUAL     =       2.0
    MAX_CELLS = 1_000_000

    # For each sent line, the index of the note line it replaces, or nil
    # for a new line.
    def self.pair(current : Array(String), sent : Array(String)) : Array(Int32?)
      paired = Array(Int32?).new(sent.size, nil)
      head = 0
      while head < current.size && head < sent.size && current[head] == sent[head]
        paired[head] = head
        head += 1
      end
      tail = 0
      while tail < current.size - head && tail < sent.size - head &&
            current[current.size - 1 - tail] == sent[sent.size - 1 - tail]
        paired[sent.size - 1 - tail] = current.size - 1 - tail
        tail += 1
      end
      old = current[head...current.size - tail]
      fresh = sent[head...sent.size - tail]
      middle = if old.size.to_i64 * fresh.size.to_i64 > MAX_CELLS
                 Array(Int32?).new(fresh.size) { |j| j < old.size ? j : nil }
               else
                 align(old, fresh)
               end
      middle.each_with_index { |at, j| paired[head + j] = at.try(&.+(head)) }
      paired
    end

    # How alike two lines read: the Dice coefficient of their word sets,
    # 0.0 to 1.0. Words are runs of letters and digits, lowercased, two
    # characters or more. A todo.txt completion mark ("x 2026-11-24 ") and
    # priority ("(A) ") are dropped first, because ticking a task adds the
    # one and drops the other, and the line is still that task.
    def self.similarity(a : String, b : String) : Float64
      left = words(a)
      right = words(b)
      return 0.0 if left.empty? || right.empty?
      2.0 * (left & right).size / (left.size + right.size)
    end

    private MARKS = /\A\s*(?:x\s+\d{4}-\d{2}-\d{2}\s+(?:\d{4}-\d{2}-\d{2}\s+)?)?(?:\([A-Z]\)\s+)?/

    private def self.words(text : String) : Set(String)
      text.sub(MARKS, "").downcase.scan(/[\p{L}\p{N}]+/).map(&.[0]).reject(&.size.< 2).to_set
    end

    private def self.align(old : Array(String), fresh : Array(String)) : Array(Int32?)
      rows = old.size + 1
      cols = fresh.size + 1
      score = Array(Float64).new(rows * cols, 0.0)
      # 0 = from the diagonal (a pair), 1 = from above (old line skipped),
      # 2 = from the left (sent line added).
      step = Array(UInt8).new(rows * cols, 0_u8)
      (1...rows).each { |i| step[i * cols] = 1_u8 }
      (1...cols).each { |j| step[j] = 2_u8 }
      (1...rows).each do |i|
        (1...cols).each do |j|
          a = old[i - 1]
          b = fresh[j - 1]
          gain = a == b ? EQUAL : similarity(a, b)
          best = score[(i - 1) * cols + j - 1] + gain
          move = 0_u8
          if (up = score[(i - 1) * cols + j]) > best
            best = up
            move = 1_u8
          end
          if (left = score[i * cols + j - 1]) > best
            best = left
            move = 2_u8
          end
          score[i * cols + j] = best
          step[i * cols + j] = move
        end
      end
      paired = Array(Int32?).new(fresh.size, nil)
      i = old.size
      j = fresh.size
      while i > 0 || j > 0
        case step[i * cols + j]
        when 0_u8
          paired[j - 1] = i - 1
          i -= 1
          j -= 1
        when 1_u8 then i -= 1
        else           j -= 1
        end
      end
      paired
    end
  end
end
