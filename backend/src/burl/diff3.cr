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
  # ## One word, two writers
  #
  # A word is what stands between white space, so a number, a date and
  # "(A)" are words. When both sides changed one word of the base, or stuck
  # letters to it, and did not leave the same word there, the answer is nil
  # even though the character hunks would compose: "2 eggs" made "12 eggs"
  # by one writer and "6 eggs" by the other is not "16 eggs" (Paul,
  # 2026-12-28). Which words a side changed is read off a diff of the word
  # lists, not off the character hunks, so a word added beside another is
  # not a change to it.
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
      spans = clashing_words(base_chars, mine.chars, theirs.chars) || return nil
      return nil unless spans.empty?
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
      runs(base, other).try(&.map { |(start, stop, text)| Hunk.new(start, stop, text) })
    end

    # The replacements that turn `base` into `other`, each as {start, stop,
    # what goes there} over base offsets: characters for `#hunks`, words for
    # `#word_changes`.
    private def self.runs(base : Array(T), other : Array(T)) : Array({Int32, Int32, Array(T)})? forall T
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
      return [] of {Int32, Int32, Array(T)} if b_mid.empty? && o_mid.empty?
      if b_mid.empty? || o_mid.empty?
        # Pure insertion or pure deletion: one hunk, no table needed.
        return [{prefix, prefix + b_mid.size, o_mid}]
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

      found = [] of {Int32, Int32, Array(T)}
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
        text = [] of T
        while i < b_mid.size || j < o_mid.size
          if i < b_mid.size && (j >= o_mid.size || table[(i + 1) * cols + j] >= table[i * cols + j + 1])
            i += 1
          elsif j < o_mid.size
            text << o_mid[j]
            j += 1
          end
          break if i < b_mid.size && j < o_mid.size && b_mid[i] == o_mid[j]
        end
        found << {prefix + start, prefix + i, text}
      end
      found
    end

    # The words of `text`, each with where it stands.
    private def self.words(text : Array(Char)) : Array({Int32, Int32, String})
      found = [] of {Int32, Int32, String}
      start = 0
      (0..text.size).each do |i|
        next unless i == text.size || text[i].whitespace?
        found << {start, i, text[start...i].join} if i > start
        start = i + 1
      end
      found
    end

    # What one side did to the base's words `from...to`: put `words` there.
    private record Change, from : Int32, to : Int32, words : Array(String)

    # One side's changes to the words of the base. A run that puts as many
    # words as it takes is read word by word.
    private def self.word_changes(base : Array(String), other : Array(String)) : Array(Change)?
      found = [] of Change
      (runs(base, other) || return nil).each do |(from, to, words)|
        if to - from == words.size
          words.each_with_index { |word, i| found << Change.new(from + i, from + i + 1, [word]) }
        else
          found << Change.new(from, to, words)
        end
      end
      found
    end

    # True when two changes over the same words left the same thing there,
    # or one of them left it with more words before or after.
    private def self.agree?(a : Change, b : Change) : Bool
      return false unless a.from == b.from && a.to == b.to
      short, long = a.words.size <= b.words.size ? {a.words, b.words} : {b.words, a.words}
      return long.empty? if short.empty?
      long.first(short.size) == short || long.last(short.size) == short
    end

    # Where in the base the words stand that both sides changed differently,
    # in order. Nil when there are too many words to compare.
    private def self.clashing_words(base : Array(Char), mine : Array(Char),
                                    theirs : Array(Char)) : Array({Int32, Int32})?
      spans = words(base)
      texts = spans.map(&.[2])
      mine_changes = word_changes(texts, words(mine).map(&.[2])) || return nil
      theirs_changes = word_changes(texts, words(theirs).map(&.[2])) || return nil
      clashing = Set(Int32).new
      mine_changes.each do |a|
        theirs_changes.each do |b|
          from = Math.max(a.from, b.from)
          to = Math.min(a.to, b.to)
          (from...to).each { |i| clashing << i } if from < to && !agree?(a, b)
        end
      end
      clashing.to_a.sort!.map { |i| {spans[i][0], spans[i][1]} }
    end

    # Both sides' hunks with every word they changed differently taken whole:
    # each side's hunks on such a word become one, so the two collide over
    # the word and neither side's letters are mixed into the other's.
    def self.widen(base : Array(Char), mine : Array(Hunk), theirs : Array(Hunk)) : {Array(Hunk), Array(Hunk)}
      spans = clashing_words(base, stitch(base, mine).chars, stitch(base, theirs).chars)
      return {mine, theirs} unless spans
      {whole(base, mine, spans), whole(base, theirs, spans)}
    end

    private def self.whole(base : Array(Char), hunks : Array(Hunk), spans : Array({Int32, Int32})) : Array(Hunk)
      spans.reduce(hunks) do |list, (start, stop)|
        touching = list.select { |hunk| hunk.stop >= start && hunk.start <= stop }
        next list if touching.empty?
        from = Math.min(start, touching.first.start)
        to = Math.max(stop, touching.last.stop)
        wide = Hunk.new(from, to, reconstruct(base, touching, from, to))
        list.reject { |hunk| touching.includes?(hunk) }.push(wide).sort_by!(&.start)
      end
    end

    # True when two hunks' base ranges genuinely collide: their ranges
    # intersect, or — the one zero-width case ranges alone cannot
    # express — both are insertions at the identical offset. Shared by
    # `#compose` and `#compose_partial` so the two walks cannot drift
    # apart on what "overlap" means.
    private def self.overlapping?(a : Hunk, b : Hunk) : Bool
      return true if a.stop > b.start && b.stop > a.start
      a.start == b.start && a.start == a.stop && b.start == b.stop
    end

    # Stitches a list of same-side-ordered, non-overlapping hunks back
    # over `base` into one string. Shared by `#compose` and
    # `#compose_partial` — both walks produce this exact shape, a flat
    # list of hunks to splice in order, and differ only in *how* they
    # decide what goes in that list.
    private def self.stitch(base : Array(Char), merged : Array(Hunk)) : String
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
          return nil if overlapping?(current, other)
        end
        merged << current
        take_mine ? (i += 1) : (j += 1)
      end

      stitch(base, merged)
    end

    # One colliding pair from `#compose_partial`'s walk: `mine`'s hunk
    # and `theirs`' hunk over the same (or a zero-width-adjacent) base
    # span. A caller wanting to highlight exactly what is unresolved
    # needs both sides' text, not just which offsets were involved.
    record Overlap, mine : Hunk, theirs : Hunk

    # Reconstructs `base[start...stop)` using only `hunks`' edits inside
    # that window — the "mine's version of this stretch" primitive
    # `#compose_partial` needs for a whole colliding cluster, not just
    # one hunk. `hunks` must be in base order and hold only hunks whose
    # range falls within `[start, stop)`, which is how
    # `#compose_partial` builds `cluster_mine`.
    private def self.reconstruct(base : Array(Char), hunks : Array(Hunk), start : Int32, stop : Int32) : Array(Char)
      chars = [] of Char
      pos = start
      hunks.each do |hunk|
        base[pos...hunk.start].each { |ch| chars << ch }
        hunk.text.each { |ch| chars << ch }
        pos = hunk.stop
      end
      base[pos...stop].each { |ch| chars << ch }
      chars
    end

    # `#compose`'s walk, except a collision is recorded rather than
    # aborting the whole merge. Same inputs and the same overlap rule
    # (`#overlapping?`, shared with `#compose` so the two cannot disagree
    # on what counts as one) — the difference is entirely in what
    # happens *at* a collision: `#compose` returns nil and throws away
    # both hunk lists; this keeps walking, keeps mine's text for the
    # colliding span in the merged output (matching
    # `Conflicts::Resolution`'s existing default — a conflict never
    # guesses an ordering, it defaults to what is already there), and
    # appends every colliding pair to `overlaps` instead of stopping.
    #
    # Not a wrapper around `#compose` with a retry: `#compose` discards
    # its hunk lists the instant it finds one overlap, so there is
    # nothing to resume from. This is a genuine second walk, and it is
    # not a simple one-hunk-vs-one-hunk swap like `#compose`'s either.
    # Two edits that read as "one change" in the source text — mine
    # rewrites a whole word, theirs tweaks one letter inside it — can
    # still surface as *several* hunks on one side once base characters
    # inside that word happen to also appear in the replacement (the
    # LCS backtrack matches them and splits around them). A version of
    # this that paired off exactly one mine hunk against exactly one
    # theirs hunk per collision, then moved on, was tried first and
    # leaked the *other* fragments of that word straight into the merged
    # text — `overlapping?` said the pair collided, which was true, but
    # untrue of only that pair. So collisions are grown into clusters:
    # starting from one colliding (mine, theirs) pair, absorb every
    # further hunk from either side whose start falls before the
    # cluster's current end, extending that end as each is absorbed,
    # until nothing more qualifies. Every base character the cluster
    # spans is then re-derived from mine's own hunks over that span
    # (`#reconstruct`) — never theirs' — so no fragment from either side
    # can leak in from outside the chosen text.
    #
    # Public for the same reason `#hunks` is: a caller (the merge-editor
    # UI, #215) needs the `Overlap` list itself to know which spans are
    # unresolved, and a spec that could only observe the merged string
    # would pass with wrong classifications that happen to produce the
    # same text.
    def self.compose_partial(base : Array(Char), mine : Array(Hunk), theirs : Array(Hunk)) : {String, Array(Overlap)}
      mine, theirs = widen(base, mine, theirs)
      merged = [] of Hunk
      overlaps = [] of Overlap
      i = 0
      j = 0
      while i < mine.size || j < theirs.size
        m = i < mine.size ? mine[i] : nil
        t = j < theirs.size ? theirs[j] : nil

        if m && t && m == t
          # The identical edit made twice is one edit, not a collision.
          merged << m
          i += 1
          j += 1
          next
        end

        if m && t && overlapping?(m, t)
          cluster_mine = [m]
          cluster_theirs = [t]
          i += 1
          j += 1
          cluster_end = Math.max(m.stop, t.stop)
          loop do
            nm = i < mine.size ? mine[i] : nil
            nt = j < theirs.size ? theirs[j] : nil
            if nm && nm.start < cluster_end
              cluster_mine << nm
              cluster_end = Math.max(cluster_end, nm.stop)
              i += 1
            elsif nt && nt.start < cluster_end
              cluster_theirs << nt
              cluster_end = Math.max(cluster_end, nt.stop)
              j += 1
            else
              break
            end
          end

          cluster_mine.each do |mh|
            cluster_theirs.each do |th|
              overlaps << Overlap.new(mine: mh, theirs: th) if overlapping?(mh, th)
            end
          end

          cluster_start = Math.min(cluster_mine.first.start, cluster_theirs.first.start)
          merged << Hunk.new(cluster_start, cluster_end,
            reconstruct(base, cluster_mine, cluster_start, cluster_end))
          next
        end

        if m && (t.nil? || {m.start, m.stop} <= {t.start, t.stop})
          merged << m
          i += 1
        else
          merged << t.not_nil!
          j += 1
        end
      end

      {stitch(base, merged), overlaps}
    end
  end
end
