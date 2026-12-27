require "./spec_helper"
require "./support/bad_bytes"

# Patterns are compiled to match around bytes that are not UTF-8, in every
# program, and an anchored pattern still takes the whole text or none.

describe "a pattern over bytes that are not UTF-8" do
  it "runs on a library that knows the option" do
    STDERR.puts "PCRE2 #{Regex::PCRE2.version}"
    major, minor = Regex::PCRE2.version.split(/[ .]/).first(2).map(&.to_i)
    (major > 10 || minor >= 34).should be_true
  end

  it "takes no anchored match that has such a byte beside it" do
    digest = "0123456789abcdef" * 4
    BAD_SEQUENCES.each do |bad|
      {"#{bad}abc", "abc#{bad}", "ab#{bad}cd#{bad}", "#{bad}cd", "cd#{bad}"}.each do |text|
        {/\Aabc\z/, /\Acd\z/, /^cd$/}.each { |pattern| {text.to_slice, pattern.matches?(text)}.should eq({text.to_slice, false}) }
      end
      {"#{bad}#{digest}", "#{digest}#{bad}"}.each do |text|
        /\A[0-9a-f]{64}\z/.matches?(text).should be_false
      end
      /abc/.matches?("#{bad}abc").should be_true
    end
  end

  it "is loaded on purpose by every program" do
    File.read("#{__DIR__}/../src/burl.cr").should contain(%(require "burl-md/regex_bytes"))
    {"backend.cr", "mcp.cr"}.each { |entry| File.read("#{__DIR__}/../src/#{entry}").should contain(%(require "./burl")) }
  end
end
