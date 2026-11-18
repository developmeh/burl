require "./spec_helper"
require "../src/burl_ui/spell"
require "../src/burl_ui/body_tokens"

# Plan 1509: `Spell::LineCache` must give exactly what checking every line
# afresh gives. Needs a dictionary, so, like spell_spec's checker cases, it
# does nothing in a bare build without one.
private WORDS = %w(the quick brwn fox jumpz over teh lazy dog recieve
  notebook burl agnet frame tyop línea naïve café wrod)

private def fresh_misspellings(lines, tokens, checker)
  lines.map_with_index { |line, i| Burl::UI::Spell.misspelled(line, tokens[i], checker) }
end

describe Burl::UI::Spell::LineCache do
  it "gives the same misspellings as checking every line, after every one of 1,500 random edits" do
    checker = Burl::UI::Spell::Checker.open
    next unless checker
    begin
      rng = Random.new(1509)
      lines = (1..150).map { (1..8).map { WORDS.sample(rng) }.join(" ") }
      cache = Burl::UI::Spell::LineCache.new
      tokens = Burl::UI::BodyTokens::LineCache.new
      1500.times do |step|
        i = rng.rand(lines.size)
        case rng.rand(4)
        when 0 then lines[i] = lines[i] + " " + WORDS.sample(rng)
        when 1 then lines[i] = lines[i].sub(/\S+\z/, "")
        when 2 then lines.insert(i, "`code #{WORDS.sample(rng)}` and #{WORDS.sample(rng)}")
        else        lines.delete_at(i) if lines.size > 1
        end
        line_tokens = Burl::UI::BodyTokens.for_lines(lines, cache: tokens)
        cache.lines(lines, line_tokens, checker, checker.generation)
          .should eq(fresh_misspellings(lines, line_tokens, checker)), "step #{step}"
      end
      # One edit re-checks one line.
      lines[3] = lines[3] + " wrod"
      line_tokens = Burl::UI::BodyTokens.for_lines(lines)
      cache.lines(lines, line_tokens, checker, checker.generation)
      cache.misses.should eq(1)
    ensure
      checker.close
    end
  end

  it "checks every line again once the dictionary has learned a word" do
    checker = Burl::UI::Spell::Checker.open
    next unless checker
    begin
      lines = ["a zzxqword here", "and zzxqword there"]
      tokens = Burl::UI::BodyTokens.for_lines(lines)
      cache = Burl::UI::Spell::LineCache.new
      cache.lines(lines, tokens, checker, checker.generation).flatten.map(&.text).should eq(["zzxqword", "zzxqword"])
      checker.learn("zzxqword")
      cache.lines(lines, tokens, checker, checker.generation).flatten.should be_empty
      cache.misses.should eq(2)
    ensure
      checker.close
    end
  end
end
