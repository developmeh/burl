module Burl
  # Character-region three-way merge inside one block's text (#149).
  #
  # Blocks are lines (ticket #40), so "same block, non-overlapping
  # regions" means character ranges within one line: base `(A) task`
  # edited to `(B) task` on one side and `(A) task +tag` on the other
  # composes to `(B) task +tag`, because the two edits touch disjoint
  # spans of the base. That composition is what tier 2 of the merge
  # promises, and it is all this module does — pure Crystal over three
  # strings, no database, no knowledge of what a block is.
  #
  # ## The rule
  #
  # Each side's edit is expressed as hunks over *base* offsets: "replace
  # base[start...stop] with this text". Two hunks from different sides
  # compose when their base ranges do not overlap; they conflict when the
  # ranges intersect, and — the one zero-width case ranges cannot
  # express — when both sides insert different text at the same offset.
  # Hunks that merely *touch* (one ends where the other starts) compose:
  # they claim disjoint characters, and "adjacent" is exactly the case a
  # sloppier containment check would wrongly conflict on. Two sides that
  # made the *identical* change deduplicate to one hunk rather than
  # colliding with themselves.
  #
  # A conflict here is never resolved here: `merge` returns nil and the
  # caller queues the block (tier 3). Character-interleaving two
  # overlapping rewrites produces text neither author wrote, which is the
  # outcome the conflict queue exists to prevent.
  #
  # ## Cost, and the bail-out
  #
  # Hunks come from a longest-common-subsequence table, which is
  # quadratic in the text it diffs. Common prefix and suffix are trimmed
  # first — a real single-line edit reduces to a few characters of
  # middle — and anything still too large after trimming conflicts
  # rather than stalling a merge: a block that big is not a line anyone
  # hand-edited twice, and "queued for a human" is a better failure than
  # seconds of DP inside the apply transaction.
  module Diff3
    # Inputs longer than this (in characters) never enter the DP at all.
    MAX_CHARS = 5_000

    # ...and even under that, the post-trim table is capped: 2000x2000
    # Int32 cells is ~16 MB for one comparison, which is the most a
    # single block merge is allowed to cost.
    MAX_TABLE_CELLS = 4_000_000

    # A replacement of `base[start...stop]` with `text`. `start == stop`
    # is a pure insertion at that offset.
    record Hunk, start : Int32, stop : Int32, text : Array(Char)

    # The merged text, or nil when the two sides' edits overlap and a
    # human has to choose. Never raises; every input has one of those two
    # answers.
    def self.merge(base : String, mine : String, theirs : String) : String?
      # The trivial agreements first, before any character work: both
      # sides identical (either may stand for both), or one side left
      # the base alone (the other side's edit is the whole answer).
      return mine if mine == theirs
      return theirs if base == mine
      return mine if base == theirs

      return nil if base.size > MAX_CHARS || mine.size > MAX_CHARS || theirs.size > MAX_CHARS

      base_chars = base.chars
      mine_hunks = hunks(base_chars, mine.chars) || return nil
      theirs_hunks = hunks(base_chars, theirs.chars) || return nil
      compose(base_chars, mine_hunks, theirs_hunks)
    end

    # One side's edit as hunks over base offsets, or nil when the
    # post-trim texts are still too large to diff.
    #
    # Not private, because the spec pins the hunk shapes themselves —
    # adjacency and overlap live or die on exact offsets, and a spec
    # that could only observe merged output would pass with off-by-ones
    # that happen to cancel.
    def self.hunks(base : Array(Char), other : Array(Char)) : Array(Hunk)?
      # Trim the common prefix and suffix; the DP only sees the middle.
      # Suffix stops before the prefix to keep the two claims disjoint
      # ("aba" vs "ababa": the prefix may not also be counted as suffix).
      prefix = 0
      max_prefix = Math.min(base.size, other.size)
      while prefix < max_prefix && base[prefix] == other[prefix]
        prefix += 1
      end
      suffix = 0
      max_suffix = Math.min(base.size, other.size) - prefix
      while suffix < max_suffix && base[base.size - 1 - suffix] == other[other.size - 1 - suffix]
        suffix += 1
      end

      b_mid = base[prefix, base.size - prefix - suffix]
      o_mid = other[prefix, other.size - prefix - suffix]
      return [] of Hunk if b_mid.empty? && o_mid.empty?
      if b_mid.empty? || o_mid.empty?
        # Pure insertion or pure deletion: one hunk, no table needed.
        return [Hunk.new(prefix, prefix + b_mid.size, o_mid)]
      end
      return nil if (b_mid.size.to_i64 + 1) * (o_mid.size + 1) > MAX_TABLE_CELLS

      # Longest common subsequence lengths, then a backtrack that groups
      # every run of non-matching characters into one hunk. `table[i][j]`
      # is the LCS length of b_mid[i..] against o_mid[j..].
      rows = b_mid.size + 1
      cols = o_mid.size + 1
      table = Array(Int32).new(rows * cols, 0)
      (b_mid.size - 1).downto(0) do |i|
        (o_mid.size - 1).downto(0) do |j|
          table[i * cols + j] =
            if b_mid[i] == o_mid[j]
              table[(i + 1) * cols + j + 1] + 1
            else
              Math.max(table[(i + 1) * cols + j], table[i * cols + j + 1])
            end
        end
      end

      found = [] of Hunk
      i = 0
      j = 0
      while i < b_mid.size || j < o_mid.size
        if i < b_mid.size && j < o_mid.size && b_mid[i] == o_mid[j]
          i += 1
          j += 1
          next
        end
        # A maximal run of deletions and insertions becomes one
        # replacement hunk anchored at the base offset it starts on.
        start = i
        text = [] of Char
        while i < b_mid.size || j < o_mid.size
          if i < b_mid.size && (j >= o_mid.size || table[(i + 1) * cols + j] >= table[i * cols + j + 1])
            i += 1
          elsif j < o_mid.size
            text << o_mid[j]
            j += 1
          end
          break if i < b_mid.size && j < o_mid.size && b_mid[i] == o_mid[j]
        end
        found << Hunk.new(prefix + start, prefix + i, text)
      end
      found
    end

    # Interleave two sides' hunks over one base, or nil on the first
    # overlap. Hunks within one side never overlap by construction, so
    # every collision found here is genuinely between the two sides.
    private def self.compose(base : Array(Char), mine : Array(Hunk), theirs : Array(Hunk)) : String?
      merged = [] of Hunk
      i = 0
      j = 0
      while i < mine.size || j < theirs.size
        m = i < mine.size ? mine[i] : nil
        t = j < theirs.size ? theirs[j] : nil
        take_mine =
          if m && t
            # Earlier base position first; at a tie the shorter range
            # (an insertion) precedes the replacement it abuts, which
            # keeps the walk deterministic without affecting overlap.
            {m.start, m.stop} <= {t.start, t.stop}
          else
            !m.nil?
          end
        current = take_mine ? m.not_nil! : t.not_nil!
        other = take_mine ? t : m

        if other
          if current == other
            # The identical edit made twice is one edit.
            i += 1
            j += 1
            merged << current
            next
          end
          # Overlapping base ranges conflict; so do two different
          # zero-width insertions at one offset, which ranges alone
          # cannot distinguish from harmless adjacency.
          return nil if current.stop > other.start && other.stop > current.start
          return nil if current.start == other.start && current.start == current.stop &&
                        other.start == other.stop
        end
        merged << current
        take_mine ? (i += 1) : (j += 1)
      end

      String.build do |io|
        pos = 0
        merged.each do |hunk|
          base[pos...hunk.start].each { |ch| io << ch }
          hunk.text.each { |ch| io << ch }
          pos = hunk.stop
        end
        base[pos..].each { |ch| io << ch }
      end
    end
  end
end
