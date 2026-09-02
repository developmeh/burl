require "./spec_helper"

describe Burl::RichSpans do
  describe ".shift" do
    it "moves runs that sit after an insertion and leaves the ones before it" do
      json = %([{"from":0,"to":4,"bold":true},{"from":10,"to":16,"italic":true}])
      Burl::RichSpans.shift(json, [{6, 34}])
        .should eq(%([{"from":0,"to":4,"bold":true},{"from":44,"to":50,"italic":true}]))
    end

    it "grows a run the insertion lands inside" do
      json = %([{"from":0,"to":10,"bold":true}])
      Burl::RichSpans.shift(json, [{5, 3}])
        .should eq(%([{"from":0,"to":13,"bold":true}]))
    end

    it "puts an insertion on a boundary outside the runs either side" do
      # This is the rule that has to agree with `Burl::UI::RichText.shift`
      # (which `backend/` cannot call -- see `Burl::RichSpans`' own
      # comment): `from` moves when the insertion is at or before it,
      # `to` moves only when the insertion is strictly before it. So a
      # run ending exactly where the id goes does not swallow the id, and
      # a run starting exactly there does not either.
      json = %([{"from":0,"to":5,"bold":true},{"from":5,"to":9,"italic":true}])
      Burl::RichSpans.shift(json, [{5, 34}])
        .should eq(%([{"from":0,"to":5,"bold":true},{"from":39,"to":43,"italic":true}]))
    end

    it "applies several insertions at once, in pre-insertion offsets" do
      # `WikiLinks.bind` reports every insertion against the *original*
      # body, so these are summed rather than applied in sequence -- and
      # the order they arrive in cannot matter.
      json = %([{"from":12,"to":20}])
      Burl::RichSpans.shift(json, [{2, 34}, {8, 34}])
        .should eq(%([{"from":80,"to":88}]))
      Burl::RichSpans.shift(json, [{8, 34}, {2, 34}])
        .should eq(%([{"from":80,"to":88}]))
    end

    it "carries every other key through untouched" do
      # The backend knows that `from`/`to` are body offsets and nothing
      # else about a span. A colour, a flag, or a key a later version of
      # `RichText` adds must survive a shift it has never heard of.
      json = %([{"from":0,"to":4,"bold":true,"italic":false,"color":[230,41,55],"future":{"k":1}}])
      Burl::RichSpans.shift(json, [{0, 2}])
        .should eq(%([{"from":2,"to":6,"bold":true,"italic":false,"color":[230,41,55],"future":{"k":1}}]))
    end

    it "passes through what it has nothing to do to" do
      Burl::RichSpans.shift(nil, [{0, 2}]).should be_nil
      Burl::RichSpans.shift("", [{0, 2}]).should eq("")
      Burl::RichSpans.shift(%([{"from":0,"to":4}]), [] of {Int32, Int32})
        .should eq(%([{"from":0,"to":4}]))
    end

    it "passes through what it cannot understand rather than destroying it" do
      # `RichText.parse` is tolerant of a corrupt column because stored
      # data should not take the app down; the same rule with the
      # opposite action applies here. Stale offsets are recoverable, an
      # overwritten column is not.
      Burl::RichSpans.shift("not json at all", [{0, 2}]).should eq("not json at all")
      Burl::RichSpans.shift(%({"from":0}), [{0, 2}]).should eq(%({"from":0}))
      Burl::RichSpans.shift(%([1,2,3]), [{0, 2}]).should eq(%([1,2,3]))
      Burl::RichSpans.shift(%([{"bold":true}]), [{0, 2}]).should eq(%([{"bold":true}]))
    end
  end

  # Ticket #299. `.shift` answers "the backend inserted characters"; this
  # answers "a whole-body writer replaced the text these offsets index",
  # which is `Notes#set_body` and every tool that goes through it.
  describe ".remap" do
    it "slides the runs after an insertion and leaves the ones before it" do
      # "hello world" -> "hello brave world": six characters inserted at
      # offset 6, which is the shape `burl_note_append` always has and
      # the one `.shift` was already the answer to.
      json = %([{"from":0,"to":5,"bold":true},{"from":6,"to":11,"italic":true}])
      Burl::RichSpans.remap(json, "hello world", "hello brave world")
        .should eq(%([{"from":0,"to":5,"bold":true},{"from":12,"to":17,"italic":true}]))
    end

    it "is exactly .shift when nothing was removed" do
      # Not a restatement of the case above: it is the reason `.remap`
      # delegates rather than re-deriving the insertion branch, so the
      # two can never drift apart under a later edit to either.
      json = %([{"from":0,"to":5},{"from":6,"to":11}])
      Burl::RichSpans.remap(json, "hello world", "hello brave world")
        .should eq(Burl::RichSpans.shift(json, [{6, 6}]))
    end

    it "drops a run the rewrite deleted outright" do
      # "hello world" -> "hello": the second run styles characters that
      # are simply not there any more. Before #299 it stayed, pointing
      # five characters past the end of the body.
      json = %([{"from":0,"to":5,"bold":true},{"from":6,"to":11,"italic":true}])
      Burl::RichSpans.remap(json, "hello world", "hello")
        .should eq(%([{"from":0,"to":5,"bold":true}]))
    end

    it "collapses the part of a run that fell inside a replaced region" do
      # "abcdef" -> "abXYZf". The run covered "bcd"; "cd" was replaced,
      # so what survives is the "b" — `RichText.shift`'s rule, which is
      # why the endpoints collapse to the region's edges rather than the
      # whole run being dropped or the whole run being kept.
      Burl::RichSpans.remap(%([{"from":1,"to":4}]), "abcdef", "abXYZf")
        .should eq(%([{"from":1,"to":2}]))
      # ...and a run wholly past the region slides by the net change,
      # which here is zero.
      Burl::RichSpans.remap(%([{"from":5,"to":6}]), "abcdef", "abXYZf")
        .should eq(%([{"from":5,"to":6}]))
    end

    it "answers an empty list when the rewrite left nothing styled" do
      # An honest answer rather than a passthrough: every offset is gone,
      # and "[]" says so where the old JSON would have claimed styling
      # over text nobody wrote.
      Burl::RichSpans.remap(%([{"from":0,"to":5,"bold":true}]), "hello", "")
        .should eq("[]")
    end

    it "carries every other key through untouched" do
      json = %([{"from":2,"to":6,"bold":true,"color":[230,41,55],"future":{"k":1}}])
      Burl::RichSpans.remap(json, "ab cdef", "XY ab cdef")
        .should eq(%([{"from":5,"to":9,"bold":true,"color":[230,41,55],"future":{"k":1}}]))
    end

    it "passes through what it has nothing to do to" do
      Burl::RichSpans.remap(nil, "a", "b").should be_nil
      Burl::RichSpans.remap("", "a", "b").should eq("")
      Burl::RichSpans.remap(%([{"from":0,"to":4}]), "same", "same")
        .should eq(%([{"from":0,"to":4}]))
    end

    it "passes through what it cannot understand rather than destroying it" do
      # `.shift`'s rule, in the branch that can *delete* runs -- which is
      # exactly where overwriting a column it failed to read would cost
      # the most.
      Burl::RichSpans.remap("not json at all", "abc", "a").should eq("not json at all")
      Burl::RichSpans.remap(%({"from":0}), "abc", "a").should eq(%({"from":0}))
      Burl::RichSpans.remap(%([1,2,3]), "abc", "a").should eq(%([1,2,3]))
      Burl::RichSpans.remap(%([{"bold":true}]), "abc", "a").should eq(%([{"bold":true}]))
    end
  end

  describe ".diff" do
    it "reports the one region between the common prefix and suffix" do
      Burl::RichSpans.diff("hello world", "hello brave world").should eq({6, 0, 6})
      Burl::RichSpans.diff("hello world", "hello").should eq({5, 6, 0})
      Burl::RichSpans.diff("abcdef", "abXYZf").should eq({2, 3, 3})
      Burl::RichSpans.diff("same", "same").should eq({0, 0, 0})
    end

    it "never counts one character into both ends" do
      # `RichText.diff`'s own trap, transcribed with its guard: "a" ->
      # "aa" would otherwise claim a prefix of 1 *and* a suffix of 1 over
      # a one-character string and report a negative removed length.
      Burl::RichSpans.diff("a", "aa").should eq({1, 0, 1})
    end

    it "counts characters, not bytes" do
      # Span offsets are character offsets, so a multi-byte edit that
      # reported byte positions would land mid-codepoint.
      Burl::RichSpans.diff("héllo", "héllo!").should eq({5, 0, 1})
    end
  end
end
