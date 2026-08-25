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

  describe "eviction" do
    it "evicts from the front until the budget is met, and releases what it evicted" do
      cache = CountingCache.new(100_i64)
      cache.fetch("a") { 40_i64 }
      cache.fetch("b") { 40_i64 }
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
      cache.fetch("a") { 30_i64 }
      cache.fetch("b") { 30_i64 }
      cache.fetch("c") { 30_i64 }
      cache.fetch("big") { 90_i64 }
      cache.size.should eq 1
      cache.includes?("big").should be_true
      cache.released.should eq [30_i64, 30_i64, 30_i64]
    end

    # LRU and not FIFO, which is exactly the difference a hit makes.
    it "keeps an entry that was used again and drops the next-oldest instead" do
      cache = CountingCache.new(100_i64)
      cache.fetch("a") { 40_i64 }
      cache.fetch("b") { 40_i64 }
      cache.fetch("a") { raise "should not recompute" }
      cache.fetch("c") { 40_i64 }
      cache.includes?("a").should be_true
      cache.includes?("b").should be_false
    end

    # A single value larger than the whole budget is stored and then
    # immediately evicted -- the loop terminates rather than spinning,
    # and the value is handed back rather than leaked. It is the shape a
    # 512x512 texture would take against an absurdly small budget, and
    # the one case where "evict until under budget" has no answer.
    it "does not loop forever on a value bigger than the budget" do
      cache = CountingCache.new(10_i64)
      cache.fetch("huge") { 100_i64 }
      cache.size.should eq 0
      cache.cost_held.should eq 0
      cache.released.should eq [100_i64]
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
