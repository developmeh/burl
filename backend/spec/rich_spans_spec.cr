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
end
