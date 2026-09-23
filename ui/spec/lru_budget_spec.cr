require "./spec_helper"
require "../src/burl_ui/lru_budget"

# A concrete cache whose values are their own cost, so a test can say
# exactly how full it is, and which records what it released rather than
# giving anything back to anybody.
#
# This is the whole reason `LruBudget` is a raylib-free file: what is
# under test is the *policy* -- which entry is kept, which is evicted,
# and whether the evicted one was handed back -- and every one of those
# is invisible from outside and unphotographable by a render golden. The
# real subclass (`TextureCache`) hands textures back to a GL driver,
# which a `crystal spec` run has no context for and should not grow one.
private class CountingCache < Burl::UI::LruBudget(String, Int64)
  getter released = [] of Int64

  def initialize(@budget_bytes : Int64)
  end

  def budget : Int64
    @budget_bytes
  end

  def cost(value : Int64) : Int64
    value
  end

  def release(value : Int64) : Nil
    @released << value
  end
end

describe Burl::UI::LruBudget do
  it "computes on a miss and not on a hit" do
    cache = CountingCache.new(100_i64)
    computed = 0
    2.times { cache.fetch("a") { computed += 1; 10_i64 } }
    computed.should eq 1
    cache.size.should eq 1
  end

  it "tracks what it is holding" do
    cache = CountingCache.new(100_i64)
    cache.fetch("a") { 10_i64 }
    cache.fetch("b") { 25_i64 }
    cache.cost_held.should eq 35
  end

  # A cached *failure* costs nothing and so is never the reason anything
  # is evicted -- but it still occupies a slot in the order, which is
  # what stops a note full of broken images from growing the cache
  # without bound.
  it "holds free values without ever exceeding the budget" do
    cache = CountingCache.new(100_i64)
    500.times { |i| cache.fetch("f#{i}") { 0_i64 } }
    cache.cost_held.should eq 0
    cache.size.should eq 500
    cache.released.should be_empty
  end

  # Every fetch below is its own pass, which is what these examples are
  # about: eviction *between* passes. A pass that fetches more than the
  # budget is the describe after this one.
  describe "eviction" do
    it "evicts from the front until the budget is met, and releases what it evicted" do
      cache = CountingCache.new(100_i64)
      cache.fetch("a") { 40_i64 }
      cache.begin_pass
      cache.fetch("b") { 40_i64 }
      cache.begin_pass
      cache.released.should be_empty
      cache.fetch("c") { 40_i64 }
      cache.size.should eq 2
      cache.cost_held.should eq 80
      cache.released.should eq [40_i64]
      cache.includes?("a").should be_false
      cache.includes?("c").should be_true
    end

    it "evicts more than one entry when one insertion needs the room" do
      cache = CountingCache.new(100_i64)
      %w(a b c).each do |k|
        cache.fetch(k) { 30_i64 }
        cache.begin_pass
      end
      cache.fetch("big") { 90_i64 }
      cache.size.should eq 1
      cache.includes?("big").should be_true
      cache.released.should eq [30_i64, 30_i64, 30_i64]
    end

    # LRU and not FIFO, which is exactly the difference a hit makes.
    it "keeps an entry that was used again and drops the next-oldest instead" do
      cache = CountingCache.new(100_i64)
      cache.fetch("a") { 40_i64 }
      cache.begin_pass
      cache.fetch("b") { 40_i64 }
      cache.begin_pass
      cache.fetch("a") { raise "should not recompute" }
      cache.begin_pass
      cache.fetch("c") { 40_i64 }
      cache.includes?("a").should be_true
      cache.includes?("b").should be_false
    end

    # A single value larger than the whole budget is held for as long as
    # the pass that fetched it -- the caller is holding it -- and handed
    # back at the next one rather than leaked. It is the shape a 512x512
    # texture would take against an absurdly small budget, and the loop
    # terminates rather than spinning on it either way.
    it "holds a value bigger than the budget for its pass, then releases it" do
      cache = CountingCache.new(10_i64)
      cache.fetch("huge") { 100_i64 }
      cache.size.should eq 1
      cache.released.should be_empty
      cache.begin_pass
      cache.size.should eq 0
      cache.cost_held.should eq 0
      cache.released.should eq [100_i64]
    end
  end

  # #477. The caller keeps what `#fetch` returned -- the body view holds
  # each texture in a span and draws it until its next rebuild -- so a
  # value released while its pass is still using it is a value still on
  # screen. Before passes existed, the thirty-third thumbnail of a note
  # evicted the first one mid-build, the driver reused the freed id, and
  # the first thumbnail drew a later picture.
  describe "passes" do
    it "never releases a value the current pass fetched, however far over budget" do
      cache = CountingCache.new(100_i64)
      cache.begin_pass
      %w(a b c).each { |k| cache.fetch(k) { 40_i64 } }
      cache.released.should be_empty
      cache.size.should eq 3
      cache.cost_held.should eq 120
      %w(a b c).each { |k| cache.pinned?(k).should be_true }
    end

    # The two halves of the next pass: what it asks for again is kept,
    # and the budget is met from what it did not ask for, oldest first.
    it "gives the excess back from what the next pass does not ask for" do
      cache = CountingCache.new(100_i64)
      %w(a b c).each { |k| cache.fetch(k) { 40_i64 } }
      cache.begin_pass
      cache.released.should eq [40_i64]
      cache.includes?("a").should be_false
      cache.fetch("b") { raise "should not recompute" }
      cache.fetch("d") { 40_i64 }
      cache.includes?("b").should be_true
      cache.includes?("c").should be_false
      cache.includes?("d").should be_true
      cache.released.should eq [40_i64, 40_i64]
    end

    it "releases pinned values on clear, and unpins them" do
      cache = CountingCache.new(10_i64)
      cache.fetch("a") { 40_i64 }
      cache.clear
      cache.released.should eq [40_i64]
      cache.pinned?("a").should be_false
    end
  end

  # The half no memo in this repo does, and the half a leaked resource
  # looks exactly like the absence of.
  it "releases everything on clear, and forgets it" do
    cache = CountingCache.new(1000_i64)
    3.times { |i| cache.fetch("k#{i}") { 10_i64 } }
    cache.clear
    cache.released.size.should eq 3
    cache.size.should eq 0
    cache.cost_held.should eq 0
  end

  # `App#reset_to!` and `App#shutdown!` can both reach this on one exit
  # path, and a double release is a double free.
  it "is safe to clear twice" do
    cache = CountingCache.new(1000_i64)
    cache.fetch("a") { 10_i64 }
    cache.clear
    cache.clear
    cache.released.size.should eq 1
  end
end
