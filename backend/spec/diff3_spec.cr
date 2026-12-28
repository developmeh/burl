require "./spec_helper"

# The character-region merge under tier 2 of reintegration (#149).
# `Diff3.merge` never sees a database; every behaviour here is a pure
# function of three strings, which is why these run in microseconds and
# why `import_spec.cr` can lean on the tiers without re-proving them.
describe Burl::Diff3 do
  describe ".merge" do
    it "composes non-overlapping edits to one line — the todo.txt case" do
      Burl::Diff3.merge("(A) task", "(B) task", "(A) task +tag")
        .should eq("(B) task +tag")
    end

    it "composes in the other order too" do
      Burl::Diff3.merge("(A) task", "(A) task +tag", "(B) task")
        .should eq("(B) task +tag")
    end

    it "takes the only side that changed" do
      Burl::Diff3.merge("same", "same", "different").should eq("different")
      Burl::Diff3.merge("same", "different", "same").should eq("different")
    end

    it "returns the common answer when both sides made the identical edit" do
      Burl::Diff3.merge("base", "edited", "edited").should eq("edited")
    end

    it "composes edits at opposite ends of a long line" do
      base = "start middle end"
      Burl::Diff3.merge(base, "START middle end", "start middle END")
        .should eq("START middle END")
    end

    it "composes adjacent hunks on different words -- touching is not overlapping" do
      # Mine inserts before the space, theirs rewrites the word after it:
      # the two hunks share no base character and no word.
      Burl::Diff3.merge("abc def", "abc! def", "abc UVW").should eq("abc! UVW")
    end

    it "conflicts when the two sides rewrite overlapping regions" do
      Burl::Diff3.merge("the quick fox", "the slow fox", "the rapid fox")
        .should be_nil
    end

    it "conflicts on two different insertions at the same offset" do
      # Zero-width ranges cannot overlap, so this is the case the rule
      # names explicitly rather than leaning on range arithmetic.
      Burl::Diff3.merge("ab", "aXb", "aYb").should be_nil
    end

    it "does not conflict on the same insertion made twice" do
      Burl::Diff3.merge("ab", "aXb", "aXb").should eq("aXb")
    end

    it "composes a deletion with a disjoint edit" do
      Burl::Diff3.merge("one two three", "two three", "one two THREE")
        .should eq("two THREE")
    end

    it "conflicts a deletion against an edit inside the deleted span" do
      Burl::Diff3.merge("one two three", "one three", "one TWO three")
        .should be_nil
    end

    it "composes an insertion into text the other side did not touch there" do
      Burl::Diff3.merge("alpha beta", "alpha beta gamma", "ALPHA beta")
        .should eq("ALPHA beta gamma")
    end

    it "handles multi-byte text by character, never splitting a codepoint" do
      Burl::Diff3.merge("héllo wörld", "héllo wörld!", "Héllo wörld")
        .should eq("Héllo wörld!")
    end

    it "merges edits to an empty base as a same-offset insertion conflict" do
      Burl::Diff3.merge("", "mine", "theirs").should be_nil
    end

    it "bails to conflict rather than diffing text past the size cap" do
      big = "x" * (Burl::Diff3::MAX_CHARS + 1)
      Burl::Diff3.merge(big, big + "a", "b" + big).should be_nil
    end

    it "still composes on long text when the trimmed middles are small" do
      middle = "y" * 4_000
      base = "a #{middle} z"
      Burl::Diff3.merge(base, "A #{middle} z", "a #{middle} Z").should eq("A #{middle} Z")
    end
  end

  describe ".hunks" do
    it "anchors a replacement at exact base offsets" do
      found = Burl::Diff3.hunks("(A) task".chars, "(B) task".chars).not_nil!
      found.size.should eq(1)
      found[0].start.should eq(1)
      found[0].stop.should eq(2)
      found[0].text.should eq(['B'])
    end

    it "reports a pure insertion as a zero-width hunk" do
      found = Burl::Diff3.hunks("(A) task".chars, "(A) task +tag".chars).not_nil!
      found.size.should eq(1)
      found[0].start.should eq(8)
      found[0].stop.should eq(8)
      found[0].text.join.should eq(" +tag")
    end

    it "reports a pure deletion as a hunk with empty text" do
      found = Burl::Diff3.hunks("one two three".chars, "one three".chars).not_nil!
      found.size.should eq(1)
      found[0].text.join.should eq("")
      (found[0].stop - found[0].start).should eq(4)
    end
  end

  # `#compose_partial` is `#compose`'s walk with the bail-to-nil replaced
  # by "collect and keep going" — same hunk-interleaving, same overlap
  # rule (`#overlapping?`), so these examples mirror `.merge`'s cases
  # above one-for-one wherever there is a matching case, plus the shapes
  # only `#compose_partial` can show (a non-nil `Overlap` list). Exact
  # hunk/overlap shapes are pinned for `.hunks`' reason: a spec that only
  # looked at the merged string would pass with the wrong span recorded
  # as the collision, so long as the text came out the same.
  describe ".compose_partial" do
    it "merges non-overlapping hunks identically to #compose, with no overlaps" do
      base = "abc def".chars
      mine_hunks = Burl::Diff3.hunks(base, "XYZ def".chars).not_nil!
      theirs_hunks = Burl::Diff3.hunks(base, "abc UVW".chars).not_nil!

      text, overlaps = Burl::Diff3.compose_partial(base, mine_hunks, theirs_hunks)
      text.should eq("XYZ UVW")
      overlaps.should eq([] of Burl::Diff3::Overlap)
    end

    it "keeps mine's text across a genuine overlap, and names both hunks" do
      # "slow" and "zebra" share no letters with "quick" or with each
      # other, so each side's diff against "quick" reduces to exactly
      # one hunk — a clean single colliding pair, not the fragmented
      # case the next example pins.
      base = "the quick fox".chars
      mine_hunks = Burl::Diff3.hunks(base, "the slow fox".chars).not_nil!
      theirs_hunks = Burl::Diff3.hunks(base, "the zebra fox".chars).not_nil!

      text, overlaps = Burl::Diff3.compose_partial(base, mine_hunks, theirs_hunks)
      text.should eq("the slow fox")
      overlaps.size.should eq(1)
      overlaps[0].mine.should eq(mine_hunks[0])
      overlaps[0].theirs.should eq(theirs_hunks[0])
    end

    # A first pass at this method paired exactly one mine hunk against
    # exactly one theirs hunk per collision, then moved on to the next
    # pair — and leaked a stray fragment straight into the merged text.
    # "quick" and "rapid" share the letter 'i', which the LCS backtrack
    # matches, splitting theirs' side of this one-word edit into *two*
    # hunks around it; mine's side ("slow", sharing nothing with
    # "quick") is a single hunk spanning the whole word. A one-to-one
    # pairing consumes mine's hunk against the first theirs fragment and
    # leaves the second dangling to be spliced in verbatim — text
    # neither author wrote, exactly what this module exists to prevent.
    # `#compose_partial` instead grows the whole colliding region into
    # one cluster and rebuilds it from mine's hunks alone.
    it "merges a whole colliding cluster from mine's side, even when the other side fragments" do
      base = "the quick fox".chars
      mine_hunks = Burl::Diff3.hunks(base, "the slow fox".chars).not_nil!
      theirs_hunks = Burl::Diff3.hunks(base, "the rapid fox".chars).not_nil!
      theirs_hunks.size.should eq(2) # pins the fragmentation this guards against

      text, overlaps = Burl::Diff3.compose_partial(base, mine_hunks, theirs_hunks)
      text.should eq("the slow fox")
      # Mine's one hunk collides with both of theirs' fragments.
      overlaps.size.should eq(2)
      overlaps.map(&.mine).uniq.should eq(mine_hunks)
      overlaps.map(&.theirs).sort_by(&.start).should eq(theirs_hunks)
    end

    it "catches two different zero-width insertions at the same offset as an overlap" do
      base = "ab".chars
      mine_hunks = Burl::Diff3.hunks(base, "aXb".chars).not_nil!
      theirs_hunks = Burl::Diff3.hunks(base, "aYb".chars).not_nil!

      text, overlaps = Burl::Diff3.compose_partial(base, mine_hunks, theirs_hunks)
      # Mine's insertion wins the text, same default as a range overlap.
      text.should eq("aXb")
      overlaps.size.should eq(1)
      overlaps[0].mine.should eq(mine_hunks[0])
      overlaps[0].theirs.should eq(theirs_hunks[0])
    end

    it "does not flag the identical edit made twice as an overlap" do
      base = "ab".chars
      mine_hunks = Burl::Diff3.hunks(base, "aXb".chars).not_nil!
      theirs_hunks = Burl::Diff3.hunks(base, "aXb".chars).not_nil!

      text, overlaps = Burl::Diff3.compose_partial(base, mine_hunks, theirs_hunks)
      text.should eq("aXb")
      overlaps.should eq([] of Burl::Diff3::Overlap)
    end

    it "collects every independent overlap, not just the first" do
      # Two disjoint colliding spans, one at each end, with an untouched
      # common middle between them so each produces its own single hunk
      # on both sides rather than one wide one — and "AAA"/"XXX" and
      # "BBB"/"YYY" share no letters with "one"/"five" or each other, so
      # neither position fragments the way the cluster example above
      # does.
      base = "one two three four five".chars
      mine_hunks = Burl::Diff3.hunks(base, "AAA two three four BBB".chars).not_nil!
      theirs_hunks = Burl::Diff3.hunks(base, "XXX two three four YYY".chars).not_nil!

      text, overlaps = Burl::Diff3.compose_partial(base, mine_hunks, theirs_hunks)
      text.should eq("AAA two three four BBB")
      overlaps.size.should eq(2)
      overlaps.map(&.mine).should eq(mine_hunks)
      overlaps.map(&.theirs).should eq(theirs_hunks)
    end
  end

  # When both writers changed one word, burl asks (Paul, 2026-12-28). A word
  # is what stands between white space. Each row is {base, one writer, the
  # other}, and every row is merged both ways round.
  describe "two changes to one word" do
    {
      {"a number", "2 eggs", "12 eggs", "6 eggs"},
      {"a date", "call due:2026-12-01", "call due:2026-12-11", "call due:2027-12-01"},
      {"a room", "room 101", "room 102", "room 201"},
      {"a capital and a plural", "buy egg", "buy eggs", "buy Egg"},
      {"a plural and another word for it", "buy box", "buy boxes", "buy crate"},
      {"a plural rewritten and another word", "one city", "one cities", "one town"},
      {"a plural rewritten and a capital", "one city", "one cities", "one City"},
      {"a plural and a word added after it", "buy egg", "buy eggs", "buy egg today"},
      {"a spelling fixed and an ending changed", "we accomodate", "we accommodate", "we accomodated"},
      {"a capital and a comma", "buy eggs now", "buy Eggs now", "buy eggs, now"},
      {"one end of a word each", "take abcdef", "take XYZdef", "take abcUVW"},
      {"a word deleted and changed", "one two three", "one three", "one twos three"},
      {"two words joined", "set up now", "setup now", "set Up now"},
      {"one word split", "setup the box", "set up the box", "Setup the box"},
      {"words parted by a tab", "a\t10\tb", "a\t110\tb", "a\t12\tb"},
      {"an indented line", "    retry 30", "    retry 130", "    retry 36"},
      {"a line with no spaces", "卵を二個買う", "大きい卵を二個買う", "卵を二個買うよ"},
      {"the same word under an ideographic space", "卵　20", "卵　120", "卵　26"},
    }.each do |(what, base, one, other)|
      it "asks about #{what}" do
        Burl::Diff3.merge(base, one, other).should be_nil
        Burl::Diff3.merge(base, other, one).should be_nil
      end
    end

    {
      {"a word added on each side", "eggs", "6 eggs", "eggs x12", "6 eggs x12"},
      {"a priority and a tag", "(A) task", "(B) task", "(A) task +tag", "(B) task +tag"},
      {"two different words", "the cat sat", "the dog sat", "the cat ran", "the dog ran"},
      {"the same change twice", "buy egg", "buy eggs", "buy eggs", "buy eggs"},
      {"a plural and a number", "1 egg", "1 eggs", "2 egg", "2 eggs"},
      {"a word deleted and another changed", "one two three", "two three", "one two THREE", "two THREE"},
      {"the same word deleted twice", "one two three", "one three", "one three", "one three"},
      {"the same word changed twice beside a change to another", "buy egg now", "buy eggs now", "buy eggs today", "buy eggs today"},
      {"the same word changed twice, one also adding a word", "buy egg", "buy eggs", "buy fresh eggs", "buy fresh eggs"},
      {"leading indent and a word", "retry 30", "    retry 30", "retry 60", "    retry 60"},
      {"a tab for a space and a word", "due 30", "due\t30", "due 60", "due\t60"},
    }.each do |(what, base, one, other, merged)|
      it "combines #{what}" do
        Burl::Diff3.merge(base, one, other).should eq(merged)
        Burl::Diff3.merge(base, other, one).should eq(merged)
      end
    end

    it "asks about one word of a line at the size cap, and combines two far apart" do
      words = (["ab"] * ((Burl::Diff3::MAX_CHARS - 2) // 3)).join(" ")
      base = "1 #{words} 2"[0, Burl::Diff3::MAX_CHARS - 1]
      Burl::Diff3.merge(base, "3" + base[1..], "4" + base[1..]).should be_nil
      Burl::Diff3.merge(base, "3" + base[1..], base[0..-2] + "Q").should eq("3" + base[1..-2] + "Q")
    end

    it "names the whole word to a person choosing, and keeps one side of it" do
      base = "2 eggs".chars
      text, overlaps = Burl::Diff3.compose_partial(base,
        Burl::Diff3.word_hunks(base, "12 eggs".chars).not_nil!,
        Burl::Diff3.word_hunks(base, "6 eggs".chars).not_nil!)
      text.should eq("12 eggs")
      overlaps.size.should eq(1)
      {overlaps[0].mine.start, overlaps[0].mine.stop}.should eq({0, 1})
    end
  end

  # Letter hunks can pair the letters of two different words and write a
  # third: "the car cat" and "the cut" of "the cat" made "the cur cat".
  describe "changes to different words" do
    {
      {"the cat", "the car cat", "the cut", "the car cut"},
      {"call Ana", "call Anna Ana", "call Ada", "call Anna Ada"},
    }.each do |(base, one, other, merged)|
      it "writes #{merged.inspect}, only words somebody typed" do
        Burl::Diff3.merge(base, one, other).should eq(merged)
        Burl::Diff3.merge(base, other, one).should eq(merged)
      end
    end

    it "keeps two properties over many made-up lines" do
      random = Random.new(3131)
      vocabulary = %w[a an Ana Anna Ada cat car cut egg eggs 12 6 (A) (B) call buy]
      spaces = [" ", " ", " ", "  ", "\t"]
      # Words at even places, the white space between them at odd ones.
      edit = ->(line : Array(String)) do
        next_line = line.dup
        word = random.rand((next_line.size + 1) // 2) * 2
        case random.rand(6)
        when 0 then next_line[word] = vocabulary.sample(random)
        when 1
          letters = next_line[word].chars
          letters.insert(random.rand(letters.size + 1), "aersu1".chars.sample(random))
          next_line[word] = letters.join
        when 2 then next_line.insert(word, spaces.sample(random)).insert(word, vocabulary.sample(random))
        when 3
          next_line.delete_at(word, 2) if word + 2 < next_line.size
        when 4
          next_line[word + 1] = spaces.sample(random) if word + 1 < next_line.size
        else
          next_line.delete_at(word + 1) if word + 2 < next_line.size
          next_line = next_line.join.split(/(\s+)/)
        end
        next_line
      end

      combined = asked = 0
      20_000.times do
        base = [vocabulary.sample(random)]
        random.rand(4).times { base.push(spaces.sample(random), vocabulary.sample(random)) }
        one = edit.call(base)
        other = edit.call(base)
        other = edit.call(other) if random.rand(3) == 0
        b, o, t = base.join, one.join, other.join
        merged = Burl::Diff3.merge(b, o, t)
        unless merged
          asked += 1
          next
        end
        combined += 1
        typed = o.split.to_set | t.split.to_set
        merged.split.each do |w|
          fail "#{b.inspect} #{o.inspect} #{t.inspect} wrote #{merged.inspect}" unless typed.includes?(w)
        end
        _, clashes = Burl::Diff3.compose_partial(b.chars,
          Burl::Diff3.hunks(b.chars, o.chars).not_nil!,
          Burl::Diff3.hunks(b.chars, t.chars).not_nil!)
        unless clashes.empty?
          fail "#{b.inspect} #{o.inspect} #{t.inspect} combined past a clash of letters"
        end
      end
      # Both answers have to occur, or the loop above proved nothing.
      combined.should be > 1000
      asked.should be > 1000
    end
  end
end
