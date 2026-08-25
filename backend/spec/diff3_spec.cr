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

    it "composes adjacent hunks — touching is not overlapping" do
      # mine replaces [0,3), theirs replaces [3,6): they share no base
      # character and must merge, which is the case a `<=`-happy overlap
      # test silently breaks.
      Burl::Diff3.merge("abcdef", "XYZdef", "abcUVW").should eq("XYZUVW")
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
      base = "y" * 4_000
      mine = "A" + base
      theirs = base + "Z"
      Burl::Diff3.merge(base, mine, theirs).should eq("A" + base + "Z")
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
      base = "abcdef".chars
      mine_hunks = Burl::Diff3.hunks(base, "XYZdef".chars).not_nil!
      theirs_hunks = Burl::Diff3.hunks(base, "abcUVW".chars).not_nil!

      text, overlaps = Burl::Diff3.compose_partial(base, mine_hunks, theirs_hunks)
      text.should eq("XYZUVW")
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
end
