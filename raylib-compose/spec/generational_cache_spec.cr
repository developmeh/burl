require "./spec_helper"

# Plan 1509: the cache in front of raylib's text measurement. What it must
# do is keep the strings drawn every frame, however many one-off strings
# go through it (the wrap's binary-search probes, a scrolled tree's new
# rows). A wholesale clear at the bound did not, and typing into a long
# note re-measured everything visible each time the cache filled.
describe RaylibCompose::GenerationalCache do
  it "never re-computes a string used every frame, while one-off strings stream past" do
    cache = RaylibCompose::GenerationalCache(String, Int32).new(1_000)
    hot = (1..300).map { |i| "visible row #{i}" }
    computed_hot = 0
    200.times do |frame|
      hot.each { |k| cache.fetch(k) { computed_hot += 1; k.size } }
      400.times { |j| cache.fetch("probe #{frame}-#{j}") { 0 } } # never asked again
    end
    # Once each, on the first frame; never again, across 80,000 one-offs
    # and dozens of generation turns.
    computed_hot.should eq(300)
    cache.turns.should be > 50
    cache.size.should be <= 2_000
  end

  it "computes each value once while it stays in use, and returns what it computed" do
    cache = RaylibCompose::GenerationalCache({String, Int32}, Int32).new(4)
    calls = 0
    3.times { cache.fetch({"a", 10}) { calls += 1; 42 }.should eq(42) }
    calls.should eq(1)
    cache.hits.should eq(2)
    cache.misses.should eq(1)
  end

  it "drops what has not been asked for in two generations" do
    cache = RaylibCompose::GenerationalCache(Int32, Int32).new(2)
    cache.fetch(1) { 1 }
    (2..6).each { |k| cache.fetch(k) { k } } # two turns, 1 never asked again
    recomputed = false
    cache.fetch(1) { recomputed = true; 1 }
    recomputed.should be_true
  end

  it "empties both generations on clear" do
    cache = RaylibCompose::GenerationalCache(Int32, Int32).new(2)
    (1..3).each { |k| cache.fetch(k) { k } }
    cache.clear
    cache.size.should eq(0)
  end
end
