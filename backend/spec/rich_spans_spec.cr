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

# #276: spans mapped through a merge by line identity. Each example's
# lines are {stable_id, text}; `ranges` reads the result back as the text
# each run covers, which is what a person sees styled.
private def ranges(json : String?, text : String) : Array(String)
  Array(JSON::Any).from_json(json.not_nil!).compact_map do |s|
    from, to = s["from"]?.try(&.as_i?), s["to"]?.try(&.as_i?)
    text[from...to] if from && to
  end
end

private def body_of(lines : Array({String, String})) : String
  lines.map(&.[1]).join("\n")
end

describe "Burl::RichSpans.through_lines (#276)" do
  it "keeps a run on its word when another line changed" do
    before = [{"a", "XXBold words here."}, {"b", "Second line."}]
    after = [{"a", "XXBold words here."}, {"b", "Second line, theirs."}]
    mapped = Burl::RichSpans.through_lines(%([{"from":2,"to":6,"bold":true}]), before, after)
    ranges(mapped, body_of(after)).should eq(["Bold"])
  end

  it "follows its line when another writer put a line above it" do
    before = [{"a", "Bold words."}]
    after = [{"n", "New top."}, {"a", "Bold words."}]
    mapped = Burl::RichSpans.through_lines(%([{"from":0,"to":4,"bold":true}]), before, after)
    ranges(mapped, body_of(after)).should eq(["Bold"])
  end

  # An offset exactly at a line's start is on that line, not at the end
  # of the line above. Read as the line above, a run starting there
  # would reach back over a line the other writer put between the two.
  it "keeps a run that starts at its line's first character on that line when a line arrives above it" do
    before = [{"a", "one"}, {"b", "Bold"}]
    after = [{"a", "one"}, {"n", "new"}, {"b", "Bold"}]
    mapped = Burl::RichSpans.through_lines(%([{"from":4,"to":8,"bold":true}]), before, after)
    ranges(mapped, body_of(after)).should eq(["Bold"])
  end

  # The case one contiguous diff gets wrong: changes above AND below the
  # styled line read as one change spanning it.
  it "keeps a run between two of the other writer's edits, where a whole-text diff drops it" do
    before = [{"a", "one"}, {"b", "Bold"}, {"c", "three"}]
    after = [{"a", "one!"}, {"b", "Bold"}, {"c", "three!"}]
    json = %([{"from":4,"to":8,"bold":true}])
    ranges(Burl::RichSpans.through_lines(json, before, after), body_of(after)).should eq(["Bold"])
    # the premise: the whole-text remap really does lose it
    whole = Burl::RichSpans.remap(json, body_of(before), body_of(after))
    ranges(whole, body_of(after)).should_not eq(["Bold"])
  end

  # AC 3 (burl-fb): the other writer's text is styled exactly as typing it
  # at that point would be. Here it lands at the edge of the italic run, so
  # it joins nothing.
  it "styles text the other writer added at a run's edge as typing there would: not at all" do
    before = [{"a", "Bold words here."}]
    after = [{"a", "Bold words here, theirs."}]
    mapped = Burl::RichSpans.through_lines(%([{"from":0,"to":4,"bold":true},{"from":11,"to":15,"italic":true}]), before, after)
    ranges(mapped, body_of(after)).should eq(["Bold", "here"])
  end

  it "drops a run on a line the merge removed, and shrinks one that crossed it" do
    before = [{"a", "keep"}, {"b", "gone bold"}, {"c", "tail"}]
    after = [{"a", "keep"}, {"c", "tail"}]
    mapped = Burl::RichSpans.through_lines(%([{"from":5,"to":9,"bold":true},{"from":2,"to":16,"italic":true}]), before, after)
    # The italic ran from "ep" of keep to offset 16, column 1 of "tail": it
    # loses the removed line and keeps its ends.
    ranges(mapped, body_of(after)).should eq(["ep\nt"])
  end

  it "passes an element it cannot read through untouched (#545)" do
    before = [{"a", "x"}, {"b", "Bold"}]
    after = [{"n", "top"}, {"a", "x"}, {"b", "Bold"}]
    mapped = Burl::RichSpans.through_lines(%([{"from":2,"to":6,"bold":true},{"oops":1}]), before, after).not_nil!
    Array(JSON::Any).from_json(mapped).last.should eq(JSON.parse(%({"oops":1})))
    ranges(mapped, body_of(after)).should eq(["Bold"])
  end
