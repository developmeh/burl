require "./spec_helper"
require "../src/raylib-widgets/context_memo"

# Ticket #56's invalidation half. What these assert is not "the value is
# right" -- a memo that recomputed every single time would pass that --
# but *which* calls recomputed and which did not, which is why `hits` and
# `misses` exist. Same shape, and the same reasoning, as
# `body_memo_spec.cr`.
#
# Burl's own keys (`App::ContextLinksKey`, `App::LinksOutRowsKey`) cannot
# be specced here, and not only because this shard cannot see them: they
# live on `App`, which needs a raylib window, and this suite links no
# raylib at all. What is specced here is the two properties those keys
# are built out of -- identity comparison, and a size snapshot that
# survives an in-place `clear` -- plus the memo they are handed to. The
# wiring itself is covered by burl's golden renders and by the live
# two-process run recorded in its HANDOFF.
describe RaylibWidgets::Fingerprint do
  it "is equal to a fingerprint of the same array taken again" do
    array = ["a", "b"]
    RaylibWidgets::Fingerprint.of(array).should eq RaylibWidgets::Fingerprint.of(array)
  end

  it "is not equal to one of a different array holding equal values" do
    # The whole point of comparing objects rather than contents: a
    # rebuilt array reads as different and costs a recompute, which is
    # the direction it is safe to be wrong in.
    RaylibWidgets::Fingerprint.of(["a"]).should_not eq RaylibWidgets::Fingerprint.of(["a"])
  end

  it "notices an array emptied in place" do
    # `App#reset_to!` calls `@links_out.clear` rather than reassigning,
    # so identity alone would say nothing had happened.
    array = ["a", "b"]
    before = RaylibWidgets::Fingerprint.of(array)
    array.clear
    before.should_not eq RaylibWidgets::Fingerprint.of(array)
  end

  it "notices an array appended to in place" do
    array = ["a"]
    before = RaylibWidgets::Fingerprint.of(array)
    array << "b"
    before.should_not eq RaylibWidgets::Fingerprint.of(array)
  end
end

describe RaylibWidgets::ContextMemo do
  it "computes once and then hits while the key stands still" do
    memo = RaylibWidgets::ContextMemo(Int32, Int32).new
    calls = 0

    3.times { memo.get(1) { calls += 1; 7 }.should eq 7 }

    calls.should eq 1
    memo.hits.should eq 2
    memo.misses.should eq 1
  end

  it "misses when the key moves, and hits again after" do
    memo = RaylibWidgets::ContextMemo(String, Int32).new

    memo.get(1) { "one" }.should eq "one"
    memo.get(2) { "two" }.should eq "two"
    memo.get(2) { "two again" }.should eq "two"

    memo.misses.should eq 2
    memo.hits.should eq 1
  end

  it "misses when a key it saw before comes back" do
    # Deliberately not an LRU or a map: exactly one entry, because the
    # question is always about the frame in front of it. A key returning
    # after another one costs a recompute rather than resurrecting a
    # value derived from a database that has since moved.
    memo = RaylibWidgets::ContextMemo(Int32, Int32).new
    calls = 0

    memo.get(1) { calls += 1 }
    memo.get(2) { calls += 1 }
    memo.get(1) { calls += 1 }

    calls.should eq 3
  end

  it "caches a nil value rather than treating it as an empty cache" do
    memo = RaylibWidgets::ContextMemo(String?, Int32).new
    calls = 0

    2.times { memo.get(1) { calls += 1; nil }.should be_nil }

    calls.should eq 1
    memo.primed?.should be_true
  end

  it "is not primed before anything has been asked" do
    RaylibWidgets::ContextMemo(Int32, Int32).new.primed?.should be_false
  end

  it "recomputes after forget!" do
    memo = RaylibWidgets::ContextMemo(Int32, Int32).new
    calls = 0

    memo.get(1) { calls += 1 }
    memo.forget!
    memo.get(1) { calls += 1 }

    calls.should eq 2
    memo.hits.should eq 0
  end

  it "hands back the identical object it cached, not a copy" do
    # Load-bearing: `App#links_out_rows` keys on the *identity* of the
    # arrays it merges, so a memo that copied its value on the way out
    # would make every downstream key unequal and quietly defeat itself.
    memo = RaylibWidgets::ContextMemo(Array(String), Int32).new
    first = memo.get(1) { ["a"] }
    memo.get(1) { ["a"] }.should be first
  end
end
