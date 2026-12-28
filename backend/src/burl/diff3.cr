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
  # ## Words, not letters
  #
  # A word is what stands between white space, so a number, a date and
  # "(A)" are words. Two writers who changed the same word are asked about,
  # and changes to different words combine (Paul, 2026-12-28). `#merge`
  # therefore composes hunks of whole words and runs of white space. Hunks
  # of letters cannot keep that rule: they make "16 eggs" of "12 eggs" and
  # "6 eggs", and can pair the letters of two different words into a third
  # one that neither writer typed.
  #
  # The letter hunks still have a say: a clash between them is a question
  # whatever the words say.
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
      # Letters first, for their clashes only; the text returned is the
      # words'.
      compose(base_chars, mine_hunks, theirs_hunks) || return nil
      mine_words = word_hunks(base_chars, mine.chars) || return nil
      theirs_words = word_hunks(base_chars, theirs.chars) || return nil
      merged = compose(base_chars, fuller(mine_words, theirs_words),
        fuller(theirs_words, mine_words)) || return nil
      # One side taking away the space beside a word the other added would
      # join two words into one that nobody typed.
      typed = mine.split.to_set | theirs.split.to_set
      merged.split.all? { |word| typed.includes?(word) } ? merged : nil
    end

    # One side's edit as `#hunks` gives it, except that each hunk takes and
    # puts whole words and whole runs of white space.
    def self.word_hunks(base : Array(Char), other : Array(Char)) : Array(Hunk)?
      tokens = tokens(base)
      found = runs(tokens, tokens(other)) || return nil
      offsets = tokens.reduce([0]) { |all, token| all << all.last + token.size }
      found.map { |(start, stop, text)| Hunk.new(offsets[start], offsets[stop], text.join.chars) }
    end

    # `text` cut into its words and the runs of white space between them.
    private def self.tokens(text : Array(Char)) : Array(String)
      text.chunks(&.whitespace?).map { |(_, chars)| chars.join }
    end

    # `hunks`, with each one that `others` repeats with more words before or
    # after it replaced by that longer one: both made the same change, and
    # one also added to it.
    private def self.fuller(hunks : Array(Hunk), others : Array(Hunk)) : Array(Hunk)
      hunks.map do |hunk|
        others.find { |other| adds_to?(other, hunk) } || hunk
      end
    end

    private def self.adds_to?(long : Hunk, short : Hunk) : Bool
      return false unless long.start == short.start && long.stop == short.stop
      size = short.text.size
      return false if short.start == short.stop || size == 0 || long.text.size <= size
      (long.text.first(size) == short.text && long.text[size].whitespace?) ||
        (long.text.last(size) == short.text && long.text[-size - 1].whitespace?)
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
    # what goes there} over base offsets: characters for `#hunks`, words and white
    # space for `#word_hunks`.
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