end

describe "Burl::RichSpans.through_lines, AC 3 inside a run (#276)" do
  # ...and here inside the bold run, so it joins it, as typing there would.
  it "styles text the other writer added inside a run as typing there would: with the run" do
    before = [{"a", "Bold words here."}]
    after = [{"a", "Bold, theirs, words here."}]
    mapped = Burl::RichSpans.through_lines(%([{"from":0,"to":10,"bold":true}]), before, after)
    ranges(mapped, body_of(after)).should eq(["Bold, theirs, words"])
  end
end

# An offset below 0 or above `RichSpans::OFFSETS` names no character. Its
# span is one this cannot read: it stays as it is, and the others move.
describe "Burl::RichSpans, offsets that name no character" do
  far = {9_999_999_999, 2_147_483_647, 1_000_000_001, -5}

  it "moves the spans it can read and leaves the others as they are, in an insertion, an edit and a merge" do
    far.each do |offset|
      kept = %({"from":1,"to":#{offset},"italic":true})
      kept = %({"from":#{offset},"to":3,"italic":true}) if offset < 0
      json = %([{"from":2,"to":4,"bold":true},#{kept}])
      moved = %([{"from":5,"to":7,"bold":true},#{kept}])
      Burl::RichSpans.shift(json, [{0, 3}]).should eq(moved)
      Burl::RichSpans.remap(json, "abcdef", "XXXabcdef").should eq(moved)
      Burl::RichSpans.remap(json, "abcdef", "abcdeX").should eq(json)
      Burl::RichSpans.through_lines(json, [{"a", "abcdef"}], [{"n", "XX"}, {"a", "abcdef"}]).should eq(moved)
    end
  end

  it "leaves a span as it is when an edit would move it past the last offset, however much was inserted" do
    json = %([{"from":3,"to":1000000000,"bold":true}])
    Burl::RichSpans.shift(json, [{0, 1}]).should eq(json)
    Burl::RichSpans.shift(json, [{0, Int32::MAX}, {1, Int32::MAX}]).should eq(json)
    Burl::RichSpans.remap(json, "abcdef", "Xabcdef").should eq(json)
    Burl::RichSpans.remap(json, "abcdef", "XXXXXdef").should eq(json)
    Burl::RichSpans.through_lines(json, [{"a", "ab"}, {"b", "cdef"}], [{"n", "X"}, {"a", "ab"}, {"b", "cdef"}]).should eq(json)
  end

  it "keeps an append, a rewrite of the body and the rename of a linked note going" do
    far.each do |offset|
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        linked = notes.create(nil, "Linked")
        note = notes.create(nil, "Rich")
        notes.set_format(note.id, "richtext")
        notes.set_body(note.id, "abcdef see [[Linked]]")
        json = %([{"from":0,"to":3,"bold":true},{"from":0,"to":#{offset},"italic":true}])
        notes.set_rich_spans(note.id, json)

        notes.append_body(note.id, "more")
        notes.set_body(note.id, "XX" + notes.find(note.id).not_nil!.body)
        notes.rename(linked.id, "Linked and longer")

        after = notes.find(note.id).not_nil!
        after.body.should start_with("XXabcdef see [[Linked::")
        after.body.should end_with("more")
        after.rich_spans.should eq(%([{"from":2,"to":5,"bold":true},{"from":0,"to":#{offset},"italic":true}]))
      end
    end
  end
end
